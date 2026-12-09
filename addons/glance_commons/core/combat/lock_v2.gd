extends RefCounted
## [LOCK-V2 2026-12-08] Lock-on + arm bars v2: one switch for the faster lock path, beside v1 (off = v1, untouched).
## Experiment row: docs/flags.md LOCK_V2. Behaviours it must keep: docs/lock_v2_behaviours_2026-12-08.md.
##
## Step 2 (the hidden board): while the arm bars stand in for the board (the host carries enemy_bowtie_grid.gd's
## BOARD_AIM_SURFACE_META, and the bars put every board mesh on render layer 0), the board still lays itself out each
## frame because the gun, the orbs and the bars read its geometry from the halves' shader parameters. Those reads
## need only the parameters below; every other per-frame write lands on a mesh nobody draws. With ENABLED the
## board skips those writes while it is hidden. Its write-on-change cache records only real writes, so the first
## frame the board shows again (bars off, host leaves) writes every changed value.
##
## Step 3 (state / draw split, consolidation thread): the same switch sets enemy_bowtie_grid.gd draw_off. The board's
## state (rows, ghosts, break focus, aim, outlined cell, aim rect) keeps ticking; its cell / row texture builds, the band
## texture's GPU copy and every uniform outside BOARD_READ_PARAMS wait, and are re-pushed on the first drawn frame.

## On by default since 2026-12-08: the locked-frame A/B measured it as a gain (perf_review/OVERNIGHT_2026-12-08.md, "Lock v2 on vs off").
const ENABLED: bool = true

## Every shader parameter some script reads back with get_shader_parameter (a superset: any name read anywhere in
## the game, plus the two the health bar reads through a ternary). A new read of a board half's parameter must be
## added here, or the read sees a stale value while the arm bars are up.
const BOARD_READ_PARAMS: Dictionary = {
	"albedo": true, "albedo_color": true, "amp_u": true, "base_color": true, "bicubic": true, "body_color": true,
	"bulge": true, "cam_fade_far": true, "cam_fade_near": true, "cap_k": true, "center_margin_ratio": true,
	"center_min_span": true, "center_section_damage": true, "center_width_ratio": true, "charge_enabled": true,
	"chroma": true, "cloud_sun_dir": true, "core": true, "cut_jagged_ratio": true, "cut_outline_ratio": true,
	"darken": true, "grain_tex": true, "grid_block_ext": true, "grid_block_k": true, "grid_block_row": true,
	"grid_c4_total": true, "grid_focus_ext": true, "grid_focus_inner": true, "grid_idle_trim_ratio": true,
	"grid_inner_room": true, "grid_inner_w": true, "grid_rail_ext": true, "grid_right_idle_ratio": true, "grow": true,
	"hao_tex": true, "icon": true, "inner_on_right": true, "last_pip_min_span": true, "left_damage": true,
	"legacy_curve": true, "line_color": true, "lock_kind": true, "mask_tex": true, "opacity": true, "outline": true,
	"overlay_mix": true, "pad_v": true, "path_dirt_tex": true, "pull_preview": true, "relief": true,
	"remaining_ratio": true, "right_damage": true, "rim_bias": true, "rim_boost": true, "shape": true,
	"silhouette_only": true, "sky_color": true, "sky_horizon_color": true, "soil_amount": true, "soil_bury": true,
	"squareness": true, "sun_cloud_tint": true, "sun_energy": true, "sun_halo_size": true, "sun_halo_strength": true,
	"sun_size": true, "swirl_center": true, "taper": true, "thick_u": true, "tint": true, "trim_u": true,
	"uv_scale": true, "visibility": true, "world_space": true
}
