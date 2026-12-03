extends Control

### Global variables ###
var url : String # Room URL
var server_base_url : String
var tracker_id : String # Tracker suuid

enum Request {ROOM, TOTALS, PROGRESS}
var request_type : int = Request.ROOM

var slot_data : Dictionary # Slot info (player, game, progress)
var slot_index : int = 0 # Used for progressing through slots for data
var chosen_slot_index : int = 0 # Used for progressing through slots for display

enum Display_Mode {PLAYER, GAME, BOTH} # Whether to show players, games or both
var display_mode : int = 0

var check_display : String # How checks are displayed as a string (% vs fraction)
var first_display : bool = true
var selected_font_path : String = ""
var native_mode := false
var native_connections : Array[Dictionary] = []
var native_roster : Array[Dictionary] = []
var native_opened_slots : Dictionary = {}
var native_connected_slots : Dictionary = {}
var native_roster_ready := false
var native_tracker_ready := false
var native_server_password := ""
var transition_tween : Tween
var text_client_peer : WebSocketPeer
var text_client_active := false
var text_client_sent_connect := false
var text_client_ready := false
var text_client_opened_at := 0
var text_client_slot_name := ""
var text_client_games : Array = []
var text_client_players : Dictionary = {} # slot -> display name
var text_client_slot_games : Dictionary = {} # slot -> game name
var text_client_item_names : Dictionary = {} # game -> {id: name}
var text_client_location_names : Dictionary = {} # game -> {id: name}
var text_client_message_count := 0
var chat_font_size := 16
var chat_text_padding := 0
var displayed_pinned_id := ""
var displayed_pinned_percentage := -1.0
var displayed_cycling_id := ""
var displayed_cycling_percentage := -1.0
var cycling_swap_pending := false
var held_cycling_for_increase := false
const TEXT_CLIENT_MAX_MESSAGES := 400
const WS_BUFFER_SIZE := 32 * 1024 * 1024
const SETTINGS_PATH := "user://settings.cfg"
const DEFAULT_FONT_PATH := "res://Fonts/Not Jam Mono Clean 16.ttf"

### Node variables ###

## Helpers ##
@export var http_request : HTTPRequest
@export var timer : Timer # Polls HTTP trackers and advances the displayed slot

## Launch Menu ##

# Options/Configures
@export var display_selection : MenuButton # Lets the user choose how to display slot names
@export var url_lineedit : LineEdit # User types the end of the tracker url here
@export var slot_name_lineedit : LineEdit # A slot name is needed to authenticate a native tracker connection
@export var server_password_lineedit : LineEdit

@export var color_picker_1 : ColorPickerButton
@export var color_picker_2 : ColorPickerButton
@export var color_reset_button : Button

@export var percentage_toggle : CheckBox
@export var completed_toggle : CheckBox

# Big awesome button
@export var launch_button : Button # Launches the progress window


## Progress Window ##
@export var progress_window : Window # Second window that displays the progress bar
@export var display_parent_a : Control # Parent for the two progress displays
@export var display_parent_b : Control
@export var display_text_a : RichTextLabel # Text for the two progress displays
@export var display_text_b : RichTextLabel
@export var progress_bar_a : ColorRect # Progress bar for the two progress displays
@export var progress_bar_b : ColorRect
@export var display_error : ColorRect # Error message

## Text Client Window ##
@export var text_client_window : Window
@export var text_client_log : RichTextLabel

## Window Title Easter Egg ##
@export var title_eggs : Array[String]

# Initialize the scene
func _ready() -> void:
	# Set main window title
	get_window().title = "PPLauncher | %s" % title_eggs.pick_random()
	# Initialize text
	initialize_text()
	
	# Initialize subwindow transparency
	display_parent_a.modulate.a = 1
	display_parent_b.modulate.a = 1
	
	hide_tracker()
	
	http_request.request_completed.connect(http_request_completed)
	
	display_selection.get_popup().id_pressed.connect(select_slot_option)
	load_settings()
	url_lineedit.text_changed.connect(_on_settings_changed)
	slot_name_lineedit.text_changed.connect(_on_settings_changed)
	percentage_toggle.toggled.connect(_on_percentage_toggled)
	completed_toggle.toggled.connect(_on_settings_changed)
	color_picker_1.color_changed.connect(_on_settings_changed)
	color_picker_2.color_changed.connect(_on_settings_changed)
	get_node("Options/Font Button").pressed.connect(_on_font_button_pressed)
	get_node("Font Dialog").file_selected.connect(_on_font_selected)
	get_node("Options/Font Reset Button").pressed.connect(_on_font_reset_pressed)
	get_node("Options/Alternate Font Button").pressed.connect(_on_alternate_font_pressed)
	get_node("Options/Chat Options/Font Size").value_changed.connect(_on_chat_font_size_changed)
	get_node("Options/Chat Options/Padding").value_changed.connect(_on_chat_padding_changed)
	apply_chat_style()

func _process(_delta : float) -> void:
	if text_client_active:
		poll_text_client()
	if not native_mode:
		return
	for index in range(native_connections.size()):
		var connection := native_connections[index]
		var peer : WebSocketPeer = connection["peer"]
		peer.poll()
		if peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
			while peer.get_available_packet_count() > 0:
				var packet_text := peer.get_packet().get_string_from_utf8()
				var packets = JSON.parse_string(packet_text)
				if packets is Array:
					for packet in packets:
						if packet is Dictionary:
							handle_native_packet(index, packet)
							if not native_mode:
								return
		elif peer.get_ready_state() == WebSocketPeer.STATE_CLOSED:
			fail_native_connection("Could not connect to the Archipelago server. Check the address and port.")
			return
		elif Time.get_ticks_msec() - int(connection["opened_at"]) > 20000:
			fail_native_connection("The Archipelago server did not respond. Check the address, port, and firewall.")
			return

