extends RefCounted
## [VOICE 2026-12-09] Playtest voice pipeline, game side. the designer narrates while he plays; a local listener
## (tools/playtest_voice/listen.py) transcribes his mic and needs to know what was on screen when he spoke. This switch
## writes a small state line about once a second (scene, player place and motion, lock target, switches flipped from
## default, console commands as he types them) to user://voice_beacon/. The listener only opens the mic while a beacon
## is fresh, so `switch voice_live off save` turns off both the beacon and the mic capture.
##
## Off costs one switch lookup per scene. Local player only (play_boot runs for the local console only). It reads
## state and never writes game state. Use through a preload const (no class_name).

const _Sw = preload("res://core/dev/switches.gd")
const NODE_SCRIPT := "res://tools/playtest_voice/voice_beacon_node.gd"

static var _sw_live := _Sw.define(&"voice_live", true, "voice",
		"Playtest voice: writes a game-state beacon for the local mic listener; off also stops the mic capture",
		Callable(), "needs-testing")
## The mic dot and fading caption (voice_caption.gd) so he can see the listener hearing him. Needs voice_live on.
static var _sw_caption := _Sw.define(&"voice_caption", true, "voice",
		"Playtest voice: mic dot while the listener hears you, plus the last transcribed line as a fading caption",
		Callable(), "needs-testing")


static func attach(host: Node, p: Node) -> void:
	if p == null or not _Sw.on(&"voice_live"):
		return
	if not p.is_multiplayer_authority():
		return
	var n: Node = (load(NODE_SCRIPT) as GDScript).new()
	n.name = "VoiceBeacon"
	host.add_child(n)
	n.call("begin", p)
