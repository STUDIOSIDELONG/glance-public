# 12 Weight

For everyone who touches motion, animation, camera, sound or combat. the designer: "if you understand weight, then you understand animation." This chapter says what weight is in GLANCE, how each system turns it into something you see, hear and feel, the rules they should share, and where they disagree today. Built from the code on Dec 9. Numbers live in docs/DESIGN_VALUES.md ("Shared body weight"); the code wins over this page.

## 1. One number per body

Every body carries one weight: `core/physics/body_weight.gd` (switch `body_weight`). It is the body's base kg plus whatever rides on it (masks, attached things, the player's bag). Systems read it as a **ratio against the player's body** (80 kg = 1.0), because the player is the yardstick the eye uses: everything on screen is judged against how the Driller moves.

- `BodyWeight.kg(e)` / `ratio(e)`: the number.
- `set_load(e, key, kg)`: something now rides on it. Every reader feels it at once.
- Base kg comes from the body's `body_weight_kg` opt-in, else a RigidBody's mass, else 80.
- Only things **heavier** than the player change. A light enemy keeps the feel it was tuned to; weight only ever adds heft.
- The player is *response-owned*: the bag's weight tiers already turn the player's load into its own gravity, knockback, dash and spring. The shared weight reports the player's kg but never scales the player twice.

## 2. Physics

**Gravity is the clock of weight.** The eye reads weight from how fast a thing *starts* to fall and how hard it stops, far more than from its size. In real life everything falls at the same rate; in animation and games heavy things are given a stronger pull, because a heavy object that floats reads as fake. GLANCE follows the animation rule: `gravity_scale(e)` = (kg / 80)^0.2, at most x1.35, written onto the body's own gravity member so every mover and every ballistic solve reads the same number.

**Fall time from 5 m today** (√(2h/g), plain gravity, no state multipliers):

| Body | Gravity (u/s²) | 5 m fall |
|---|---|---|
| Player, descending (50.7 x heavy_fall 1.35) | 68.4 | 0.38 s |
| Player, rising | 50.7 | 0.44 s |
| Pelter | 40 | 0.50 s |
| Treasure Turtle (160 kg, with body_weight) | 34.5 | 0.54 s |
| Heavy crate (200 kg, with body_weight) | 35.3 | 0.53 s |
| Small crate, punching bag (project gravity) | 29.4 | 0.58 s |

The heaviest things in the world fall *slower* than the player. That is the biggest disagreement in the game (section 6).

**Knockback** (`core/combat/knockback.gd`, the one path): a knock is a velocity change, not a force, so by itself it is mass-blind. Weight enters once, in `resist_scale(target)`: a body heavier than you keeps (80 / kg)^0.6 of every knock, never below 0.3. Rigid bodies take `impulse(body, imp)` where callers fold the mass in (u/s x mass), so their Δv is also mass-blind until resistance applies; their class `knockback_resistance` is their weight in table form.

**Pulls and drags.** A pull is the knock run backwards: what is hard to push away should be equally hard to haul in. Mask drag already does real physics (top speed = 0.15 x strength / kg, so twice the load drags at half the speed). The gun's tractor still reads the prop class table (`tractor_speed_scale` 1.0 / 0.75 / 0.5), which happens to sit close to the shared curve (`pull_scale`: 1.0 / 1.0 / 0.58).

**Rigid bodies and Jolt.** Jolt integrates mass, centre of mass, friction and damping for real. Two things matter for weight. First, the centre of mass: a bottom-heavy body (punching bag, `surface_shoveprop` `com_drop`) rights itself, while a top-heavy one tips, and `prop_bump` lands its shove `tip_lever` above the centre of mass so tall props topple. Second, friction is μ x mass x g, so a heavier body under stronger gravity stops sooner. Any solve that predicts a slide (the mask lunge) must use the body's own gravity_scale, not the project gravity.

**Trajectories.** Every arc solve (`Knockback.rise_change`, `toward_point`, the orbgun pull, the mask lunge, the kettlebomb apex) asks the body for its gravity. That is why gravity is written onto the body and never multiplied at one reader: a solve that used a different g than the mover would miss its target.

## 3. Animation

