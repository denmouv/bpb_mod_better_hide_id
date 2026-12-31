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
var settings_button
var native_transition = false
var settings_issue = ""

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
    filtering = _read_filter()
    # Legacy releases allowed both true. Native all-hide wins without changing it.
    if filtering and bpb_hide_all():
        if _persist_filter(false) == null:
            settings_issue = "旧设置同时开启；已优先全隐藏，但词库设置未能保存。"
            push_error("better_hide_id: cannot save legacy exclusive mode")
        filtering = false
    game.connect("switching_to_combat", self, "_sync")
    game.connect("menu_opened", self, "_bind_options")
    game.connect("menu_close", self, "_close")
    _bind_options()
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
        warning = "无法读取词库；启用词库过滤时暂时隐藏所有对手。请检查文件后重新保存。"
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


func _changed(pressed):
    if not active or native_transition:
        return
    # Native CheckButton owns the real settings write. React to its live value.
    if bpb_hide_all() == pressed:
        _native_changed()
    else:
        call_deferred("_native_changed")


func _native_changed():
    if not active or native_transition:
        return
    if bpb_hide_all() and filtering:
        if _persist_filter(false) != null:
            filtering = false
            settings_issue = ""
        else:
            settings_issue = "无法保存词库设置；已尝试撤销全隐藏切换。"
            # The explicit native transition started from filter-only mode.
            if not _set_native_all(false):
                filtering = false
                settings_issue = "无法回滚设置；安全起见保留原版全隐藏，请检查文件。"
            push_error("better_hide_id: cannot persist native exclusive mode")
    _restore_native_checkbox()
    _sync()


func _close():
    if is_instance_valid(popup):
        popup.hide()
    _sync()


func _bind_options():
    # 原版隐藏 ID 保留全部隐藏语义；这里只监听，不替换/隐藏原控件。
    var next_original = null
    var next_credits = null
    var options = game.options
    if active and is_instance_valid(options) and options.is_inside_tree():
        var sheet = options.get_node_or_null("Sheet")
        if is_instance_valid(sheet):
            var control = sheet.get_node_or_null("hide_names")
            if control is BaseButton:
                next_original = control
            next_credits = sheet.get_node_or_null("CreditsButton")
    if original != next_original:
        _remove_settings_button()
    if is_instance_valid(original) and original != next_original:
        if original.is_connected("toggled", self, "_changed"):
            original.disconnect("toggled", self, "_changed")
    original = next_original
    credits = next_credits
    if is_instance_valid(original) and not original.is_connected("toggled", self, "_changed"):
        original.connect("toggled", self, "_changed")
    _bind_settings_button()
    return is_instance_valid(original)


func _remove_settings_button():
    if is_instance_valid(settings_button):
        if settings_button.is_connected("pressed", self, "_open_settings"):
            settings_button.disconnect("pressed", self, "_open_settings")
        if settings_button.get_parent() != null:
            settings_button.get_parent().remove_child(settings_button)
        settings_button.queue_free()
    settings_button = null


func _bind_settings_button():
    if not active or not is_instance_valid(original) or not is_instance_valid(credits):
        _remove_settings_button()
        return
    if not is_instance_valid(settings_button):
        settings_button = Button.new()
        settings_button.name = "BetterHideIDSettings"
        settings_button.flat = credits.flat
        _font(settings_button, credits)
        for key in ["font_color", "font_color_pressed", "font_color_focus", "font_color_hover"]:
            settings_button.add_color_override(key, credits.get_color(key))
        for key in ["normal", "hover", "pressed", "focus", "disabled"]:
            settings_button.add_stylebox_override(key, credits.get_stylebox("focus"))
        settings_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
        settings_button.connect("pressed", self, "_open_settings")
        original.get_parent().add_child(settings_button)
    settings_button.text = "设置隐蔽词"
    settings_button.hint_tooltip = "打开更好的隐藏id设置"
    settings_button.rect_position = original.rect_position + Vector2(original.rect_size.x + 26, 0)
    settings_button.rect_size = Vector2(218, max(42, original.rect_size.y))
    settings_button.visible = original.visible


