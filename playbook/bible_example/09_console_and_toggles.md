# 09 Console commands and toggles

For everyone who playtests. Built from the code on Dec 9 (scripts/dev_console.gd, features/dev_test/, core/dev/). The console is where experiments live: each idea sits behind one switch so it can be felt in game, kept if it earns its place, and removed with its lesson recorded if it doesn't (chapter 10, Dead ends). Numbers are in docs/DESIGN_VALUES.md under the section named on each line.

Open the console with **~**. About 224 commands register from dev_console.gd, and more from player_console_commands.gd, rivet_magnet.gd, game_log.gd, core/dev/switches.gd, quality_ladder.gd, frame_debugger.gd, shaped_sky.gd and dither_details.gd.

## Three kinds of switch

1. **`test <name> [on|off]`**: live, local view only, refused in multiplayer. Listed in TEST_TOGGLES in dev_console.gd, plus any features/dev_test/test_*.gd that declares TEST_NAME (core/dev/dev_tests.gd). Spoken aliases work: `test aim cam`, `test ammo flip`, `test frame game`, `test rocket launcher`.
2. **`switch <id> on|off [save]`**: live; `save` keeps it. Ids: ground_contract, frame_debugger, body_weight, heavy_fall, speedme_gravity, world_edge_contact, live_reload (the last five on by default).
3. **Compile-time constants** (`*_ENABLED`, `*_PROTOTYPE`, about 440): changed by a code edit and a restart.

docs/flags.md is an older census with paths from before the move to features/; this chapter is the current reference.

## Test toggles

Every typed console line and each `test` toggle's on/off is written to the presence log (core/dev/presence_log.gd, read with `python tools/presence.py`), so threads can see what he ran.

