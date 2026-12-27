extends Node
# 更好的隐藏id · BPB 1.1.10
# 随主场景创建。只向当前对手调用原生显示方法，只在用户主动切换原版全局隐藏时调用原设置。
const BUILTIN = "res://mods/better_hide_id/default.txt"
const PERSONAL = "user://better_hide_id.txt"
const LIMIT = 65536
const OPTIONS = "user://better_hide_id.cfg"
var filtering = true
var active = true
var original
var original_visible
var switch

onready var game = get_node("/root/Game")
onready var settings = get_node("/root/Settings")
onready var util = get_node("/root/Util")
var words = []
var content = ""
var warning = ""
var masked = null
var credits
var shade
var popup
var message
var editor
var reveal
var reset
var save


func _ready():
    pause_mode = Node.PAUSE_MODE_PROCESS
    _load_words()
    var config = ConfigFile.new()
    if File.new().file_exists(OPTIONS):
        if config.load(OPTIONS) == OK:
            filtering = config.get_value("id", "filter", true)
        else:
            push_error("better_hide_id: invalid settings, filter enabled")
    game.connect("switching_to_combat", self, "_sync")
    game.connect("menu_opened", self, "_install_button")
    game.connect("menu_close", self, "_close")
    _install_button()
    _sync()


func _normalize(value):
    var cleaned = ""
    for i in value.length():
        var code = value.ord_at(i)
        if code >= 0xff01 and code <= 0xff5e:
            code -= 0xfee0
        if code <= 32 or code in [0xa0, 0x3000, 0xfeff, 0x200b, 0x200c, 0x200d, 0x2060]:
            continue
        if code in [45, 46, 95, 183, 0x3002]:
            continue
        cleaned += char(code)
    return cleaned.to_lower()


func _apply(text):
    content = text
    var unique = {}
    for line in text.split("\n", false):
        var word = _normalize(line)
        if word != "":
            unique[word] = true
    words = unique.keys()


func _read(path):
    var f = File.new()
    if f.open(path, File.READ) != OK:
        return null
    var text = null
    if f.get_len() <= LIMIT:
        var bytes = f.get_buffer(f.get_len())
        var decoded = bytes.get_string_from_utf8()
        if decoded.to_utf8().size() == bytes.size():
            text = decoded
    f.close()
    return text


func _load_words():
    var source = BUILTIN
    if File.new().file_exists(PERSONAL):
        source = PERSONAL
    var text = _read(source)
    if text == null:
        warning = "无法读取词库，暂时隐藏所有对手。请检查文件后重新保存。"
        push_error("better_hide_id: cannot read " + source)
        return
    _apply(text)


func _matches(player_name):
    var normalized = _normalize(player_name)
    for term in words:
        if term in normalized:
            return true
    return false


func _sync():
    if not active:
        return
    var opponent = game.OPPONENT
    if not is_instance_valid(opponent):
        masked = null
        return
    if settings.getValStr("hide_names"):
        # 全局隐藏由游戏管理，取消后再按当前词库判断。
        masked = null
        return
    if filtering and (warning != "" or _matches(opponent.characterName)):
        opponent.hideCharacterName()
        masked = opponent
    elif is_instance_valid(masked) and masked == opponent:
        # 只有取消了自己施加的隐藏时才恢复名字。
        opponent.showCharacterName()
        masked = null


func _changed(_pressed):
    # 原生 CheckButton 先完成设置写入与名称更新，同帧再判断。
    call_deferred("_sync")


func _close():
    if is_instance_valid(popup):
        popup.hide()
    _sync()


func _install_button():
    var options = game.options
    if not active or not is_instance_valid(options) or not options.is_inside_tree():
        return
    if is_instance_valid(switch):
        original.hide()
        return
    var sheet = options.get_node("Sheet")
    original = sheet.get_node("hide_names")
    original_visible = original.visible
    original.hide()
    original.connect("toggled", self, "_changed")
    credits = sheet.get_node("CreditsButton")
    switch = CheckBox.new()
    switch.name = "BetterHideID"
    switch.text = "根据词库隐藏ID"
    switch.rect_position = original.rect_position
    switch.rect_size = Vector2(432, original.rect_size.y)
    switch.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    switch.flat = true
    _font(switch, credits)
    for key in ["checked", "unchecked"]:
        switch.add_icon_override(key, original.get_icon(key))
    for key in ["font_color", "font_color_pressed", "font_color_focus", "font_color_hover", "font_color_hover_pressed"]:
        switch.add_color_override(key, original.get_color(key))
    for key in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
        switch.add_stylebox_override(key, credits.get_stylebox("focus"))
    switch.pressed = filtering
    switch.connect("toggled", self, "bpb_set_filter_enabled")
    sheet.add_child(switch)