func select_slot_option(id : int) -> void:
	display_mode = id
	for i in range(0,display_selection.get_popup().item_count):
		display_selection.get_popup().set_item_checked(i, false)
	display_selection.get_popup().set_item_checked(id, true)
	save_settings()

func initialize_text():
	display_text_a.text = "[center][wave]Loading[/wave][/center]"
	display_text_b.text = "[center][wave]Loading[/wave][/center]"
	
	progress_bar_b.position.x = -1000
	progress_bar_a.position.x = -1000

func _on_launch_button_pressed() -> void:
	reset_data()
	initialize_text()
	
	disable_buttons()
	
	# Set URL
	url = normalize_connection_input(url_lineedit.text)
	if url.is_empty():
		show_tracker()
		show_error("Enter a room URL or an Archipelago server address.")
		enable_buttons()
		return
	url_lineedit.text = url
	native_mode = url.begins_with("ws://") or url.begins_with("wss://")
	save_settings()
	if native_mode:
		if slot_name_lineedit.text.strip_edges().is_empty():
			native_mode = false
			show_tracker()
			show_error("Enter a valid player slot name to connect to a native server.")
			enable_buttons()
			return
		native_server_password = server_password_lineedit.text
		var slot_name := slot_name_lineedit.text.strip_edges()
		start_native_tracker(slot_name)
		start_text_client(slot_name)
	else:
		request_room()
		timer.start()

func request_room():
	show_tracker()
	if url.contains("/room/"):
		var room_path = url.split("/room/")[1].trim_suffix("/")
		server_base_url = url.split("/room/")[0]
		http_request.request(server_base_url + "/api/room_status/" + room_path)
		display_error.visible = false
	elif url.contains("/api/room_status/"):
		server_base_url = url.split("/api/room_status/")[0]
		http_request.request(url)
		display_error.visible = false
	else:
		display_error.visible = true
		enable_buttons()

func normalize_connection_input(input : String) -> String:
	var value := input.strip_edges()
	if value.is_empty():
		return ""
	if not value.contains("://"):
		if value.contains("/room/") or value.contains("/api/room_status/"):
			value = "http://" + value
		else:
			value = "ws://" + value
	while value.ends_with("/"):
		value = value.trim_suffix("/")
	if value.contains("/room/") or value.contains("/api/room_status/"):
		if value.begins_with("https://") or value.begins_with("http://"):
			return value
		return ""
	if value.begins_with("https://"):
		value = "wss://" + value.trim_prefix("https://")
	elif value.begins_with("http://"):
		value = "ws://" + value.trim_prefix("http://")
	if not value.begins_with("ws://") and not value.begins_with("wss://"):
		return ""
	value = ensure_archipelago_port(value)
	return value

func ensure_archipelago_port(address : String) -> String:
	var scheme_end := address.find("://") + 3
	var authority_end := address.find("/", scheme_end)
	if authority_end == -1:
		authority_end = address.length()
	var authority := address.substr(scheme_end, authority_end - scheme_end)
	if authority.begins_with("["):
		var closing_bracket := authority.find("]")
		if closing_bracket == authority.length() - 1:
			authority += ":38281"
	elif not authority.contains(":"):
		authority += ":38281"
	return address.substr(0, scheme_end) + authority + address.substr(authority_end)

func start_native_tracker(bootstrap_slot_name : String) -> void:
	show_tracker()
	native_connections.clear()
	native_roster.clear()
	native_opened_slots.clear()
	native_connected_slots.clear()
	native_roster_ready = false
	native_tracker_ready = false
	display_error.visible = false
	open_native_connection(bootstrap_slot_name, "", true)

func configure_websocket_peer(peer : WebSocketPeer) -> void:
	# Archipelago DataPackage payloads often exceed Godot's default 64 KiB buffer.
	peer.inbound_buffer_size = WS_BUFFER_SIZE
	peer.outbound_buffer_size = WS_BUFFER_SIZE

func open_native_connection(slot_name : String, slot_key : String, bootstrap : bool) -> void:
	var peer := WebSocketPeer.new()
	configure_websocket_peer(peer)
	var error := peer.connect_to_url(url)
	if error != OK:
		fail_native_connection("Could not open a WebSocket connection. Check the IP, hostname, and port.")
		return
	native_connections.append({
		"peer": peer,
		"slot_name": slot_name,
		"slot_key": slot_key,
		"bootstrap": bootstrap,
		"connected": false,
		"sent_connect": false,
		"opened_at": Time.get_ticks_msec()
	})

