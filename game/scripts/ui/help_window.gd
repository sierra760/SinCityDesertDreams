# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Compact gameplay guide. Follows the window contract: bind, refresh, open,
## close and the `closed` signal.
class_name HelpWindow
extends Control

signal privacy_requested
signal closed

## Rows whose title starts with "#" are section headers. A third element
## limits a row to "desktop" or "touch" players. Braced names such as
## {interact} are filled from the player's current key bindings when the
## window opens (see `fill_keys`), so the guide stays right after rebinding.
const ROWS: Array = [
	["#Your first city"],
	["Shape, then found", "Choose terrain and edit the land for free. Found City opens your treasury and leaves the city paused, so you can build before time runs."],
	["Getting started", "A new city shows a short list of first steps: a power plant, a water pump, a power line between them, a road, zones beside the road, power to the zones, then the clock. Each step ticks itself as you build. Close the list when you like; {help_menu} → Getting Started brings it back while the city is young."],
	["Build a neighborhood", "Zone level land; provide power, water and road access. Watch demand and review your budget."],
	["Taxes by the day", "Tax rates, service funding and ordinance bills count for each day they are in force. A month's income and bills, how keen people are to build, and the March approval vote all reflect the whole month, so a rate changed for a day or two counts for a day or two. What an ordinance does takes hold once it has been in force for most of a month, and wears off the same way. The treasury itself changes at the January settlement."],
	["Power and water", "Power lines carry power, and so do zoned land and buildings; roads do not. A water pump runs only while it has power, and gives more beside fresh water. Water travels through pipes, which you lay in the Underground view, and through buildings. Zoned land needs a road or station within three tiles."],
	["Choose a speed", "A new city starts paused, and so does a loaded or included city. Click the speed readout in the footer to start the clock, and again to pause; {pause} pauses and resumes at the same speed too. Pick another speed from the Speed menu. Fastest runs as quickly as your device allows.", "desktop"],
	["Choose a speed", "A new city starts paused, and so does a loaded or included city. Tap {footer_pause} to start the clock, and again to pause. Pick another speed from {speed_menu}. Fastest runs as quickly as your device allows.", "touch"],
	["Save and recover", "Save your city or an unfounded map from {city_menu}{save_key}. The game also autosaves a changed city every few minutes (Settings → General → Autosave) and each January, keeping three copies per city. If the game closes before you save, the title offers Continue with the latest copy. Look for entries marked Autosave in Load City. Opening one keeps your named save intact until you choose Save. A city opened with Load City → Browse joins your saved cities the first time you save it."],
	["Delete a saved city", "In Load City, select a local save, choose Delete, and confirm. This permanently removes the selected copy. You can also delete individual autosaves and recovery copies here."],
	["Open a city file", "On Windows or Linux, open a .sc2d city with the game from your file manager and the game starts with that city. On a Mac, use City → Load City → Browse.", "desktop"],
	["Open a city file", "Send a .sc2d city to the game with AirDrop or from Mail. It opens when the title screen is showing, and it is always listed under Load City.", "ios"],
	["#Agriculture"],
	["Zone a farm", "Choose low-density ($2/tile) or high-density Agriculture ($5/tile) on dry, level land near a road or station. Low-density farmland forms fields and pastures automatically. Each parcel stays on one flat ground height and spans at most 12 tiles in either direction; a pasture needs at least four connected tiles with room for its animals. Olive shades identify both densities on the maps."],
	["Edit farmland", "Bulldozing or building a road on one cell of a new field or pasture removes that cell. Its remaining pieces may become separate parcels. Older square farms keep their original whole-lot demolition behavior."],
	["Water and power", "Every active farm needs water on all of its tiles. High-density farms also need power; low-density farms need no power. Inspect shows whether the farm is fully supplied and what is holding back development."],
	["Preparation and dormancy", "Farms prepare and develop during the monthly growth phases. Inspect shows Zoned, Prepared, Active or Dormant and the current reason development is waiting. Three consecutive failed months make an active farm dormant. A city wants more farm work as it gains residents and links to its neighbors; once it has enough, further farms wait as Prepared, and when it has too many the newest close first."],
	["Independent controls", "The A bar beside R/C/I shows agricultural demand. Budget → Taxes → Agriculture starts at 7% and can be set from 0–20% independently of RCI taxes. Active farm jobs generate agricultural taxes; prepared and dormant farms do not. Graphs includes agricultural demand, jobs, active farms and parcels, and taxes."],
	["#Emergencies"],
	["Send crews", "During a fire or a riot, choose Send fire crews, Send police or Send military from the Emergency tools and place them on the map. They are free, and you can pause the city while you place them. Crews stay where you put them until the emergency is over."],
	["Fire crews", "Place them right beside a fire. Each crew puts out one burning building a day."],
	["Police and military", "Place them within three tiles of a crowd. Crowds keep walking along the roads, so move your crews after them every few days. Police are best against crowds and do nothing about fire; soldiers can help with both."],
	["How many crews", "Each fire station and each police station gives you one crew, up to ten of each. A military base gives five. A city with none of these gets one National Guard crew under Send military. Once all are out, placing another moves the one you placed first."],
	["#Moving around"],
	["Camera", "Pan with {pan}, a middle-button drag {swipe_pan}. Zoom with the wheel{swipe_zoom}, a pinch or {zoom}. {rotate} rotates the view.", "desktop"],
	["Tools", "Pick a tool on the left, then click or drag on the map; the price shows before you let go. Escape drops the tool. Hold {bulldoze} to bulldoze for a moment. Right-click or {query} inspects a tile.", "desktop"],
	["Camera and tools", "Drag with one finger to pan. Choose a tool to start building. Drag to preview and lift to apply. Tap Done to return to Pan. With a tool selected, add a second finger to cancel the preview and pan or pinch to zoom.", "touch"],
	["#Explore"],
	["Walk or drive", "View → Explore at Street Level enters on an outdoor road. Walk up to a vehicle and use Interact to get in. Approach a marina and use Interact to board a boat. At a zoo, use Interact beside a pen's plaque to read it. Stop beside a marina or clear shoreline to exit; land aircraft before exiting. The city's clock stops while you explore and resumes at its speed when you return to Build."],
	["Zorvek", "Walk up to a stadium or head inside, then use {interact_touch} or the gamepad’s bottom button to play. You and your rival take turns rolling and defending. Let go in the gold band for a strong roll. Hold too long and it’ll come up short. You can dive once per roll on defense with Space, the Dive button, or the gamepad’s bottom button. Bank the ball off a sideboard to score one point through the wide gate or two through the narrow gate. Each side gets six shots, then one apiece in overtime until someone pulls ahead. Choose Leave match to return to Explore."],
	["Explore keys", "{move} move or steer, the mouse looks around, {sprint} sprints, {jump_brake}, {interact} enters and exits vehicles, {ascend} and {descend} climb and descend in a helicopter. Escape opens and closes the Explore menu.", "desktop"],
	["Explore touch", "Use the pad on the left to move and drag across open scenery to look. Menu pauses movement; Resume starts it again.", "touch"],
	["Explore camera", "Press {explore_camera} to cycle standard follow, close follow, wide follow and first person. You can also choose a view in the Explore menu.", "desktop"],
	["Explore camera", "Open Menu and choose standard follow, close follow, wide follow or first person from the Camera picker. Tap Resume to use the view.", "touch"],
	["Explore map", "The corner map follows you and points north. Open Map ({explore_map}) for a larger map; drag to pan, zoom with the buttons, wheel or pinch, and use Find me to return to your position. Explore pauses while browsing. Markers identify people, vehicles and objectives.", "desktop"],
	["Explore map", "Tap Map for a larger map. Drag to pan, pinch or use the zoom buttons, and tap Find me to return to your position. Close returns to Explore. Markers identify people, vehicles and objectives.", "touch"],
	["Slapstick weapons", "On foot, {next_weapon} or the mouse wheel switches between a Rubber Chicken, a Custard Pie, a Foam Mallet and empty hands; {attack} or a click swings toward where you look. Anyone you hit, or run into with a vehicle at speed, pops apart, then hops back together about fifteen seconds later. The weapons work on a casino floor too.", "desktop"],
	["Slapstick weapons", "On foot, tap Next weapon (Switch on a phone) to change between a Rubber Chicken, a Custard Pie, a Foam Mallet and empty hands, and Attack to swing toward where you look. On a phone, tap Weapons first to show both buttons. Anyone you hit, or run into with a vehicle at speed, pops apart, then hops back together about fifteen seconds later. The weapons work on a casino floor too.", "touch"],
	["Mission packs", "Missions, races and other extras for Explore come as packs, and every pack starts turned off. Open Explore Mods from the Explore menu or from Settings → General, tick the packs you want, and they start when you resume Explore: deliveries with Desert Dispatch, races with Neon Rally, helicopter calls with Desert Air Patrol, long courier runs with Silver State Express and a search for the Crooner."],
	["Playing a mission", "Stand at a vehicle and use Interact to get in; walk right up to a mission character to talk. The prompt always names what Interact will do. With several packs on, the objective line follows the job you started last. If a pack stops, a message names it; it starts again the next time you enter Explore, or sooner with Restart beside the pack in Explore Mods."],
	["Ride transit", "Walk through open train doors to board or leave. Use the station lift to reach subway platforms. Onboard, the HUD shows the next stop."],
	["Recover or return", "Recover always returns you to the nearest outdoor road. Return to Build restores your aerial view. Your Explore position is not saved; loading returns to Build."],
	["#Tourism"],
	["Residents and visitors", "Population counts permanent residents. Tourism separately counts overnight guests and day visitors, including Despicable’s customers; visitors do not enter resident age cohorts. Reports → Tourism shows current attendance, occupancy and the supported forecast. Inspect gives a short summary for the selected venue."],
	["Tourism taxes", "Budget → Taxes → Occupancy tax % and Gaming revenue tax % each start at 7% and range independently from 0–20%. Occupancy taxes average guest-month lodging earnings; gaming taxes visitor earnings after payouts. Mayor casino play has a separate ledger. Higher rates reduce demand. Attendance updates monthly with gradual guest turnover; a rate change applies from next month’s visitors, and accrued taxes reach the treasury at annual settlement. Estimates annualize this month’s pace (×12), holding its season and announced events fixed. Empty venues await a monthly support plan. Limited venues are capped by their last accepted utility support; improved headroom appears after the next monthly admission. Future service and demand changes can change income; estimated business is not earned income."],
	["Tourist Advertising", "Tourist Advertising adds ten points of tourism appeal while preserving its lower effective commercial tax for shops. Annual Carnival can raise April budget and leisure demand by 25% after a March announcement. A serviced stadium can host September sports; a serviced City Hall, 1,000 beds supported by staff and utilities, and a connected rail or airport gateway can host a November convention. Events require notice in the preceding month and are cancelled when eligibility is lost. Desert seasons vary monthly from 75% to 120%, averaging 100% over a year. Visitors need road or station access, power, water and a venue free of fire."],
	["Capacity and staffing", "Physical beds are fixed by the resort. Tourism positions share available resident workers; connected regional gateways provide a small shared incoming-staff allowance. Staff support describes the planned attendance, while utility support is the last accepted guest/day plan. Visitors add power and water demand above ordinary building load. All resorts on a network share its spare supply. The Tourism report explains staffing and utility limits; new water or power headroom is tested at the next monthly admission."],
	["Districts and security", "Distinct connected parks, culture, recreation and entertainment improve appeal; repeated copies give diminishing benefits. Retail spending supports reachable ordinary shops without paying the city directly. Budget, standard and premium venues have different security and yield factors. Casino Safety Program reduces visitor crime pressure by 40% and costs 2 cents per completed visitor-month; ordinary policing remains separate. Nearby homes can experience nightlife within six tiles, reduced by distance and green separation. The crime and traffic maps show the ordinary downstream effects."],
	["Destination reputation", "New and migrated destinations begin at 60 out of 100. Accepted monthly visits measure safety, access and congestion, attractions, actual staffing and service reliability. Budget visitors can enjoy excellent affordable stays; higher prices and spending do not award experience. Forced utility departures cap experience at the share of remaining guests served, excluding natural turnover. Reputation moves one quarter toward experience, at most +3 or −8 points per month. Three empty months leave it unchanged; subsequent empty months drift at most one point toward 60. The opening score controls this month’s demand (75–120%); completed experience affects following months. Reports, pause and loading never award experience. Experience weights add opening guests, closing guests and twice accepted day visitors; they are not extra people."],
	["Resident consequences", "Tourism offers resident jobs and supports nearby ordinary shops. Accepted journeys add real traffic and transit fares; casinos add local crime and nightlife exposure. Those existing employment, development, transport and environment systems carry the resident consequences. Visitors never join resident cohorts or votes, and there is no extra citywide tourism happiness penalty or direct retail cash payment."],
	["Visitor journeys", "Accepted visitors add real road traffic or transit ridership in the next monthly transport pass. Connected stations and depots can divert them to transit; completed rides earn ordinary city fares. Budget details show completed and deferred weighted journeys. Journeys and excursions do not add to attendance. Resident commute statistics remain separate."],
	["History", "Population graphs preserve older samples that included resort occupants. New tourist histories begin with the tourism economy; old income is not recalculated. Save summaries show population and tourists separately; Legacy population identifies an unrecomputed old count with unknown tourists."],
	["#Gaming resorts"],
	["Enter a resort", "In Explore, walk up to the front doors of a Gaming Resort and press {interact_touch} to step onto its casino floor. The mat by the door leads back outside."],
	["Play a table", "Walk up to a table or machine and press {interact_touch} to sit down; the city pauses while you play. Pick a chip and a spot, then play. Rules explains the game; Leave table (Escape) returns you to the floor between rounds.", "desktop"],
	["Play a table", "Walk up to a table or machine and press {interact_touch} to sit down. On a phone, choose a denomination and betting spot, then tap + to add that chip or − to remove it; selecting alone does not bet. Tablets keep individual chip buttons. Rules explains the game; Leave returns you to the floor between rounds.", "touch"],
	["Virtual funds", "Casino funds are virtual city money. They cannot be purchased with real money, withdrawn, exchanged or redeemed for prizes. Wins and losses affect only your simulated city treasury."],
	["Limits and the treasury", "Each resort has its own table minimum and maximum, and a bet can never exceed the treasury. The city treasury pays every bet and collects every win; the Desert Dispatch notices big nights."],
	["Big bets", "A bet, a double or a split that puts more than half of the treasury at risk in one round asks first. Choose Confirm bet or Cancel; pressing the same button again never confirms."],
	["Recall elections", "Leave a casino having lost more than half of what the city had when you walked in, and voters get a recall election six months later. Win it back before you step outside and nothing happens; the table warns you when you cross the line. On election day your approval decides it: the lower it is, the likelier you are removed from office, with a little luck either way. Only one recall can be pending at a time."],
	["Tables with a controller", "The D-pad or the left stick moves between the table, the chips and the buttons; hold a direction on the table to keep moving. On the table it chooses a betting spot or a poker card, and the bottom face button puts the chosen chip there or holds the card. The right face button answers no to a question, finishes an animation, then leaves the table between rounds."],
	["#Where to find things"],
	["Settings → Controls", "Change keyboard bindings, look sensitivity and vertical inversion."],
	["Gamepad in Build", "Left stick pans, bumpers zoom, and the left face button rotates, even while a tool button is highlighted. Start pauses the city and resumes it at its last speed. The right trigger speeds the city up and the left trigger slows it down. Right stick points, and the bottom face button clicks or drags. D-pad moves between tools and through menus, the bottom button confirms, and the right button goes back."],
	["Gamepad in Explore", "Left stick moves, right stick looks, and the bottom face button interacts. Press the left stick to sprint. The left face button jumps or brakes. The left bumper switches weapons and the right bumper swings. Triggers accelerate and reverse on the ground, and climb and descend in flight. The top face button cycles the camera. Select opens and closes the map. Start or the right face button opens the Explore menu."],
	["Gamepad and names", "No step needs typing. New City, Save As and Rename City open with a name filled in, and Another Name picks a new city name. Sign text, street names, the mayor name and place search are optional and need a keyboard to change. The D-pad leaves a text field and the right button closes it."],
	["Reports", "Review your budget, graphs, population, industries, ordinances, newspaper, maps and neighbors."],
	["Reports → Advisors", "Hear what the city needs most right now, urgent problems first, with the evidence behind each recommendation and what to try."],
	["Disasters → Next Damaged Site", "When an emergency is over, a Damage Report lists what the city lost. Next Damaged Site, on the report and in the Disasters menu, shows each damaged place in turn until you have seen them all."],
	["View", "Choose zoom and overlays; show or hide traffic, labels and the minimap."],
	["View → Night Mode", "See the city after dark under a full moon: lit windows, glowing neon, street lamps and headlights. Works in the city view and Explore; it changes only how the city looks.{night_mode_shortcut}"],
	["View → Vegetation Zones", "See your city's ground by elevation and set where desert palms give way to piñon-juniper woodland and then pines. Drag a boundary, switch zones on or off, or choose Automatic to follow the terrain."],
	["Help → Secret Codes", "Try your luck in a founded city. DOUBLEDOWN bets a tenth of the virtual treasury; HIGHROLLER brings city funds and permits; MARKER adds simulated city debt; CHAPEL is just for fun."],
	["iPhone layout", "Tools opens the tool drawer; choosing a tool closes it. Inspect selects tile inspection; beside the portrait camera use Menu → Inspect. Menu contains the city, view and report commands. Details expands the status; Alerts opens current warnings.", "phone"],
	["iPhone / iPad files", "Import Classic City or Load City → Browse opens Files. Pick a city from On My iPhone or On My iPad, Downloads, or another Files location.", "ios"],
	["Android files", "Import Classic City or Load City → Browse opens the system file picker at Downloads, where shared and downloaded cities usually arrive.", "android"],
	["iPhone / iPad sound", "Music and effects play even in Silent mode and mix with music from other apps. Use the volume buttons, or Settings → Sound to set or turn off music and effects.", "ios"],
]

