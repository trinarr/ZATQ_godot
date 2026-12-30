@tool
extends RefCounted
# Canonical graph -> existing runtime screen records. IDs are stable save anchors.
const SCENE_TYPES := ["scene", "dialogue", "code", "qte"]
# A pass owns its index. The editor can mutate the original edges between calls.
static func _indexed(graph: Dictionary) -> Dictionary:
 var view := graph.duplicate()
 var outgoing := {}
 var routed := {}
 for edge: Dictionary in graph.get("edges", []):
  var source: String = edge.get("from", "")
  if not outgoing.has(source): outgoing[source] = []
  outgoing[source].append(edge)
  var port: String = edge.get("port", "")
  if port == "pickup" or port.begins_with("route:"): routed[edge.get("to", "")] = true
 view._outgoing = outgoing
 view._routed = routed
 return view

static func _edges_from(graph: Dictionary, id: String) -> Array:
 if graph.has("_outgoing"): return graph._outgoing.get(id, [])
 return graph.get("edges", [])

static func target(graph: Dictionary, id: String, port: String) -> String:
 for edge: Dictionary in _edges_from(graph, id):
  if edge.get("from") == id and edge.get("port") == port: return edge.get("to", "")
 return ""
static func ports(graph: Dictionary, id: String, prefix: String) -> Array:
 var result: Array = []
 for edge: Dictionary in _edges_from(graph, id):
  if edge.get("from") == id and str(edge.get("port", "")).begins_with(prefix): result.append(edge.port)
 result.sort_custom(func(a, b): return int(a.get_slice(":", 1)) < int(b.get_slice(":", 1)))
 return result
static func payload(graph: Dictionary, id: String) -> Dictionary:
 return graph.get("nodes", {}).get(id, {}).get("data", {}).duplicate(true)
static func compile(graph: Dictionary) -> Dictionary:
 graph = _indexed(graph)
 var output: Dictionary = {}
 for id: String in graph.get("nodes", {}):
  var record: Dictionary = graph.nodes[id]
  if record.type not in SCENE_TYPES: continue
  var data: Dictionary = payload(graph, id)
  if record.type != "scene": data.kind = "activity_" + record.type
  data.episode = graph.get("episode", 1)
  # Retain legacy omission of episode=1 for exact migration comparison.
  if record.type == "scene" and int(graph.get("episode",1)) == 1: data.erase("episode")
  data.choices = []
  var entry := target(graph, id, "entry")
  if not entry.is_empty():
   data.set = payload(graph, entry).get("set", {})
   if not payload(graph,entry).get("add",{}).is_empty():data.add = payload(graph,entry).add
  var gate := target(graph, id, "pickup")
  if not gate.is_empty(): data.pickup_if = {"when":payload(graph, gate).get("when", {}), "next":target(graph, gate, "true")}
  var variants := ports(graph, id, "variant:")
  if not variants.is_empty():
   data.variants = []
   for port: String in variants:
    var v := payload(graph, target(graph, id, port))
    var patch: Dictionary = v.get("patch", {}).duplicate(true)
    patch.when = v.get("when", {})
    data.variants.append(patch)
  var back := target(graph, id, "back")
  if not back.is_empty(): data.back = back
  for port: String in ports(graph, id, "choice:"):
   var choice_id := target(graph, id, port)
   var choice := payload(graph, choice_id)
   for route: String in ["next", "with_keys", "by_car"]:
    var t := target(graph, choice_id, route)
    if not t.is_empty(): choice[route] = t
   var action := target(graph, choice_id, "effects")
   if not action.is_empty(): choice.merge(payload(graph, action), true)
   var requires := target(graph, choice_id, "requires")
   if not requires.is_empty():
    var requirement := payload(graph, requires)
    if not requirement.get("when", {}).is_empty(): choice.requires = requirement.when
    if requirement.get("unless_keys", false): choice.unless_keys = true
   var routes := ports(graph, choice_id, "route:")
   if not routes.is_empty():
    choice.next_cases = []
    for r: String in routes:
     var cid := target(graph, choice_id, r)
     choice.next_cases.append({"when":payload(graph, cid).get("when", {}), "next":target(graph, cid, "true")})
   data.choices.append(choice)
  output[id] = data
 return output
const ART_INDEX := "res://data/story_art_index.idx"
static var component_art_names: Dictionary = {}
static var components_loaded: bool = false