func handle_native_packet(connection_index : int, packet : Dictionary) -> void:
	var connection : Dictionary = native_connections[connection_index]
	var peer : WebSocketPeer = connection["peer"]
	match str(packet.get("cmd", "")):
		"RoomInfo":
			if connection["sent_connect"]:
				return
			connection["sent_connect"] = true
			native_connections[connection_index] = connection
			var server_version : Dictionary = packet.get("version", {"major": 0, "minor": 5, "build": 0, "class": "Version"})
			var connect_packet := {
				"cmd": "Connect",
				"password": native_server_password,
				"game": "",
				"name": connection["slot_name"],
				"uuid": "pretty-progress-%s-%d" % [str(Time.get_ticks_usec()), connection_index],
				"version": server_version,
				"items_handling": 0,
				"tags": ["Tracker", "NoText"],
				"slot_data": false
			}
			if peer.send_text(JSON.stringify([connect_packet])) != OK:
				fail_native_connection("Could not authenticate with the Archipelago server.")
		"ConnectionRefused":
			var reasons : Array = packet.get("errors", [])
			var reason_texts : PackedStringArray = []
			for reason in reasons:
				reason_texts.append(str(reason))
			var detail := ", ".join(reason_texts)
			if detail.is_empty():
				detail = "The slot name, password, or server version was rejected."
			fail_native_connection("Archipelago refused the tracker connection: %s" % detail)
		"Connected":
			handle_native_connected(connection_index, packet)
		"RoomUpdate":
			if native_roster_ready:
				apply_native_room_update(connection.get("slot_key", ""), packet)

func handle_native_connected(connection_index : int, packet : Dictionary) -> void:
	var connection : Dictionary = native_connections[connection_index]
	var own_key := "%d:%d" % [int(packet.get("team", 0)), int(packet.get("slot", 0))]
	if not native_roster_ready:
		build_native_roster(packet)
		if native_roster.is_empty():
			fail_native_connection("The server did not return any player slots to track.")
			return
		for roster_index in range(native_roster.size()):
			var slot_record : Dictionary = native_roster[roster_index]
			slot_record["selected"] = slot_record["key"] == own_key
			native_roster[roster_index] = slot_record
			if native_roster[roster_index]["key"] == own_key:
				var requested_slot : Dictionary = native_roster[roster_index]
				native_roster.remove_at(roster_index)
				native_roster.insert(0, requested_slot)
				break
		native_roster_ready = true
		connection["slot_key"] = own_key
		connection["connected"] = true
		native_connections[connection_index] = connection
		native_opened_slots[own_key] = true
		apply_native_connected_data(own_key, packet)
		for record in native_roster:
			var slot_key : String = record["key"]
			if native_opened_slots.has(slot_key):
				continue
			native_opened_slots[slot_key] = true
			open_native_connection(record["auth_name"], slot_key, false)
			if not native_mode:
				return
	else:
		connection["slot_key"] = own_key
		connection["connected"] = true
		native_connections[connection_index] = connection
		native_connected_slots[own_key] = true
		apply_native_connected_data(own_key, packet)
	if native_connected_slots.size() >= native_roster.size():
		native_refresh_display()

func build_native_roster(connected_packet : Dictionary) -> void:
	native_roster.clear()
	var slot_info : Dictionary = connected_packet.get("slot_info", {})
	for player in connected_packet.get("players", []):
		var team := int(player.get("team", 0))
		var slot := int(player.get("slot", 0))
		var slot_key := "%d:%d" % [team, slot]
		var details : Dictionary = slot_info.get(str(slot), {})
		if int(details.get("type", 1)) != 1:
			continue
		native_roster.append({
			"key": slot_key,
			"team": team,
			"slot": slot,
			"auth_name": str(details.get("name", player.get("name", ""))),
			"player": str(details.get("name", player.get("name", "Player %d" % slot))),
			"game": str(details.get("game", "Unknown Game")),
			"checked": [],
			"total": 0,
			"selected": false
		})

func apply_native_connected_data(slot_key : String, packet : Dictionary) -> void:
	for index in range(native_roster.size()):
		if native_roster[index]["key"] != slot_key:
			continue
		var record : Dictionary = native_roster[index]
		var checked : Array = packet.get("checked_locations", [])
		var missing : Array = packet.get("missing_locations", [])
		record["checked"] = checked.duplicate()
		record["total"] = checked.size() + missing.size()
		native_roster[index] = record
		native_connected_slots[slot_key] = true
		return

func apply_native_room_update(slot_key : String, packet : Dictionary) -> void:
	if slot_key.is_empty() or not packet.has("checked_locations"):
		return
	for index in range(native_roster.size()):
		if native_roster[index]["key"] != slot_key:
			continue
		var record : Dictionary = native_roster[index]
		var checked : Array = record["checked"]
		for location in packet["checked_locations"]:
			if not checked.has(location):
				checked.append(location)
		record["checked"] = checked
		native_roster[index] = record
		native_refresh_display(false)
		return

func native_refresh_display(advance_display : bool = true) -> void:
	if not native_roster_ready or native_connected_slots.size() < native_roster.size():
		return
	var total_progress := 0
	var total_checks := 0
	slot_data.clear()
	for record in native_roster:
		var checked_locations : Array = record["checked"]
		var progress := checked_locations.size()
		var total := int(record["total"])
		total_progress += progress
		total_checks += total
		slot_data[slot_data.size()] = {
			"id": str(record["key"]),
			"player": record["player"],
			"game": record["game"],
			"progress": progress,
			"total": total,
			"completed": progress >= total,
			"selected": record.get("selected", false)
		}
	slot_data[slot_data.size()] = {
		"id": "total",
		"player": "Total Checks",
		"game": "Total Checks",
		"progress": total_progress,
		"total": total_checks,
		"completed": false,
		"selected": false
	}
	# Update a bar that is already visible before completed slots are removed,
	# so a gain shows immediately instead of on the next visit.
	var cycling_increased := apply_live_slot_progress()
	hide_completed_slots()
	if not advance_display:
		return
	var first_update := not native_tracker_ready
	native_tracker_ready = true
	if first_update:
		first_display = true
	continue_or_hold_cycle(cycling_increased)
	if first_update:
		timer.start(10)

