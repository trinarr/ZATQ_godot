extends SceneTree

const GRAPH := preload("res://addons/story_graph/graph.gd")
const BUNDLE := preload("res://scripts/core/story_bundle.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func run() -> void:
	var quest: Node = root.get_node("Quest")
	quest.save_path = "user://startup.json"
	quest.tmp_path = "user://startup.tmp"
	quest.backup_path = "user://startup.bak"
	var names := GRAPH.scan_component_art()
	var index := GRAPH.encode_art_index(names)
	check(not names.is_empty() and GRAPH.decode_art_index(index) == names, "art index matches source")
	var paths := BUNDLE.sources()
	var fingerprint := BUNDLE.source_id(paths)
	var episodes := BUNDLE.compile_sources(paths)
	var bytes := BUNDLE.encode(episodes, fingerprint)
	check(episodes.size() == paths.size() and BUNDLE.decode(bytes, fingerprint, paths.size()) == episodes, "compiled graph round trip")
	check(BUNDLE.decode(bytes, "stale", paths.size()).is_empty(), "changed graphs rejected")
	check(BUNDLE.decode(bytes, fingerprint, paths.size() + 1).is_empty(), "missing episode rejected")
	var damaged := bytes.duplicate()
	damaged[0] = 0
	check(BUNDLE.decode(damaged, fingerprint, paths.size()).is_empty(), "unknown format rejected")
	damaged = bytes.slice(0, bytes.size() - 1)
	check(BUNDLE.decode(damaged, fingerprint, paths.size()).is_empty(), "truncation rejected")
	check(GRAPH.component_art_names == names, "runtime art lookup matches fresh scan")
	check(GRAPH.decode_art_index(index.left(-1)).is_empty(), "truncated art index rejected")
	check(GRAPH.decode_art_index("").is_empty(), "empty art index rejected")
	var expected := {}
	for filename: String in DirAccess.get_files_at("res://data/story_graphs"):
		if not filename.begins_with("episode") or not filename.ends_with(".json"): continue
		var graph := GRAPH.load_graph("res://data/story_graphs/" + filename)
		var number := int(graph.episode)
		var original := graph.duplicate(true)
		check(GRAPH.validate(graph).is_empty(), filename + " validation")
		expected.merge(GRAPH.compile(graph), true)
		check(graph == original, filename + " editor source unchanged")
		check(quest.episode_starts.get(number) == graph.start, filename + " start")
		check(quest.episode_defaults.get(number) == graph.get("variables", {}), filename + " defaults")
		original.erase("nodes")
		original.erase("edges")
		check(quest.episode_metadata.get(number) == original, filename + " compact metadata")
		quest.new_game(number)
		check(quest.current_id == graph.start, filename + " new game")
		quest.current_id = ""
		quest._load_save()
		check(quest.current_id == graph.start and quest.episode == number, filename + " resume")
	check(not expected.is_empty() and expected == quest.nodes, "all screens ready before save loading")
	for ending: int in [64, 67, 68]:
		quest.stats_for(3).last_ending = ending
		quest.new_game(4)
		var start: String = quest.episode_metadata[4].continuations[str(ending)]
		check(quest.current_id == start, "continuation after ending %d" % ending)
		quest.current_id = ""
		quest._load_save()
		check(quest.current_id == start and quest.episode == 4, "resume continuation %d" % ending)
	for path: String in [quest.save_path, quest.tmp_path, quest.backup_path]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
	print("Story startup: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
