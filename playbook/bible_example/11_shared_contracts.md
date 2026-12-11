# 11 Shared contracts

Several systems write to the same few surfaces: the player's body, the camera, knockback, outlines. When two of them write the same thing without knowing about each other, you get jitter, fights, and features that silently undo each other. This chapter maps who writes each shared surface, in what order, and what to read instead of poking internals, so a new system can plug into the network instead of fighting it (the designer's mycelium principle: every splinter returns to the chain).

**Read it before you touch the player body or the camera.** It is a baseline written from the code on 2026-12-09, and the code wins. When you add a writer, add its row here.

Each surface has a table with these columns:

| Column | What it holds |
|---|---|
| Writer | The file and the function or node that writes |
| Writes | What it writes |
| Order | When it runs and who overrides whom |
| Read | The API other systems should read |
| Switch | The flag that turns it off, if any |

---

## 1. Player pose (the Driller skeleton)

The pose is built in one fixed order. The AnimationTree plays clips, then the skeleton's modifier children run in child order, and each one sees the pose the previous one left. That order is set once in `features/player/anim_rig_builder.gd` `build_driller_modifiers()`. **A new pose writer is a modifier inserted at the right place in that list.** Writing bone poses from `_physics_process` gets clobbered by the next modifier pass.

| # | Writer | Writes | Order | Read | Switch |
|---|---|---|---|---|---|
| 0 | AnimationTree + `features/player/animation_director.gd` | The clip pose: state machine, blend spaces, one-shots (lunge, swipe, pogo, parry) | First. The director picks clips and sets per-frame modifier targets (`aim_offset_modifier` and foot IK targets, parry_active) | Director state flags; `freelook_in_combat()`; `anim_hold_full` | Many `*_ENABLED` in animation_director.gd |
| 0b | `animation_director.gd` [DRAWN-TURN] (`_drawn_turn_begin/_step`) | The driller root yaw of a running reversal's skid, turned onto the crosshair as drawings (shortest arc, anticipation, overshoot) instead of set in one frame | In the dash-ground start and the `_in_dash_ground_anim` body-yaw branch | Nothing (presentation only) | `DRAWN_TURN_ENABLED` |
| 0a | `framegame_retimer.gd` | Re-exposes the clips on an even drawn clock with eased in-betweens | Inside clip playback (it registers for the AnimationPlayer in `install_late`) | Nothing | `test framegame` |
| 1 | `state_bridge_modifier.gd` ([STATE-INBETWEEN]), `anim_inbetween.gd` | Bridged in-between poses on state changes | First modifier, so every later one acts on the bridged pose | Nothing | `STATE_INBETWEEN_ENABLED`, `INBETWEEN_ENABLED` |
| 2 | `swipe_torso_modifier.gd` | Keeps a side swipe's torso over the leaning dash pelvis | After the bridge | Nothing | `ENABLED` |
| 3 | `aim_offset_modifier.gd` (AimOffsetModifier) | Spine, chest and head turn to the camera aim; gun-arm aim at the Orbgun lock point; **lock look** (head, neck and chest on a locked target); ambient look target | After the tree writes keyframes | `_lock_look_camera_gain` (below 1 = a lock owns the gaze); `set_ambient_look_target()` | Flags on the modifier (`active`, `enabled`, `strength`, `arm_only`, `rush_freelook`) |
| 3a | `driller_look_target.gd` | Chooses what the Driller looks at when idle (combat, interact, ambient) | Ticked from the director's `_update_head_look`; writes through AimOffset's ambient target and the idle-turn face yaw | `current_target_world()`, `target_kind`, `weight`, `is_holding()` | `LOOK_TARGET_ENABLED` |
| 4 | `turn_presentation_modifier.gd` | Stepped turn-in-place presentation | After aim, before foot IK | Nothing | `turnstyle` (console) |
| 5a | `framegame_arm_sway.gd` redrawn mode [WALK-ARMS-REDRAWN] (in the body block) | Walking/running where it owns GUN_ARM / LANCE_ARM (ACCENT priority): replaces the clip's arm channel (shoulder, upper arm, forearm, hand) with a held middle plus a drawn fore-aft stride swing in the chest's plane, a fixed weapon hang and shoulder drop, and a small CHEST counter-twist (off while the CHEST owner is at PRIORITY_LOCK or above). Gun arm only, with no LANCE_ARM claim, while `LANCE_ARM_CARRY_LAYERS_ENABLED` is off (Dec 11 reset; the arm reach, posture and life also leave the lance arm in idle/walk/run). `swing_on()` hands its turns to the lance carry so the carry's crosshair solve doesn't yaw them back | After the lance aim, before arm reach / gun aim / lance carry | `swing_on(bone)` | `WALK_ARMS_REDRAWN_ENABLED`, `ARM_WEIGHT_ENABLED` |
| 6 | `foot_ik_modifier.gd` | Per-foot slope IK | After the body block | `last_ground_world_l/_r`, `last_plant_world_l/_r` (ground tilt reads them one frame late) | Console tuning |
| 7 | Coat `SpringBoneSimulator3D`, `coat_tail_step_hold.gd` | Coat tails | After foot IK | Nothing | Nothing |
| 8 | `lance_stow_modifier.gd` | Pins the lance on the back after the AFK sheathe | After aim and foot IK, before the pose hold | Nothing | Inert until AFK |
| 9 | `squash_scale_modifier.gd`, then `framegame_squash.gd` and `framegame_parry_pose.gd` (`install_late`) | Root-bone squash and stretch (never node scale); framegame squash layered on it | Before the pose hold, so the drill_end pin solves on the squashed pose | Nothing | `test framegame` (for the framegame part) |
| 8b | `framegame_strike_weight.gd` [STRIKE-WEIGHT] (`install_late`, before the head rate) | A lance strike's load (shoulder drop, chest coil while `_lunge_charging`) and catch (overshoot drawing, held settle on the `strike_contact` meta from `player.gd` note_stab_success), as ADD accents on CHEST and LANCE_ARM | After the grip, before the head rate | Nothing | `STRIKE_WEIGHT_ENABLED` |
| 9a | `framegame_lance_grip.gd`, then `framegame_head_rate.gd` (`install_late`) | The carry fist on a fixed spot of the lance's own shaft (LANCE_GRIP_ENABLED); with RELAXED_CARRY_ENABLED it poses the lance arm relaxed (shoulder, upper arm, forearm, wrist) and seats the lance at GRIP_BELOW_T near its balance point, turning the lance node in the hand; a human ceiling on the HEAD's world yaw and the CHEST's yaw on the pelvis, big swings drawn as in-betweens (HEAD_RATE_ENABLED). Head-rate only limits what every owner above built, so an owner switch hands over from the shown pose | After the squash, before the pose hold. The chest limit stands down while its arbiter owner is at PRIORITY_WEAPON or above | Nothing | `LANCE_GRIP_ENABLED`, `HEAD_RATE_ENABLED` |
| 10 | `pose_hold_modifier.gd` (PoseHoldModifier) | `animhold` full-pose snapshots; the **drillstick (Plant) contact pin** on the lance tip | "MUST be the LAST" body writer: it sees tree + aim + foot IK | `ad.anim_hold_full`; `is_wallstuck` / `_is_drillstuck()` | `animhold` (console) |
| 11 | `cartwheel_spin_modifier.gd`, `perch_crane_relief_modifier.gd`, `rush_lance_pose.gd` | A visual-only cartwheel roll on the root; perch hunch relief; the rush lance pose | After the pose hold. The cartwheel never runs during a Plant or a ragdoll | Nothing | `CARTWHEEL_ENABLED`, `ENABLED` |
| 12 | Strike contact publisher, then `driller_face.gd` (eye aim and blink) | The strike contact from the finished pose; the eyes aim from the finished head | Last | Contact publish | `driller_face.gd` `ENABLED` |

