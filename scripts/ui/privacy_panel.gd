extends "res://scripts/ui/shared/player_dialog.gd"

signal close_requested
signal save_error

func open(services: Node) -> void:
	var options: Array[String] = []
	var choices: Array = []
	var descriptions := PackedStringArray()
	if services.ads_available():
		options.append("ads")
		choices.append({"text": "@loc:ui.privacy.ads_off" if services.advertising else "@loc:ui.privacy.ads_on"})
		descriptions.append(LOC.text("@loc:ui.privacy.ads"))
	if services.analytics_available():
		options.append("analytics")
		choices.append({"text": "@loc:ui.privacy.stats_off" if services.statistics else "@loc:ui.privacy.stats_on"})
		descriptions.append(LOC.text("@loc:ui.privacy.stats"))
	choices.append({"text": "@loc:ui.privacy.back"})
	configure({"style": "confirmation", "text": "\n\n".join(descriptions), "font_size": 22,
		"fit_body": true, "shade_alpha": 0.75}, choices)
	choice_selected.connect(func(index: int):
		if not is_inside_tree() or is_queued_for_deletion(): return
		if index == options.size():
			close_requested.emit()
			return
		var ad_option: bool = options[index] == "ads"
		var saved: bool = services.update_preferences(
			not services.advertising if ad_option else services.advertising,
			services.statistics if ad_option else not services.statistics)
		for i: int in options.size():
			var label: String
			if options[i] == "ads":
				label = "@loc:ui.privacy.ads_off" if services.advertising else "@loc:ui.privacy.ads_on"
			else:
				label = "@loc:ui.privacy.stats_off" if services.statistics else "@loc:ui.privacy.stats_on"
			choice_buttons[i].caption_key = label
			choice_buttons[i].tooltip_text = LOC.text(label)
		if not saved: save_error.emit())