var panel: PanelContainer
var body: VBoxContainer
var sources_dialog: TerrainSourcesDialog
var sources_button: Button
## Brings back a young city's list of first steps; hidden otherwise.
var getting_started_button: Button
## The player's live bindings. Unset, the window uses the host's bindings
## (an ancestor's `controls`) when it opens, else the defaults.
var controls: ControlBindings
var _sim: Simulation
var _grid: Container
## Description labels and their unfilled text, refreshed in place on open
## (the responsive table keeps its own references to the row nodes).
var _descriptions: Array[Label] = []
var _templates: Array[String] = []


func _init() -> void:
	name = "HelpWindow"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	visible = false


func _build() -> void:
	var chrome := UIFactory.make_window_chrome("Playing the Game")
	panel = chrome["root"]
	panel.name = "Panel"
	(chrome["close_button"] as Button).pressed.connect(close)
	body = chrome["body"]
	getting_started_button = UIFactory.make_button("Show the Getting Started List")
	getting_started_button.pressed.connect(_show_getting_started)
	getting_started_button.hide()
	body.add_child(getting_started_button)
	var grid := UIFactory.ResponsiveTable.new()
	grid.columns = 2
	grid.has_headers = false
	grid.headings = ["", ""]
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 3)
	body.add_child(grid)
	_grid = grid
	_fill_rows()
	sources_button = UIFactory.make_button("Terrain Data Sources")
	sources_button.pressed.connect(func() -> void: sources_dialog.open())
	body.add_child(sources_button)
	var privacy := UIFactory.make_button("Privacy")
	privacy.pressed.connect(func() -> void: privacy_requested.emit())
	body.add_child(privacy)
	var done := UIFactory.make_button("Done")
	done.pressed.connect(close)
	(chrome["actions"] as HBoxContainer).add_child(done)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -240
	panel.offset_right = 240
	panel.offset_top = -200
	panel.offset_bottom = 200
	add_child(panel)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	WindowDrag.enable(chrome["title_bar"], panel)
	sources_dialog = TerrainSourcesDialog.new()
	add_child(sources_dialog)