func fail_native_connection(message : String) -> void:
	native_mode = false
	timer.stop()
	for connection in native_connections:
		var peer : WebSocketPeer = connection["peer"]
		peer.close()
	native_connections.clear()
	stop_text_client()
	show_error(message)
	enable_buttons()

func start_text_client(slot_name : String) -> void:
	stop_text_client()
	text_client_slot_name = slot_name
	text_client_log.clear()
	text_client_message_count = 0
	text_client_window.visible = true
	var peer := WebSocketPeer.new()
	configure_websocket_peer(peer)
	var error := peer.connect_to_url(url)
	if error != OK:
		append_text_client_line("[color=#ff6b6b]Could not open text client WebSocket.[/color]")
		return
	text_client_peer = peer
	text_client_active = true
	text_client_sent_connect = false
	text_client_ready = false
	text_client_opened_at = Time.get_ticks_msec()
	text_client_games.clear()
	text_client_players.clear()
	text_client_slot_games.clear()
	text_client_item_names.clear()
	text_client_location_names.clear()

func stop_text_client() -> void:
	if text_client_peer:
		text_client_peer.close()
	text_client_peer = null
	text_client_active = false
	text_client_sent_connect = false
	text_client_ready = false
	text_client_opened_at = 0
	if text_client_window:
		text_client_window.visible = false

func poll_text_client() -> void:
	if text_client_peer == null:
		return
	text_client_peer.poll()
	var state := text_client_peer.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		while text_client_peer.get_available_packet_count() > 0:
			var packet_text := text_client_peer.get_packet().get_string_from_utf8()
			var packets = JSON.parse_string(packet_text)
			if packets is Array:
				for packet in packets:
					if packet is Dictionary:
						handle_text_client_packet(packet)
	elif state == WebSocketPeer.STATE_CLOSED:
		if text_client_active:
			var close_reason := text_client_peer.get_close_reason().strip_edges()
			if close_reason.is_empty():
				append_text_client_line("[color=#ff6b6b]Text client disconnected from the server.[/color]")
			else:
				append_text_client_line("[color=#ff6b6b]Text client disconnected: %s[/color]" % escape_bbcode(close_reason))
		text_client_active = false
		text_client_ready = false
	elif not text_client_ready and Time.get_ticks_msec() - text_client_opened_at > 20000:
		append_text_client_line("[color=#ff6b6b]Text client timed out waiting for the server.[/color]")
		stop_text_client()

func handle_text_client_packet(packet : Dictionary) -> void:
	match str(packet.get("cmd", "")):
		"RoomInfo":
			if text_client_sent_connect:
				return
			text_client_sent_connect = true
			text_client_games = packet.get("games", [])
			var server_version : Dictionary = packet.get("version", {"major": 0, "minor": 5, "build": 0, "class": "Version"})
			var connect_packet := {
				"cmd": "Connect",
				"password": native_server_password,
				"game": "",
				"name": text_client_slot_name,
				"uuid": "pretty-progress-text-%s" % str(Time.get_ticks_usec()),
				"version": server_version,
				"items_handling": 0,
				"tags": ["TextOnly"],
				"slot_data": false
			}
			if text_client_peer.send_text(JSON.stringify([connect_packet])) != OK:
				append_text_client_line("[color=#ff6b6b]Could not authenticate the text client.[/color]")
		"ConnectionRefused":
			var reasons : Array = packet.get("errors", [])
			var reason_texts : PackedStringArray = []
			for reason in reasons:
				reason_texts.append(str(reason))
			var detail := ", ".join(reason_texts)
			if detail.is_empty():
				detail = "slot name, password, or version rejected"
			append_text_client_line("[color=#ff6b6b]Text client refused: %s[/color]" % escape_bbcode(detail))
			text_client_ready = false
		"Connected":
			apply_text_client_connected(packet)
			request_text_client_datapackage()
			text_client_ready = true
		"DataPackage":
			apply_text_client_datapackage(packet)
		"PrintJSON":
			handle_text_client_print_json(packet)

func apply_text_client_connected(packet : Dictionary) -> void:
	text_client_players.clear()
	text_client_slot_games.clear()
	for player in packet.get("players", []):
		var slot := int(player.get("slot", 0))
		var alias := str(player.get("alias", ""))
		var player_name := str(player.get("name", "Player %d" % slot))
		text_client_players[slot] = alias if not alias.is_empty() else player_name
	var slot_info : Dictionary = packet.get("slot_info", {})
	for slot_key in slot_info.keys():
		var details : Dictionary = slot_info[slot_key]
		var slot := int(slot_key)
		text_client_slot_games[slot] = str(details.get("game", "Archipelago"))
		if not text_client_players.has(slot):
			text_client_players[slot] = str(details.get("name", "Player %d" % slot))

func request_text_client_datapackage() -> void:
	if text_client_peer == null:
		return
	var games := text_client_games.duplicate()
	if games.is_empty():
		for game_name in text_client_slot_games.values():
			if not games.has(game_name):
				games.append(game_name)
	if not games.has("Archipelago"):
		games.append("Archipelago")
	var request := {"cmd": "GetDataPackage", "games": games}
	text_client_peer.send_text(JSON.stringify([request]))

func apply_text_client_datapackage(packet : Dictionary) -> void:
	var data : Dictionary = packet.get("data", {})
	var games : Dictionary = data.get("games", {})
	for game_name in games.keys():
		var game_data : Dictionary = games[game_name]
		var item_map : Dictionary = {}
		var location_map : Dictionary = {}
		var items : Dictionary = game_data.get("item_name_to_id", {})
		var locations : Dictionary = game_data.get("location_name_to_id", {})
		for item_name in items.keys():
			item_map[int(items[item_name])] = str(item_name)
		for location_name in locations.keys():
			location_map[int(locations[location_name])] = str(location_name)
		text_client_item_names[str(game_name)] = item_map
		text_client_location_names[str(game_name)] = location_map

