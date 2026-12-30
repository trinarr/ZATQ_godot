extends Node

const SETTINGS := "user://services-v1.cfg"
const EVENTS := ["episode_started", "episode_resumed", "episode_finished", "ad_load_result",
	"ad_offer_clicked", "ad_show_result", "ad_closed", "ad_viewed"]
const FIELDS := ["episode", "outcome", "placement", "ad_format", "status", "wait_ms"]

var settings_path := SETTINGS
var ads: Node
var analytics: Object
var advertising := false
var statistics := false

func _ready() -> void:
	if ads == null: ads = get_node("/root/YandexAdsService")
	if analytics == null and Engine.has_singleton("ZatqFirebase"):
		analytics = Engine.get_singleton("ZatqFirebase")
	ads.analytics_event.connect(track)
	ads.ad_impression_received.connect(_impression)
	get_node("/root/Quest").episode_finished.connect(_finished)
	var preferences := ConfigFile.new()
	if not FileAccess.file_exists(settings_path + ".tmp") and preferences.load(settings_path) == OK:
		var allow_ads: Variant = preferences.get_value("privacy", "ads", false)
		var allow_stats: Variant = preferences.get_value("privacy", "analytics", false)
		_apply(allow_ads is bool and allow_ads, allow_stats is bool and allow_stats)

func ads_available() -> bool:
	return ads.is_native_available() and ads.has_configured_units()

func analytics_available() -> bool:
	return is_instance_valid(analytics)

func update_preferences(allow_ads: bool, allow_stats: bool) -> bool:
	var preferences := ConfigFile.new()
	preferences.set_value("privacy", "ads", allow_ads)
	preferences.set_value("privacy", "analytics", allow_stats)
	var temp := settings_path + ".tmp"
	if preferences.save(temp) != OK or DirAccess.rename_absolute(temp, settings_path) != OK:
		# A failed write cannot enable either service. Honour revocation immediately.
		_apply(advertising and allow_ads, statistics and allow_stats)
		return false
	_apply(allow_ads, allow_stats)
	return true

func _apply(allow_ads: bool, allow_stats: bool) -> void:
	var collect := allow_stats and analytics_available()
	if collect != statistics:
		statistics = collect
		if analytics_available(): analytics.setCollectionEnabled(collect)
	var enable := allow_ads and ads_available()
	if enable != advertising:
		advertising = enable
		if enable: ads.initialize_after_consent(true)
		else: ads.set_user_consent(false)

func track(event: String, parameters: Dictionary) -> void:
	if not statistics or not analytics_available() or event not in EVENTS: return
	var clean := {}
	for key: String in FIELDS:
		var value: Variant = parameters.get(key)
		if value is int or value is String: clean[key] = value
	analytics.logEvent(event, clean)

func _finished(episode: int, alive: bool) -> void:
	track("episode_finished", {"episode": episode, "outcome": "survived" if alive else "died"})

func _impression(_raw: String, format: String, placement: String) -> void:
	track("ad_viewed", {"ad_format": format, "placement": placement})
