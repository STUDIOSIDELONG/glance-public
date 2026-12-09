extends SceneTree
## Loads every script and shader in the package once and prints what fails. One process, then quits.
func _init() -> void:
	var bad := 0
	var n := 0
	var stack := ["res://addons/glance_commons"]
	while not stack.is_empty():
		var dir: String = stack.pop_back()
		var da := DirAccess.open(dir)
		if da == null: continue
		for d in da.get_directories(): stack.append(dir + "/" + d)
		for f in da.get_files():
			if not (f.ends_with(".gd") or f.ends_with(".gdshader")): continue
			n += 1
			var r = load(dir + "/" + f)
			if r == null or (r is GDScript and not (r as GDScript).can_instantiate() and not (r as GDScript).is_abstract()):
				bad += 1
				print("FAIL ", dir + "/" + f)
	print("LOADED ", n, " FAILED ", bad)
	quit()
