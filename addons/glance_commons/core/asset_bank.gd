class_name AssetBank
extends RefCounted
## Lazy, cached asset access + background prewarm. The load-time counterpart of
## the cosmetic_registry/prop_registry static-registry pattern (no autoload).
##
## WHY (measured 2026-09-01, tools/load_profile.gd): a TestingWorld boot spent
## ~10.5s of ~13s eagerly loading ASSETS through parse-time preload() webs —
## audio ~4.5s across 650+ files, shaders ~2.8s, GLB ~2.2s, textures ~1.1s —
## while ALL GDScript parse combined was ~0.5s. The class-reference web is so
## connected that whichever autoload parses first drags most clusters in at
## BOOT (breaking single edges just moves the cascade — verified twice). The
## robust fix is at the leaves: scripts keep loading freely (cheap), assets
## load lazily / in the background.
##
## Pattern for a converted system:
##   const FIRE_SND := "res://sound/..."  # path const, NOT preload()
##   func _ready(): AssetBank.prewarm([FIRE_SND, ...])   # non-blocking
##   ... AssetBank.snd(FIRE_SND) at the use site (sync-load fallback = worst
##   case is exactly the old eager cost, paid once, at first use).
##
## Prewarm queues ResourceLoader threaded requests; a self-freeing worker node
## drains them into the cache (and the engine ResourceCache) off the main
## thread. Safe to call before the tree exists (falls back to lazy-only).

static var _cache: Dictionary = {}   # path -> Resource (session-lifetime, like the const preloads were)
static var _worker: _Warmer = null
const AB_LEAF_PARALLEL_ENABLED: bool = true
## [AB-LEAF-SCRIPT-EXCLUSIVE 2026-12-08] Leaves and the single-flight request are never in the air together. The main
## thread's load_threaded_get of a finished leaf joins its pool task and can pick up another queued task while it does;
## when that was the single-flight script compile, the main thread ran the whole class-graph compile itself and froze
## the menu for its full length (4 boots in 10). Off = leaves overlap the single-flight request as before.
const AB_LEAF_SCRIPT_EXCLUSIVE: bool = true


static func res(path: String) -> Resource:
	var r: Resource = _cache.get(path)
	if r == null:
		r = load(path)
		if r == null:
			push_error("AssetBank: failed to load '%s'" % path)
			return null
		_cache[path] = r
	return r


## True once the background worker has drained `path` into the bank (a later res() costs no load).
static func cached(path: String) -> bool:
	return _cache.has(path)


static func snd(path: String) -> AudioStream:
	return res(path) as AudioStream


static func tex(path: String) -> Texture2D:
	return res(path) as Texture2D


static func scene(path: String) -> PackedScene:
	return res(path) as PackedScene


static func shader(path: String) -> Shader:
	return res(path) as Shader


## Inheritance-aware "is" test by script path — replaces parse-time `x is Klass`
## checks so naming the class doesn't drag its dependency web into the caller's
## compile. Walks the base-script chain, so subclasses (including path-extends
## like driver.gd -> dialog_npc.gd) match exactly like `is` did. Never load()s.
static func script_is(obj: Object, res_path: String) -> bool:
	if obj == null:
		return false
	var scr: Script = obj.get_script()
	while scr != null:
		if scr.resource_path == res_path:
			return true
		scr = scr.get_base_script()
	return false


## Queue paths for background loading. Duplicate/already-cached paths are
## skipped. Non-blocking; returns immediately.
## SINGLE-FLIGHT: the worker keeps at most ONE threaded request in the air —
## concurrent threaded tasks with overlapping GDScript closures can deadlock
## the script cache (2026-09-01: net_smoke clients wedged with a live worker
## thread at teardown even after serializing the BIG jobs; the trio script
## batch itself was still four overlapping concurrent tasks).
static func prewarm(paths: Array) -> void:
	for p in paths:
		var path := String(p)
		if path.is_empty() or _cache.has(path):
			continue
		_ensure_worker()
		if _worker != null:
			if not _worker.pending.has(path):
				_worker.pending.append(path)
		else:
			# No worker (no tree yet, tool context): lazy res() covers us.
			pass


