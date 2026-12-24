extends Control


@export var MAX_THUMBNAILS := Vector2i(10, 10) ## For responsive layout of thumbnails
var cache_path: String = OS.get_user_data_dir() + "/cache"
var files_path: String = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS) + "/padoru"
var config_sav: String = files_path+"/settings.json"
var push_log_output := true
var allow_animation := true
var sync_no_motions := true
var is_hovered_meta := false

var settings_values := {
	"push_log_output": push_log_output,
	"allow_animation": allow_animation,
	"sync_no_motions": sync_no_motions
}

const LIMIT := 24

@onready var site_option: OptionButton = %SiteOption
@onready var rating_option: OptionButton = %RatingOption
@onready var tags_edit: LineEdit = %TagsEdit
@onready var search_button: Button = %SearchButton
@onready var prev_button: Button = %PrevButton
@onready var next_button: Button = %NextButton
@onready var page_label: Label = %PageLabel
@onready var status_label: Label = %StatusLabel
@onready var tiles: HFlowContainer = %Tiles
@onready var scroll: ScrollContainer = %Scroll
@onready var http: HTTPRequest = %HTTPRequest
@onready var image_http: HTTPRequest = %ImageHTTPRequest
@onready var preview_window: Window = %PreviewWindow
@onready var preview_texture: TextureRect = %PreviewTexture
@onready var preview_meta: RichTextLabel = %PreviewMeta

@onready var logs_text: RichTextLabel = %LogsText
@onready var version: RichTextLabel = %Version
@onready var tooltip: RichTextLabel = %Tooltip
@onready var metadata_tooltip: RichTextLabel = %MetadataTooltip
@onready var sections: TabContainer = %Sections
@onready var tabs: Array = get_tree().get_nodes_in_group("Tabs")

@onready var logs_toggle: CheckButton = %LogsToggle
@onready var animation_toggle: CheckButton = %AnimationToggle
@onready var reduced_motions_toggle: CheckButton = %ReducedMotionsToggle
@onready var reduced_motions_info: RichTextLabel = %Info

var page := 0
var last_posts: Array = []
var pending_textures: Dictionary = {} # HTTPRequest id -> TextureRect
var preview_queue: Array = []
var fetching_preview := false
var current_full_url := ""

@onready var empty_bg: StyleBoxEmpty = preload("res://Resources/Themes/EmptyBG.tres")
@onready var bounce_fx: RichTextEffect = Bounce.new()
@onready var roll_fx: RichTextEffect = Roll.new()


func _ready() -> void:
	_init_directory(files_path)
	_init_directory(cache_path)

	site_option.clear()
	site_option.add_item("Safebooru (SFW)", BooruClient.Site.SAFEBOORU)
	site_option.add_item("Gelbooru", BooruClient.Site.GELBOORU)
	site_option.add_item("Danbooru", BooruClient.Site.DANBOORU)
	site_option.add_item("Rule34", BooruClient.Site.RULE34)
	site_option.select(0)

	rating_option.clear()
	rating_option.add_item("safe", 0)
	rating_option.add_item("questionable", 1)
	rating_option.add_item("explicit", 2)
	rating_option.add_item("any", 3)
	rating_option.select(0)

	tags_edit.text = "cat_ears 1girl"
	tags_edit.text_submitted.connect(func(_t): _search(true))
	search_button.pressed.connect(func(): _search(true))
	prev_button.pressed.connect(_prev_page)
	next_button.pressed.connect(_next_page)
	site_option.item_selected.connect(_on_site_changed)
	tiles.resized.connect(_on_window_resize)
	http.request_completed.connect(_on_search_completed)
	image_http.request_completed.connect(_on_image_completed)
	preview_window.close_requested.connect(func(): preview_window.hide())

	version.meta_clicked.connect(func(meta: Variant): OS.shell_open(meta))
	logs_text.meta_clicked.connect(func(meta: Variant): OS.shell_open(meta))
	logs_text.meta_hover_started.connect(func(meta: Variant): _on_meta_hover_entered(meta, logs_text))
	logs_text.meta_hover_ended.connect(func(meta: Variant): _on_meta_hover_exited(meta))
	logs_text.child_entered_tree.connect(func(popup: PopupPanel): _remove_default_tooltip(popup, logs_text))
	version.meta_hover_started.connect(func(meta: Variant): _on_meta_hover_entered(meta, version))
	version.meta_hover_ended.connect(func(meta: Variant): _on_meta_hover_exited(meta))
	version.child_entered_tree.connect(func(popup: PopupPanel): _remove_default_tooltip(popup, version))
	sections.tab_hovered.connect(func(tab): _on_tab_hovered(tab, sections))

	logs_toggle.toggled.connect(func(toggled_on: bool): _on_setting_toggled(toggled_on, logs_toggle))
	animation_toggle.toggled.connect(func(toggled_on: bool): _on_setting_toggled(toggled_on, animation_toggle))
	reduced_motions_toggle.toggled.connect(func(toggled_on: bool): _on_setting_toggled(toggled_on, reduced_motions_toggle))

	reduced_motions_info.meta_hover_started.connect(func(meta: Variant): _on_meta_hover_entered(meta, reduced_motions_info))
	reduced_motions_info.meta_hover_ended.connect(func(meta: Variant): _on_meta_hover_exited(meta))
	reduced_motions_info.child_entered_tree.connect(func(popup: PopupPanel): _remove_default_tooltip(popup, reduced_motions_info))

	_set_busy(false)
	status_label.text = "Pick a site, enter tags, then Search."

	_set_tabs()
	_init_settings()