func _manager_ui():
    if not is_instance_valid(get_parent()):
        return null
    # Exact manager scene sibling from the original installer.
    return get_parent().get_node_or_null("Mod_bpb_market_manager/MarketUI")


func _manager_supports_pair(ui):
    return is_instance_valid(ui) and ui.has_method("open_mod_settings") and ui.has_method("supports_hiding_mode_transaction") and ui.supports_hiding_mode_transaction() == true


func _update_manager_hint():
    if is_instance_valid(settings_button):
        settings_button.text = "请更新 Mod 管理器"
        settings_button.hint_tooltip = "当前管理器不支持互斥设置的统一保存，请更新管理器后重试。"


func _legacy_notice(ui):
    # The original legacy Manager overwrites its notice inside _commit. Display
    # the upgrade explanation on that same page after its synchronous rollback.
    if not active or not is_instance_valid(ui) or ui != _manager_ui() or _manager_supports_pair(ui):
        return
    for property in ui.get_property_list():
        if property.name == "notice" and ui.has_method("_changed"):
            ui.set("notice", "请更新 Mod 管理器：旧版本不能安全保存互斥隐藏设置，本次未更改。")
            ui.call("_changed")
            return


func _legacy_per_key_blocked():
    var ui = _manager_ui()
    return is_instance_valid(ui) and not _manager_supports_pair(ui)


func _reject_legacy_write():
    _update_manager_hint()
    call_deferred("_legacy_notice", _manager_ui())
    push_warning("better_hide_id: update Mod Manager for exclusive settings; no change")
    return false


func _open_settings():
    if not active:
        return false
    var ui = _manager_ui()
    if _manager_supports_pair(ui):
        if ui.open_mod_settings("better_hide_id"):
            return true
        if is_instance_valid(settings_button):
            settings_button.text = "设置暂不可用"
            settings_button.hint_tooltip = "请保存或撤销 Mod 管理器的未生效更改后重试。"
    else:
        _update_manager_hint()
    return false


func bpb_filter_enabled():
    return filtering

func bpb_hide_all():
    return settings.getValStr("hide_names")

func bpb_settings_warning():
    return settings_issue


func _read_filter():
    var file = File.new()
    var path = OPTIONS if file.file_exists(OPTIONS) else OPTIONS + ".bak"
    if file.file_exists(path):
        var config = ConfigFile.new()
        if config.load(path) == OK:
            var value = config.get_value("id", "filter", true)
            if typeof(value) == TYPE_BOOL:
                return value
        settings_issue = "词库设置无法读取，未覆盖原文件。"
        push_error("better_hide_id: invalid settings, filter enabled")
    return true


func _persist_filter(value):
    # Prepare and verify a separate config, retain the exact prior bytes for rollback.
    var d = Directory.new()
    var file = File.new()
    var part = OPTIONS + ".part"
    var backup = OPTIONS + ".bak"
    if d.dir_exists(OPTIONS) or d.dir_exists(part) or d.dir_exists(backup):
        return null
    var config = ConfigFile.new()
    var had = d.file_exists(OPTIONS)
    var source = OPTIONS if had else backup
    if d.file_exists(source) and config.load(source) != OK:
        return null
    config.set_value("id", "filter", value)
    if config.save(part) != OK:
        return null
    var staged = ConfigFile.new()
    if staged.load(part) != OK or typeof(staged.get_value("id", "filter", null)) != TYPE_BOOL or staged.get_value("id", "filter") != value:
        return null
    var digest = file.get_sha256(part)
    if digest == "":
        return null
    if had:
        if d.file_exists(backup) and d.remove(backup) != OK:
            return null
        if d.rename(OPTIONS, backup) != OK:
            return null
    if d.rename(part, OPTIONS) != OK:
        if had and d.rename(backup, OPTIONS) != OK:
            settings_issue = "词库设置保存失败，原件保留在备份。"
        return null
    return {"had":had, "written":digest}


