extends RefCounted

# Local diagnostics only. Use monotonic time and never include user or asset data.
static var enabled: bool = (OS.is_debug_build() or OS.has_feature("dev")) and (
	OS.get_environment("ZATQ_PROFILE") == "1" or "--zatq-profile" in OS.get_cmdline_user_args())

static func mark() -> int:
	return Time.get_ticks_usec() if enabled else 0

static func report(phase: String, start: int, fields: Dictionary = {}) -> void:
	if not enabled: return
	var now := Time.get_ticks_usec()
	fields["phase"] = phase
	fields["elapsed_us"] = now - start
	fields["ticks_us"] = now
	print("[ZATQ.Perf] ", JSON.stringify(fields))