func bpb_filter_enabled():
    return filtering

func bpb_hide_all():
    return settings.getValStr("hide_names")

func bpb_set_hide_all(value):
    # 仅响应管理器中明确标为原版的用户操作，复用 CheckButton._toggled。
    if not active or not is_instance_valid(original):
        return false
    if value != bpb_hide_all():
        original.pressed = value
        _sync()
    return bpb_hide_all() == value

func bpb_set_filter_enabled(use_filter):
    var config = ConfigFile.new()
    config.set_value("id", "filter", use_filter)
    var ok = config.save(OPTIONS) == OK
    if ok:
        filtering = use_filter
        _sync()
    else:
        push_error("better_hide_id: cannot save settings")
    if is_instance_valid(switch):
        switch.set_block_signals(true)
        switch.pressed = filtering
        switch.set_block_signals(false)
    return ok

func bpb_configure():
    _install_button()
    if active and is_instance_valid(credits):
        _open()
        return true
    return false

func bpb_can_unload():
    return true

func bpb_unload():
    if not active:
        return true
    active = false
    for pair in [["switching_to_combat", "_sync"], ["menu_opened", "_install_button"], ["menu_close", "_close"]]:
        game.disconnect(pair[0], self, pair[1])
    if is_instance_valid(masked) and masked == game.OPPONENT and not bpb_hide_all():
        masked.showCharacterName()
    if is_instance_valid(popup):
        popup.hide()
        popup.get_parent().queue_free()
    if is_instance_valid(original):
        original.disconnect("toggled", self, "_changed")
        original.visible = original_visible
    if is_instance_valid(switch):
        switch.disconnect("toggled", self, "bpb_set_filter_enabled")
        switch.get_parent().remove_child(switch)
        switch.queue_free()
    return true


func _font(control, source):
    # 复用当前设置页的动态字体及描边，复制后只改本插件的中文字体数据。
    var font = source.get_font("font").duplicate()
    if font.font_data != util.chineseFont1:
        font.font_data = util.chineseFont1
    control.add_font_override("font", font)


func _button(parent, caption, method):
    var button = Button.new()
    _font(button, credits)
    button.flat = credits.flat
    for state in ["normal", "hover", "pressed", "focus", "disabled"]:
        button.add_stylebox_override(state, credits.get_stylebox("focus"))
    for key in ["font_color", "font_color_hover", "font_color_pressed", "font_color_focus"]:
        button.add_color_override(key, credits.get_color(key))
    button.text = caption
    button.mouse_default_cursor_shape = credits.mouse_default_cursor_shape
    button.rect_min_size = Vector2(135, 48)
    button.connect("pressed", self, method)
    parent.add_child(button)
    return button


func _label(parent, text, source):
    var label = Label.new()
    _font(label, source)
    label.add_color_override("font_color", credits.get_color("font_color"))
    label.text = text
    label.align = Label.ALIGN_CENTER
    label.valign = Label.VALIGN_CENTER
    parent.add_child(label)
    return label


func _paper(content_margin):
    # 仅取游戏当前版本的九宫格和关闭图标，不接入原版限时提示的对象池或定时器。
    var native = load("res://Interface/PopupMessage.tscn").instance()
    var paper = native.get_node("Label/Sheet").duplicate(0)
    popup.add_child(paper)
    paper.show_behind_parent = false
    paper.mouse_filter = Control.MOUSE_FILTER_IGNORE
    paper.set_anchors_and_margins_preset(Control.PRESET_WIDE)
    # Godot 按兄弟节点的逆序命中鼠标。关闭按钮必须在全窗内容容器之后加入。
    popup.add_child(content_margin)
    var close = native.get_node("CloseButton").duplicate(0)
    popup.add_child(close)
    close.set_anchors_and_margins_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_KEEP_SIZE)
    close.rect_position += Vector2(-44, 44)
    close.add_stylebox_override("focus", credits.get_stylebox("focus"))
    close.connect("pressed", self, "_cancel")
    native.free()


