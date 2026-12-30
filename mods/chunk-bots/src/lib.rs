use mod_api::{
    AttachmentType, ChunkLoader, Command, CommandArgumentValue, CommandSource, EntityRef,
    Flow, Holder, Hooks, LevelRef, RegisterCommandsEvent, Registrar, RegistrationContext,
    RunModCommandEvent, ServerHost, ServerTickEvent, ServerTickPhase, SpawnReason, Text,
    TicketController, TicketFootprint,
};
use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};

#[derive(Clone)]
struct SavedBot {
    nick: String,
    dimension: String,
    pos: [f64; 3],
    op_id: u128,
}

struct ActiveBot {
    saved: SavedBot,
    marker: Option<EntityRef>,
}

/// Persisted bots map (`lowercase_nick -> (nick, dimension, pos)`) stored on the world level.
static SAVED_BOTS_ATTACHMENT: AttachmentType<String> = AttachmentType {
    namespace: "chunk_bots",
    name: "bots_json",
    default: || "{}".to_owned(),
    codec: None,
    copy_on_death: false,
    sync: false,
};

static TICKET_CONTROLLER: OnceLock<TicketController> = OnceLock::new();
static BOTS: OnceLock<Mutex<HashMap<String, ActiveBot>>> = OnceLock::new();
static LOADED_FROM_WORLD: OnceLock<Mutex<bool>> = OnceLock::new();

fn bots_map() -> &'static Mutex<HashMap<String, ActiveBot>> {
    BOTS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn loaded_flag() -> &'static Mutex<bool> {
    LOADED_FROM_WORLD.get_or_init(|| Mutex::new(false))
}

fn controller() -> Option<TicketController> {
    TICKET_CONTROLLER.get().copied()
}

fn op_id_for_nick(nick: &str) -> u128 {
    // Deterministic FNV-1a 128-bit hash so operation IDs are unique per bot nick.
    let mut hash: u128 = 0x6c62272e07bb0142_62b821756295c58d;
    for b in nick.to_lowercase().as_bytes() {
        hash ^= *b as u128;
        hash = hash.wrapping_mul(0x0000000001000000_000000000000013b);
    }
    hash
}

fn find_level_by_dimension(host: &dyn ServerHost, dimension: &str) -> Option<LevelRef> {
    host.levels()
        .list_levels()
        .into_iter()
        .find(|lvl| lvl.dimension_id() == dimension)
}

fn set_bot_loader(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: [f64; 3],
    op_id: u128,
    forced: bool,
) -> bool {
    let Some(ctrl) = controller() else {
        return false;
    };
    let bx = pos[0].floor() as i32;
    let by = pos[1].floor() as i32;
    let bz = pos[2].floor() as i32;
    let cx = bx.div_euclid(16);
    let cz = bz.div_euclid(16);
    // 3x3 grid of Compact3x3 tickets (stride 3) => 9x9 chunks (144x144 blocks) entity-ticking.
    let mut any_ok = false;
    for dx in [-3, 0, 3] {
        for dz in [-3, 0, 3] {
            if let Some(chunk) = level.chunk_ref(host, [cx + dx, cz + dz]) {
                if chunk.set_transient_loader(
                    host,
                    ctrl,
                    op_id,
                    ChunkLoader::at([bx, by, bz]),
                    forced,
                ) {
                    any_ok = true;
                }
            }
        }
    }
    any_ok
}

fn safe_snbt_nick(nick: &str) -> String {
    nick.chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '_')
        .take(32)
        .collect()
}

fn spawn_marker(
    host: &mut dyn ServerHost,
    level: LevelRef,
    pos: [f64; 3],
    nick: &str,
) -> Option<EntityRef> {
    let clean = safe_snbt_nick(nick);
    let key = clean.to_lowercase();
    let dim = level.dimension_id();
    let cmd = format!(
        "execute in {dim} run summon minecraft:mannequin {:.3} {:.3} {:.3} {{CustomName:{{text:\"{clean}\"}},CustomNameVisible:1b,Invulnerable:1b,NoGravity:1b,Silent:1b,immovable:1b,profile:{{name:\"{clean}\"}},Tags:[\"chunk_bot_all\",\"chunk_bot_{key}\"]}}",
        pos[0], pos[1], pos[2]
    );
    if host.commands().run_command(&cmd) {
        return None;
    }

    let marker = level.spawn_mob(host, "minecraft:mannequin", pos, SpawnReason::Command)?;
    let _ = marker.set_custom_name(host, Some(Text::literal(nick.to_owned())));
    let _ = marker.set_custom_name_visible(host, true);
    let _ = marker.set_invulnerable(host, true);
    let _ = marker.set_no_gravity(host, true);
    let _ = marker.set_silent(host, true);
    Some(marker)
}

