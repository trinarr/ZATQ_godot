@tool
extends RefCounted

const GRAPH := preload("res://addons/story_graph/graph.gd")
const DIRECTORY := "res://data/story_graphs/"
const PATH := "res://data/story_compiled.bin"
# Bump when compiled screen semantics change. This is separate from the save version.
const FORMAT := "ZATQ1"

static func sources() -> PackedStringArray:
	var paths := PackedStringArray()
	for filename: String in DirAccess.get_files_at(DIRECTORY):
		if filename.begins_with("episode") and filename.ends_with(".json"):
			paths.append(DIRECTORY + filename)
	paths.sort()
	return paths

static func compile_sources(paths: PackedStringArray) -> Array[Dictionary]:
	var episodes: Array[Dictionary] = []
	for path: String in paths:
		var graph := GRAPH.load_graph(path)
		var errors := GRAPH.validate(graph)
		if not errors.is_empty():
			push_error("Invalid story graph: " + path + "\n" + "\n".join(errors))
			continue
		var screens := GRAPH.compile(graph)
		graph.erase("nodes")
		graph.erase("edges")
		episodes.append({"metadata": graph, "screens": screens})
	return episodes

static func source_id(paths: PackedStringArray) -> String:
	var entries := PackedStringArray()
	for path: String in paths:
		var digest := FileAccess.get_sha256(path)
		if digest.is_empty(): return ""
		entries.append(path.get_file() + ":" + digest)
	return "\n".join(entries).sha256_text()

static func _checksum(bytes: PackedByteArray) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(bytes)
	return context.finish().hex_encode()

static func encode(episodes: Array[Dictionary], fingerprint: String) -> PackedByteArray:
	var payload := var_to_bytes(episodes)
	var header := FORMAT + ":" + fingerprint + ":" + _checksum(payload) + "\n"
	var result := header.to_utf8_buffer()
	result.append_array(payload)
	return result

static func decode(bytes: PackedByteArray, fingerprint: String, count: int) -> Array[Dictionary]:
	var end := bytes.find(10)
	if end < 0 or end >= bytes.size() - 1 or fingerprint.is_empty() or count < 1: return []
	var payload := bytes.slice(end + 1)
	var expected := FORMAT + ":" + fingerprint + ":" + _checksum(payload)
	if bytes.slice(0, end) != expected.to_utf8_buffer(): return []
	# Object deserialization is deliberately disabled.
	var value: Variant = bytes_to_var(payload)
	if not value is Array or value.size() != count: return []
	var episodes: Array[Dictionary] = []
	var seen := {}
	for bundle: Variant in value:
		if not bundle is Dictionary or not bundle.get("metadata") is Dictionary or not bundle.get("screens") is Dictionary: return []
		var metadata: Dictionary = bundle.metadata
		if not metadata.get("episode") is float and not metadata.get("episode") is int: return []
		var number := int(metadata.episode)
		if seen.has(number) or not bundle.screens.has(metadata.get("start")): return []
		seen[number] = true
		episodes.append(bundle)
	return episodes

static func prepare() -> Array[Dictionary]:
	var paths := sources()
	if not Engine.is_editor_hint() and FileAccess.file_exists(PATH):
		var episodes := decode(FileAccess.get_file_as_bytes(PATH), source_id(paths), paths.size())
		if not episodes.is_empty(): return episodes
		push_warning("Incompatible story bundle, compiling source graphs")
	return compile_sources(paths)