func _create_editor():
    var overlay = CanvasLayer.new()
    overlay.layer = 99
    add_child(overlay)
    shade = ColorRect.new()
    shade.color = game.options.get_node("ColorRect").color
    shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
    overlay.add_child(shade)
    shade.set_anchors_and_margins_preset(Control.PRESET_WIDE)
    popup = Popup.new()
    popup.popup_exclusive = true
    popup.connect("popup_hide", shade, "hide")
    overlay.add_child(popup)
    var sheet = game.options.get_node("Sheet")
    var margin = MarginContainer.new()
    _paper(margin)
    margin.set_anchors_and_margins_preset(Control.PRESET_WIDE)
    for side in ["left", "right", "top", "bottom"]:
        margin.add_constant_override("margin_" + side, 68 if side in ["left", "right"] else 54)
    var box = VBoxContainer.new()
    margin.add_child(box)
    box.add_constant_override("separation", 10)
    _label(box, "对手 ID 词库", sheet.get_node("Header"))
    var divider = TextureRect.new()
    divider.texture = sheet.get_node("Divider1").texture
    divider.expand = true
    divider.rect_min_size = Vector2(318, 3)
    divider.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
    box.add_child(divider)
    message = _label(box, "", credits)
    message.size_flags_vertical = Control.SIZE_EXPAND_FILL
    message.autowrap = true
    editor = TextEdit.new()
    _font(editor, credits)
    editor.theme = load("res://Interface/ScrollbarTheme.tres")
    for state in ["normal", "focus", "read_only"]:
        editor.add_stylebox_override(state, credits.get_stylebox("focus"))
    editor.add_color_override("font_color", credits.get_color("font_color"))
    editor.add_color_override("caret_color", credits.get_color("font_color_hover"))
    editor.add_color_override("selection_color", Color(0.3, 0.16, 0.07, 0.45))
    editor.rect_min_size = Vector2(0, 420)
    box.add_child(editor)
    var row = HBoxContainer.new()
    row.alignment = BoxContainer.ALIGN_CENTER
    row.add_constant_override("separation", 38)
    box.add_child(row)
    reveal = _button(row, "显示并编辑", "_reveal")
    reset = _button(row, "填入默认词库", "_reset")
    _button(row, "取消", "_cancel")
    save = _button(row, "保存", "_save")


func _open():
    if not is_instance_valid(popup):
        _create_editor()
    editor.hide()
    editor.text = ""
    reveal.show()
    reset.hide()
    save.hide()
    message.text = warning if warning else "已启用 %d 个关键词。\n编辑时会显示敏感词，请避开直播画面。" % words.size()
    shade.show()
    popup.popup_centered(Vector2(700, 360))


func _reveal():
    reveal.hide()
    editor.show()
    reset.show()
    save.show()
    editor.text = content
    message.text = "每行一个词，保存后立即生效。清空后仅使用游戏的隐藏设置。"
    popup.rect_size = Vector2(940, 760)
    popup.rect_position = (get_viewport().get_visible_rect().size - popup.rect_size) / 2
    editor.grab_focus()


func _reset():
    var text = _read(BUILTIN)
    if text == null:
        message.text = "无法读取内置词库，请检查安装。"
        return
    editor.text = text
    message.text = "已填入默认词库。点击保存后生效。"


func _cancel():
    popup.hide()


func _save():
    var draft = editor.text
    if draft.to_utf8().size() > LIMIT:
        message.text = "超过 64 KiB，未保存。请删减后重试。"
        return
    var temp = PERSONAL + ".tmp"
    var f = File.new()
    if f.open(temp, File.WRITE) != OK:
        message.text = "无法创建文件，未保存。请检查游戏数据目录。"
        return
    f.store_string(draft)
    f.close()
    if _read(temp) != draft or Directory.new().rename(temp, PERSONAL) != OK:
        message.text = "写入失败，未应用。请检查可用空间和文件权限。"
        return
    _apply(draft)
    warning = ""
    _sync()
    popup.hide()