# Export and source-mode validation use the same set of manifests.
static func scan_component_art() -> Dictionary:
 var names := {}
 for filename: String in DirAccess.get_files_at("res://data"):
  if filename != "ui_components.json" and not (filename.begins_with("episode") and (filename.ends_with("_components.json") or filename.ends_with("_animations.json"))): continue
  if filename.ends_with("_text_animations.json") or filename.ends_with("_ui_animations.json"): continue
  var path: String = "res://data/" + filename
  var parts: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
  if parts is Dictionary: parts = parts.get("art", parts)
  if not parts is Dictionary:
   push_error("Invalid component manifest: " + path)
   return {}
  for key: String in parts: names[key] = true
 return names

static func encode_art_index(names: Dictionary) -> String:
 var keys := names.keys()
 keys.sort()
 var body := JSON.stringify(keys)
 return body.sha256_text() + "\n" + body

static func decode_art_index(text: String) -> Dictionary:
 var data := text.split("\n", true, 1)
 if data.size() != 2 or data[0] != data[1].sha256_text(): return {}
 var json := JSON.new()
 if json.parse(data[1]) != OK or not json.data is Array: return {}
 var names := {}
 for key: Variant in json.data:
  if not key is String or key.is_empty() or names.has(key): return {}
  names[key] = true
 return names

static func has_art(name: String) -> bool:
 if not components_loaded:
  if not Engine.is_editor_hint() and FileAccess.file_exists(ART_INDEX):
   component_art_names = decode_art_index(FileAccess.get_file_as_string(ART_INDEX))
   if component_art_names.is_empty(): push_warning("Invalid story art index, scanning manifests")
  if component_art_names.is_empty(): component_art_names = scan_component_art()
  components_loaded = true
 return component_art_names.has(name)