func _process(_delta: float) -> void:
	if is_hovered_meta == true:
		var mouse_position: Vector2 = get_global_mouse_position()
		var tooltip_offset := Vector2(16, 12)
		var right_margin := 60 # Margin/limits from right
		tooltip.position = mouse_position + tooltip_offset
		tooltip.position.x = clampf(tooltip.position.x, 0.0, size.x - tooltip_offset.x - tooltip.size.x)
		tooltip.position.y = clampf(tooltip.position.y, 0.0, size.y + tooltip_offset.y - tooltip.size.y)

		metadata_tooltip.position = mouse_position + tooltip_offset
		metadata_tooltip.position.x = clampf(metadata_tooltip.position.x, 0.0, size.x - tooltip_offset.x - metadata_tooltip.size.x - right_margin)
		metadata_tooltip.position.y = clampf(metadata_tooltip.position.y, 0.0, size.y + tooltip_offset.y - metadata_tooltip.size.y)


#region App Settings
func _init_settings() -> void:
	logs_text.install_effect(bounce_fx)
	logs_text.install_effect(roll_fx)

	if DisplayServer.accessibility_should_reduce_animation() == 1:
		sync_no_motions = true
		settings_values["sync_no_motions"] = sync_no_motions
	else:
		sync_no_motions = false
		settings_values["sync_no_motions"] = sync_no_motions
	reduced_motions_toggle.button_pressed = sync_no_motions

	save_settings(settings_values)
	settings_values = load_settings(config_sav)

	if sync_no_motions == true:
		settings_values["allow_animation"] = false
	else:
		settings_values["allow_animation"] = allow_animation

	save_settings(settings_values)
	settings_values = load_settings(config_sav)

	push_log_output = settings_values["push_log_output"]
	logs_toggle.button_pressed = push_log_output

	save_settings(settings_values)
	settings_values = load_settings(config_sav)

	allow_animation = settings_values["allow_animation"]
	animation_toggle.shortcut_feedback = settings_values["allow_animation"]
	animation_toggle.shortcut_in_tooltip = settings_values["allow_animation"]
	animation_toggle.button_pressed = settings_values["allow_animation"]
	bounce_fx._set("animated", settings_values["allow_animation"])
	roll_fx._set("animated", settings_values["allow_animation"])

	if settings_values["allow_animation"] == true:
		animation_toggle.button_mask = 1
		animation_toggle.focus_mode = Control.FOCUS_ALL
		animation_toggle.mouse_filter = Control.MOUSE_FILTER_STOP
		animation_toggle.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	else:
		animation_toggle.button_mask = 0
		animation_toggle.focus_mode = Control.FOCUS_NONE
		animation_toggle.mouse_filter = Control.MOUSE_FILTER_IGNORE
		animation_toggle.mouse_default_cursor_shape = Control.CURSOR_ARROW


