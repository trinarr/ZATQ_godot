extends Node
# Only nearby scene assets; never preload whole episodes into GPU memory.
const METRICS := preload("res://scripts/core/runtime_metrics.gd")
var batch_start := 0
var loaded := 0
var failed := 0
var peak_pending := 0
const MAX_CACHED := 12
const MAX_PENDING := 4
const MAX_BYTES := 16 * 1024 * 1024
var retained_bytes := 0
var retained: Dictionary = {}
var pending: Array[String] = []
func _ready() -> void:set_process(not pending.is_empty())
func request(paths: Array[String]) -> void:
 # Dummy rendering has no GPU uploads and cannot initialize textures on workers.
 if DisplayServer.get_name()=="headless":return
 if METRICS.enabled and pending.is_empty():
  batch_start=METRICS.mark()
  loaded=0
  failed=0
  peak_pending=0
 for path: String in paths:
  if retained.has(path) or path in pending or pending.size()>=MAX_PENDING:continue
  if ResourceLoader.exists(path) and ResourceLoader.load_threaded_request(path)==OK:
   pending.append(path)
  elif METRICS.enabled:failed+=1
 if METRICS.enabled:
  peak_pending=maxi(peak_pending,pending.size())
  if pending.is_empty() and failed>0:_report_batch()
 set_process(not pending.is_empty())
func _process(_delta: float) -> void:
 # Collect one completed resource per frame, without waiting for worker threads.
 for path: String in pending:
  var status: int=ResourceLoader.load_threaded_get_status(path)
  if status==ResourceLoader.THREAD_LOAD_LOADED:
   var resource: Resource=ResourceLoader.load_threaded_get(path)
   pending.erase(path)
   if METRICS.enabled:loaded+=1
   var bytes: int=resource.get_width()*resource.get_height()*4 if resource is Texture2D else 0
   if bytes<=MAX_BYTES:
    retained[path]=resource;retained_bytes+=bytes
   while retained.size()>MAX_CACHED or retained_bytes>MAX_BYTES:
    var oldest: String=retained.keys()[0]
    var stale: Resource=retained[oldest]
    if stale is Texture2D:retained_bytes-=stale.get_width()*stale.get_height()*4
    retained.erase(oldest)
   break
  elif status==ResourceLoader.THREAD_LOAD_FAILED or status==ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
   if METRICS.enabled:failed+=1
   pending.erase(path);break
 if METRICS.enabled and pending.is_empty():_report_batch()
 set_process(not pending.is_empty())

func _report_batch() -> void:
 METRICS.report("prefetch",batch_start,{"loaded":loaded,"failed":failed,
  "peak_pending":peak_pending,"retained":retained.size(),"estimated_bytes":retained_bytes})

func _exit_tree() -> void:
 # Release the loader task handles too, including unfinished requests at exit.
 for path: String in pending:
  if ResourceLoader.load_threaded_get_status(path)!=ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
   ResourceLoader.load_threaded_get(path)
 pending.clear();retained.clear();retained_bytes=0
