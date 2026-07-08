extends Control

##################################################
# 워터마크 텍스트와 이미지 사이의 여백(px). 필요하면 값 조절.
const CORNER_PADDING: float = 24.0
# 워터마크 아웃라인(테두리) 두께
const OUTLINE_SIZE: float = 6.0
# JPEG로 저장할 때의 품질 (0.0~1.0, 높을수록 고품질/큰 파일)
const JPG_QUALITY := 0.92

const UI_MARGIN: int = 16

var loaded_image: Image = null
var loaded_path: String = ""

# 실시간 미리보기용으로 축소해둔 이미지 (원본이 커도 미리보기 렌더링이 버벅이지 않도록)
var preview_source_image: Image = null
const PREVIEW_MAX_DIMENSION: float = 900.0

# 미리보기 재렌더링 중복 실행 방지용 플래그
var _preview_rendering := false
var _preview_update_pending := false

# UI 노드 참조 (전부 _build_ui()에서 생성됨)
var open_dialog: FileDialog
var save_dialog: FileDialog
var preview: TextureRect
var watermark_edit: LineEdit
var font_size_spin: SpinBox
var opacity_slider: HSlider
var color_picker: ColorPickerButton
var position_option: OptionButton
var status_label: Label

##################################################
func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build_ui()


# -----------------------------
# UI 생성
# -----------------------------
func _build_ui() -> void:
	var marg_node: MarginContainer = MarginContainer.new()
	marg_node.set_anchors_preset(Control.PRESET_FULL_RECT)
	marg_node.add_theme_constant_override("margin_left", UI_MARGIN)
	marg_node.add_theme_constant_override("margin_right", UI_MARGIN)
	marg_node.add_theme_constant_override("margin_top", UI_MARGIN)
	marg_node.add_theme_constant_override("margin_bottom", UI_MARGIN)
	add_child(marg_node)

	var root_vbox: VBoxContainer = VBoxContainer.new()
	root_vbox.add_theme_constant_override("separation", 12)
	marg_node.add_child(root_vbox)

	# --- 툴바 (이미지 열기 / 저장) ---
	var toolbar := HBoxContainer.new()
	toolbar.add_theme_constant_override("separation", 8)
	root_vbox.add_child(toolbar)

	var open_btn := Button.new()
	open_btn.text = "이미지 열기"
	open_btn.pressed.connect(_on_open_pressed)
	toolbar.add_child(open_btn)

	var save_btn := Button.new()
	save_btn.text = "워터마크 넣고 저장"
	save_btn.pressed.connect(_on_save_pressed)
	toolbar.add_child(save_btn)

	status_label = Label.new()
	status_label.text = "이미지를 먼저 불러오세요."
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label.clip_text = true
	toolbar.add_child(status_label)

	# --- 옵션 행 (워터마크 텍스트 / 폰트 크기 / 투명도 / 색상 / 위치) ---
	var options := HFlowContainer.new()
	options.add_theme_constant_override("h_separation", 8)
	options.add_theme_constant_override("v_separation", 8)
	options.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_vbox.add_child(options)

	var wm_label := Label.new()
	wm_label.text = "워터마크 문구:"
	options.add_child(wm_label)

	watermark_edit = LineEdit.new()
	watermark_edit.text = "동원공인중개사사무소"
	watermark_edit.custom_minimum_size = Vector2(220, 0)
	watermark_edit.text_changed.connect(_on_watermark_option_changed)
	options.add_child(watermark_edit)

	var size_label := Label.new()
	size_label.text = "글자 크기:"
	options.add_child(size_label)

	font_size_spin = SpinBox.new()
	font_size_spin.min_value = 8
	font_size_spin.max_value = 500
	font_size_spin.step = 1
	font_size_spin.value = 48
	font_size_spin.value_changed.connect(_on_watermark_option_changed)
	options.add_child(font_size_spin)

	var opacity_label := Label.new()
	opacity_label.text = "투명도:"
	options.add_child(opacity_label)

	opacity_slider = HSlider.new()
	opacity_slider.min_value = 0.0
	opacity_slider.max_value = 1.0
	opacity_slider.step = 0.05
	opacity_slider.value = 0.8
	opacity_slider.custom_minimum_size = Vector2(120, 0)
	opacity_slider.value_changed.connect(_on_watermark_option_changed)
	options.add_child(opacity_slider)

	var color_label := Label.new()
	color_label.text = "색상:"
	options.add_child(color_label)

	color_picker = ColorPickerButton.new()
	color_picker.color = Color.WHITE
	color_picker.custom_minimum_size = Vector2(60, 0)
	color_picker.color_changed.connect(_on_watermark_option_changed)
	options.add_child(color_picker)

	var pos_label := Label.new()
	pos_label.text = "위치:"
	options.add_child(pos_label)

	position_option = OptionButton.new()
	position_option.add_item("좌상단")   # 0
	position_option.add_item("우상단")   # 1
	position_option.add_item("좌하단")   # 2
	position_option.add_item("우하단")   # 3
	position_option.add_item("중앙")     # 4
	position_option.add_item("중앙하단") # 5
	position_option.select(5)  # 기본값을 "중앙하단"으로 변경
	position_option.item_selected.connect(_on_watermark_option_changed)
	options.add_child(position_option)

	# --- 미리보기 영역 ---
	var preview_panel := PanelContainer.new()
	preview_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# 창이 작아졌을 때 내부 콘텐츠가 창 밖으로 넘치지 않고 잘려서 보이도록 처리
	preview_panel.clip_contents = true
	root_vbox.add_child(preview_panel)

	# CenterContainer는 자식을 "최소 크기"로 고정해버려서 창보다 커지면 넘칠 수 있음.
	# 대신 TextureRect가 남은 공간에 맞춰 늘었다 줄었다 하도록 EXPAND_FILL로 설정.
	preview = TextureRect.new()
	preview.expand_mode = TextureRect.EXPAND_FIT_WIDTH_PROPORTIONAL
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview.custom_minimum_size = Vector2(200, 150)
	preview_panel.add_child(preview)

	# --- 파일 다이얼로그 (열기) ---
	open_dialog = FileDialog.new()
	open_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	open_dialog.access = FileDialog.ACCESS_FILESYSTEM
	open_dialog.filters = PackedStringArray([
		"*.png, *.jpg, *.jpeg, *.bmp, *.webp ; 이미지 파일"
	])
	open_dialog.size = Vector2i(900, 600)
	open_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DESKTOP)
	open_dialog.file_selected.connect(_on_open_file_selected)
	add_child(open_dialog)

	# --- 파일 다이얼로그 (저장) ---
	save_dialog = FileDialog.new()
	save_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	save_dialog.access = FileDialog.ACCESS_FILESYSTEM
	save_dialog.filters = PackedStringArray([
		"*.png ; PNG 이미지",
		"*.jpg, *.jpeg ; JPEG 이미지"
	])
	save_dialog.size = Vector2i(900, 600)
	save_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DESKTOP)
	save_dialog.file_selected.connect(_on_save_file_selected)
	add_child(save_dialog)


