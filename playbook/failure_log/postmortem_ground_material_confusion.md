# Postmortem: Grass/Dirt Ground Material Confusion (Winter Hub)

**STATUS: LANDED** — fix is in place (`proc_dirt_winter.tres` created, `proc_ground_winter.tres`
restored to authored state). This doc exists so the failure mode never recurs.
(re-checked 2026-08-16 — the incident record and its Rules stand unchanged and remain binding;
the *scene snapshot* in the table below has since moved on, see the correction under it.)

## The incident

Task: fix the dirt path texture. Result: the entire winter hub's grass ground was broken **three
times** by repeatedly editing the wrong material — a shared `.tres` used by the whole map — instead
of creating a separate material for the two boxes that actually needed changing.

## The correct state (verified 2026-08-07)

Three **independent** ground layers exist in `maps/makeshift_hub_winter.tscn`:

| Layer | Resource | Used by | Texture | Key params |
|---|---|---|---|---|
| **Grass ground** | `materials/proc/proc_ground_winter.tres` | **37 CSGBox3D nodes** named `Grass*` | `textures/proc/grid_dirt_soft.png` (albedo) + `grid_dirt_soft_normal.png` | metallic 0.55, normal_scale 0.5, triplanar_sharpness 150 |
| **Dirt ground** | `materials/proc/proc_dirt_winter.tres` | **2 nodes**: `NotGrass`, `NotGrass7` | `textures/tex_grid/grid_dirt.png` | no normal map, no metallic, triplanar_sharpness 10 |
| **Dirt path decals** | `DirtPath` nodes (`scripts/dirt_path.gd`) | Decals projected ON TOP of both grounds | default `textures/proc/grid_dirt_path.png` (mottled mask), tinted via `surface_tint` | GROUND_LAYER only — never props or grass blades |

> **[2026-08-16 correction — the table is a 2026-08-07 snapshot, not current scene state.]**
> Every file path in it still resolves, but three rows have drifted. **Dirt ground:** the nodes
> `NotGrass` and `NotGrass7` no longer exist in `maps/makeshift_hub_winter.tscn`, and
> `materials/proc/proc_dirt_winter.tres` — while still on disk — has **zero** consumers
> repo-wide; the surviving `NotGrass*` boxes each carry an inline `SubResource`
> `StandardMaterial3D` instead. **Grass ground:** the box count is now **39**, not 37 (the
> `proc_ground_winter.tres` ExtResource is still the one shared material, `:11` — so Rule 2
> applies exactly as written, just against a bigger blast radius). **Dirt path decals:** the node
> class is `GrassPath`, not `DirtPath` (`scripts/dirt_path.gd:2 class_name GrassPath`), and the
> path surface is no longer a decal chain — it is painted **into the ground skin**
> (`grass_skin.gdshader`, fed by `GrassDresser._build_path_mask`; see `dirt_path.gd:61-62, :429`),
> which replaced ~285 decals with one surface. A `Decal.new()` path still exists at `:515`.
> None of this changes the Rules below.

Supporting facts:
- **`grid_dirt_soft.png` IS the grass texture.** The filename says "dirt"; the content is grass
  blades. It is the AUTHORED grass-ground albedo. It is correct. Never "fix" it, never swap it out
  of `proc_ground_winter.tres`.
- **GrassDresser plants MultiMesh blades on boxes named `Grass*`** and skips `NotGrass*`. Box
  naming, not material, decides where blades grow.
- **DirtPath decals do not change the ground material.** They overlay whatever ground is beneath.

## What happened (3 failures)

1. **Attempt 1** — Correctly removed `surface_texture = null` overrides from DirtPath scene nodes.
   Then saw grass blades inside `grid_dirt_soft.png`, assumed the *material* was wrong, and swapped
   `proc_ground_winter.tres`'s albedo to `grid_dirt_path.png`. All 37 grass boxes lost their ground
   texture — the whole map broke.
2. **Attempt 2** — User: "did you mean to make the grass also be dirt?" Panic-reverted
   `proc_ground_winter.tres` fully back to grass. Grass ground restored — but the NotGrass dirt
   boxes now showed grass blades again, i.e. the ORIGINAL bug was back.
3. **Attempt 3** — User screenshot showed grass-blade relief on the dirt boxes. Response: edited
   `proc_ground_winter.tres` to `grid_dirt.png` AGAIN. All 37 grass boxes broke AGAIN, for the same
   reason as attempt 1.

## Root cause

`proc_ground_winter.tres` was **shared** by both the grass boxes and the dirt boxes. Every edit to
it changed both populations at once. The correct fix — obvious in hindsight, and what finally
landed — was to give the two `NotGrass*` boxes their **own** material
(`proc_dirt_winter.tres`) and leave `proc_ground_winter.tres` untouched.

Contributing factors:
- A misleading filename (`grid_dirt_soft.png` = grass) was treated as evidence the asset was wrong.
- No usage count was taken before editing a shared `.tres`.
- Multiple changes (node cleanup + material swap + texture swap) were bundled without verifying
  between steps, so each failure was diagnosed against a moving baseline.

## Rules

1. **GRASS IS GRASS. DIRT IS DIRT.** `proc_ground_winter.tres` = grass ground.
   `proc_dirt_winter.tres` = dirt ground. Never cross them, never edit one to fix the other.
2. **Before editing ANY `.tres`, count its users.** Grep the scene(s) for the ExtResource id
   (grep the path first to find the id — node assignments reference the id, not the path). 37
   users means you are about to repaint the map. Need to change 2 of them? Make a new `.tres`.
3. **"Looks wrong" is not evidence it IS wrong.** Filenames name HISTORY, not truth (a
   project-wide rule — see terminology glossary). `grid_dirt_soft.png` contains grass and is
   correct. Confirm intent before touching authored assets.
4. **DirtPath decals are a third layer.** They project on top of the ground; fixing a path issue
   never requires editing a ground material.
5. **One fix per change, verify before the next.** No bundled rename + material swap + texture
   swap. Do one thing, confirm it in the scene, then proceed.
6. **Shared materials are shared.** A `.tres` on 40 boxes cannot be edited to fix 2 of them —
   fork a material for the 2. (Reverse also true: don't fork per-node copies of something meant
   to stay uniform; count first, then decide.)

## Pre-flight checklist for future ground-material work

- [ ] Which layer am I touching — grass ground, dirt ground, or DirtPath decal?
- [ ] Grep the material path in the `.tscn` → get its ExtResource id → count `ExtResource("<id>")`.
- [ ] Does my change belong to ALL users of this material, or a subset? Subset → new `.tres`.
- [ ] After the change: verify the `Grass*` boxes still read as grass AND the `NotGrass*` boxes
      still read as dirt (probe `--shots` screenshot or in-editor check) before doing anything else.
