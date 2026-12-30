extends SceneTree

var quest: Node
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func put(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()

func run() -> void:
	quest = root.get_node("Quest")
	quest.save_path = "user://recovery.json"
	quest.tmp_path = "user://recovery.tmp"
	quest.backup_path = "user://recovery.bak"
	quest.new_game(1)
	var snapshot: Dictionary = quest._snapshot()
	var first := JSON.stringify(snapshot)
	snapshot.current_id = "screams"
	var second := JSON.stringify(snapshot)
	snapshot.version = quest.VERSION + 1
	var future := JSON.stringify(snapshot)
	put(quest.save_path, first)
	put(quest.tmp_path, second)
	put(quest.backup_path, first)
	quest._load_save()
	check(quest.current_id == "wake", "valid main wins over tmp")
	put(quest.save_path, "{")
	quest._load_save()
	check(quest.current_id == "screams", "complete tmp wins over backup")
	check(FileAccess.get_file_as_string(quest.save_path) == second, "tmp promoted")
	check(FileAccess.get_file_as_string(quest.backup_path) == first, "backup retained")
	quest.current_id = "wake"
	quest._load_save()
	check(quest.current_id == "screams", "recovered progress survives restart")
	put(quest.save_path, "{")
	put(quest.tmp_path, "{}")
	quest._load_save()
	check(quest.current_id == "wake", "invalid tmp falls through to backup")
	check(quest.save_game(), "can save after recovery")
	var writes: int = quest.save_writes
	check(quest.save_game() and quest.save_writes == writes, "duplicate write avoided")
	var paths := [quest.save_path, quest.tmp_path, quest.backup_path]
	for newer: String in paths:
		for path: String in paths:
			put(path, future if path == newer else first)
		quest._load_save()
		check(not quest.recovery_message.is_empty(), "warn about newer file")
		quest.sound_enabled = not quest.sound_enabled
		check(not quest.save_game(), "block write with newer file")
		for path: String in paths:
			check(FileAccess.get_file_as_string(path) == (future if path == newer else first), "protected " + path)
	for path: String in paths:
		DirAccess.remove_absolute(path)
	print("Save recovery: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