**Who holds the lance.**
- In Lance Guard, the one owner of the lance direction is `framegame_lance_owner.gd` (behind `GUARD_ONE_OWNER`, on). It replaced five writers summing into the lance: the stance commit, the lance aim, the body aim's chest commit, AimOffset's shoulder yaw and pitch, and the lance aim's chest share.
- The swipe, lunge and pogo clips come from the tree. The Plant pin is the pose hold's.
- `lance_swipe.gd` owns the hit arc, not the pose.

**Gun arm.**
- AimOffset aims the muzzle at the lock point. The body block then carries the arm off it, and `framegame_weapon_aim.gd` turns the arm back from the shoulder while `weapon_orbgun.get_aim_point().active` is true. It stands down (target null) otherwise.
- The target always comes through `get_aim_point()`, never the gun's internals.

**Known conflicts and gotchas**
- **Lock owns gaze → framegame steps aside.**
  - Body aim runs only while `_camera_aim_owns_torso(ad)` is true. A second turn toward the crosshair while a lock held the torso was the "drunk while locked on" jiggle.
  - Head steady returns null and eases the measured head while `_lock_look_camera_gain < 0.999`.
  - The targeted or shot-blocked shield takes the gaze over everything (`_shield_gaze_reader`).
- **Measure before you write.** Every re-aim layer measures in GuardIn's `pre_capture`, before any body layer writes (`upright`, `gun_aim`, `lance_aim`, `balance` and `head` all `.measure(s)`). Round 2 of the lance aim measured after the other layers. It chased the body aim's overshoot and its own corrections came back a drawing later (docs/framegame/PLAN.md).
- **Something else owns the pose → framegame suppresses itself.** The conditions are: ragdoll, time freeze, the drillstick contact pin, or `anim_hold_full` (`motion.suppress`).
- **GuardIn/GuardOut protection.** Never protect a limb hanging off a moved chest. Round 1 did that, and the lance arm tore off the body.
- **Overrides are not a fight.** `framegame_overrides.gd` applies each property once while the switch is on and puts the old value back when it goes off. Another writer's later value is not fought.