func _rollback_filter(token):
    var d = Directory.new()
    var file = File.new()
    var part = OPTIONS + ".part"
    var backup = OPTIONS + ".bak"
    if file.get_sha256(OPTIONS) != token.written:
        return false
    if not token.had:
        return d.remove(OPTIONS) == OK
    if d.file_exists(part) and d.remove(part) != OK:
        return false
    if not d.file_exists(backup) or d.rename(OPTIONS, part) != OK:
        return false
    if d.rename(backup, OPTIONS) != OK:
        d.rename(part, OPTIONS)
        return false
    d.remove(part)
    return true


func _restore_native_checkbox():
    # A refused native settings write must not leave its visual state stale.
    if is_instance_valid(original) and original.pressed != bpb_hide_all():
        var blocked = original.is_blocking_signals()
        original.set_block_signals(true)
        original.pressed = bpb_hide_all()
        original.set_block_signals(blocked)


func _set_native_all(value):
    if value == bpb_hide_all():
        _restore_native_checkbox()
        return true
    if not _bind_options():
        return false
    native_transition = true
    original.pressed = value
    native_transition = false
    var ok = bpb_hide_all() == value
    if not ok:
        _restore_native_checkbox()
    return ok


func bpb_set_hiding_mode(use_filter, hide_all):
    # One transaction, three allowed modes. Existing getters/setters use this too.
    if not active or typeof(use_filter) != TYPE_BOOL or typeof(hide_all) != TYPE_BOOL or (use_filter and hide_all):
        return false
    var before_filter = filtering
    var before_all = bpb_hide_all()
    if hide_all != before_all and not _bind_options():
        settings_issue = "原版隐藏 ID 控件不可用。"
        return false
    var token = null
    if use_filter != before_filter or settings_issue != "":
        token = _persist_filter(use_filter)
        if token == null:
            settings_issue = "无法保存词库设置，未应用更改。"
            return false
    if not _set_native_all(hide_all):
        var rolled = token == null or _rollback_filter(token)
        var restored = _set_native_all(before_all)
        filtering = before_filter if rolled else _read_filter()
        if bpb_hide_all():
            filtering = false
        settings_issue = "未能修改原版隐藏设置，已回滚。" if rolled and restored else "设置回滚失败，请检查当前设置和文件。"
        _sync()
        return false
    filtering = use_filter
    settings_issue = ""
    _sync()
    return true


func bpb_set_hide_all(value):
    if not active or typeof(value) != TYPE_BOOL:
        return false
    if _legacy_per_key_blocked():
        # Genuine old Manager rolls back each key independently. Reject changes;
        # its subsequent equal-value rollback is a no-op success, never a write.
        return true if value == bpb_hide_all() else _reject_legacy_write()
    return bpb_set_hiding_mode(false if value else filtering, value)


func bpb_set_filter_enabled(use_filter):
    if not active or typeof(use_filter) != TYPE_BOOL:
        return false
    if _legacy_per_key_blocked():
        return true if use_filter == filtering else _reject_legacy_write()
    return bpb_set_hiding_mode(use_filter, false if use_filter else bpb_hide_all())

func bpb_configure():
    _bind_options()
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
    for pair in [["switching_to_combat", "_sync"], ["menu_opened", "_bind_options"], ["menu_close", "_close"]]:
        game.disconnect(pair[0], self, pair[1])
    if is_instance_valid(masked) and masked == game.OPPONENT and not bpb_hide_all():
        masked.showCharacterName()
    if is_instance_valid(popup):
        popup.hide()
        popup.get_parent().queue_free()
    if is_instance_valid(original) and original.is_connected("toggled", self, "_changed"):
        original.disconnect("toggled", self, "_changed")
    _remove_settings_button()
    original = null
    credits = null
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
    var filter_state = "开启" if bpb_filter_enabled() else "关闭"
    var all_state = "开启（优先）" if bpb_hide_all() else "关闭"
    message.text = "词库过滤：%s · 原版全隐藏：%s\n词库包含 %d 个关键词。" % [filter_state, all_state, words.size()]
    message.text += "\n" + warning if warning else "\n编辑时会显示敏感词，请避开直播画面。"
    if settings_issue != "":
        message.text += "\n" + settings_issue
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
