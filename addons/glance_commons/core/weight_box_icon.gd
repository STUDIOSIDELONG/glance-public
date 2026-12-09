extends RefCounted
## Shared normalized geometry for the ammo-clip glyph and its ground projection.
const COLOR := Color(0.68, 0.78, 0.87)
const BODY := [Vector2(-0.19, -0.08), Vector2(0.19, -0.08), Vector2(0.32, 0.30), Vector2(-0.32, 0.30)]
const HANDLE := Rect2(-0.14, -0.29, 0.28, 0.22)
const PEN := 0.065
static var _texture: ImageTexture

static func texture() -> ImageTexture:
	if _texture == null:
		var points := PackedStringArray()
		for point: Vector2 in BODY:
			points.append("%s,%s" % [point.x, point.y])
		var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" viewBox="-0.5 -0.5 1 1">'
		svg += '<polygon fill="white" points="%s"/>' % " ".join(points)
		svg += '<path fill="none" stroke="white" stroke-width="%s" d="M %s %s V %s H %s V %s"/></svg>' % [PEN, HANDLE.position.x, HANDLE.end.y, HANDLE.position.y, HANDLE.end.x, HANDLE.end.y]
		var image := Image.new()
		image.load_svg_from_string(svg)
		image.generate_mipmaps()
		_texture = ImageTexture.create_from_image(image)
	return _texture
