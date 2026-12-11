extends CanvasLayer
## [VOICE-CAPTION 2026-12-09] the designer couldn't tell the mic listener was hearing him, so this shows it: a small dot while
## the listener has the mic open, and the last line it transcribed as a faint caption that fades out. Bottom-left, away
## from the crosshair and the stamina ring. Read from user://voice_beacon/listener.json, which listen.py rewrites
## every couple of seconds (heartbeat) and on each new line. Polled at POLL_PERIOD; only the fade runs per frame.
## Switch `voice_caption` (defined in voice_beacon.gd). Use through the beacon node, no class_name.

const STATUS := "user://voice_beacon/listener.json"
const POLL_PERIOD := 0.5
## A heartbeat older than this means the listener is not running, so the dot hides.
const HEARTBEAT_STALE_S := 6.0
## Caption hold and fade, in wall seconds.
const CAPTION_HOLD_S := 5.0
const CAPTION_FADE_S := 1.5
const CAPTION_ALPHA := 0.7
const DOT_ALPHA := 0.55
const DOT_LIVE_COLOR := Color(1.0, 0.35, 0.3)
const DOT_DEAD_COLOR := Color(0.6, 0.6, 0.6)
const MARGIN := Vector2(22, 22)   # x is used for both edges (anchor preset margin)
const FONT_SIZE := 15
const MAX_WIDTH := 560.0

var _dot: Label
var _dot_panel: Panel
var _dot_sb: StyleBoxFlat
var _dot_row: HBoxContainer
var _cap: Label
var _acc := POLL_PERIOD
var _last_t := 0.0
var _shown_at := -1000.0


func _ready() -> void:
	layer = 90
	var box := VBoxContainer.new()
	# Anchored bottom-left and growing upward, so a two-line caption pushes up instead of off-screen.
	box.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, int(MARGIN.x))
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	_cap = _label(Color(1, 1, 1, 0))
	_cap.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_cap.custom_minimum_size.x = MAX_WIDTH
	box.add_child(_cap)
	# A drawn dot rather than a bullet glyph: the default font may not carry one.
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(row)
	_dot_panel = Panel.new()
	_dot_panel.custom_minimum_size = Vector2(9, 9)
	_dot_panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_dot_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1.0, 0.35, 0.3)
	sb.set_corner_radius_all(5)
	_dot_panel.add_theme_stylebox_override("panel", sb)
	_dot_sb = sb
	row.add_child(_dot_panel)
	_dot = _label(Color(1.0, 0.35, 0.3, 1))
	_dot.text = "mic"
	row.add_child(_dot)
	_dot_row = row
	_dot_row.modulate.a = 0.0


## Live reload (core/dev/live_reload.gd) re-attaches this script with fresh members after a member change, so the
## built controls must be rebuilt here or every poll hits nulls.
func _dev_reload() -> void:
	for c in get_children():
		c.free()
	_ready()


func _label(c: Color) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", FONT_SIZE)
	l.add_theme_color_override("font_color", c)
	# Outline only (no glow), so the text reads on bright skies.
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	l.add_theme_constant_override("outline_size", 4)
	return l


func _process(delta: float) -> void:
	_acc += delta
	if _acc >= POLL_PERIOD:
		_acc = 0.0
		_poll()
	var now := Time.get_unix_time_from_system()
	var age := now - _shown_at
	var a := CAPTION_ALPHA * clampf(1.0 - (age - CAPTION_HOLD_S) / CAPTION_FADE_S, 0.0, 1.0)
	_cap.modulate.a = a


func _poll() -> void:
	if not FileAccess.file_exists(STATUS):
		_set_dot(false)
		return
	# The listener rewrites this file in place, so a poll can catch it empty or half-written. JSON.parse_string
	# logs every such miss as an engine error (878 in one session); an instance parse fails silently and the
	# next poll reads the finished file.
	var j := JSON.new()
	if j.parse(FileAccess.get_file_as_string(STATUS)) != OK:
		return
	var d = j.data
	if typeof(d) != TYPE_DICTIONARY:
		return
	var now := Time.get_unix_time_from_system()
	_set_dot(d.get("listening", false) == true and d.get("ok", true) == true
			and now - float(d.get("t", 0.0)) < HEARTBEAT_STALE_S)
	var last = d.get("last")
	if typeof(last) == TYPE_DICTIONARY and float(last.get("t", 0.0)) > _last_t:
		_last_t = float(last["t"])
		if now - _last_t < CAPTION_HOLD_S + CAPTION_FADE_S:
			_cap.text = "“%s”" % str(last.get("text", ""))
			_cap.add_theme_color_override("font_color", Color(1, 1, 1, 1))
			_shown_at = now


## Never hidden while this node lives (the game is running with voice_live on): a dead listener shows grey "mic off",
## because on Dec 9 the listener died silently and he kept talking to nobody.
func _set_dot(on: bool) -> void:
	_dot_row.modulate.a = DOT_ALPHA
	var c := DOT_LIVE_COLOR if on else DOT_DEAD_COLOR
	_dot_sb.bg_color = c
	_dot.add_theme_color_override("font_color", c)
	_dot.text = "mic" if on else "mic off"