## Saves a Dictionary of settings values into a file.
## [param save_data] are settings values to save.
func save_settings(save_data: Dictionary) -> void:
	var file := FileAccess.open(config_sav, FileAccess.WRITE)
	var json_text = JSON.stringify(save_data, "\t")
	if file:
		file.store_string(json_text)
		file.close()


## Loads a save file of settings values.
## [param save_file] is the path of the file to load the settings values from.
func load_settings(save_file: String) -> Dictionary:
	var data := {}
	if FileAccess.file_exists(save_file):
		var file = FileAccess.open(save_file, FileAccess.READ)
		if file:
			var json_text = file.get_as_text()
			if not JSON.parse_string(json_text) == settings_values:
				save_settings(settings_values)
			else:
				data = JSON.parse_string(json_text)
			file.close()
	return data
#endregion

#region Data Request
func _on_site_changed(idx: int) -> void:
	var site: BooruClient.Site = site_option.get_item_id(idx) as BooruClient.Site
	if site == BooruClient.Site.SAFEBOORU:
		rating_option.select(0)
	elif site == BooruClient.Site.RULE34:
		rating_option.select(2)


func _current_site() -> BooruClient.Site:
	return site_option.get_item_id(site_option.selected) as BooruClient.Site


func _current_rating() -> String:
	return rating_option.get_item_text(rating_option.selected)


func _search(reset_page: bool) -> void:
	if reset_page:
		page = 0
	_clear_grid()
	_set_busy(true)

	status_label.text = "Searching..."
	var url := BooruClient.build_url(_current_site(), tags_edit.text, page, LIMIT, _current_rating())
	if push_log_output == true:
		format_output_prints(
			"{icon}Requesting {url}{dots}",
			{ "icon": "", "url": url, "dots": "[wave]...[/wave]" },
			{ "icon": " [roll][b][i] )[/i][/b][/roll]  ", "url": url, "dots": "[bounce]...[/bounce]" })

	var error: Error = http.request(url, PackedStringArray(["User-Agent: BooruGodot/1.0"]))
	if error != OK:
		_set_busy(false)
		status_label.text = "Failed to start request (%s). %s" % [
			error, find_key(get_native_enum_dict("@GlobalScope", "Error"), error)]

		if push_log_output == true:
			format_output_prints(
				"[color={color}][b]❌ request() failed. Error: %s, %s[/b][/color]\n" % [
				error, find_key(get_native_enum_dict("@GlobalScope", "Error"), error)],
				{ "color": "red" }, { "color": "crimson" })
	else:
		if push_log_output == true:
			format_output_prints("[color={color}][b]✓ request() run successfully.[/b][/color] [url href='{url}' tooltip='Open JSON on browser']{url}[/url]\n",
			{ "color": "green", "url": url }, { "color": "forest_green", "url": url })


func _prev_page() -> void:
	if page > 0:
		page -= 1
		_search(false)


func _next_page() -> void:
	page += 1
	_search(false)


func _on_search_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	_set_busy(false)

	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		status_label.text = "Request failed (%s / HTTP %s)." % [
			find_key(get_native_enum_dict("HTTPRequest", "Result"), result), find_key(get_native_enum_dict("HTTPClient", "ResponseCode"), response_code)]

		if push_log_output == true:
			format_output_prints(
				"[color={color}][b]❌ _search() failed. Result: %s, Response code: %s[/b][/color]\n" % [
				find_key(get_native_enum_dict("HTTPRequest", "Result"), result), find_key(get_native_enum_dict("HTTPClient", "ResponseCode"), response_code)],
				{ "color": "red" }, { "color": "crimson" })
		return

	last_posts = BooruClient.parse_posts(_current_site(), body)
	page_label.text = "Page %d" % (page + 1)

	if last_posts.is_empty():
		status_label.text = "No posts. Try different tags or another page."
		if push_log_output == true:
			format_output_prints(
				"[color={color}][b]❌ _search() got no posts. Check valid tags available. Result: %s, Response code: %s[/b][/color]\n" % [
				find_key(get_native_enum_dict("HTTPRequest", "Result"), result), find_key(get_native_enum_dict("HTTPClient", "ResponseCode"), response_code)],
				{ "color": "red" }, { "color": "crimson" })
		return
	else:
		if push_log_output == true:
			format_output_prints("[color={color}][b]✓ _search() run successfully.[/b][/color] Result: %s, Response code: %s\n" % [
				find_key(get_native_enum_dict("HTTPRequest", "Result"), result),
				find_key(get_native_enum_dict("HTTPClient", "ResponseCode"), response_code)],
			{ "color": "green" }, { "color": "forest_green" })

	status_label.text = "Loaded %d posts." % last_posts.size()
	_populate_grid(last_posts)