func bind(sim: Simulation) -> void:
	_sim = sim


func refresh() -> void:
	pass


func open() -> void:
	_fill_rows()
	var list := _getting_started()
	getting_started_button.visible = list != null and list.available()
	visible = true


## The game's list of first steps (an ancestor's `getting_started`), or null.
func _getting_started() -> GettingStarted:
	var node := get_parent()
	while node != null:
		var value: Variant = node.get("getting_started")
		if value is GettingStarted: return value
		node = node.get_parent()
	return null


func _show_getting_started() -> void:
	var list := _getting_started()
	close()
	if list != null: list.offer()


## Fill the guide's rows with the current key bindings: built once, then
## their descriptions are refreshed in place.
func _fill_rows() -> void:
	if not is_instance_valid(_grid): return
	var bindings := _bindings()
	# The same predicate as Explore's touch controls decides the audience.
	var touch := MobilePlatform.uses_touch()
	if not _descriptions.is_empty():
		for index: int in _descriptions.size():
			if is_instance_valid(_descriptions[index]): _descriptions[index].text = fill_keys(_templates[index],bindings,touch,OS.get_name(),_is_phone())
		return
	var phone := _is_phone()
	for row in ROWS:
		if row.size() > 2 and not shows_row(String(row[2]),touch,phone):
			continue
		var first := String(row[0])
		if first.begins_with("#"):
			var header := UIFactory.make_section_header(first.substr(1))
			_grid.add_child(header)
			_grid.add_child(Control.new())
			continue
		var key := UIFactory.make_label(first)
		key.custom_minimum_size.x = 160
		key.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_grid.add_child(key)
		var description := UIFactory.make_label(fill_keys(String(row[1]),bindings,touch,OS.get_name(),phone),UITheme.FONT_BODY,UITheme.TEXT_MUTED)
		description.custom_minimum_size.x = 240
		description.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_grid.add_child(description)
		_descriptions.append(description)
		_templates.append(String(row[1]))