---

## 2. Camera

There are three things to own: **FOV**, **position offset** and **rotation**. Each has one composer. Everyone else adds into that composer instead of writing the Camera3D.

### FOV

| Writer | Writes | Order | Read | Switch |
|---|---|---|---|---|
| `movement_controller.gd` FOV pass | Composes `player._pending_fov`: base × weapon × brace × rush × dash, plus stick, speed widen (`dynfov`), AirGrasp bump and quickbag widen, minus the crouch/parry drop; then skatesurf | Physics, once per step | `_pending_fov` | `dynfov` (console) |
| `shot_block_reaction.gd` (via the FOV pass) | Dolly zoom: narrows the FOV and sets `_shot_block_dolly_ratio`, so camera_controller pulls back by the matching tan ratio; the momentum push-in on top | Inside the FOV pass, after the layers above | `_shot_block_dolly_ratio` | `ENABLED` |
| `camshift_controller.gd` FOV channel + `camera_controller.ride_fov` (camera_ride) | A lens look's FOV nudge; the ride's smoothed framing FOV (pogo height, travel direction) | **Last** additive, relative to every layer above | `camshift.offset(FOV)` | `test camride` / `campogo` / `camdirect` / `campitch` |
| `combat_cam_offsets.gd` | Writes `player._tp_fov` (the player's own FOV slider field) as base + gun / lance / charge deltas | `_process` priority -100 | Nothing; it reads his own settings | `COMBAT_CAM_ENABLED` |
| `player_tick_pipeline.gd` | Writes `camera.fov` from `_pending_fov` through `dialogue_display_fov()`, or the console's `lens_apply_fov` (fisheye prototypes take the last word) | Render frame | Nothing | Nothing |

### Position offset and framing

| Writer | Writes | Order | Read | Switch |
|---|---|---|---|---|
| `camera_controller.gd` `handle_camera_pose()` | The composed third-person pose: `tp_cam_right/up/back/yaw/pitch`, collision clamp, recoil, shake, sway, the crosshair-clear lift | Presentation pipeline, once per render frame (`player_presentation_pipeline.gd`) | `tp_cam_*`, `view_lean_rad`, `fp_pull` | `XHAIR_CLEAR_ENABLED`, `RUSH_AIR_CAM_LIFT_ENABLED` |
| `camera_controller.gd` combat heft ([BODY-WEIGHT]) | Adds to the combat camera's back distance by how much heavier than the player the heaviest engaged opponent or gun-lock target is (`_combat_heft`, sampled on the 0.1 s opponent poll, eased) | Inside `handle_camera_pose`, on the combat-camera base before zoom / rush / stick multipliers | `core/physics/body_weight.gd` `ratio()` | `body_weight`; only with the combat camera setting on |
| `camshift_controller.gd` | **One voice per channel** (ROLL, YAW, PITCH, RIGHT, UP, BACK, FOV): the highest-priority non-zero key wins (on a tie, the latest set), eased; no stacking | Read by camera_controller each frame | `set_offset(key, channel, value, priority)` / `clear(key)`; `play_look(key, look, target)` / `stop_look(key)` | Nothing |
| `camera_ride.gd` | Body ride, pogo framing, the framing table, the mask (goggle) pull, all through camshift RIGHT / UP / ROLL and `ride_fov` / `fp_pull` | `_process` priority -100 | camshift key `RIDE_KEY` | `test camride`, `campogo`, `camdirect`, `campitch` (all on) |
| `camera_ride.gd` [CAMEDGE] | Pull-out and narrower lens by the nearness of an invisible world-edge wall, through `ride_fov` / the ride back | `_process`, after the shared rate limit; yields to the dash and to any higher showrunner beat (`edge` is the lowest) | `world_edge_contact.gd` `approach()` (group `world_edge_contact`) | `test camedge` (on) |
| `camera_ride.gd` speed yaw [CAMFRAME] | Scales the framing yaw toward `SPEEDYAW_KEEP` of his `tp_cam_yaw` at run / rush speed (`camera_controller.ride_yaw_scale`) | `_tick_direct`, read inside `effective_cam_yaw_deg()` so the aim reconstructions follow it | `effective_cam_yaw_deg()` (never `tp_cam_yaw` directly) | `test camframe` / `camdirect` |
| `camera_ride.gd` pitch rings [CAMPITCHRINGS] | Stands a ring's whole camera (FOV, distance, U/R shift, yaw, Dutch) in for his panel values by aim pitch (`camera_controller.ring_w` / `ring_*`); fades the crosshair guard's move by the same weight | `_tick_pitch` -> `_tick_rings`, written in `_write_rings` | `effective_cam_yaw_deg()`, `base_cam_roll_deg()`, `get_camera_fov()`, the R/U/back composition | `test campitch` |
| `spectator_cam.gd` [CAMSPECTATOR] | Takes the screen with its own Camera3D (made current) while he is on the Training Room arena floor; the player camera keeps running in third person behind it so every aim system still aims from him; toggles FP/TP through `set_thirdperson_enabled`; hides the HUD crosshair via `set_crosshair_visible` | `_process` at priority 1000 (after the player camera pose, which the glide reads) | `training_room_arena.gd` `ARENA_RADIUS` (group `ground_source`) | `test spectatorcam` (off) |
| `combat_cam_offsets.gd` | Gun cam / lance cam / charge deltas on the live `tp_cam_*` fields | `_process` priority -100 | Nothing | `COMBAT_CAM_ENABLED` |
| `cine_director.gd` | **When** to play a lens look (lance guard, locked, charge, parry, hit; through `lens_urgency.gd`, hover and travelling focus at a share of the lock look) | Render frame, edge-triggered | `cue(name)` for events | `CINE_ENABLED` plus per-look switches |
| Crosshair guard ([XHAIR-CLEAR]) | Lifts the camera so the head, mask, chest, backpack and gun arm never cover the reticle; the lance dissolves where it crosses the reticle | Inside `handle_camera_pose` | Nothing | `XHAIR_CLEAR_ENABLED`, `XHAIR_CLEAR_LANCE_ENABLED`, `LANCE_XHAIR_FADE_ENABLED` |

### Rotation and aim

| Writer | Writes | Order | Read | Switch |
|---|---|---|---|---|
| Mouse look (player head yaw, camera pitch) | The aim | Input | The ray through the crosshair | Nothing |
| `camera_controller.update_lock_on()`, `tick_lance_aim_assist()` | Lock-on steering and lance aim assist | `player_tick_pipeline.gd`; the aim assist is split into a yaw call and a pitch call at two points of the tick | `aim_locked_on_friendly()` | `enable_lockassist` |
| `orbgun_cam_redirect.gd` | **The view leans, the aim does not**: framing yaw leans toward the locked side's bar (`view_lean_rad`), and the HUD crosshair moves by exactly the cancelling offset (`hud.view_lean_offset`) | `_process` priority -1000 (before the others) | Bar geometry only through `orbgun_bar_lock.gd` accessors | `CAM_REDIRECT_ENABLED` |
| camshift ROLL / YAW / PITCH | Dutch angle (ride policy: level by default, zero in combat, in the air, in dashes and in pogo), look rolls | As above | As above | As above |

### Lens and depth of field

| Writer | Writes | Order | Read | Switch |
|---|---|---|---|---|
| `dof_director.gd` | **The single owner of `Camera3D.attributes`**; context far-blur plane; the player's own outline fade and thinning (ss_outline style keys `near` / `fade`) | Render frame | Nothing | Console `dof` |
| `camera_lens_focus.gd` | Focus pull arbitration (one owner at a time): near blur, far band, foreground darken. It never touches the camera; DofDirector composes it | Requested through camshift `play_look` | Nothing | `LENS_FOCUS_ENABLED` |
| `lens_urgency.gd` [LENS-URGENCY] | Focus requests at a strength (`camshift.refresh_lens(..., strength)`) for the hover and travelling tiers; the corner blur (the goggles shader on its own canvas layer -1 rect); publishes `level` / `kind`, the urgency other systems may read | Render frame, from the cine director, before the lock's refresh | Gun `lockable_hover_target`, `crosshair_pixel` | `test urgencyfocus` |
| `test_lens2.gd` (lens2) | Character-only dolly reproject of the player's meshes (wide world, tele-looking body); depth is stock | Its own `LENS2_PROCESS_PRIORITY` | Nothing | `test lens2` (experiment) |

**Known conflicts and gotchas**
- **Ask the camera, don't write it.** A directed moment uses `camshift.play_look`. A framing nudge uses `camshift.set_offset` with its own key and a priority. The shot block, cine, ride and lens all already do this. Direct `tp_cam_*` writes outside camera_controller are only combat_cam_offsets (deltas on his own settings) and the console.
- **Keep the crosshair ray.** Any view change that moves the picture must move the HUD crosshair by the cancelling offset (the cam_redirect pattern), or the gun aims somewhere the player isn't looking.
- **The counter-dolly reads the same output as the dynamic lens.** Adding a filter on either one makes distortion and framing arrive at different times.

---

## 3. Knockback

| Writer | Writes | Order | Read | Switch |
|---|---|---|---|---|
| `core/combat/knockback.gd` (static, THE path) | `apply(target, away, &"profile", mult)`, `apply_hv`, `toward_point` (melee hold), `deliver`, `impulse(rigid_body, imp)`. The target's own velocity is kept, a share of motion into the source is removed, a pop is written once, and the horizontal is added over an ease-out ramp. **Paused while an impact hold owns velocity** | One knocker node per (target, profile), a child of the target, ticking on the target's own physics clock (`enemies/shared/enemy_knockback.gd`) | `active(target)` ("is something else moving this body"), `blocked(target)`, `tier_mult()`, `resist_scale()`, `cancel_all(target, stop)` | None (it is the service) |
| Per-entity resistance | `knockback_resistance` (0..1, the share shrugged off), declared on the **target**: `scripts/punching_bag.gd` (@export), `features/props/physics_prop.gd`, and any entity that declares it. No caller special-cases a body | Applied inside every entry point | `resist_scale(target)` | Nothing |
| Per-entity weight ([BODY-WEIGHT]) | `core/physics/body_weight.gd` `knock_scale(target)`: a target heavier than the player keeps less of every knock; for a target that also declares a resistance, only weight added since its base counts. The player is response-owned (its bag tiers own its knockback) and never scaled here | Multiplied into `resist_scale`, so every entry point honours it | `resist_scale(target)`; `BodyWeight.kg / ratio` | `body_weight` |
| Refusal | A target's `knockback_blocked()` (the player while ragdolled or collapsed) drops new knocks, so none is banked for the recovery | Inside every entry point | `blocked(target)` | Nothing |

The values and the profile list (`blast`, `hit`, `gun_block_return`, `knock_*` tiers, `melee_hold`, `pullstab_push`, resistance) live in DESIGN_VALUES "Knockback profiles".

**Who may call it:** anyone, but only through this file. The lint `tools/knockback_lint.py` (playbook P82) scans scripts/, core/, enemies/ and features/ for `apply_knockback(`, `apply_pullstab_push(`, `_kb_velocity =`, `_ext_impulse =` and `apply_central_impulse(`. It fails on any new site not in `tools/knockback_lint_baseline.txt`. The baseline only ever shrinks.

**Gotchas**
- A Plant (drillstick) pin zeroes any impulse in one tick.
- `cancel_all` exists for states that take the body out of play (collapse). It also ends an open shot-block QTE.

---

## 4. Outlines

| Writer | Writes | Order | Read | Switch |
|---|---|---|---|---|
| `features/ss_outline/ss_outline.gd` (autoload SsOutline) + `ss_outline_effect.gd` | Swaps every inverted-hull outline for an ID marker and draws fixed-pixel outlines in one compositor pass (after the transparent pass). **The hull materials stay as colour carriers**: it reads them into the palette each frame | `_process` priority 1000 (after the tint writers) | `is_on()`, `set_style(root, key, style)` / `clear_style()`, `mark_dirty(node)` (call it when you relink an outlined chain), `mark_tint(obj)` | `SS_OUTLINE_ENABLED` (on) |
| `enemy_hit_feedback.gd` (every enemy) | The outline's resting colour by state (idle, engaged purple, dark gold when exposed), the hit flash, the sheen, and the exposed-phase cracks or rings | Writes its own hull material; the pass picks it up | `flash()`, `arm_sheen()`, `tick()` | `SPLIT_OUTLINE_ENABLED`, `OUTLINE_SEAMS_ENABLED` |
| `outline_lock_range.gd` | Brightens the ONE enemy the crosshair could lock now (hover-only), via `set_lock_range_highlight(on)`; silhouette width through style key `lock_range` | Ticked from the local Orbgun's physics tick, throttled; calls only on a change | Opt in: group + `set_lock_range_highlight`, or a child hook (EnemyHitFeedback has one) | `LOCK_RANGE_OUTLINE_ENABLED`, `OUTLINE_HOVER_ONLY_ENABLED` |
| `enemy_lock_outline.gd` | The swirling white-orange band on the single locked enemy (style key `lock`; as a hull only when the pass is off) | Orbgun `sync(target)` each physics tick, local only | `sync()` | Nothing |
| `dof_director.gd` | The player's own lines: thinned up close (`near`), lens fade (`fade`) | Render frame | Style keys | Nothing |
| Width writers (sludge, fatigue) | `WIDTH_META` on a hull material scales every line of it | Any time | The meta | Nothing |

**To request emphasis:** never add an aura or a glow (AGENTS rule 10). Tint the hull material you already hold, or push a `set_style` layer under your own key, and call `mark_tint` / `mark_dirty` when it changes.

**Stencil registry**

| Value | Written by | Read by |
|---|---|---|
| 1 | Player and gun base materials (`driller_renderer.gd`, `player_fx.gd`) | The player's shield bars (`player_combat.gd`), which punch out where the body is |
| 2 | Outline hulls (`outline_seam_hull`, `outline_edge_hull`, `outline_lock_swirl`) and the SS marker (`ss_outline_marker_stencil2.gdshader`) | The xray / outline reads |
| 113 | `occluded_silhouette.gdshader` | Itself (the through-self silhouette pass) |
| 200 | `shaders/enemy_xray_stencil.gdshader` ([BAR-BODY-OCCLUDE]) | `enemy_health_bar.gd`, so an enemy's body hides its own bars |
| 201 | `orbgun_flight_rope(_outline).gdshader` | `enemy_health_bar.gd` `BOWTIE_ROPE_STENCIL` (must stay above 200) |

Pick a new stencil value that is not in this table, and add it here.

---

## 5. Other shared surfaces

**Entity weight and gravity ([BODY-WEIGHT] 2026-12-09).**
- One weight per entity: `core/physics/body_weight.gd`, a `BodyWeight` child node also registered in the component registry. Base kg = the host's `body_weight_kg` opt-in, else a RigidBody's mass, else 80 (the player); plus loads (`set_load(e, key, kg)`, the legacy `host_extra_mass` meta, a host's `body_weight_extra_kg()`).
- Attached by `EnemyCombatRules.warm_for` (every enemy), `PropWeight.apply_to` (physics props) and `player._ready` (response-owned).
- It is the one runtime writer of an entity's gravity: the host's `gravity` member (turtle, pelter) or a RigidBody's `gravity_scale`, written only while the value is still the one it last wrote (a freeze hold or the console keep theirs). Read gravity from those members, never a const, so knock solves and movers agree.
- Readers: `Knockback.resist_scale`, `mask_drag.host_mass` and its lunge friction, the combat camera's heft term.
- [WORLD-GRAVITY] With `world_gravity` on (off by default) the base it writes from is the player's own `gravity`, read live (the player's state multipliers stay the player's), so a change to the player's base gravity moves the whole world.
- Switch: `body_weight`, `world_gravity`; values in DV "Shared body weight".

**Time and hit-stop.**
- The game never uses `Engine.time_scale` or tree pause for combat.
- Hit-stop is a per-body hold: `combat_system.gd` `impact_hold(player, target, dur)` freezes the player, every hostile, the named target and every orb in the air for one shared duration (parry, block, lighthit). It is overlap-safe: a kill landing on a stab hold extends it.
- Knockback pauses inside a hold, and so do stamina drains (`lance_stamina.gd` [IMPACT-HOLD-DRAIN]).
- Switch: `IMPACT_HOLD_ENABLED`; values in DV "Impact holds".
- The exceptions are single-player UI only: `inv_placement_time.gd` (time_scale and pause during bag placement), the frame debugger's F9 pause, `game_state.gd` menus and `dam_assembly.gd`. Never add a gameplay time-scale (AGENTS).

**Player velocity.**
- Writers:
  - movement_controller passes (rush, dash, drift, walljump)
  - jump_controller
  - slide, landing, rush-release and dash-impact passes
  - knockback knockers
  - lock launch (`lock_launch.gd`, physics priority -10, before the player)
  - surface pull / tractor launch
  - the shot block root (`lunge_move_lock_scale`)
  - the Plant pin (zeroes velocity)
  - platforms and pressure plates (physics priority -1, so the player rides them)
- The player itself runs at physics priority 100.
- Read `Knockback.active(target)` before adding a motion modifier. There is no single velocity composer yet (see open questions).

**Crosshair and reticle.**
- `orbgun_reticle.gd` (ONE_CROSSHAIR, LOCK_GLIDE) owns the reticle.
- `hud.view_lean_offset` is written only by cam_redirect.
- The lock state comes from `weapon_orbgun` (`lock_target`, `get_aim_point()`, `get_lock_bomb_target`).
- Read those; don't recompute the crosshair ray.

**Environment (fog, haze, grade, sky, sun).**
- Use `core/look/look_stack.gd`: push a named layer with a weight and a priority. Its director composes once per frame at priority 1000 and writes only the properties that moved.
- Unmigrated writers still work: a value someone else set becomes the new base.
- Switch: `LOOK_STACK_ENABLED`.

**Enemy bar arms → keepsakes.** `keepsake_rig.gd` runs at `_process` priority 10, after the dual bars' BarView posed the arms that frame. Bar boards then draw through `boards_gpu.gd` at priority 1000.

**Moments across directors (the showrunner).** `core/showrunner/showrunner.gd`, switch `test showrunner` (on). Each director already decides who wins inside its own channel (camera_ride's big-move arbiter, the framegame pose arbiter, intent's attention). The showrunner decides it across channels, so two directors never spend the player's eyes at once (the dash FOV spike was that bug). It moves nothing and ticks nothing.
- Emit: `_Show.cue(&"beat")` (or `cue_for(node, beat)` for an entity that may be a remote peer) when a big moment happens. It returns false when a higher beat already holds the moment; keep your move small or skip it. Today's emitters: shot_block_qte (shot_block, parry), cine_director (parry, hit), keepsake_rig (keepsake_crack, keepsake_break), mask_unhook (unhook), camera_controller `trigger_dash_trail` (dash).
- Read for a big move: `share(&"your_beat")`, 1 when the moment is yours or nobody's, 0 under someone else's beat. camera_ride `_dash_eff` reads it.
- Read for small life: `life()`, 0 under any beat. Today: camera ride sway, Driller breath (sampled per drawing), intent's curious glances (threats still hold the eyes). `calm()` rises only after a quiet stretch, for extras that belong to calm alone.
- Beat table and timings: DV "Showrunner [SHOWRUNNER]". Local presentation only, never gameplay. One level up and no higher: a director over the showrunner would only add lag.

---

## Open questions

- **Player velocity has no composer.** About ten writers add to or overwrite `velocity` in physics. Their order depends on node priority and on call order inside player.gd. Should velocity get a LookStack-style layer composer, or at least a published "who moved me this tick" list?
- **The camera has three ways in:** camshift channels, direct `tp_cam_*` deltas (combat_cam_offsets) and `ride_fov` / `fp_pull`. Should combat_cam_offsets move onto camshift keys, so every framing writer is one voice per channel?
- **FOV is composed in movement_controller** (physics), but its last layers (camshift, ride) are presentation. Does the FOV composer belong on the render clock beside `handle_camera_pose`?
- **Lance direction outside Lance Guard** (swipe, pogo, rush pose, stow) still has several writers. Should `framegame_lance_owner.gd` own it in every stance?
- **Pose writers with no published read API:** turn presentation, squash, cartwheel and crane relief. A system that needs "the decided pose" can use `FramegameCameraFeed`, but only for the chest and pelvis.
- **Stencil values have no registry in code.** Should there be one constants file?
- **Enemy rigs:** framegame enemy profiles (pelter, turtle, bag) share the layers. Does each enemy's own pose stack have the same written order the Driller's has?