The audience never sees a mass. They see **timing, spacing and effort**. These are the classic principles (Disney's *Illusion of Life*), and the hand-drawn tradition Ghibli works in leans on them hardest:

- **Anticipation scales with mass.** A heavy thing winds up longer and deeper before it moves, because it has to be gathered. A light thing barely winds up.
- **Slow in, fast out, hard stop.** Heavy motion accelerates late and stops abruptly, then *settles*. The settle (a held drawing, a small sink, the recovery breath) is where weight is read. Ghibli animators hold the pose after a heavy landing or a lift and let the body recover visibly before the next action.
- **Follow-through and overlap.** The parts that are loose and far from the root (coat tails, a dangling arm, the lance tip) arrive after the body. The heavier and further out the part, the later and smaller it moves.
- **The body pays for the load.** In Ghibli work a carried thing is shown heavy by the *carrier*: the lean back against it, the wider stance, the hip pushed under it, the effort in the shoulders. The object itself barely moves. GLANCE's balance layer is this rule in code: the upper body leans so the centre of mass (hips, spine, chest, head and each hand *with its weapon*) stays over the feet.
- **Drawn, not floppy.** GLANCE animates on 2s with held poses (framegame). Weight reads from which drawing an accent lands on and how long a pose holds, never from springs and wobble. A weight rule in framegame is always "how many drawings late" and "how many degrees", never a damping constant.

**Weapons on the arms.** Treat each arm plus its weapon as a pendulum hung from the shoulder (`BodyWeight.limb_swing`). The weapons declare their own mass: `WEAPON_WEIGHT_KG`, `WEAPON_COM_REACH` and (Lance) `WEAPON_INERTIA` in `features/orbgun/weapon_orbgun.gd` and `features/player/lance_drill_form.gd`; tune them there. The **Orbgun** is forward-heavy, with its centre of mass past the hand. The **Lance** is a long pole balanced in the grip, so it adds its own length's inertia (m·L²/12) on top of its mass at the hand. The arm itself is a working number (4 kg, 0.7 m).

| Arm | Swing period vs bare arm | Swing size vs bare arm | What it looks like |
|---|---|---|---|
| Gun arm | x1.29 | x0.78 | The weight sits ahead of the hand, so gravity pulls the muzzle down and forward. The arm lags the stride and the shoulder braces back against it |
| Lance arm | x1.44 | x0.69 | Like a tightrope walker's pole: the length resists *turning*, so the arm moves less and later and the pole steadies the whole side |

The authored walk sway already agrees in direction: gun arm 7° on time, lance arm 4° one drawing late (`framegame_driller_profile` `SWAY_DEG`, `SWAY_DELAY`). The balance layer's hand shares (left 0.12, right 0.08 of the body) equal about 0.03 for a forearm plus weapon kg / 80 (7 / 80 = 0.09, 5 / 80 = 0.06), so they also agree with these weights.

**Contact and impact.** Weight is read at contact: the frame where something stops. A heavy contact holds longer (hit-stop), squashes less but shakes the camera and ground more, and its sound sits lower. A light contact snaps, bounces and is gone.

## 4. Feel: sound, camera, hit-stop

- **Sound.** `core/audio/body_foley.gd` already reads the shared weight: drag, skid, ground hits and chain yanks get lower and a touch louder above 80 kg and lighter below. Footsteps choose a light or heavy voice pool per body (`footstep_emitter` `voice`), not from weight. A low pitch is the strongest single cue of heft.
- **Camera.** The player's landing shake scales with fall speed only (`movement_controller` `_land_shake`). Enemy landings shake nothing; only specific attacks call `screenshake`. The combat camera frames a heavier opponent wider (`camera_controller` combat heft). The one number a shake should scale on is impact energy, kg x speed² (`impact_strength`), so a slow heavy landing can out-shake a fast light one.
- **Hit-stop.** Holds are per event (parry, block, stab, kill: `combat_system` `*_IMPACT_HOLD`) and never consider who was hit. A heavier body takes longer to stop and turn: `hold_scale(a, b)` gives +25% per ratio point past your weight, at most x1.5.

## 5. The shared rules

Each rule is one function in `body_weight.gd`, so every system reads the same answer. Each is measurable: the right column is the test.

| # | Rule | Function | Measure |
|---|---|---|---|
| W1 | Heavier falls harder: one world pull, scaled by weight | `gravity_scale` | 5 m fall time: heavier never slower than lighter |
| W2 | Heavier keeps less of every knock | `knock_scale` via `Knockback.resist_scale` | Knock travel distance at a fixed profile |
| W3 | What is hard to knock is equally hard to pull | `pull_scale` | Tractor or drag top speed ∝ the knock share |
| W4 | Impacts scale on energy (kg x v²), not speed | `impact_strength` | Shake, thud dB and dust radius against strength |
| W5 | The heavier body in a contact holds the frame longer | `hold_scale` | Hold seconds per contact |
| W6 | A loaded limb swings slower and smaller | `limb_swing` | Sway drawings late and degrees per arm |
| W7 | The carrier shows the load: the centre of mass stays over the feet | framegame balance (`mass_weights` = limb + load kg / body kg) | Lean angle with and without the weapon |
| W8 | Heavier sounds lower | BodyFoley pitch | Pitch per kg |

Adopting a rule in a tuned system replaces numbers the designer already approved, so each adoption is its own land behind the `body_weight` switch, never a silent sweep.

## 6. Where the systems disagree today

| # | Disagreement | Where | Rule |
|---|---|---|---|
| A1 | Four gravities. Player 50.7 (68.4 descending), pelter 40, turtle 30, every rigid body the project's 29.4. A heavy crate falls slower than you, and the 160 kg turtle (34.5 even with body_weight) falls slower than the 75 kg pelter | `player.gravity`, `pelter.gravity`, `turtle.GRAVITY`, project setting | W1; fixed behind `world_gravity` (off by default) |
| A2 | Knockback's rise solve gives the pelter's KB mover a fixed 54, not the pelter's 40 | `Knockback._gravity_of` | W1 |
| A3 | Prop classes hold weight as hand tables (tractor 1 / 0.75 / 0.5, hit shove 1 / 0.8 / 0.6, bump share 1 / 0.8 / 0.5) instead of reading their kg | `prop_weight.CLASSES` | W2, W3 |
| A4 | The player's weight lives in two places: the bag's tiers (light / mid / heavy, own multipliers) and the shared weight (body + bag kg, report only) | `inv_weight_penalty.gd`, `player.body_weight_extra_kg` | Open: one tier table could read kg |
| A5 | Landing shake reads fall speed only, and only for the player. A 160 kg turtle landing shakes nothing | `movement_controller` `_land_shake` | W4 |
| A6 | Hit-stop ignores who was hit | `combat_system` `*_IMPACT_HOLD` | W5 |
| A7 | Resolved Dec 9: the weapons now declare kg, reach and inertia, and framegame's arm sway reads them through `limb_swing` (behind `ARM_WEIGHT_ENABLED`). The balance hand shares are still hand-authored | `framegame_driller_profile`, `weapon_orbgun`, `lance_drill_form` | W6, W7 |
| A8 | The lance arm's sway is authored at 0.57 of the gun arm's; the pendulum gives 0.89. Probably style (a pole carried quietly), but worth a look | `SWAY_DEG` | W6 |
| A9 | Footstep voice is a light / heavy pool switch, not weight | `footstep_emitter` | W8 |
| A10 | The surface weight-limit tiles read only the player's bag tier, so a heavy enemy or crate standing on one is weightless to it | `surface_weightlimit.gd` | W1 (kg) |
| A11 | The mammoth and the dialog NPCs have no weight (default 80) | `mammoth.gd`, `dialog_npc.gd` | Opt in `body_weight_kg` |

## 7. Cascade: every system that should read the weight

the designer: the weight learning "is also going to cascade to other things." This is the running list. A row stays until its system reads `body_weight`; "Pushed" means the rules block went to the thread that owns it.

| System | What it should read | Rules | State |
|---|---|---|---|
| Gravity (turtle, pelter, props, bag) | written gravity | W1 | Reads it; one world pull behind `world_gravity` (off until he tries it) |
| Knockback | `knock_scale` in `resist_scale` | W2 | Reads it |
| Mask drag (heaves, worm, rack) | `kg` incl. masks as a load | W3 | Reads it |
| Body foley (drag, skid, thud, yank) | `kg` ratio for pitch and level | W8 (+W4 for the thud) | Reads it; thud on energy pushed Dec 9 |
| Combat camera framing | `ratio` of the heaviest opponent | — | Reads it |
| Framegame walk arms | `limb_swing`, hand shares | W6, W7 | Reads it Dec 9 (`ARM_WEIGHT_ENABLED`) |
| Severed-arm crawl and latch | keepsake kg as a load on the arm, then on the host | W3, W6, contact | Pushed Dec 9 |
| Masks' dash-to-5 m and lunges | host gravity_scale in the solve, wind-up by weight | W1, W3, W5 | Pushed Dec 9 |
| Camera hit and shot-block response | `impact_strength`, `hold_scale` | W4, W5 | Pushed Dec 9 |
| Dash smear | the player's `ratio` (body + bag) | W6, contact | Pushed Dec 9 |
| Props (tractor, impact sounds, landings) | `pull_scale`, `impact_strength`, foley | W3, W4, W8 | Pushed Dec 9 |
| Trees' branch sag | `kg` of whatever lands on a branch | Cantilever (below) | Pushed Dec 9 |
| Hit-stop holds | `hold_scale` | W5 | Not yet |
| Player landing shake | `impact_strength` | W4 | Not yet |
| Weight-limit tiles | `kg` of whatever stands on them | W1 | Not yet |
| Footsteps | `ratio` for voice pitch | W8 | Not yet |

**Branches (rule for anything that bends under a load).** A branch is a cantilever. Its tip sags in proportion to the load times length³ over stiffness, so a branch twice as long sags 8 times as far under the same body. It sways at a rate proportional to √(stiffness / mass), so a heavy limb, or one with a heavy body on it, sways slower. A landing adds `BodyWeight.kg` of the lander at its point and bounces by `impact_strength`. Drawn on 2s: dip in one or two drawings, hold, then recover in a slower ease.

## 8. Lessons

- Weight is a **ratio to the player**, not an absolute. Every rule clamps to "heavier than you". Lightening tuned enemies is the fastest way to lose feel he already approved.
- Write gravity onto the body and let every reader read it. Multiplying at one reader breaks every arc solve that reads another.
- Read weight from the carrier, not the carried. The camera, the lean and the sound sell a heavy weapon; the weapon itself should barely move.