func handle_text_client_print_json(packet : Dictionary) -> void:
	var message_type := str(packet.get("type", ""))
	if message_type == "Join" or message_type == "Part" or message_type == "Tutorial":
		return
	var rendered := render_print_json_parts(packet.get("data", []))
	var plain := rendered.strip_edges()
	if plain.is_empty():
		return
	var plain_lower := plain.to_lower()
	if plain_lower.contains("compressed websocket"):
		return
	if plain_lower.contains("now that you are connected") and plain_lower.contains("!help"):
		return
	append_text_client_line(rendered)

func render_print_json_parts(parts) -> String:
	if not parts is Array:
		return ""
	var output := ""
	for part in parts:
		if not part is Dictionary:
			continue
		var part_type := str(part.get("type", "text"))
		var text := str(part.get("text", ""))
		match part_type:
			"player_id":
				var slot := int(text) if text.is_valid_int() else int(part.get("text", 0))
				output += "[color=#5dade2]%s[/color]" % escape_bbcode(get_text_client_player_name(slot))
			"player_name":
				output += "[color=#5dade2]%s[/color]" % escape_bbcode(text)
			"item_id":
				var item_id := int(text) if text.is_valid_int() else 0
				var player_slot := int(part.get("player", 0))
				var flags := int(part.get("flags", 0))
				output += "[color=%s]%s[/color]" % [item_flag_color(flags), escape_bbcode(get_text_client_item_name(item_id, player_slot))]
			"item_name":
				var flags := int(part.get("flags", 0))
				output += "[color=%s]%s[/color]" % [item_flag_color(flags), escape_bbcode(text)]
			"location_id":
				var location_id := int(text) if text.is_valid_int() else 0
				var player_slot := int(part.get("player", 0))
				output += "[color=#58d68d]%s[/color]" % escape_bbcode(get_text_client_location_name(location_id, player_slot))
			"location_name", "entrance_name":
				output += "[color=#58d68d]%s[/color]" % escape_bbcode(text)
			"color":
				output += "[color=%s]%s[/color]" % [console_color_to_hex(str(part.get("color", "white"))), escape_bbcode(text)]
			"hint_status":
				output += "[color=#f5b041]%s[/color]" % escape_bbcode(text)
			_:
				output += escape_bbcode(text)
	return output

func get_text_client_player_name(slot : int) -> String:
	if text_client_players.has(slot):
		return str(text_client_players[slot])
	return "Player %d" % slot

func get_text_client_item_name(item_id : int, player_slot : int) -> String:
	var game_name := str(text_client_slot_games.get(player_slot, "Archipelago"))
	if text_client_item_names.has(game_name) and text_client_item_names[game_name].has(item_id):
		return str(text_client_item_names[game_name][item_id])
	if text_client_item_names.has("Archipelago") and text_client_item_names["Archipelago"].has(item_id):
		return str(text_client_item_names["Archipelago"][item_id])
	return "Item %d" % item_id

func get_text_client_location_name(location_id : int, player_slot : int) -> String:
	var game_name := str(text_client_slot_games.get(player_slot, "Archipelago"))
	if text_client_location_names.has(game_name) and text_client_location_names[game_name].has(location_id):
		return str(text_client_location_names[game_name][location_id])
	if text_client_location_names.has("Archipelago") and text_client_location_names["Archipelago"].has(location_id):
		return str(text_client_location_names["Archipelago"][location_id])
	return "Location %d" % location_id

func item_flag_color(flags : int) -> String:
	if flags & 0b001:
		return "#c39bd3" # progression
	if flags & 0b010:
		return "#f4d03f" # useful
	if flags & 0b100:
		return "#e74c3c" # trap
	return "#5dade2"

func console_color_to_hex(color_name : String) -> String:
	match color_name:
		"red": return "#e74c3c"
		"green": return "#58d68d"
		"yellow": return "#f4d03f"
		"blue": return "#5dade2"
		"magenta": return "#c39bd3"
		"cyan": return "#5dade2"
		"white": return "#f0f3f4"
		"black": return "#2c3e50"
		"bold", "underline": return "#f0f3f4"
		_: return "#f0f3f4"

func escape_bbcode(text : String) -> String:
	return text.replace("[", "[lb]")

func append_text_client_line(bbcode_line : String) -> void:
	if text_client_log == null:
		return
	if text_client_message_count >= TEXT_CLIENT_MAX_MESSAGES:
		text_client_log.clear()
		text_client_message_count = 0
		text_client_log.append_text("[color=#9aa3ad]Log cleared to free memory.[/color]\n")
	text_client_log.append_text(bbcode_line + "\n")
	text_client_message_count += 1

func _on_text_client_window_close_requested() -> void:
	stop_text_client()

func show_error(message : String) -> void:
	display_error.visible = true
	var error_text : RichTextLabel = get_node("Single Game Window/Error/Error Text")
	error_text.text = "[center]%s[/center]" % message

func http_request_completed(_result, _response_code, _headers, _body):
	if _response_code == 200:
		var parse_result = JSON.parse_string(_body.get_string_from_utf8())
		if parse_result is Dictionary:
			match request_type:
				Request.ROOM:
					set_slot_data(parse_result)
				Request.TOTALS:
					set_total_data(parse_result)
				Request.PROGRESS:
					set_progress_data(parse_result)
		else:
			display_error.visible = true
	else:
		display_error.visible = true

