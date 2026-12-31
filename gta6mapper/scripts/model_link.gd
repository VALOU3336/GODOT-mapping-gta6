class_name MapperModelLink
extends RefCounted
# The line of one loading thread to mapper-stream, which hands prepared models over from memory:
# written to the disk, a walk through the city would be gigabytes. Calls wait for their answer.

const PATIENCE := 3000
# The file in which the tool tells its port and its key.
var address := ""
var peer: StreamPeerTCP
# The tool told where it is, but cannot be reached there.
var refused := false

func _init(file: String) -> void:
	address = file

# The file of this name: empty when the tool has none, null when the line is down.
func fetch(name: String) -> Variant:
	# The tool may have been started again since the last call.
	for attempt in 2:
		if peer == null and not open(): return null
		var answer = ask(name)
		if answer != null: return answer
		peer = null
	return null

func open() -> bool:
	refused = false
	var told = JSON.parse_string(FileAccess.get_file_as_string(address)) if FileAccess.file_exists(address) else null
	if not told is Dictionary: return false
	var line := StreamPeerTCP.new()
	if told.get("port") != null and line.connect_to_host("127.0.0.1", int(told.port)) == OK:
		var start := Time.get_ticks_msec()
		while line.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() - start < PATIENCE:
			OS.delay_msec(1)
			line.poll()
		if line.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			line.set_no_delay(true)
			if line.put_data(str(told.key).to_ascii_buffer()) == OK:
				peer = line
				return true
	refused = true
	return false

func ask(name: String) -> Variant:
	var request := PackedByteArray([name.length()])
	request.append_array(name.to_ascii_buffer())
	if peer.put_data(request) != OK: return null
	var head := peer.get_data(4)
	if head[0] != OK: return null
	var size: int = head[1].decode_u32(0)
	if size == 0: return PackedByteArray()
	var body := peer.get_data(size)
	return body[1] if body[0] == OK else null
