class_name UiTheme
extends RefCounted
## Shared look for all menus: big touch targets (>= 48 dp, GDD §12), flat colours.

const BG_TOP := Color(0.11, 0.42, 0.47)
const BG_BOTTOM := Color(0.95, 0.72, 0.45)
const PANEL := Color(0.08, 0.13, 0.17, 0.92)
const ACCENT := Color(0.98, 0.55, 0.24)
const ACCENT_DARK := Color(0.78, 0.37, 0.14)
const TEXT := Color(0.97, 0.96, 0.93)
const TEXT_DIM := Color(0.75, 0.8, 0.82)
const BUTTON := Color(0.16, 0.27, 0.33)
const BUTTON_HOVER := Color(0.2, 0.34, 0.41)

const FONT_SIZE := 26
const FONT_SIZE_TITLE := 64
const BUTTON_MIN_HEIGHT := 72.0

static var _theme: Theme


static func get_theme() -> Theme:
	if _theme == null:
		_theme = _build()
	return _theme


static func _box(color: Color, radius: int = 14, pad: int = 16) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad
	sb.content_margin_right = pad
	sb.content_margin_top = pad * 0.6
	sb.content_margin_bottom = pad * 0.6
	sb.anti_aliasing = true
	return sb


static func _build() -> Theme:
	var t := Theme.new()
	t.default_font_size = FONT_SIZE
	# Buttons
	t.set_stylebox("normal", "Button", _box(BUTTON))
	t.set_stylebox("hover", "Button", _box(BUTTON_HOVER))
	t.set_stylebox("pressed", "Button", _box(ACCENT_DARK))
	t.set_stylebox("focus", "Button", _box(Color(0, 0, 0, 0)))
	t.set_stylebox("disabled", "Button", _box(Color(0.2, 0.22, 0.24, 0.7)))
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", TEXT)
	t.set_color("font_pressed_color", "Button", TEXT)
	t.set_color("font_disabled_color", "Button", TEXT_DIM)
	t.set_font_size("font_size", "Button", 30)
	# Option buttons / checks share Button styles
	for cls in ["OptionButton", "CheckButton", "CheckBox"]:
		t.set_stylebox("normal", cls, _box(BUTTON))
		t.set_stylebox("hover", cls, _box(BUTTON_HOVER))
		t.set_stylebox("pressed", cls, _box(ACCENT_DARK))
		t.set_stylebox("focus", cls, _box(Color(0, 0, 0, 0)))
		t.set_color("font_color", cls, TEXT)
		t.set_font_size("font_size", cls, FONT_SIZE)
	# Popups of OptionButton
	t.set_stylebox("panel", "PopupMenu", _box(PANEL, 10, 10))
	t.set_font_size("font_size", "PopupMenu", 30)
	t.set_constant("v_separation", "PopupMenu", 18)
	# Labels / panels
	t.set_color("font_color", "Label", TEXT)
	t.set_stylebox("panel", "PanelContainer", _box(PANEL, 18, 24))
	t.set_stylebox("panel", "Panel", _box(PANEL, 18, 24))
	# Sliders: tall grabber area for fingers
	var slider_bg := _box(Color(0.25, 0.32, 0.36), 6, 0)
	slider_bg.content_margin_top = 6
	slider_bg.content_margin_bottom = 6
	t.set_stylebox("slider", "HSlider", slider_bg)
	var fill := _box(ACCENT, 6, 0)
	fill.content_margin_top = 6
	fill.content_margin_bottom = 6
	t.set_stylebox("grabber_area", "HSlider", fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", fill)
	return t


## Full-screen vertical gradient background.
static func make_background() -> TextureRect:
	var g := Gradient.new()
	g.set_color(0, BG_TOP)
	g.set_color(1, BG_BOTTOM)
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill_from = Vector2(0.5, 0.0)
	tex.fill_to = Vector2(0.5, 1.0)
	tex.width = 8
	tex.height = 256
	var rect := TextureRect.new()
	rect.texture = tex
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect


static func make_button(text: String, min_width: float = 420.0) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(min_width, BUTTON_MIN_HEIGHT)
	b.focus_mode = Control.FOCUS_NONE
	return b


static func make_label(text: String, size: int = FONT_SIZE, color: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


## Margins from the Android display cutout / rounded corners, in canvas units.
static func safe_margins(vp: Viewport) -> Dictionary:
	var out := {"left": 0.0, "top": 0.0, "right": 0.0, "bottom": 0.0}
	if not OS.has_feature("mobile"):
		return out
	var win := Vector2(DisplayServer.window_get_size())
	var safe := Rect2(DisplayServer.get_display_safe_area())
	if win.x <= 0.0 or safe.size.x <= 0.0:
		return out
	var canvas := vp.get_visible_rect().size
	var k := canvas / win
	out["left"] = maxf(0.0, safe.position.x) * k.x
	out["top"] = maxf(0.0, safe.position.y) * k.y
	out["right"] = maxf(0.0, win.x - safe.end.x) * k.x
	out["bottom"] = maxf(0.0, win.y - safe.end.y) * k.y
	return out