func set_slot_data(room_data):
	var selected_name := slot_name_lineedit.text.strip_edges().to_lower()
	var selected_match_found := false
	for player in room_data["players"]:
		var player_name := str(player[0])
		var is_selected := not selected_name.is_empty() and player_name.to_lower() == selected_name
		if is_selected:
			selected_match_found = true
		slot_data[slot_index] = {
			"id": "slot:%d" % slot_index,
			"player": player_name,
			"game": player[1],
			"progress": "",
			"total": "",
			"selected": is_selected
		}
		slot_index += 1
	if not selected_match_found and slot_data.size() > 0:
		var default_slot = slot_data.keys()[0]
		slot_data[default_slot]["selected"] = true
	
	slot_data[slot_index] = {
		"id": "total",
		"player": "Total Checks",
		"game": "Total Checks",
		"progress": "",
		"total": ""
	}
	
	slot_index = 0
	request_type = Request.TOTALS
	tracker_id = room_data["tracker"]
	http_request.request(server_base_url + "/api/static_tracker/" + tracker_id)

func set_total_data(total_data):
	var total = 0
	for player in total_data["player_locations_total"]:
		slot_data[slot_index]["total"] = player["total_locations"]
		
		total += int(player["total_locations"])
		slot_index += 1
	
	slot_data[slot_index]["total"] = str(total)
	
	slot_index = 0
	request_type = Request.PROGRESS
	http_request.request(server_base_url + "/api/tracker/" + tracker_id)

func set_progress_data(progress_data):
	for player in progress_data["player_checks_done"]:
		if slot_data.keys().has(slot_index):
			slot_data[slot_index]["progress"] = player["locations"].size()
			# Mark completed games as such
			if int(slot_data[slot_index]["progress"]) == int(slot_data[slot_index]["total"]):
				slot_data[slot_index]["completed"] = true
			else:
				slot_data[slot_index]["completed"] = false
		slot_index += 1
	
	slot_data[slot_index]["progress"] = progress_data["total_checks_done"][0]["checks_done"]
	slot_data[slot_index]["completed"] = false

	var cycling_increased := apply_live_slot_progress()
	hide_completed_slots()
	continue_or_hold_cycle(cycling_increased)
	slot_index = 0

func reset_data():
	hide_tracker()
	stop_text_client()
	timer.stop()
	if transition_tween and transition_tween.is_valid():
		transition_tween.kill()
	transition_tween = null
	native_mode = false
	for connection in native_connections:
		var peer : WebSocketPeer = connection["peer"]
		peer.close()
	native_connections.clear()
	native_roster.clear()
	native_opened_slots.clear()
	native_connected_slots.clear()
	native_roster_ready = false
	native_tracker_ready = false
	slot_index = 0
	chosen_slot_index = 0
	slot_data.clear()
	request_type = Request.ROOM
	first_display = true
	displayed_pinned_id = ""
	displayed_pinned_percentage = -1.0
	displayed_cycling_id = ""
	displayed_cycling_percentage = -1.0
	cycling_swap_pending = false
	held_cycling_for_increase = false
	display_parent_a.modulate = Color(1, 1, 1, 1)
	display_parent_b.modulate = Color(1, 1, 1, 1)

func _on_single_game_window_close_requested() -> void:
	reset_data()
	enable_buttons()

func populate_text():
	if slot_data.is_empty():
		return
	var selected_slot = null
	var cycling_slots : Array = []
	for key in slot_data.keys():
		if slot_data[key].get("selected", false):
			selected_slot = key
		else:
			cycling_slots.append(key)
	if selected_slot == null:
		selected_slot = slot_data.keys()[0]
		cycling_slots.erase(selected_slot)
	var cycling_slot = selected_slot
	if not cycling_slots.is_empty():
		cycling_slot = cycling_slots[chosen_slot_index % cycling_slots.size()]
	set_slot_display(display_text_a, progress_bar_a, selected_slot)
	remember_displayed_slot("a", selected_slot)
	display_parent_a.modulate = Color(1, 1, 1, 1)
	if first_display:
		set_slot_display(display_text_b, progress_bar_b, cycling_slot)
		remember_displayed_slot("b", cycling_slot)
		display_parent_b.modulate = Color(1, 1, 1, 1)
		first_display = false
	else:
		start_transition(cycling_slot)
	chosen_slot_index += 1

func set_slot_display(text_label : RichTextLabel, progress_bar : ColorRect, slot : int) -> void:
	var total_checks := float(slot_data[slot]["total"])
	var check_percentage := 0.0 if total_checks <= 0.0 else float(slot_data[slot]["progress"]) / total_checks
	var checks : String
	if percentage_toggle.button_pressed:
		checks = "%0.2f%%" % (check_percentage * 100.0)
	else:
		checks = "%s/%s" % [str(slot_data[slot]["progress"]).replace(".0", ""), str(slot_data[slot]["total"]).replace(".0", "")]
	set_text(text_label, slot, checks)
	progress_bar.position.x = check_percentage * 1000.0 - 1000.0 + 40.0

func set_text(text_label : RichTextLabel, _slot : int, _checks : String):
	match display_mode:
		Display_Mode.PLAYER:
			text_label.text = "[center]%s: %s[/center]" % [slot_data[_slot]["player"], _checks]
		Display_Mode.GAME:
			text_label.text = "[center]%s: %s[/center]" % [slot_data[_slot]["game"], _checks]
		Display_Mode.BOTH:
			text_label.text = "[center]%s (%s): %s[/center]" % [slot_data[_slot]["player"], slot_data[_slot]["game"], _checks]