## True while background prewarm loads are still in flight. Big threaded jobs
## (the menu's hub preload) serialize behind this: two concurrent threaded
## GDScript compiles over shared scripts can deadlock the script cache
## (observed 2026-09-01 — net_smoke clients wedged mid-hub-load).
static func busy() -> bool:
	return _worker != null and is_instance_valid(_worker) and (not _worker.pending.is_empty() or not _worker._leaf_inflight.is_empty())


static func _ensure_worker() -> void:
	if _worker != null and is_instance_valid(_worker):
		return
	var ml := Engine.get_main_loop() as SceneTree
	if ml == null or ml.root == null:
		_worker = null
		return  # no tree (tool context) — lazy path still works
	_worker = _Warmer.new()
	_worker.name = "AssetBankWarmer"
	_worker.cache = _cache  # Dictionary is by-ref: worker drains straight into the bank
	ml.root.add_child.call_deferred(_worker)


## Polls in-flight threaded loads once per frame and drains finished ones into
## the shared cache; frees itself when the queue is empty.
class _Warmer:
	extends Node

	var pending: PackedStringArray = []   # queue; pending[0] is the ONLY in-flight request
	var cache: Dictionary = {}
	var _inflight: bool = false

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS  # keep warming through travel pauses

	## [AB-LEAF-PARALLEL] Pure data files (audio, images) carry no GDScript, so the
	## script-cache deadlock that forces single-flight cannot involve them. Up to
	## LEAF_PARALLEL of those load concurrently beside the one single-flight request,
	## so a long queue no longer drains at ~one file per two frames.
	const LEAF_PARALLEL: int = 8
	const LEAF_EXTS: PackedStringArray = ["wav", "mp3", "ogg", "png", "jpg", "jpeg", "webp", "exr", "hdr", "svg"]
	var _leaf_inflight: PackedStringArray = []

	func _poll_leaves() -> void:
		for i in range(_leaf_inflight.size() - 1, -1, -1):
			var lp: String = _leaf_inflight[i]
			var ls := ResourceLoader.load_threaded_get_status(lp)
			if ls == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				continue
			if ls == ResourceLoader.THREAD_LOAD_LOADED:
				cache[lp] = ResourceLoader.load_threaded_get(lp)
			elif ls != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				push_warning("AssetBank: background load failed for '%s'" % lp)
			_leaf_inflight.remove_at(i)
		if AB_LEAF_SCRIPT_EXCLUSIVE and _inflight:
			return  # no new leaves beside the single-flight request (see AB_LEAF_SCRIPT_EXCLUSIVE)
		# Start more leaves from anywhere in the queue (never pending[0] while it is in flight).
		var j: int = 1 if _inflight else 0
		while j < pending.size() and _leaf_inflight.size() < LEAF_PARALLEL:
			var q: String = pending[j]
			if LEAF_EXTS.has(q.get_extension().to_lower()):
				pending.remove_at(j)
				if cache.has(q) or _leaf_inflight.has(q):
					continue
				if ResourceLoader.load_threaded_request(q) == OK:
					_leaf_inflight.append(q)
				else:
					push_warning("AssetBank: prewarm request failed for '%s'" % q)
				continue
			j += 1

	func _process(_dt: float) -> void:
		if AB_LEAF_PARALLEL_ENABLED:
			_poll_leaves()
		if pending.is_empty():
			if not _leaf_inflight.is_empty():
				return
			queue_free()  # AssetBank._ensure_worker() re-creates on the next prewarm
			return
		var path := pending[0]
		if not _inflight:
			if cache.has(path):
				pending.remove_at(0)
				return
			if AB_LEAF_SCRIPT_EXCLUSIVE and not _leaf_inflight.is_empty():
				return  # let the leaves in flight land first (see AB_LEAF_SCRIPT_EXCLUSIVE)
			if ResourceLoader.load_threaded_request(path) == OK:
				_inflight = true
			else:
				push_warning("AssetBank: prewarm request failed for '%s'" % path)
				pending.remove_at(0)
			return
		var st := ResourceLoader.load_threaded_get_status(path)
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			cache[path] = ResourceLoader.load_threaded_get(path)
			pending.remove_at(0)
			_inflight = false
		elif st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			pass
		elif st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			# Someone sync-loaded it first and disposed the shared task — fine,
			# the lazy path will hit the engine ResourceCache.
			pending.remove_at(0)
			_inflight = false
		else:
			push_warning("AssetBank: background load failed for '%s'" % path)
			pending.remove_at(0)
			_inflight = false
