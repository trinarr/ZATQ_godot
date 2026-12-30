@tool
extends EditorExportPlugin


const GRAPH := preload("res://addons/story_graph/graph.gd")

const BUNDLE := preload("res://scripts/core/story_bundle.gd")

var _settings: Dictionary = {}

func _get_name() -> String:
	return "ZatqReleaseGuard"

func _export_story(names: Dictionary) -> void:
	# The editor may have cached an earlier revision of the component manifests.
	GRAPH.component_art_names = names
	GRAPH.components_loaded = true
	var paths := BUNDLE.sources()
	var fingerprint := BUNDLE.source_id(paths)
	var episodes := BUNDLE.compile_sources(paths)
	if paths.is_empty() or episodes.size() != paths.size() or FileAccess.file_exists(BUNDLE.PATH):
		push_error("Cannot export compiled story. Check graph validation and reserved bundle path.")
		return
	var bytes := BUNDLE.encode(episodes, fingerprint)
	if BUNDLE.decode(bytes, BUNDLE.source_id(paths), paths.size()) != episodes:
		push_error("Compiled story does not match the source graphs.")
		return
	add_file(BUNDLE.PATH, bytes, false)

func _export_begin(_features: PackedStringArray, is_debug: bool, _path: String, _flags: int) -> void:
	# Generate before the debug early return, without writing into res://.
	var names := GRAPH.scan_component_art()
	var index := GRAPH.encode_art_index(names)
	if names.is_empty() or GRAPH.decode_art_index(index) != names or FileAccess.file_exists(GRAPH.ART_INDEX):
		push_error("Cannot export story art index. Check component manifests and reserved index path.")
	else:
		add_file(GRAPH.ART_INDEX, index.to_utf8_buffer(), false)
		_export_story(names)
	if is_debug and not get_export_preset().get_exclude_filter().contains("addons/dev-console/*"): return
	for property: Dictionary in ProjectSettings.get_property_list():
		var key: String = property.name
		if key in ["autoload/DebugLogBridge", "autoload/DevConsole", "editor_plugins/enabled"] or key.begins_with("dev_console/"):
			_settings[key] = [ProjectSettings.get_setting(key), ProjectSettings.get_order(key)]
			ProjectSettings.clear(key)

func _export_end() -> void:
	for key: String in _settings:
		ProjectSettings.set_setting(key, _settings[key][0])
		ProjectSettings.set_order(key, _settings[key][1])
	_settings.clear()