func _on_timer_timeout() -> void:
	if native_mode:
		native_refresh_display()
		timer.start(10)
		return
	http_request.request(server_base_url + "/api/tracker/" + tracker_id)
	await http_request.request_completed
	timer.start(10)

func start_transition(cycling_slot) -> void:
	var cycling_id := slot_identity(slot_data[cycling_slot])
	if transition_tween and transition_tween.is_valid():
		transition_tween.kill()
	cycling_swap_pending = true
	display_parent_b.modulate = Color(1, 1, 1, display_parent_b.modulate.a)
	transition_tween = get_tree().create_tween()
	transition_tween.tween_property(display_parent_b, "modulate:a", 0.0, 1.0)
	transition_tween.tween_callback(func():
		cycling_swap_pending = false
		var key = find_slot_key(cycling_id)
		if key == null:
			key = next_cycling_slot_key()
		if key != null:
			set_slot_display(display_text_b, progress_bar_b, int(key))
			remember_displayed_slot("b", key)
	)
	transition_tween.tween_property(display_parent_b, "modulate:a", 1.0, 1.0)

func continue_or_hold_cycle(cycling_increased : bool) -> void:
	# A gain discovered on the rotation tick stays up for one more interval so it
	# can be read. The next tick rotates again, even if that slot is still gaining.
	if first_display or not cycling_increased or held_cycling_for_increase:
		held_cycling_for_increase = false
		populate_text()
	else:
		held_cycling_for_increase = true

func hide_completed_slots() -> void:
	if not completed_toggle.button_pressed:
		return
	var completed_slots : Array = []
	for slot in slot_data.keys():
		var entry : Dictionary = slot_data[slot]
		if entry.get("completed", false) and not entry.get("selected", false):
			completed_slots.append(slot)
	for slot in completed_slots:
		slot_data.erase(slot)

func apply_live_slot_progress() -> bool:
	if first_display or slot_data.is_empty():
		return false
	update_displayed_bar_if_increased("a", display_text_a, progress_bar_a)
	return update_displayed_bar_if_increased("b", display_text_b, progress_bar_b)

func update_displayed_bar_if_increased(bar_id : String, text_label : RichTextLabel, progress_bar : ColorRect) -> bool:
	if bar_id == "b" and cycling_swap_pending:
		return false
	var shown_id := displayed_pinned_id if bar_id == "a" else displayed_cycling_id
	var shown_percentage := displayed_pinned_percentage if bar_id == "a" else displayed_cycling_percentage
	var slot_key = find_slot_key(shown_id)
	if slot_key == null:
		return false
	var percentage := slot_percentage(slot_data[slot_key])
	if percentage <= shown_percentage + 0.0000001:
		return false
	set_slot_display(text_label, progress_bar, int(slot_key))
	remember_displayed_slot(bar_id, slot_key)
	return true

func remember_displayed_slot(bar_id : String, slot_key) -> void:
	var entry : Dictionary = slot_data[slot_key]
	var percentage := slot_percentage(entry)
	if bar_id == "b":
		displayed_cycling_id = slot_identity(entry)
		displayed_cycling_percentage = percentage
	else:
		displayed_pinned_id = slot_identity(entry)
		displayed_pinned_percentage = percentage

func find_slot_key(id : String):
	if id.is_empty():
		return null
	for key in slot_data.keys():
		if slot_identity(slot_data[key]) == id:
			return key
	return null

func next_cycling_slot_key():
	for key in slot_data.keys():
		if not slot_data[key].get("selected", false):
			return key
	if slot_data.is_empty():
		return null
	return slot_data.keys()[0]

func slot_identity(entry : Dictionary) -> String:
	return str(entry.get("id", ""))

func slot_percentage(entry : Dictionary) -> float:
	var total := numeric_value(entry.get("total", 0))
	if total <= 0.0:
		return 0.0
	return numeric_value(entry.get("progress", 0)) / total

func numeric_value(value) -> float:
	if value == null:
		return 0.0
	if value is String:
		if value.is_valid_float():
			return float(value)
		return 0.0
	return float(value)

func disable_buttons() -> void:
	display_selection.disabled = true
	launch_button.disabled = true
	url_lineedit.editable = false
	slot_name_lineedit.editable = false
	server_password_lineedit.editable = false
	
	color_picker_1.disabled = true
	color_picker_2.disabled = true
	color_reset_button.disabled = true
	
	percentage_toggle.disabled = true
	completed_toggle.disabled = true
	get_node("Options/Font Button").disabled = true
	get_node("Options/Font Reset Button").disabled = true
	get_node("Options/Alternate Font Button").disabled = true
	
func enable_buttons() -> void:
	launch_button.disabled = false
	display_selection.disabled = false
	url_lineedit.editable = true
	slot_name_lineedit.editable = true
	server_password_lineedit.editable = true
	
	color_picker_1.disabled = false
	color_picker_2.disabled = false
	color_reset_button.disabled = false
	
	percentage_toggle.disabled = false
	completed_toggle.disabled = false
	get_node("Options/Font Button").disabled = false
	get_node("Options/Font Reset Button").disabled = false
	get_node("Options/Alternate Font Button").disabled = false

func show_tracker() -> void:
	progress_window.visible = true
	
func hide_tracker() -> void:
	progress_window.visible = false