# -----------------------------
# 이미지 열기
# -----------------------------
func _on_open_pressed() -> void:
	open_dialog.popup_centered_ratio(0.8)


func _on_open_file_selected(path: String) -> void:
	var img := Image.new()
	var err := img.load(path)
	if err != OK:
		status_label.text = "이미지를 불러오지 못했습니다: %s" % error_string(err)
		return

	loaded_image = img
	loaded_path = path
	preview_source_image = _make_preview_source(img)

	status_label.text = "불러옴: %s (%dx%d)" % [path.get_file(), img.get_width(), img.get_height()]

	# 이미지 크기에 비례해서 기본 글자 크기를 자동으로 제안
	var suggested_size := int(clamp(img.get_height() * 0.04, 12, 300))
	font_size_spin.value = suggested_size

	_request_preview_update()


# 미리보기용으로 큰 이미지를 적당한 크기로 축소한 사본을 만든다.
# (원본은 loaded_image에 그대로 유지되고, 저장 시에는 원본 해상도로 렌더링됨)
func _make_preview_source(img: Image) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	var copy := img.duplicate()
	var longer_side := maxi(w, h)
	if longer_side > PREVIEW_MAX_DIMENSION:
		var scale := float(PREVIEW_MAX_DIMENSION) / float(longer_side)
		copy.resize(int(w * scale), int(h * scale), Image.INTERPOLATE_LANCZOS)
	return copy


# 워터마크 옵션(문구/크기/투명도/색상/위치) 중 하나라도 바뀌면 호출됨.
# 시그널마다 넘어오는 인자 타입/개수가 달라서(String, float, Color, int),
# 기본값이 있는 파라미터 하나로 전부 받도록 함.
func _on_watermark_option_changed(_arg = null) -> void:
	_request_preview_update()


# 미리보기 렌더링이 이미 진행 중이면 끝난 뒤 한 번 더 실행하도록 예약만 해둔다.
# (렌더링에 프레임이 몇 개 걸리기 때문에, 짧은 시간에 여러 번 값이 바뀌어도
#  중첩 실행되지 않고 마지막 상태 기준으로 한 번만 다시 그려지게 됨)
func _request_preview_update() -> void:
	if preview_source_image == null:
		return
	if _preview_rendering:
		_preview_update_pending = true
		return
	_preview_rendering = true
	while true:
		_preview_update_pending = false
		var result := await _render_watermark_onto(preview_source_image)
		if result != null:
			preview.texture = ImageTexture.create_from_image(result)
		if not _preview_update_pending:
			break
	_preview_rendering = false