static func validate(graph: Dictionary) -> PackedStringArray:
 var errors := PackedStringArray()
 if graph.get("version") != 1 or not graph.get("nodes") is Dictionary or not graph.get("edges") is Array:
  errors.append("Неверный формат графа")
  return errors
 graph = _indexed(graph)
 var ids: Dictionary = graph.nodes
 var occupied := {}
 for edge: Dictionary in graph.edges:
  var a: String = edge.get("from", "")
  var b: String = edge.get("to", "")
  if not ids.has(a) or not ids.has(b):
   errors.append("Оборванная связь: " + a + " → " + b)
   continue
  var port: String = edge.get("port", "")
  var key := a + "|" + port
  if occupied.has(key): errors.append("Два перехода из одного выхода: " + key)
  occupied[key] = true
  var expected := ""
  if port.begins_with("choice:"): expected = "choice"
  elif port in ["entry", "effects"]: expected = "action"
  elif port in ["requires", "pickup"] or port.begins_with("route:") or port.begins_with("variant:"): expected = "condition"
  elif port in ["next", "true", "back", "with_keys", "by_car"]: expected = "screen"
  if expected == "screen" and ids[b].type not in SCENE_TYPES: errors.append("Выход должен вести в сцену: " + key)
  elif expected not in ["", "screen"] and ids[b].type != expected: errors.append("Неверный тип блока: " + key)
  elif expected == "": errors.append("Неизвестный выход: " + key)
 var start: String = graph.get("start", "")
 if not ids.has(start) or ids.get(start, {}).get("type", "") not in SCENE_TYPES: errors.append("Не задана начальная сцена")
 for id: String in ids:
  var node: Dictionary = ids[id]
  if node.get("type", "") not in SCENE_TYPES + ["choice", "action", "condition"]:
   errors.append("Неизвестный тип: " + id)
  if not node.get("data") is Dictionary: errors.append("Неверные данные: " + id)
  if node.get("type") == "choice" and node.data.get("action", "") != "channel" and target(graph,id,"next").is_empty(): errors.append("Нет перехода после ответа: " + id)
  if node.get("type") == "condition" and not node.data.has("patch"):
   if graph._routed.has(id) and target(graph,id,"true").is_empty(): errors.append("Нет условного перехода: " + id)
 for id: String in ids:
  var record: Dictionary = ids[id]
  if record.type not in SCENE_TYPES: continue
  var data: Dictionary = record.data
  if data.get("kind", "") == "object_inspection":
   var origin: String = str(data.get("inspection_origin", ""))
   if not ids.has(origin) or ids[origin].type != "scene": errors.append("Укажите исходную сцену осмотра: " + id)
   if not str(data.get("inspection_region", "")).is_valid_identifier(): errors.append("Укажите обводку предмета осмотра: " + id)
   if str(data.get("text", "")).strip_edges().is_empty(): errors.append("Укажите текст осмотра: " + id)
   if data.has("narrative_flag"): errors.append("Осмотр предмета закрывается ответом, без переменной первого описания: " + id)
   if ports(graph,id,"choice:").size() != 1: errors.append("Осмотру нужен один ответ для закрытия: " + id)
  if data.has("narrative_flag"):
   if record.type != "scene" or data.get("kind", "story") in ["city_pickup", "city_death", "city_ending", "city_cutscene"]:
    errors.append("Описание перед взаимодействием задаётся обычной сцене или сцене выбора: " + id)
   var narrative_flag: Variant = data.narrative_flag
   if not narrative_flag is String or not str(narrative_flag).is_valid_identifier():
    errors.append("Укажите имя сюжетной переменной описания: " + id)
   elif not graph.get("variables", {}).get(narrative_flag) is bool:
    errors.append("Переменная описания должна быть объявлена как true/false в параметрах эпизода: " + id)
   if not data.get("text", "") is String or str(data.get("text", "")).strip_edges().is_empty():
    errors.append("Укажите нарративный текст сцены: " + id)
  if record.type in ["code","qte"]:
   var outcomes := ports(graph,id,"choice:")
   var expected_outcomes: int = 3 if record.type=="qte" and data.get("qte_mode","")=="branch" else 2
   if outcomes.size()!=expected_outcomes: errors.append("Активности нужны %d результата: %s" % [expected_outcomes,id])
   for port: String in outcomes:
    if not target(graph,target(graph,id,port),"requires").is_empty():errors.append("Результат активности не должен скрываться: "+id)
  if record.type=="qte" and (float(data.get("seconds",0))<=0 or int(data.get("taps",0))<=0):errors.append("Укажите время и число нажатий: "+id)
  if record.type=="code" and int(data.get("attempts",0))<=0:errors.append("Укажите число попыток: "+id)
  if record.type=="qte":
   var range_data: Array = data.get("taps_range",[])
   if not range_data.is_empty() and (range_data.size()!=2 or int(range_data[0])<1 or int(range_data[1])<int(range_data[0])):errors.append("Неверный диапазон нажатий: "+id)
   var previous_end: float = 0.0
   for window: Dictionary in data.get("target_windows",[]):
    if float(window.get("start",-1))<previous_end or float(window.get("end",0))<=float(window.get("start",0)) or float(window.get("end",0))>float(data.get("seconds",0)) or window.get("rect",[]).size()!=4:errors.append("Неверное окно QTE: "+id)
    previous_end=float(window.get("end",0))
   for frame: String in data.get("animation_frames",[]):
    if not has_art(frame) and not ResourceLoader.exists("res://assets/flash_ui/"+frame+".png"):errors.append("Не найден кадр: "+id+" / "+frame)
  for key: String in ["art","art_on_foot","controls_art","decision_art","background_art"]:
   var art: String = data.get(key,"")
   if art.is_empty():continue
   var extension: String = data.get("art_extension","png") if key in ["art","art_on_foot"] else ("png" if key=="background_art" else "png")
   if not has_art(art) and not ResourceLoader.exists("res://assets/flash_ui/"+art+"."+extension):errors.append("Не найдено изображение: "+id+" / "+art)
  var sound: String = data.get("sound","")
  if not sound.is_empty() and not ResourceLoader.exists("res://assets/audio/"+sound+".mp3"):errors.append("Не найден звук: "+id+" / "+sound)
 # Prevent recursive pickup redirects, which would recurse inside Quest._enter().
 for id: String in ids:
  var seen := {}
  var cursor := id
  while not cursor.is_empty():
   if seen.has(cursor):
    errors.append("Цикл автоматического получения предмета: " + id)
    break
   seen[cursor] = true
   var gate := target(graph,cursor,"pickup")
   cursor = target(graph,gate,"true") if not gate.is_empty() else ""
 return errors
static func load_graph(path: String) -> Dictionary:
 var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
 return value if value is Dictionary else {}
static func save_graph(path: String, graph: Dictionary) -> Error:
 var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
 if file == null: return FileAccess.get_open_error()
 file.store_string(JSON.stringify(graph, "\t", false, true) + "\n")
 file.flush()
 file.close()
 if FileAccess.file_exists(path):
  var error := DirAccess.copy_absolute(path, path + ".bak")
  if error != OK: return error
 return DirAccess.rename_absolute(path + ".tmp", path)