func _on_font_button_pressed() -> void:
	get_node("Font Dialog").popup_centered(Vector2i(700, 500))

func _on_font_selected(path : String) -> void:
	var font := FontFile.new()
	var error := font.load_dynamic_font(path)
	if error != OK:
		display_error.visible = true
		return
	selected_font_path = path
	set_display_font(font)
	save_settings()

func _on_font_reset_pressed() -> void:
	selected_font_path = ""
	set_display_font(load(DEFAULT_FONT_PATH) as Font)
	save_settings()

func _on_alternate_font_pressed() -> void:
	selected_font_path = "res://Fonts/font.ttf"
	set_display_font(load(selected_font_path) as Font)
	save_settings()

func set_display_font(font : Font) -> void:
	for label in [display_text_a, display_text_b, text_client_log]:
		if label:
			label.add_theme_font_override("normal_font", font)

func _on_chat_font_size_changed(value : float) -> void:
	chat_font_size = clampi(int(value), 8, 72)
	apply_chat_style()
	save_settings()

func _on_chat_padding_changed(value : float) -> void:
	chat_text_padding = clampi(int(value), 0, 64)
	apply_chat_style()
	save_settings()

func apply_chat_style() -> void:
	if text_client_log:
		text_client_log.add_theme_font_size_override("normal_font_size", chat_font_size)
	var panel : PanelContainer = get_node_or_null("Text Client Window/Root/Layout/Log Panel")
	if panel == null:
		return
	var style := panel.get_theme_stylebox("panel")
	if not (style is StyleBoxFlat):
		return
	var flat := style.duplicate() as StyleBoxFlat
	if flat == null:
		return
	flat.content_margin_left = float(chat_text_padding)
	flat.content_margin_top = float(chat_text_padding)
	flat.content_margin_right = float(chat_text_padding)
	flat.content_margin_bottom = float(chat_text_padding)
	panel.add_theme_stylebox_override("panel", flat)

func _on_settings_changed(_value = null) -> void:
	save_settings()

func _on_percentage_toggled(_pressed : bool) -> void:
	save_settings()
	if slot_data.is_empty():
		return
	var pinned_key = find_slot_key(displayed_pinned_id)
	if pinned_key != null:
		set_slot_display(display_text_a, progress_bar_a, int(pinned_key))
	var cycling_key = find_slot_key(displayed_cycling_id)
	if cycling_key != null and not cycling_swap_pending:
		set_slot_display(display_text_b, progress_bar_b, int(cycling_key))

func save_settings() -> void:
	var config := ConfigFile.new()
	config.set_value("display", "url", url_lineedit.text)
	config.set_value("display", "slot_name", slot_name_lineedit.text)
	config.set_value("display", "mode", display_mode)
	config.set_value("display", "percentage", percentage_toggle.button_pressed)
	config.set_value("display", "hide_completed", completed_toggle.button_pressed)
	config.set_value("display", "color_a", color_picker_1.color.to_html())
	config.set_value("display", "color_b", color_picker_2.color.to_html())
	config.set_value("display", "font_path", selected_font_path)
	config.set_value("display", "chat_font_size", chat_font_size)
	config.set_value("display", "chat_text_padding", chat_text_padding)
	config.save(SETTINGS_PATH)

func load_settings() -> void:
	var config := ConfigFile.new()
	if config.load(SETTINGS_PATH) != OK:
		return
	url_lineedit.text = str(config.get_value("display", "url", ""))
	slot_name_lineedit.text = str(config.get_value("display", "slot_name", ""))
	display_mode = int(config.get_value("display", "mode", 0))
	percentage_toggle.button_pressed = bool(config.get_value("display", "percentage", false))
	completed_toggle.button_pressed = bool(config.get_value("display", "hide_completed", false))
	color_picker_1.color = Color.from_string(str(config.get_value("display", "color_a", "40ff40")), Color("40ff40"))
	color_picker_2.color = Color.from_string(str(config.get_value("display", "color_b", "00ab00")), Color("00ab00"))
	var preview_bar : ColorRect = get_node("Options/Color Picking/Progress Bar Preview/Progress Bar")
	preview_bar.material.set("shader_parameter/color_gap", color_picker_1.color)
	preview_bar.material.set("shader_parameter/color_stripe", color_picker_2.color)
	selected_font_path = str(config.get_value("display", "font_path", ""))
	chat_font_size = clampi(int(config.get_value("display", "chat_font_size", 16)), 8, 72)
	chat_text_padding = clampi(int(config.get_value("display", "chat_text_padding", 0)), 0, 64)
	var chat_font_spin : SpinBox = get_node("Options/Chat Options/Font Size")
	var chat_padding_spin : SpinBox = get_node("Options/Chat Options/Padding")
	chat_font_spin.set_value_no_signal(chat_font_size)
	chat_padding_spin.set_value_no_signal(chat_text_padding)
	for i in range(display_selection.get_popup().item_count):
		display_selection.get_popup().set_item_checked(i, i == display_mode)
	if selected_font_path.is_empty():
		set_display_font(load(DEFAULT_FONT_PATH) as Font)
	elif selected_font_path.begins_with("res://"):
		var bundled_font := load(selected_font_path) as Font
		if bundled_font:
			set_display_font(bundled_font)
		else:
			selected_font_path = ""
			set_display_font(load(DEFAULT_FONT_PATH) as Font)
	else:
		var font := FontFile.new()
		if font.load_dynamic_font(selected_font_path) == OK:
			set_display_font(font)
		else:
			selected_font_path = ""
			set_display_font(load(DEFAULT_FONT_PATH) as Font)
