@tool
extends EditorPlugin

## Adds a midpoint between two selected Path3D points while preserving curve order.
## Select two adjacent point handles with Shift+Click, then press M.

const SHORTCUT_KEY := KEY_M

var _edited_path: Path3D
var _midpoint_button: Button


func _enter_tree() -> void:
	_midpoint_button = Button.new()
	_midpoint_button.text = "Midpoint (M)"
	_midpoint_button.tooltip_text = (
		"Insert a point halfway between two selected adjacent Path3D points (M)"
	)
	_midpoint_button.flat = true
	_midpoint_button.visible = false
	_midpoint_button.pressed.connect(_insert_midpoint)
	add_control_to_container(EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU, _midpoint_button)


func _exit_tree() -> void:
	if is_instance_valid(_midpoint_button):
		remove_control_from_container(
			EditorPlugin.CONTAINER_SPATIAL_EDITOR_MENU,
			_midpoint_button
		)
		_midpoint_button.queue_free()
	_midpoint_button = null
	_edited_path = null


func _handles(object: Object) -> bool:
	return object is Path3D


func _edit(object: Object) -> void:
	_edited_path = object as Path3D


func _clear() -> void:
	_edited_path = null
	if is_instance_valid(_midpoint_button):
		_midpoint_button.visible = false


func _make_visible(visible: bool) -> void:
	if is_instance_valid(_midpoint_button):
		_midpoint_button.visible = visible


func _forward_3d_gui_input(
	_viewport_camera: Camera3D,
	event: InputEvent
) -> EditorPlugin.AfterGUIInput:
	if not _is_midpoint_shortcut(event):
		return EditorPlugin.AFTER_GUI_INPUT_PASS

	_insert_midpoint()
	return EditorPlugin.AFTER_GUI_INPUT_STOP


func _is_midpoint_shortcut(event: InputEvent) -> bool:
	if _edited_path == null or not event is InputEventKey:
		return false
	var key_event := event as InputEventKey
	return (
		key_event.pressed
		and not key_event.echo
		and key_event.keycode == SHORTCUT_KEY
		and not key_event.alt_pressed
		and not key_event.ctrl_pressed
		and not key_event.meta_pressed
		and not key_event.shift_pressed
	)


func _insert_midpoint() -> void:
	if _edited_path == null or _edited_path.curve == null:
		_warn("Select a Path3D with a curve first.")
		return

	var selected_points := _get_selected_points()
	if selected_points.size() != 2:
		_warn("Select exactly two adjacent Path3D points.")
		return

	selected_points.sort()
	var first_index := selected_points[0]
	var second_index := selected_points[1]
	var curve := _edited_path.curve
	var insertion_index := second_index

	if second_index != first_index + 1:
		var selects_closed_seam := (
			curve.closed
			and first_index == 0
			and second_index == curve.point_count - 1
		)
		if not selects_closed_seam:
			_warn("The two selected points must be adjacent in curve order.")
			return
		insertion_index = curve.point_count

	var midpoint := (
		curve.get_point_position(first_index)
		+ curve.get_point_position(second_index)
	) * 0.5
	var midpoint_tilt := lerp_angle(
		curve.get_point_tilt(first_index),
		curve.get_point_tilt(second_index),
		0.5
	)

	var undo_redo := get_undo_redo()
	undo_redo.create_action(
		"Insert Curve Midpoint",
		UndoRedo.MERGE_DISABLE,
		_edited_path
	)
	undo_redo.add_do_method(_edited_path, "clear_subgizmo_selection")
	undo_redo.add_do_method(
		curve,
		"add_point",
		midpoint,
		Vector3.ZERO,
		Vector3.ZERO,
		insertion_index
	)
	undo_redo.add_do_method(curve, "set_point_tilt", insertion_index, midpoint_tilt)
	undo_redo.add_undo_method(_edited_path, "clear_subgizmo_selection")
	undo_redo.add_undo_method(curve, "remove_point", insertion_index)
	undo_redo.commit_action()

	get_editor_interface().get_editor_toaster().push_toast(
		"Inserted Path3D point #%d at the midpoint." % insertion_index
	)


func _get_selected_points() -> PackedInt32Array:
	for base_gizmo: Node3DGizmo in _edited_path.get_gizmos():
		var editor_gizmo := base_gizmo as EditorNode3DGizmo
		if editor_gizmo == null:
			continue
		var selection := editor_gizmo.get_subgizmo_selection()
		if not selection.is_empty():
			return selection
	return PackedInt32Array()


func _warn(message: String) -> void:
	get_editor_interface().get_editor_toaster().push_toast(
		message,
		EditorToaster.SEVERITY_WARNING
	)