fn discard_marker(host: &mut dyn ServerHost, nick: &str, marker: Option<EntityRef>) {
    let key = safe_snbt_nick(nick).to_lowercase();
    if !key.is_empty() {
        let _ = host
            .commands()
            .run_command(&format!("kill @e[tag=chunk_bot_{key}]"));
    }
    if let Some(m) = marker {
        let _ = m.discard(host);
    }
}

fn persist_bots(host: &mut dyn ServerHost) {
    let map = bots_map().lock().unwrap();
    let serializable: HashMap<&str, (&str, &str, [f64; 3])> = map
        .iter()
        .map(|(k, v)| {
            (
                k.as_str(),
                (
                    v.saved.nick.as_str(),
                    v.saved.dimension.as_str(),
                    v.saved.pos,
                ),
            )
        })
        .collect();
    if let Ok(json) = mod_api::serde_json::to_string(&serializable) {
        let _ = SAVED_BOTS_ATTACHMENT.set(host, Holder::Level, json);
    }
}

fn ensure_loaded_from_world(host: &mut dyn ServerHost) {
    let mut loaded = loaded_flag().lock().unwrap();
    if *loaded {
        return;
    }
    *loaded = true;
    drop(loaded);

    let Ok(raw) = SAVED_BOTS_ATTACHMENT.get(&mut *host, Holder::Level) else {
        return;
    };
    let Ok(parsed) =
        mod_api::serde_json::from_str::<HashMap<String, (String, String, [f64; 3])>>(&raw)
    else {
        return;
    };
    if parsed.is_empty() {
        return;
    }

    let mut restored = Vec::new();
    for (key, (nick, dimension, pos)) in parsed {
        let op_id = op_id_for_nick(&nick);
        if let Some(level) = find_level_by_dimension(host, &dimension) {
            let _ = set_bot_loader(host, level, pos, op_id, true);
        }
        restored.push((
            key,
            ActiveBot {
                saved: SavedBot {
                    nick,
                    dimension,
                    pos,
                    op_id,
                },
                marker: None,
            },
        ));
    }
    let mut map = bots_map().lock().unwrap();
    for (k, v) in restored {
        map.insert(k, v);
    }
}

fn reply_source(host: &mut dyn ServerHost, source: CommandSource, msg: impl Into<String>) {
    let text = Text::literal(msg.into());
    match source {
        CommandSource::Player { player, .. } => {
            let _ = player.tell(host, text);
        }
        _ => {
            host.commands().feedback(text);
        }
    }
}

#[derive(Default)]
pub struct Mod;

#[mod_api::horizon_mod]
impl Hooks for Mod {
    fn register(&self, r: &mut dyn Registrar, _: &RegistrationContext) {
        let ctrl = r.register_ticket_controller_with_footprint(
            "chunk_bot",
            false,
            TicketFootprint::Compact3x3,
        );
        let _ = TICKET_CONTROLLER.set(ctrl);
    }

    fn register_commands(&self, _: &mut dyn ServerHost, event: &mut RegisterCommandsEvent<'_>) {
        event.commands.push(Command::new("bot spawn <nick:word>"));
        event
            .commands
            .push(Command::new("bot spawn <nick:word> <player:player>"));
        event.commands.push(Command::new("bot remove <nick:word>"));
        event.commands.push(Command::new("bot despawn <nick:word>"));
        event.commands.push(Command::new("bot list"));
        event.commands.push(Command::new("bot clear"));
    }

    fn server_tick(&self, host: &mut dyn ServerHost, event: &mut ServerTickEvent<'_>) {
        if !matches!(event.phase, ServerTickPhase::ServerTickEnd { .. }) {
            return;
        }
        ensure_loaded_from_world(host);
    }

