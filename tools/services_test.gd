extends SceneTree

class Bridge:
	extends RefCounted
	var configured := 0
	var consent := false
	var collecting := false
	var visible := false
	var cancelled := ""
	var events := []
	var shows := []
	func configure(_age, value, _logging):
		configured += 1
		consent = value
	func setUserConsent(value): consent = value
	func loadInterstitialForRequest(_id, _unit): pass
	func cancelInterstitialLoad(_id): pass
	func loadRewardedVideoForRequest(_id, _unit): pass
	func cancelRewardedVideoLoad(id): cancelled = id
	func showFullscreenAdForRequest(id, _format, _timeout, _grace):
		shows.append(id)
		return true
	func pollFullscreenAdForRequest(_id): return ""
	func loadBanner(_unit, _top, _width, _height): pass
	func getBannerWidth(): return 320
	func getBannerHeight(): return 50
	func showBanner(): visible = true
	func hideBanner(): visible = false
	func removeBanner(): visible = false
	func setCollectionEnabled(value): collecting = value
	func logEvent(event, fields): events.append([event, fields])

var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ", label)

func run() -> void:
	var config := preload("res://addons/GodotAndroidYandexAds/store_config.gd")
	var units := {"banner_id": "test"}
	check(not config.include_sdk(false, [], units), "no store")
	check(not config.include_sdk(false, ["rustore", "google_play"], units), "ambiguous store")
	check(not config.include_sdk(false, ["rustore"], {}), "empty profile")
	check(config.include_sdk(false, ["google_play"], units), "configured banner")
	check(config.include_sdk(true, [], {}) and config.include_sdk(false, ["dev"], {}), "demo SDK")
	var bridge := Bridge.new()
	var ads := preload("res://addons/GodotAndroidYandexAds/yandex_ads.gd").new()
	root.add_child(ads)
	ads._native = bridge
	ads._connect_native_signals()
	var ui: Control = load("res://scenes/Main.tscn").instantiate()
	var service: Node = ui.services
	service.ads = ads
	service.analytics = bridge
	service.settings_path = "user://services-test-%d.cfg" % Time.get_ticks_usec()
	var path: String = service.settings_path
	root.add_child(ui)
	await process_frame
	check(not ui.texture_prefetch.is_processing(), "idle prefetch does not poll")
	ads.show_banner()
	service.track("episode_started", {"episode": 1})
	check(not ads._banner_wanted and bridge.configured == 0 and bridge.events.is_empty(), "default off")
	ui._show_help()
	ui.menu_opening.seek_frame(ui.menu_opening.offsets.size()-1)
	ui._show_privacy()
	check(ui.overlay.choice_buttons.size() == 3, "independent options")
	ui.overlay.choice_buttons[0].pressed.emit()
	check(bridge.configured == 1 and bridge.consent and not bridge.collecting, "ads only")
	check(service.update_preferences(false, false), "revoke before ready")
	ads._on_sdk_initialized()
	check(not ads._rewarded_loading and not ads._interstitial_loading, "late init")
	check(service.update_preferences(true, true) and bridge.collecting, "enable again")
	var old := ads._rewarded_load_id
	check(old != "" and ads._interstitial_load_id != "", "warm both")
	ads.show_banner()
	ads.hide_banner()
	ads._on_banner_loaded()
	check(not bridge.visible, "hidden during loading")
	ads.show_banner()
	check(bridge.visible, "reuse banner")
	ads._on_interstitial_loaded_for_load("stale")
	check(not ads._interstitial_loaded, "stale interstitial")
	ads._on_interstitial_loaded_for_load(ads._interstitial_load_id)
	check(ads._interstitial_loaded, "valid interstitial")
	check(ads.show_rewarded_video("cancel", &"continue_story"), "queue")
	check(ads.cancel_pending_rewarded_request("cancel"), "cancel")
	ads._rewarded_load_deadline_ms = 0
	ads._tick_rewarded_recovery()
	check(bridge.cancelled == old, "timeout")
	ads._rewarded_retry_deadline_ms = 0
	ads._tick_rewarded_recovery()
	check(ads._rewarded_loading and old != ads._rewarded_load_id, "retry")
	ads._on_rewarded_loaded_for_load(old)
	check(not ads._rewarded_loaded, "late load")
	ads._on_rewarded_loaded_for_load(ads._rewarded_load_id)
	await process_frame
	check(bridge.shows.is_empty(), "no automatic show")
	var rewards := []
	ads.rewarded_for_request.connect(func(id, _currency, _amount): rewards.append(id))
	check(ads.show_rewarded_video("watch", &"continue_story"), "explicit show")
	ads._on_rewarded_closed_for_request("watch")
	for id in ["unknown", "watch", "watch"]:
		ads._on_rewarded_for_request(id, "coin", 1)
	check(rewards == ["watch"], "one late reward")
	bridge.events.clear()
	service.track("unknown", {})
	ads.ad_impression_received.emit("private", "rewarded", "continue_story")
	check(bridge.events == [["ad_viewed", {"ad_format": "rewarded", "placement": "continue_story"}]], "filter")
	var restored := preload("res://scripts/services/game_services.gd").new()
	restored.ads = ads
	restored.analytics = bridge
	restored.settings_path = path
	root.add_child(restored)
	check(restored.statistics and restored.advertising, "restore")
	restored.free()
	service.settings_path = path + "/invalid"
	check(not service.update_preferences(false, false) and not bridge.collecting and not bridge.consent, "failed revoke")
	check(not service.update_preferences(true, true) and not service.statistics and not service.advertising, "failed opt-in")
	service.settings_path = path
	check(service.update_preferences(false, false), "retry save")
	await process_frame
	check(not bridge.visible and not ads._rewarded_loading and not ads._interstitial_loading, "revoked")
	ui.free()
	ads.free()
	DirAccess.remove_absolute(path)
	await create_timer(0.3).timeout
	print("Services: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