func _clear_grid() -> void:
	preview_queue.clear()
	fetching_preview = false
	for child in tiles.get_children():
		child.queue_free()


func _populate_grid(posts: Array) -> void:
	for post in posts:
		var built: Dictionary = _make_cell(post)
		tiles.add_child(built["cell"])
		preview_queue.append({"url": post["preview"], "rect": built["thumb"]})
	_pump_preview_queue()


func _make_cell(post: Dictionary) -> Dictionary:
	var center := Vector2(0.5, 0.5)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(180, 220)
	panel.pivot_offset_ratio = center
	panel.mouse_entered.connect(_on_thumbnail_hovered.bind(panel))
	panel.mouse_exited.connect(_on_thumbnail_unhover.bind(panel))

	var meta_source_text: String = post["source"] if not post["source"].is_empty() else "No sources found."
	var metadata_tooltip_text: String = """[b]Tags:[/b] {tags}

	[b]id:[/b] {id}
	[b]rating:[/b] {rating}

	[b]source:[/b] {source}""".format({
		"tags": post["tags"],
		"id": post["id"],
		"rating": post["rating"],
		"source": meta_source_text,
	})

	panel.set_meta("metadata_tooltip", metadata_tooltip_text)

	print("THIS POST: ", JSON.stringify(post, "\t"))

	var v := VBoxContainer.new()
	v.name = "Box"
	v.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(v)

	var thumb := TextureRect.new()
	thumb.name = "Thumb"
	thumb.custom_minimum_size = Vector2(170, 170)
	thumb.pivot_offset_ratio = center
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	thumb.mouse_filter = Control.MOUSE_FILTER_PASS
	thumb.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_open_preview(post)
	)
	v.add_child(thumb)

	var caption := RichTextLabel.new()
	caption.text = "#%s  %s" % [post.get("id", "?"), str(post.get("rating", ""))]
	caption.fit_content = true
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.pivot_offset_ratio = center
	caption.mouse_filter = Control.MOUSE_FILTER_PASS
	caption.scroll_active = false
	caption.scroll_following = false
	caption.add_theme_stylebox_override("normal", empty_bg)
	v.add_child(caption)

	return { "cell": panel, "thumb": thumb }


func _on_thumbnail_hovered(thumbnail: PanelContainer) -> void:
	is_hovered_meta = true
	metadata_tooltip.size = Vector2.ZERO
	metadata_tooltip.scale = Vector2.ZERO

	var title: RichTextLabel = thumbnail.get_node("Box").get_child(1)
	var thumb: TextureRect = thumbnail.get_node("Box").get_child(0)

	if allow_animation == true:
		var tween_image_modulate: Tween = create_tween()
		var tween_image_scale: Tween = create_tween()
		var tween_title_position: Tween = create_tween()
		tween_image_modulate.tween_property(thumb, "self_modulate", Color(1.125, 1.125, 1.125, 1.0), 0.15).set_ease(Tween.EASE_IN_OUT)
		tween_image_scale.tween_property(thumb, "scale", Vector2(1.125, 1.125), 0.25).set_ease(Tween.EASE_IN)
		tween_title_position.tween_property(title, "offset_bottom", 0, 0.15).set_ease(Tween.EASE_IN)
	else:
		thumb.self_modulate = Color(1.125, 1.125, 1.125, 1.0)
		thumb.scale = Vector2(1.125, 1.125)
		title.offset_bottom = 0

	metadata_tooltip.show()

	if allow_animation == true:
		var tooltip_tween: Tween = create_tween()
		tooltip_tween.tween_property(metadata_tooltip, "scale", Vector2.ONE, 0.15).set_trans(Tween.TRANS_BOUNCE)
	else:
		metadata_tooltip.scale = Vector2.ONE

	metadata_tooltip.text = thumbnail.get_meta("metadata_tooltip", "")


