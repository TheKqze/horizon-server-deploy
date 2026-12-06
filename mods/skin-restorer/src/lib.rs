use mod_api::{
    AttachmentType, Command, CommandArgumentValue, CommandSource, Flow, Holder, Hooks,
    PlayerLoggedInEvent, PlayerLoginProfileEvent, ProfileProperty, ProfileResolution,
    RegisterCommandsEvent, RunModCommandEvent, ServerHost, ServerTickEvent, ServerTickPhase,
    Text,
};
use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};

#[derive(Clone)]
struct SavedSkin {
    value: String,
    signature: Option<String>,
}

struct PendingLookup {
    target_uuid: u128,
    skin_name: String,
    requester_uuid: Option<u128>,
}

/// Persisted skins map (`uuid_hex -> [value, signature]`) stored on the world level.
static SAVED_SKINS_ATTACHMENT: AttachmentType<String> = AttachmentType {
    namespace: "skin_restorer",
    name: "skins_json",
    default: || "{}".to_owned(),
    codec: None,
    copy_on_death: false,
    sync: false,
};

static SKINS: OnceLock<Mutex<HashMap<u128, SavedSkin>>> = OnceLock::new();
static PENDING: OnceLock<Mutex<Vec<PendingLookup>>> = OnceLock::new();
static LOADED_FROM_WORLD: OnceLock<Mutex<bool>> = OnceLock::new();

fn skins_map() -> &'static Mutex<HashMap<u128, SavedSkin>> {
    SKINS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn pending_list() -> &'static Mutex<Vec<PendingLookup>> {
    PENDING.get_or_init(|| Mutex::new(Vec::new()))
}

fn loaded_flag() -> &'static Mutex<bool> {
    LOADED_FROM_WORLD.get_or_init(|| Mutex::new(false))
}

fn load_world_skins(host: &mut dyn ServerHost) {
    let mut loaded = loaded_flag().lock().unwrap();
    if *loaded {
        return;
    }
    *loaded = true;
    drop(loaded);

    let Ok(raw) = SAVED_SKINS_ATTACHMENT.get(&mut *host, Holder::Level) else {
        return;
    };
    let Ok(parsed) = mod_api::serde_json::from_str::<HashMap<String, (String, Option<String>)>>(&raw)
    else {
        return;
    };
    let mut map = skins_map().lock().unwrap();
    for (uuid_hex, (value, signature)) in parsed {
        if let Ok(uuid) = u128::from_str_radix(&uuid_hex, 16) {
            map.insert(uuid, SavedSkin { value, signature });
        }
    }
}

fn persist_world_skins(host: &mut dyn ServerHost) {
    let map = skins_map().lock().unwrap();
    let serializable: HashMap<String, (&str, Option<&str>)> = map
        .iter()
        .map(|(uuid, skin)| {
            (
                format!("{uuid:032x}"),
                (skin.value.as_str(), skin.signature.as_deref()),
            )
        })
        .collect();
    if let Ok(json) = mod_api::serde_json::to_string(&serializable) {
        let _ = SAVED_SKINS_ATTACHMENT.set(host, Holder::Level, json);
    }
}

fn tell_uuid(host: &mut dyn ServerHost, uuid: Option<u128>, message: impl Into<String>) {
    let text = Text::literal(message.into());
    if let Some(uuid) = uuid {
        if let Some(player) = host.player(uuid) {
            let _ = player.tell(host, text);
            return;
        }
    }
    host.messages().broadcast(text);
}

#[derive(Default)]
pub struct Mod;

#[mod_api::horizon_mod]
impl Hooks for Mod {
    fn register_commands(&self, _: &mut dyn ServerHost, event: &mut RegisterCommandsEvent<'_>) {
        event.commands.push(Command::new("skin <target:word>"));
        event.commands.push(Command::new("skin clear"));
        event
            .commands
            .push(Command::op("skin set <player:player> <target:word>", 2));
    }