| Command | What it does | Status |
|---|---|---|
| `test framegame` (+ `enemies`, `haunt` on/off) | Procedural animation on the Driller, on enemy rigs, and haunted hovering for possessed objects | TOGGLE, all on. DV "Framegame procedural animation" |
| `test perception` | Perception rules: a key press draws the next framegame pose on that frame; fps cap held just under the monitor refresh (stored cap untouched); a ready pose before hit stun, pogo and lunge waits end; camera rest frame reads it too | TOGGLE, on. DV "Perception (test perception)", docs/PERCEPTION.md |
| `test socket` | Hollow sockets that hits fill in on enemy bars | TOGGLE, on |
| `test playertick` | Per-render-frame player presentation (perf rebuild) | TOGGLE, on |
| `test ammoflip` | Gun clip drawn on the right (promoted; this is now the side switch) | TOGGLE, on. DV "Gun clip side" |
| `test agelook` | v2 age-dither look | TOGGLE, on |
| `test spike` (alias `test dribblespike`, `test dribble spike`) | The dribble thrown like a basketball spike: down hard and forward toward the crosshair (hard lock, soft lock, or the crosshair's world hit) | TOGGLE, on. DV "Dribble spike (test spike)" |
| `test ditherage`, `test pixelgrass`, `test birds`, `test morning` (+ `list`) | The "morning" look set: age dither, pixel grass, hint birds | TOGGLE, on at every spawn via `dither details` |
| `test chaingun` | The old chaingun with infinite ammo | Experiment, off. DV "Test chaingun on enemy boards" |
| `test rocket launcher`, `test rocket hell` | Rocket trials (dam map) | Experiment, off |
| `test camera` | Projection trials | Experiment, off |
| `test eyeball` | Bar boxes drawn as eyes that watch the player | Experiment, off. DV "Test eyeball" |
| `test aimcam` | Free crosshair while locked (shelved Dec 6) | Experiment, off. DV "Test aimcam" |
| `test shot cam` | ADS zoom on an enemy lock | Experiment, off |
| `test lens2` | "Second-person" lens: the character filmed at a low FOV from further back while the world keeps the wide FOV; `test lens2 fov <deg>`, `test lens2 strength <0..1>` tune it live | Experiment, on by default (`LENS2_DEFAULT_ON`); off holds for the session |
| `test know` | Who knows what: enemies, talking NPCs and Sen get beliefs; enemies standing together pass reads on (pair with `test learn`); debug view of beliefs and tellings; `{tell:fact=value}` dialogue tag | Experiment, off. DV "Who knows what [KNOW]" |
| `test twos` | Spore cloud | Experiment, off (cut from the morning set) |
| `test bloom` | Flowers from footsteps | Experiment, off (cut from the morning set) |
| `test gauntlet` | Enemy waves | Experiment, off |
| `test updraft` | Wind columns | Experiment, off |
| `test ditherlight`, `test dithertex`, `test ditherdust` | Dither trials | Experiment, off (dust cut from the morning set) |
| `test traces` | Records your routes and traces in a shareable format and reads other players' traces from user://traces/inbox/; draws nothing yet (long shot: online presence) | Experiment, off. core/world/world_trace.gd |
| `test showrunner` | The shot caller over the directors: one big moment (keepsake break, parry, unhook, shot block, hit, dash) owns your eyes at a time; camera sway, breathing and curious glances go quiet under it. `test showrunner` on prints the recent beats | TOGGLE, on. DV "Showrunner [SHOWRUNNER]" |
| `test camride` | The camera rides the body's weight shift, with head sway (second-person camera) | TOGGLE, on |
| `test camdirect` | Travel framing: looking back while running pulls out and narrows; Dutch against the run | TOGGLE, on |
| `test campitch` | Look up climbs into the mask goggles; look down pulls out | TOGGLE, on |
| `test camframe` | Framing solver: framed alike from every run direction, head kept in frame | TOGGLE, on |
| `test camdash` | Dash camera lags a beat, holds or drops FOV, keeps the body off the crosshair | TOGGLE, on |
| `test camparry` | Parry windows hold steady; a landed parry gets the rock-star whip | TOGGLE, on |
| `test campogo` / `test campogodrill` | Pogo pulls out by height / a drill jitter that settles level by the apex | TOGGLE, on |
| `test camrush` | Faster = further out and narrower | TOGGLE, on |
| `test camclose` | An enemy in your face pulls the camera back, up and narrower | TOGGLE, on |
| `test camdebug` | Prints the live camera layers | Debug, off |
| `test urgencyfocus` | Depth of field rises with how close you are to acting | TOGGLE, on. DV "Cinematography" (Urgency ladder, Travelling focus) |
| `test intent` | The Driller's small mind: looks at what you aim at; his body shows how he feels about it (controls never refused) | TOGGLE, on. DV "Driller intent" |
| `test fogwear` (+ `fast`, `wipe`) | The fog remembers your routes, saved per map | Experiment, off. DV "Fog remembers your routes [FOG-WEAR]" |
| `test bonds` | THE one command for the whole bond stack (his "needless distribution. consolidate.", Dec 11): turns on cosmicchain, bondloop, bubblewrap, ligament, residue, accrete, ward and the chainbody / chainplasma / helixthread / swordphys switches together. Opt-in only: bondcloud, crank (links turn like a crankshaft; out of the default since Dec 11 [DRAG-ONE]: a freed bond moves as one dragged rope). `test bonds off`, `parts`, and one grammar for every part: `test bonds with <part>` / `without <part>` (`with heart [<0..1>|loop]` shows the heart viewer, `without heart` removes it). The rows below are its parts | Test, off. features/dev_test/test_bonds.gd |
| `test ward` | His ward (the bubblewrap verb's player name): walk into a loose keepsake to pick it up; it rides your back for 3 s while the film wraps it, then goes into the bag. While warding: move, run, jump, dash; no gun, no lance, no pogo; camera pulled out with a lower FOV; magenta ring fills clockwise round the crosshair. Any hit knocks it loose toward whoever hit you. Turns `test bonds` on too if it is off (that is where loose keepsakes come from) | Test, off. Also a `test bonds` part. DV "Ward [WARD]" |
| `test bubblewrap` (also `test bubble wrap`) | Parasite arms with two brains (host end vs mask end), keepsakes as their health (starve, panic, weaken, kill when weak), bare arms hide behind or squeeze their host, B throws bubblewrap (at an arm, keepsake or host; again to unwrap), V wraps yourself for a few seconds. In the Training Room: one bag, two arms thrown out to its sides, shield and sword on the floor | Long shot, off. DV "Parasite arms and bubblewrap [BUBBLEWRAP]" |
| `test ligament` | The enemy arms as ligaments and joints: inertia, joint limits (a yank whips), a hit joint stiffens (favour), a yanked joint pops, a strained joint trembles (cramp), a starving arm sags. Shoulders orbit the host in its own frame (a turning host carries its arms; guards form on the player's side; an arm hooks back where it arrives) | Test, off. DV "Arm motion [LIGAMENT]" |
| `test residue` | A broken mask floats on a gravitational residue: it drifts with the break's force, then sinks as the residue decays, slower near the arm it was torn from | Test, off. DV "Arm motion [MASK-RESIDUE]" |
| `test accrete` | A torn-off bond scatters into its links, which re-gather by mass (bigger clumps reach further and pull harder, swallowing smaller ones) before the bond hunts on from where it gathered. Needs `test cosmicchain` | Test, off. DV "Arm motion [BOND-ACCRETE]" |
| `switch swordphys` | Sword swings obey the arm's physics: one level plane at the player's chest (no up and down), the hand pulled, never placed | On. Off = the placed swing |
| `test spatial` | Outside sounds (enemies, keepsakes, hosts, props) carry where they are: walls and behind-you really muffle, far sounds lose air and sit wetter in the room, sounds under you darken, moving sources bend pitch, fast things passing your head get a rising swish. Player sounds untouched | Off. DV "Spatial pass [SPATIAL-PASS]" |
| `cure` (command) | Every host in lock range is freed: its armbars vanish and their keepsakes drop to the floor as props; the host stays. Any map | Dev command. DV "Parasite arms and bubblewrap [BUBBLEWRAP]" |
| `test scan` | 3D-scanner void sky: grid stars, rim-outlined silhouettes | Experiment, off. DV "Scan sky [SCAN SKY]" |
| `test gripfold` | Folds the lance's handlebar grips along the shaft (pose only) | Experiment, off |
| `test playerarm` | Long shot: the enemies' arm bar hangs off the player, sockets mirroring the gun clip | Experiment, off. DV "Player arm [PLAYER-ARM]" |

**Promoted, with orphan files waiting for the designer's OK to delete:** test_freelance.gd (now LANCE_FREE_ENABLED), test_guncam.gd (now COMBAT_CAM_ENABLED in combat_cam_offsets.gd), test_cam_redirect.gd (now orbgun_cam_redirect.gd). test_dualbar.gd is not an orphan: its command is gone but the file is the live bar manager.

## Console commands by area

- **Combat:** genocide · spawn (pelter, turtle, mammoth, punchbag, carverblock/marbleblock, dummy, NPCs, props, bird, campfire) · hitlog · hitboxes · keepsake `<name> [left|right|both]` · fillme · permafatigue · coreweapon · giveall/ga · removeall/ra · unlock · giverandom · givepet · pvp · duelrec · duelsense
- **Player and movement:** noclip · unstick · ragdollme · ragdollstyle · scaleme · slowme · speedme · setgravity · scaleit · featherstrafe · gildmove · doubletap · actiongate · freerush · freeguard · hookshot and stilt (prototypes) · pogoplant · springarc · fallinfo · dsdebug · debugger_surfgrind · debugger_featherstrafe · about 30 rivet* commands (prototype)
- **Lock and crosshair:** enable_lockassist · orbguntrace · lockcam_rebound · lanceclear · lancexhairfade · lancecamfade
- **HUD and bag:** hud_enable · hudswap · debug · debug_statblock · bag commands (givebag, gildmode, bagno*, bagv*, bagpick, bagaxis, bagpage, softcursor, pinspin, inventory_collector, giveme, scatter, cleanup, item) · welding (weld*, bankres, decorcrate, givedecor)
- **Animation:** animstep · animhold · animrate · animbridge · inbetween · turnstyle · turnstep · yawbins · npcstep · walk and turn feel (bodylead, diagwalk, freeturn, walkblend, wallpress, bodylag, bodyshift, mash, heft, revaccent, shuffle, settle, stride, headtrail, lancecarry) · NPC life (lipsync, blink, breath, npceyes) · coatdbg
- **Camera:** thirdperson/tp · firstperson/fp · freecam · freezetime · fov · fovui · dynfov · dynfov_max · playerfov · viewmodel_fov · mouse_sensitivity · flipcam_left · invertside · camclip · cliffcam · slopecam · birdseye · fisheye · camlens · dynacam · lens · recede · lensdither · dof
- **World and look:** map · maps · travel `<name> [spawn]` · save · load · nofog · clouds old|volume|smooth|faceted · dither details 0|1 · quality `<tier>` · sky · skydump · sun · grade · thaw · aerial · atmos · depth · look · protostyle · psx · posterize · watercolor · painterly · artstyle · worldsat · terminator · ramp · tooth · proctex · griddepth · gridnormal · barkdepth · soil · grass · foliage · tree · coldair · terrain · terrainbake · lighttest · surfacedepth · lightbody · passaudit · worldshadow · housecheck
  - Player look: shadeband · rimlight · rimkey · rimgate · playerfill · herokey · entitylift · styledither · grain · visor · visorstreak · outlinew · outlinedark · outlinetaper · occlsil
  - Shadows and reflections: shadowq · shadowblur · shadowsplits · sunshadowdist · sunprops · ssr · ssrgate
- **Audio:** foley
- **Debug and dev:** help · clear · bind · bug alert · testbot · switch · framedebug · reload `[now|status|map|sky|<name>]` (live reload: changed scripts, shaders and resources apply in the running game on their own, with a toast top left; `reload map` reloads the map and puts you back where you stood; core/dev/live_reload.gd) · verbose · log_mute · log_unmute · log_categories · perfprobe · fightrec (and the always-on session recorder, switch `eyes_autorec`: every scene played is saved to user://fights/auto for tools/eyes replay checks) · ticks · perf_skip_* · matnull · flashdump · floordist_helper · resetgags · minigrid · menugrain · multiplayer (host, join, leave, netstat, netlag)

**Travel targets:** `travel` looks in maps/, then scenes/, then matches a substring; the spawn defaults to `entry`. Maps: brick_lab, canyon_block_out, dam_repair, fortress_blockout, hedge_maze, makeshift_dungeon, makeshift_hub (+ night, winter), makeshift_scrapyard (+ cube, smooth), playground, spiral_world, texture_lab, training_room, tree_lab, plus 85 scenes (TestingWorld, HUBTEST, duel_arena, turtle_test_arena and more). Named canyon spawns include route1 and her_stone.

## Compile-time switches that change what the player sees (on unless marked)

- **Combat:** connect_four_grid.gd CONNECT_FOUR_PROTOTYPE, DUALBAR_DEFAULT, SOCKET_DEFAULT · dam_repair.gd BOX_GRID, SPLIT_POOLS, RESERVE_BOXES (START_RED_CELLS off) · lance_stamina.gd LANCE_FREE · player_combat.gd BLOCK_KNOCKS_OUT_BOX, HIT_REACT (MASK_DIEGETIC_SHIELD and SHIELD_BAR_3D off) · core/combat slam_up, shot_block_qte, lock_v2, melee_shield_parry, melee_charge_redirect (melee_row_aim CHARGE_CLIMB off) · combat_system.gd IMPACT_HOLD (CHAINSTAB_STUN, SHIELD_HIT_KB off) · shared enemy rules enemy_gun_block, enemy_cone_blast, enemy_defense_stance (enemy_directional_volley off, in development) · turtle GROUND_CONFORM, LEG_STEPS (ORBMODE and shield regen off) · pelter ATTACK_FIRE_SHOT, SURF_POOL (most variants off). DV "Connect four prototype", "Enemy health bars", "Dam repair arena", "Free lance", "Shared enemy combat".
- **Lock, crosshair, orbgun:** ONE_CROSSHAIR, XHAIR_SLIT, LOCK_GLIDE · LOCK_FOLLOW_CROSSHAIR, STICKY_ENEMY_LOCK, STICKY_OBJECT_LOCK · LOCK_BOMB · BAR_LOCK, MASK_LOCK, SOLID_ARMS · cam_redirect, search_release, surface_wrap, beam_glide, beam_tight, range_sphere, hard_ruler, area_pull · EMPTY_CLIP_LOCKOUT (FRELOAD_LOOP off) · lock_launch and its magnet (ENEMY_LINES, LAUNCH_BEAM off). DV "Orbgun / HUD".
- **Player and movement:** about 20 rush, drift, dash and walljump switches in movement_controller.gd and about 25 in player.gd, nearly all on · passes super_rush, super_launch_hang, dash_impact, slide_carve, slide_momentum, landing_ease, landing_momentum, rush_release · lance_swipe UPPERCUT, SWIPE_AIM, PROJECTILE_BREAK · jump_controller CARTWHEEL · off: lance_dash_dome, lance_guard BACKWARD_ATTACK. DV "Ground movement feel", "Slide momentum pass", "Dash impact, carve and landing passes", "Dribble enemy pop", "Slam Up".
- **Camera:** COMBAT_CAM · cine_director CINE and five look switches · camera_lens_focus · lens_dither · lens_key_light (GUN_CAM_FADE, NPC_FOCUS_CAM off). DV "Camera defaults", "Cinematography", "Lens focus".
- **Animation:** about 14 animation_director switches, mostly on (FLING_ARROW off) · anim_inbetween · driller_face · driller_look_target. DV "Framegame procedural animation", "Driller face", "Driller look target".
- **Enemy bars:** dualbar_fog_mood and dualbar_shield_light (on, still being tuned) · BOWTIE_EXPERIMENT · enemy outlines (dualbar_layout off).
- **HUD:** the stamina ring and fatigue cues, clip switches, GUN_CLIP_ON_RIGHT, ability_slots, SHIELD_PARTIAL, pickup_feed, INV_UI_HOST, LEECH_POOL, IN_BAG_WELDING · off: the old 2D health/shield/rush bars and radials, exhaustion_warning_radial, WORLD_WELD, inv_popup.
- **Look:** `clouds sea 0|1` (sea sky, on), `clouds gaze 0|1` (sky gaze, on); keepsake_rig DORMANT_ENABLED and PARTS_ENABLED, mask_unhook ENABLED (on); camera_controller XHAIR_GUARD_ENABLED (crosshair guard, on).
- **World:** QUALITY_LADDER · ground_contract · canyon fog and grass, training room grass, spiral grass, grass_dresser · SS_OUTLINE (landmark outline off) · PHYSICS_PROPS · CTF_PROTOTYPE · COSMETIC_CRATE · bag_eyes, bag_recolor · dither_details default on (house_zone off). DV "Graphics quality ladder", "Screen-space outlines", "CTF flag prototype", "Cosmetic crate prototype", "Prop physics weight classes".
- **Audio:** FOOTSTEP_PLANT, enemy_attack_audio, box_impact_sfx, SFX_POOL, the hit-confirm sound. DV "Footsteps", "Enemy attack sounds", "Box impact sounds".
- **Internal (no visible change):** asset_bank parallel leaf load, core/look stack and proxy, enemy warm hold, material_variant_keeper, rig_clone, menu_graph_defer, duel preload, cam_lens; scripts/duel/* and scripts/net/* are side prototypes; scripts/weapons/* meters mostly off.

## Open questions

- Could this chapter's toggle table be generated from TEST_TOGGLES and the dev_tests scan, so it never drifts the way flags.md did?
- Which experiments marked "off" have sat long enough for a keep-or-remove call?
- Which of the 440 compile-time switches are really settled, and could fold into the code?
- Which console commands would a new contributor want on a one-page cheat sheet?