func _on_thumbnail_unhover(thumbnail: PanelContainer) -> void:
	var title: RichTextLabel = thumbnail.get_node("Box").get_child(1)
	var thumb: TextureRect = thumbnail.get_node("Box").get_child(0)

	if allow_animation == true:
		var tween_image_modulate: Tween = create_tween()
		var tween_image_scale: Tween = create_tween()
		var tween_title_position: Tween = create_tween()
		tween_image_modulate.tween_property(thumb, "self_modulate", Color(1.0, 1.0, 1.0, 1.0), 0.15).set_ease(Tween.EASE_OUT_IN)
		tween_image_scale.tween_property(thumb, "scale", Vector2(1.0, 1.0), 0.25).set_ease(Tween.EASE_OUT)
		tween_title_position.tween_property(title, "offset_bottom", 60, 0.15).set_ease(Tween.EASE_OUT)
	else:
		thumb.self_modulate = Color(1.0, 1.0, 1.0, 1.0)
		thumb.scale = Vector2(1.0, 1.0)
		title.offset_bottom = 60

	is_hovered_meta = false
	metadata_tooltip.text = ""

	if allow_animation == true:
		var tooltip_tween: Tween = create_tween()
		tooltip_tween.tween_property(metadata_tooltip, "scale", Vector2.ZERO, 0.15).set_trans(Tween.TRANS_BOUNCE)
		await tooltip_tween.loop_finished
	else:
		metadata_tooltip.scale = Vector2.ZERO

	metadata_tooltip.hide()
	metadata_tooltip.size = Vector2.ZERO
	metadata_tooltip.position = Vector2(0, -32)


func _pump_preview_queue() -> void:
	if fetching_preview or preview_queue.is_empty():
		return
	fetching_preview = true
	var job: Dictionary = preview_queue.pop_front()
	image_http.set_meta("target", job["rect"])
	image_http.set_meta("kind", "thumb")

	if push_log_output == true:
		format_output_prints(
			"{icon}Requesting {url}{dots}",
			{ "icon": "", "url": job["url"], "dots": "[wave]...[/wave]" },
			{ "icon": " [roll][b][i] )[/i][/b][/roll]  ", "url": job["url"], "dots": "[bounce]...[/bounce]" })

	var error: Error = image_http.request(job["url"], PackedStringArray(["User-Agent: BooruGodot/1.0"]))
	if error != OK:
		fetching_preview = false
		_pump_preview_queue()
		if push_log_output == true:
			format_output_prints(
				"[color={color}][b]❌ _pump_preview_queue() failed. Error: %s, %s[/b][/color]\n" % [
				error, find_key(get_native_enum_dict("@GlobalScope", "Error"), error)], { "color": "red" }, { "color": "crimson" })
	else:
		if push_log_output == true:
			format_output_prints("[color={color}][b]✓ _pump_preview_queue() run successfully.[/b][/color] [url href='{url}' tooltip='View image on browser']{url}[/url]\n",
			{ "color": "green", "url": job["url"] }, { "color": "forest_green", "url": job["url"] })