# -----------------------------
# 저장 (워터마크 렌더링 포함)
# -----------------------------
func _on_save_pressed() -> void:
	if loaded_image == null:
		status_label.text = "먼저 이미지를 불러오세요."
		return
	var suggested_name := loaded_path.get_file().get_basename() + "_watermark.png"
	save_dialog.current_file = suggested_name
	save_dialog.popup_centered_ratio(0.8)


func _on_save_file_selected(path: String) -> void:
	status_label.text = "워터마크 렌더링 중..."

	var result_img := await _render_watermarked_image()
	if result_img == null:
		status_label.text = "워터마크 렌더링에 실패했습니다."
		return

	var save_path := path
	var ext := save_path.get_extension().to_lower()

	var err: int
	if ext == "jpg" or ext == "jpeg":
		err = result_img.save_jpg(save_path, JPG_QUALITY)
	else:
		# png도 아니고 jpg/jpeg도 아니면 확장자를 안 붙인 경우이므로 png로 기본 저장
		if ext != "png":
			save_path += ".png"
		err = result_img.save_png(save_path)

	if err == OK:
		status_label.text = "저장 완료: %s" % save_path
	else:
		status_label.text = "저장 실패: %s" % error_string(err)


func _render_watermarked_image() -> Image:
	return await _render_watermark_onto(loaded_image)


# source_image에 현재 UI에 설정된 워터마크 옵션을 그대로 적용해서 반환한다.
# 저장(원본 해상도)과 미리보기(축소본) 양쪽에서 공용으로 사용됨.
func _render_watermark_onto(source_image: Image) -> Image:
	var w := source_image.get_width()
	var h := source_image.get_height()

	# 이미지 크기와 동일한 SubViewport를 만들어서
	# 그 안에 배경 이미지 + 텍스트를 겹쳐 그린 뒤 결과를 캡처한다.
	var sub := SubViewport.new()
	sub.size = Vector2i(w, h)
	sub.transparent_bg = false
	sub.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(sub)

	var bg := TextureRect.new()
	bg.texture = ImageTexture.create_from_image(source_image)
	bg.position = Vector2.ZERO
	bg.size = Vector2(w, h)
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	sub.add_child(bg)

	# 미리보기(축소본)와 저장본(원본)에 같은 절대 픽셀 크기를 쓰면
	# 이미지 크기에 따라 워터마크가 상대적으로 다르게 보임.
	# 그래서 원본(loaded_image) 대비 현재 렌더링 대상의 축소 비율을 구해서
	# 글자 크기 / 아웃라인 / 여백에 똑같이 적용한다.
	var scale_ratio := 1.0
	if loaded_image != null and loaded_image.get_width() > 0:
		scale_ratio = float(w) / float(loaded_image.get_width())

	var scaled_font_size := maxi(1, int(round(font_size_spin.value * scale_ratio)))
	var scaled_outline := maxi(1, int(round(OUTLINE_SIZE * scale_ratio)))
	var scaled_padding := CORNER_PADDING * scale_ratio

	var label := Label.new()
	label.text = watermark_edit.text

	# 한글 지원: 시스템에 설치된 한글 폰트를 우선순위대로 찾아서 사용.
	# (설치된 폰트가 하나도 없으면 Godot 기본 폰트로 대체되며,
	#  이 경우 한글이 깨져 보일 수 있음 -> 그럴 땐 res://fonts/ 에 별도
	#  ttf 파일을 넣고 FontFile로 불러와서 교체하면 됨)
	var font := SystemFont.new()
	font.font_names = PackedStringArray([
		"Malgun Gothic", "Apple SD Gothic Neo", "Noto Sans KR", "Noto Sans CJK KR"
	])
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", scaled_font_size)

	var wm_color := color_picker.color
	wm_color.a = opacity_slider.value
	label.add_theme_color_override("font_color", wm_color)

	# 어떤 배경 위에서도 잘 보이도록 검은색 아웃라인 추가
	label.add_theme_constant_override("outline_size", scaled_outline)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, wm_color.a))

	sub.add_child(label)

	# 텍스트 크기 계산 후 위치 배정
	await get_tree().process_frame
	var text_size := label.get_minimum_size()

	var pos := Vector2.ZERO
	match position_option.selected:
		0: pos = Vector2(scaled_padding, scaled_padding)                                   # 좌상단
		1: pos = Vector2(w - text_size.x - scaled_padding, scaled_padding)                 # 우상단
		2: pos = Vector2(scaled_padding, h - text_size.y - scaled_padding)                 # 좌하단
		3: pos = Vector2(w - text_size.x - scaled_padding, h - text_size.y - scaled_padding) # 우하단
		4: pos = (Vector2(w, h) - text_size) / 2.0                                          # 중앙
		5: pos = Vector2((w - text_size.x) / 2.0, h - text_size.y - scaled_padding)         # 중앙하단
	label.position = pos

	# SubViewport가 실제로 한 프레임 더 그려질 시간을 준 뒤 캡처
	await RenderingServer.frame_post_draw

	var result := sub.get_texture().get_image()
	sub.queue_free()
	return result