## Whether a row tagged desktop, touch, phone (iPhone layout), tablet (touch
## without the iPhone layout), ios or android (touch on that system only)
## belongs in this guide.
static func shows_row(tag: String, touch: bool, phone: bool, os_name: String = OS.get_name()) -> bool:
	match tag:
		"desktop": return not touch
		"touch": return touch
		"phone": return touch and phone
		"tablet": return touch and not phone
		"ios": return touch and os_name == "iOS"
		"android": return touch and os_name == "Android"
	return true


## The iPhone layout moves the top menus into Menu; an iPad keeps them.
func _is_phone() -> bool:
	var node := get_parent()
	while node != null:
		var shell: Variant = node.get("shell")
		if shell is GameShellLayout: return (shell as GameShellLayout).phone_layout
		node = node.get_parent()
	return false


func _bindings() -> ControlBindings:
	if controls != null: return controls
	var node := get_parent()
	while node != null:
		var value: Variant = node.get("controls")
		if value is ControlBindings: return value
		node = node.get_parent()
	return ControlBindings.new()


## Replace each braced binding name in `text` with the bound key captions.
## Trackpad swipes differ by OS: macOS reports a two-finger swipe as panning,
## while Windows and Linux report a vertical swipe as wheel scrolling (zoom).
static func fill_keys(text: String, bindings: ControlBindings, touch: bool = false, os_name: String = OS.get_name(), phone: bool = false) -> String:
	var out := text
	var mac := os_name == "macOS"
	out = out.replace("{speed_menu}", "Menu → Speed" if phone else "the Speed menu")
	out = out.replace("{city_menu}", "Menu → City" if phone else "the City menu")
	out = out.replace("{help_menu}", "Menu → Help" if phone else "Help")
	out = out.replace("{footer_pause}", "the pause button in the footer" if phone else "the speed readout in the footer")
	out = out.replace("{swipe_pan}", "or a two-finger trackpad swipe" if mac else "or a sideways two-finger touchpad swipe")
	out = out.replace("{swipe_zoom}", "" if mac else " (or a vertical two-finger touchpad swipe)")
	out = out.replace("{save_key}", "" if touch else (" (Cmd+S)" if mac else " (Ctrl+S)"))
	out = out.replace("{pan}", _key_set(bindings, [&"pan_forward", &"pan_left", &"pan_back", &"pan_right"]))
	out = out.replace("{move}", _key_set(bindings, [&"move_forward", &"move_left", &"move_back", &"move_right"]))
	out = out.replace("{zoom}", _zoom_keys(bindings))
	var jump := bindings.caption(&"jump", 0)
	var brake := bindings.caption(&"brake", 0)
	out = out.replace("{jump_brake}", "%s jumps or brakes" % jump if jump == brake else "%s jumps, %s brakes" % [jump, brake])
	out = out.replace("{interact_touch}", "Interact" if touch else bindings.caption(&"interact", 0))
	out = out.replace("{night_mode_shortcut}", "" if touch else " Shortcut: %s." % bindings.caption(&"night_mode", 0))
	for action: String in ["pause", "rotate", "bulldoze", "query", "sprint", "jump", "brake", "interact", "ascend", "descend", "explore_map", "explore_camera", "attack", "next_weapon"]:
		out = out.replace("{%s}" % action, bindings.caption(StringName(action), 0))
	return out