    fn run_mod_command(
        &self,
        host: &mut dyn ServerHost,
        event: &mut RunModCommandEvent<'_>,
    ) -> Flow {
        if event.command.literals.first().map(String::as_str) != Some("bot") {
            return Flow::Continue;
        }
        ensure_loaded_from_world(host);

        let sub = event.command.literals.get(1).map(String::as_str);
        match sub {
            Some("spawn") => {
                let target_player = match event.command.argument("player") {
                    Some(CommandArgumentValue::Player(p)) => *p,
                    _ => match event.source {
                        CommandSource::Player { player, .. } => *player,
                        _ => {
                            reply_source(
                                host,
                                event.source.clone(),
                                "Desde consola usa: bot spawn <nick> <jugador>",
                            );
                            return Flow::Cancel;
                        }
                    },
                };
                let Some(CommandArgumentValue::String(nick)) = event.command.argument("nick")
                else {
                    return Flow::Cancel;
                };
                let nick = nick.clone();
                let key = nick.to_lowercase();

                let Some(level) = target_player.level(host) else {
                    reply_source(
                        host,
                        event.source.clone(),
                        "No se pudo obtener el mundo del jugador.",
                    );
                    return Flow::Cancel;
                };
                let Some(pos) = target_player.entity().position(host) else {
                    reply_source(
                        host,
                        event.source.clone(),
                        "No se pudo obtener la posición del jugador.",
                    );
                    return Flow::Cancel;
                };
                let dimension = level.dimension_id().to_owned();
                let op_id = op_id_for_nick(&nick);

                if let Some(old) = bots_map().lock().unwrap().remove(&key) {
                    if let Some(old_lvl) = find_level_by_dimension(host, &old.saved.dimension) {
                        let _ = set_bot_loader(
                            host,
                            old_lvl,
                            old.saved.pos,
                            old.saved.op_id,
                            false,
                        );
                    }
                    discard_marker(host, &old.saved.nick, old.marker);
                }

                let ok = set_bot_loader(host, level, pos, op_id, true);
                let marker = spawn_marker(host, level, pos, &nick);

                let saved = SavedBot {
                    nick: nick.clone(),
                    dimension: dimension.clone(),
                    pos,
                    op_id,
                };
                bots_map()
                    .lock()
                    .unwrap()
                    .insert(key, ActiveBot { saved, marker });
                persist_bots(host);

                if ok {
                    reply_source(
                        host,
                        event.source.clone(),
                        format!(
                            "Bot '{nick}' spawneado en ({:.1}, {:.1}, {:.1}) [{dimension}] cargando chunks (9x9 chunks / 144x144 bloques + granjas).",
                            pos[0], pos[1], pos[2]
                        ),
                    );
                } else {
                    reply_source(
                        host,
                        event.source.clone(),
                        format!(
                            "Bot '{nick}' guardado, pero no se pudo activar el ticket en ese chunk."
                        ),
                    );
                }
                Flow::Cancel
            }
            Some("remove") | Some("despawn") => {
                let Some(CommandArgumentValue::String(nick)) = event.command.argument("nick")
                else {
                    return Flow::Cancel;
                };
                let nick = nick.clone();
                let key = nick.to_lowercase();
                let removed = bots_map().lock().unwrap().remove(&key);
                if let Some(bot) = removed {
                    if let Some(lvl) = find_level_by_dimension(host, &bot.saved.dimension) {
                        let _ = set_bot_loader(
                            host,
                            lvl,
                            bot.saved.pos,
                            bot.saved.op_id,
                            false,
                        );
                    }
                    discard_marker(host, &bot.saved.nick, bot.marker);
                    persist_bots(host);
                    reply_source(
                        host,
                        event.source.clone(),
                        format!("Bot '{}' eliminado y chunks liberados.", bot.saved.nick),
                    );
                } else {
                    reply_source(
                        host,
                        event.source.clone(),
                        format!("No existe ningún bot llamado '{nick}'."),
                    );
                }
                Flow::Cancel
            }
            Some("list") => {
                let lines: Vec<String> = {
                    let map = bots_map().lock().unwrap();
                    map.values()
                        .map(|b| {
                            format!(
                                "- {} @ ({:.1}, {:.1}, {:.1}) [{}]",
                                b.saved.nick,
                                b.saved.pos[0],
                                b.saved.pos[1],
                                b.saved.pos[2],
                                b.saved.dimension
                            )
                        })
                        .collect()
                };
                if lines.is_empty() {
                    reply_source(
                        host,
                        event.source.clone(),
                        "No hay bots cargando chunks.",
                    );
                } else {
                    reply_source(
                        host,
                        event.source.clone(),
                        format!("Bots activos ({}):\n{}", lines.len(), lines.join("\n")),
                    );
                }
                Flow::Cancel
            }
            Some("clear") => {
                let all: Vec<ActiveBot> = {
                    let mut map = bots_map().lock().unwrap();
                    map.drain().map(|(_, v)| v).collect()
                };
                let count = all.len();
                for bot in all {
                    if let Some(lvl) = find_level_by_dimension(host, &bot.saved.dimension) {
                        let _ = set_bot_loader(
                            host,
                            lvl,
                            bot.saved.pos,
                            bot.saved.op_id,
                            false,
                        );
                    }
                    discard_marker(host, &bot.saved.nick, bot.marker);
                }
                let _ = host.commands().run_command("kill @e[tag=chunk_bot_all]");
                persist_bots(host);
                reply_source(
                    host,
                    event.source.clone(),
                    format!("Se eliminaron {count} bot(s) de carga de chunks."),
                );
                Flow::Cancel
            }
            _ => Flow::Continue,
        }
    }
}