func _on_image_completed(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var kind := str(image_http.get_meta("kind", "thumb"))
	if kind == "full":
		if result == HTTPRequest.RESULT_SUCCESS and response_code == 200:
			var texture := _image_to_texture(body)
			if texture:
				preview_texture.texture = texture
		fetching_preview = false
		_pump_preview_queue()
		return

	var target = image_http.get_meta("target", null)
	if result == HTTPRequest.RESULT_SUCCESS and response_code == 200 and target is TextureRect and is_instance_valid(target):
		var texture := _image_to_texture(body)
		if texture:
			target.texture = texture
	fetching_preview = false
	_pump_preview_queue()
#endregion

#region Misc
func _image_to_texture(body: PackedByteArray) -> Texture2D:
	if body.size() < 12:
		return null
	var img := Image.new()
	var error: Error = FAILED
	# Detect format so Godot does not print "Not a PNG file" for JPEGs.
	if body[0] == 0xFF and body[1] == 0xD8:
		error = img.load_jpg_from_buffer(body)
	elif body[0] == 0x89 and body[1] == 0x50 and body[2] == 0x4E and body[3] == 0x47:
		error = img.load_png_from_buffer(body)
	elif body[0] == 0x52 and body[1] == 0x49 and body[2] == 0x46 and body[3] == 0x46:
		error = img.load_webp_from_buffer(body)
	else:
		error = img.load_jpg_from_buffer(body)
		if error != OK:
			error = img.load_webp_from_buffer(body)
		if error != OK:
			error = img.load_png_from_buffer(body)
	if error != OK or img.is_empty():
		return null
	return ImageTexture.create_from_image(img)


func _open_preview(post: Dictionary) -> void:
	preview_meta.text = "%s  #%s  rating:%s\n%s\n%s" % [
		post.get("site", ""),
		post.get("id", ""),
		post.get("rating", ""),
		post.get("full", ""),
		str(post.get("tags", "")).left(400),
	]
	preview_window.show()

	current_full_url = str(post.get("full", ""))
	if current_full_url == "":
		return

	# Reuse image HTTP after current thumb finishes; insert full at front.
	preview_queue.push_front({"url": current_full_url, "rect": preview_texture, "full": true})
	# If idle, start immediately as full.
	if not fetching_preview:
		fetching_preview = true
		var job: Dictionary = preview_queue.pop_front()
		image_http.set_meta("target", job.get("rect"))
		image_http.set_meta("kind", "full" if job.get("full", false) else "thumb")
		image_http.request(job["url"], PackedStringArray(["User-Agent: BooruGodot/1.0"]))


func _set_busy(busy: bool) -> void:
	search_button.disabled = busy
	prev_button.disabled = busy or page == 0
	next_button.disabled = busy
	tags_edit.editable = not busy
#endregion

#region Project Setup
## Initializes the directory for images.
## [param path] is the directory path to save and load images from.
func _init_directory(path: String = "") -> void:
	if not DirAccess.dir_exists_absolute(path):
		DirAccess.make_dir_absolute(path)


func _on_window_resize() -> void:
	if not tiles.get_children().is_empty():
		for thumbnail in tiles.get_children():
			thumbnail.custom_minimum_size = Vector2(
			(scroll.size.x / MAX_THUMBNAILS.x) - 10, (scroll.size.y / MAX_THUMBNAILS.y) - 10)

#region Custom Tooltip
## Sets TabContainer's tab buttons' cursor
func _set_tabs() -> void:
	for tab: TabContainer in tabs:
		var tabbar: TabBar = tab.get_tab_bar()
		tabbar.mouse_default_cursor_shape = Control.CursorShape.CURSOR_POINTING_HAND
		tabbar.mouse_exited.connect(_on_tab_unhovered)
		tabbar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN

		for i in tab.get_child_count():
			tab.set_tab_metadata(i, tab.get_child(i).get_meta("tooltip_text"))


func _on_tab_hovered(tab: int, source: TabContainer) -> void:
	is_hovered_meta = true
	tooltip.size = Vector2.ZERO
	tooltip.show()

	if allow_animation == true:
		tooltip.scale = Vector2.ZERO
		var tween: Tween = create_tween()
		tween.tween_property(tooltip, "scale", Vector2.ONE, 0.15).set_trans(Tween.TRANS_BOUNCE)
	else:
		tooltip.scale = Vector2.ONE

	tooltip.text = source.get_tab_metadata(tab)


func _on_tab_unhovered() -> void:
	is_hovered_meta = false

	if allow_animation == true:
		var tween: Tween = create_tween()
		tween.tween_property(tooltip, "scale", Vector2.ZERO, 0.15).set_trans(Tween.TRANS_BOUNCE)
		await tween.finished
	else:
		tooltip.scale = Vector2.ZERO

	tooltip.hide()
	tooltip.text = ""
	tooltip.size = Vector2.ZERO
	tooltip.position = Vector2(0, -32)


## Reusable signal callable for any RichTextLabel with metadata.
## [param meta] is any object which will be executed by OS.shell_open().
## [param source] is the node which has this meta.
func _on_meta_hover_entered(_meta: Variant, source: RichTextLabel) -> void:
	is_hovered_meta = true
	tooltip.size = Vector2.ZERO
	tooltip.show()

	tooltip.scale = Vector2.ZERO
	var tween: Tween = create_tween()
	tween.tween_property(tooltip, "scale", Vector2.ONE, 0.15).set_trans(Tween.TRANS_BOUNCE)

	tooltip.text = source.get_tooltip(source.get_local_mouse_position())


## The reverse of _on_meta_hover_entered() where it detects mouse exit.
## [param meta] is any object which will be executed by OS.shell_open().
## [param source] is the node which has this meta.
func _on_meta_hover_exited(_meta: Variant) -> void:
	is_hovered_meta = false
	tooltip.text = ""

	var tween: Tween = create_tween()
	tween.tween_property(tooltip, "scale", Vector2.ZERO, 0.15).set_trans(Tween.TRANS_BOUNCE)
	await tween.loop_finished

	tooltip.hide()
	tooltip.size = Vector2.ZERO
	tooltip.scale = Vector2.ZERO
	tooltip.position = Vector2(0, -32)


func _remove_default_tooltip(node: Node, source: Node) -> void:
	# Remove default tooltip to display custom tooltip only
	if node is PopupPanel and not source == null:
		node.queue_free()
#endregion

#region User Settings
func _on_setting_toggled(toggled_on: bool, source: BaseButton) -> void:
	match source.name:
		"LogsToggle":
			push_log_output = toggled_on
			settings_values["push_log_output"] = push_log_output
			save_settings(settings_values)

		"AnimationToggle":
			allow_animation = toggled_on
			settings_values["allow_animation"] = allow_animation
			bounce_fx._set("animated", allow_animation)
			roll_fx._set("animated", allow_animation)
			save_settings(settings_values)

#endregion
#endregion

#region Debug Logs
## Formats the string outputs for the Godot console and Logs' RichTextLabel.
## The 2 array of args are used for separate functions: print_rich() and push_logs().
## [param godot_console_args] is an array which string in the Godot console would format from i.e. %s will substituted with any values.
## [param logst_text_args] is an array which string in the Logs would format from i.e. %s will be substituted with any values.
func format_output_prints(string: String, godot_console_args: Dictionary, logs_text_args: Dictionary) -> void:
	if godot_console_args.is_empty() or logs_text_args.is_empty():
		print_rich(string)
		push_logs(string)
	else:
		print_rich(string.format(godot_console_args))
		push_logs(string.format(logs_text_args))


## Pushes terminal outputs on Logs section.
func push_logs(text: String) -> void:
	if not Engine.is_editor_hint() or not OS.is_debug_build():
		logs_text.text += text+"\n"
#endregion

#region Native Enum to String
## Get the key String from a Dictionary.
## [param dictionary] Is the Dictionary to get keys from.
## [param value] Is the value of the key in this Dictionary.
func find_key(dictionary: Dictionary, value: int) -> String:
	for key in dictionary.keys():
		if dictionary.get(key) == value:
			return key
	return ""


## Get the enum from a native class as Dictionary.
## [param cls] Is the native class where to get the enum from.
## [param enum_name] Is the name of the enum from this native class.
func get_native_enum_dict(cls: StringName, enum_name: StringName) -> Dictionary:
	var result = {}
	if not ClassDB.class_has_enum(cls, enum_name):
		print("Class %s does not have %s" % [cls, enum_name])
		return result
	var keys = ClassDB.class_get_enum_constants(cls, enum_name)
	for key in keys:
		result.set(key, ClassDB.class_get_integer_constant(cls, key))
	return result
#endregion