## "W/A/S/D or the arrow keys" style text for four direction actions: each
## binding slot that all four actions fill becomes one key set.
static func _key_set(bindings: ControlBindings, actions: Array) -> String:
	var sets := PackedStringArray()
	var values := bindings.values()
	for slot: int in 2:
		var keys := PackedStringArray()
		var codes: Array[int] = []
		for action: StringName in actions:
			var bound: Array = values.get(String(action), [])
			if slot >= bound.size(): break
			codes.append(int(bound[slot]))
			keys.append(bindings.caption(action, slot))
		if keys.size() != actions.size(): continue
		sets.append("the arrow keys" if codes == [KEY_UP, KEY_LEFT, KEY_DOWN, KEY_RIGHT] else "/".join(keys))
	return " or ".join(sets)


## "keys 1–5" while the zoom keys are the digit row in order, else each key.
static func _zoom_keys(bindings: ControlBindings) -> String:
	var keys := PackedStringArray()
	var digits := true
	for level: int in range(1, 6):
		var caption := bindings.caption(StringName("zoom_%d" % level), 0)
		keys.append(caption)
		digits = digits and caption == str(level)
	return "keys 1–5" if digits else "keys " + "/".join(keys)


## Every row's description as shown, one line per row, for checks.
func guide_text() -> String:
	var lines := PackedStringArray()
	for label: Label in _descriptions:
		if is_instance_valid(label): lines.append(label.text)
	return "\n".join(lines)


func close() -> void:
	if not visible:
		return
	sources_dialog.close()
	visible = false
	closed.emit()
