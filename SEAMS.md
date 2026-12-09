# Seams: what couples the public candidates to production, and the clean cut for each

Found by a dependency scan of every .gd/.gdshader/.tscn/.tres outside tools/, tmp/, logs/, docs/ (preload and
res:// paths, class_name and autoload identifiers, string node-path lookups counted as soft).

## Already clean (staged as-is)
- `core/` follows its own rule (never names a feature) almost perfectly. Its only hard reach out was
  `core/combat/knockback.gd -> enemies/shared/enemy_knockback.gd`, whose own deps are core-only. Staged both.
- GameRefs / NetSession / Settings are reached by `get_node_or_null(^"/root/...")`, never by identifier, so they
  are soft: the package runs without them. That is the host contract to document, not a seam to cut.

## Seams to cut (in the live tree, when he says go; each is small)
| # | Coupling | Cut | Size |
|---|----------|-----|------|
| 1 | `enemy_knockback.gd` lives under `enemies/` but is the core knockback model | Move to `core/combat/knock_impulse.gd`, leave a one-line preload shim at the old path | S |
| 2 | `footstep_emitter.gd` hardcodes ~40 `sound/footstep/*` paths and preloads `scripts/audio/audio_service.gd`, `scripts/surface_audio.gd` | Surface->sound table becomes a `FootstepSet` Resource the game supplies; move `audio_service`/`space_query` into core | M |
| 3 | `melee_shield_parry.gd` preloads one block sound | Exported `AudioStream` with the current file as the game's default | S |
| 4 | `grid_depth_style.gd` builds `res://textures/tex_grid/%s_hao.png` | Mask textures passed in (dictionary or Resource); keep the shaders public, the textures stay (provenance unclear) | S |
| 5 | `sweep_mesh.gd` defaults to the sludge river shader | Exported material; the river shader ships as an example | S |
| 6 | `framegame_arbiter.gd` enum `Group { ..., LANCE_ARM, GUN_ARM }` and PRIORITY_* named for lance/gun/parry | Rename groups to MAIN_ARM / OFF_ARM; the priority table moves into each profile (driller profile keeps today's order) | M |
| 7 | `framegame_motion.gd` / `framegame_life.gd` read the showrunner and perception directly | Fine: both are in the package. Note only. | - |
| 8 | `framegame_haunted_hover.gd` uses `GameRefs.player` by identifier | Switch to the soft path lookup like the rest, or take the target as a parameter | S |
| 9 | `features/intent/driller_intent.gd`, `features/knowledge/` (-> `scripts/enemy_combat_rules.gd`) | Rename intent to `entity_intent`; knowledge takes the rules object by injection. Then both can join | M |
| 10 | Camera stack: `camera_controller.gd` reaches enemy health bars, sludge, outline, settings; `cine_director`/`dof_director`/`camera_ride` reach orbgun reticle and lens profiles | Not a seam, a rewrite: the director/arbiter idea is public-worthy (showrunner already is), the current files are the game's camera. Extract a `camera_director` core later, write the Driller camera on it | L |
| 11 | `scripts/net/*` knows player, duel, timeloop, pelter | Production. Not a candidate | - |
| 12 | `addons/corner_shading`, `addons/glance_editor_view` reach `scripts/rendering/*`, `tools/*`, `scripts/editor_view_gate.gd` | Pull the store/gate scripts into each addon folder | S |
| 13 | Dither family: the shader includes are clean; `dither_details.gd`/`dither_intent.gd` reach `test_morning.gd`, `ammobox.gd` | Includes are staged; the drivers stay dev tests | - |

## Keep out on purpose
- Entity profiles (driller/pelter/turtle/bag), lance/parry/guard/backdash/eye-lift/haunted layers, `core/palette/*`
  (game colours), `core/dev/dev_tests.gd` (lists the game's tests), all scenes and .tres.
- Tools: `tools/` is 4,981 files, 3,261 of them scenario fixtures for this game. Public-worthy pieces are the
  agent probe harness and errwatch, but both need their own pass (they read player members by name). Not staged.

## How the package would be consumed by the game
Option A (recommended): the game keeps its paths; the public repo is generated from the live tree by the
`_build/` scripts (copy + path rewrite), so the game never has to move a file. Cut the seams above in the live
tree one at a time; each cut grows the closed set automatically on the next build.
Option B: move the files into `addons/glance_commons/` in the live tree and consume from there. Cleaner long-term,
but it is a mass move across a shared tree with many threads editing; not worth it until the seams are cut.