    fn run_mod_command(
        &self,
        host: &mut dyn ServerHost,
        event: &mut RunModCommandEvent<'_>,
    ) -> Flow {
        if event.command.literals.first().map(String::as_str) != Some("skin") {
            return Flow::Continue;
        }
        load_world_skins(host);

        let sub = event.command.literals.get(1).map(String::as_str);
        match sub {
            Some("clear") => {
                let CommandSource::Player { player, .. } = event.source else {
                    return Flow::Cancel;
                };
                skins_map().lock().unwrap().remove(&player.uuid());
                persist_world_skins(host);
                let _ = player.tell(
                    host,
                    Text::literal("Skin restaurada. Reconecta para ver el cambio."),
                );
                Flow::Cancel
            }
            Some("set") => {
                let requester_uuid = match event.source {
                    CommandSource::Player { player, .. } => Some(player.uuid()),
                    _ => None,
                };
                let Some(CommandArgumentValue::Player(target_player)) =
                    event.command.argument("player")
                else {
                    return Flow::Cancel;
                };
                let Some(CommandArgumentValue::String(skin_name)) =
                    event.command.argument("target")
                else {
                    return Flow::Cancel;
                };
                let skin_name = skin_name.clone();
                let target_uuid = target_player.uuid();
                let _ = host.profiles().resolve_name(&skin_name);
                pending_list().lock().unwrap().push(PendingLookup {
                    target_uuid,
                    skin_name: skin_name.clone(),
                    requester_uuid,
                });
                tell_uuid(
                    host,
                    requester_uuid,
                    format!("Buscando la skin de {skin_name}..."),
                );
                Flow::Cancel
            }
            _ => {
                let CommandSource::Player { player, .. } = event.source else {
                    return Flow::Cancel;
                };
                let Some(CommandArgumentValue::String(skin_name)) =
                    event.command.argument("target")
                else {
                    return Flow::Cancel;
                };
                let skin_name = skin_name.clone();
                let uuid = player.uuid();
                let _ = host.profiles().resolve_name(&skin_name);
                pending_list().lock().unwrap().push(PendingLookup {
                    target_uuid: uuid,
                    skin_name: skin_name.clone(),
                    requester_uuid: Some(uuid),
                });
                let _ = player.tell(host, Text::literal(format!("Buscando la skin de {skin_name}...")));
                Flow::Cancel
            }
        }
    }

    fn server_tick(&self, host: &mut dyn ServerHost, event: &mut ServerTickEvent<'_>) {
        if !matches!(event.phase, ServerTickPhase::ServerTickEnd { .. }) {
            return;
        }
        load_world_skins(host);

        let pending = {
            let mut list = pending_list().lock().unwrap();
            if list.is_empty() {
                return;
            }
            std::mem::take(&mut *list)
        };

        let mut still_pending = Vec::new();
        let mut changed = false;

        for item in pending {
            match host.profiles().resolve_name(&item.skin_name) {
                ProfileResolution::Pending => still_pending.push(item),
                ProfileResolution::Done(None) => {
                    tell_uuid(
                        host,
                        item.requester_uuid,
                        format!("No se encontró ninguna cuenta llamada '{}'.", item.skin_name),
                    );
                }
                ProfileResolution::Done(Some(profile)) => {
                    let textures = profile
                        .properties
                        .into_iter()
                        .find(|prop| prop.name == "textures");
                    let Some(textures) = textures else {
                        tell_uuid(
                            host,
                            item.requester_uuid,
                            format!("La cuenta '{}' no tiene skin asignada.", item.skin_name),
                        );
                        continue;
                    };

                    let saved = SavedSkin {
                        value: textures.value.clone(),
                        signature: textures.signature.clone(),
                    };
                    skins_map().lock().unwrap().insert(item.target_uuid, saved.clone());
                    changed = true;

                    if let Some(target) = host.player(item.target_uuid) {
                        host.player_set_profile_property(
                            target,
                            "textures",
                            &saved.value,
                            saved.signature.as_deref(),
                        );
                        host.player_refresh(target);
                    }

                    tell_uuid(
                        host,
                        item.requester_uuid,
                        format!(
                            "Skin cambiada a '{}'. Otros jugadores la verán al instante; tú la verás al cambiar de dimensión o reconectar.",
                            item.skin_name
                        ),
                    );
                }
            }
        }

        if !still_pending.is_empty() {
            pending_list().lock().unwrap().extend(still_pending);
        }
        if changed {
            persist_world_skins(host);
        }
    }

    fn player_login_profile(&self, event: &mut PlayerLoginProfileEvent<'_>) {
        let map = skins_map().lock().unwrap();
        if let Some(saved) = map.get(&event.player) {
            event.properties.retain(|p| p.name != "textures");
            event.properties.push(ProfileProperty::new(
                "textures".into(),
                saved.value.clone(),
                saved.signature.clone(),
            ));
        }
    }

    fn player_logged_in(&self, host: &mut dyn ServerHost, event: &mut PlayerLoggedInEvent<'_>) {
        load_world_skins(host);
        let saved = skins_map().lock().unwrap().get(&event.player).cloned();
        if let Some(saved) = saved {
            if let Some(player) = host.player(event.player) {
                host.player_set_profile_property(
                    player,
                    "textures",
                    &saved.value,
                    saved.signature.as_deref(),
                );
                host.player_refresh(player);
            }
        }
    }
}
