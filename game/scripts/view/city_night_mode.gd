# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Night mode for the 3D city: full-moon light, a moonlit Explore sky, glow, lit
## windows, neon, vehicle lamps and street-lamp pools. Presentation only. It
## never reads or writes city data, saves or any random stream the game uses.
##
## Day is the untouched original: at amount 0 every material and environment
## property it changed is restored, and its shader terms multiply by zero.
class_name CityNightMode
extends Node

const Globals := preload("res://scripts/view/city_night_globals.gd")
const Signatures := preload("res://scripts/view/casino_night_signatures.gd")
const SpheroidShow := preload("res://scripts/view/spheroid_night_show.gd")
const DriveInShow := preload("res://scripts/view/drive_in_night_show.gd")
const StadiumFloodlights := preload("res://scripts/view/stadium_floodlights_3d.gd")
const NightBudget := preload("res://scripts/view/night_frame_budget.gd")

const SIGN_BACKLIGHT := preload("res://shaders/casino_sign.gdshader")

const FADE_SECONDS := 1.5

## Material roles, found by material name in the authored models.
enum Role { NONE, WINDOW, WINDOW_DIM, NEON, SIGN, HEADLIGHT, TAILLIGHT, INDICATOR, STREET_LAMP, LOGO, FLAG }
const ROLE_NAMES := {
	"glass": Role.WINDOW, "glass_light": Role.WINDOW, "resort_glass": Role.WINDOW,
	"glass_dark": Role.WINDOW_DIM,
	"sign_neon_amber": Role.NEON, "sign_neon_ivory": Role.NEON, "sign_neon_teal": Role.NEON,
	"resort_lamp": Role.NEON, "warm_light": Role.NEON,
	"sign_ivory": Role.SIGN, "sign_gold": Role.SIGN, "sign_teal": Role.SIGN, "sign_coral": Role.SIGN,
	"sign_teal_enamel": Role.SIGN, "sign_teal_face": Role.SIGN, "resort_sign": Role.SIGN,
	"traffic_light": Role.HEADLIGHT, "Ivory lamp": Role.HEADLIGHT,
	"Red lamp": Role.TAILLIGHT, "Amber lamp": Role.INDICATOR,
	"street_lamp_glow": Role.STREET_LAMP,
	# Logo cabinets stay painted and dark; only their authored channel letters,
	# glass and bulbs glow. Each material retains its own emission color.
	"sign_logo_letters": Role.LOGO, "sign_logo_neon_a": Role.LOGO,
	"sign_logo_neon_b": Role.LOGO, "sign_logo_bulbs": Role.LOGO,
	# Preserve the Ikurrina's red field, green saltire and white cross on
	# their own depth-tested cloth surfaces, with no additive copies.
	"flag_red": Role.FLAG, "flag_green": Role.FLAG, "flag_white": Role.FLAG,
}
## Emission energy at full night for each role (NEON scales its own energy).
const ENERGY := {Role.WINDOW: 1.6, Role.WINDOW_DIM: .6, Role.NEON: 2.4, Role.SIGN: .85,
	Role.HEADLIGHT: 2.6, Role.TAILLIGHT: 1.8, Role.INDICATOR: 1.1, Role.STREET_LAMP: 3.2, Role.FLAG: .55}
const WINDOW_WARMTH := Color(1.0,.80,.52)
## World-space window cells: about two metres wide and one storey tall.
const WINDOW_SCALE := Vector3(1.0/(8.0*.125),1.0/(8.0*.21),1.0/(8.0*.125))
## Casinos glow harder than ordinary buildings.
const CASINO_BOOST := {Role.NEON: 1.2, Role.SIGN: 1.3}
## Resort halls (render layer 21) keep their own interior lighting.
const INTERIOR_LAYER := 1 << 20

const DAY_BACKGROUND := Color(0.16,0.22,0.27)
const NIGHT_BACKGROUND := Color(0.025,0.035,0.075)
## A full moon over the desert: bright enough for silver-blue shadows.
const MOON := Color(0.68,0.76,1.0)
const NIGHT_AMBIENT := Color(0.56,0.64,0.95)
const SUN_NIGHT_SCALE := .40
const AMBIENT_NIGHT_SCALE := .42

signal changed(enabled: bool)

var enabled := false
## 0 by day, 1 at night; fades between them over FADE_SECONDS.
var amount := 0.0
var _view: Node
## Material instance id -> {"material", "role", "saved"}.
var _prepared: Dictionary = {}
## Instance ids of casino glass materials. The batcher draws the same material
## from a node outside the casino's lot, where it must not be taken for
## ordinary glass.
var _casino_glass: Dictionary = {}
var _pending: Array[Node] = []
var _pending_head := 0
var _watching := false
var _night_sky: Sky
var _applied_explore: Environment
var _applied_amount := -1.0
## Neon, ground wash and searchlights on casinos while it is night.
var casinos: CityCasinoLights3D
var spheroid: Node3D
## Films and parked cars at drive-in theaters while it is night.
var drive_ins: DriveInNightShow
var _stadium_floodlights: StadiumFloodlights
var _casinos_dirty := false
var _dusk: NightBudget
var _incomplete_dusk := false
var _paced_night := false

static var _window_texture: ImageTexture
static var _star_texture: ImageTexture
## Materials currently carrying night emission, across all views. The model
## cache must not persist them in this state.
static var _modified_count := 0

static func materials_modified() -> bool:
	return _modified_count > 0

## How many views hold each of those materials, by instance id.
static var _lit_materials: Dictionary = {}

## Whether `material` currently carries night emission in any view. Every
## other material is in its day state.
static func lights(material: Material) -> bool:
	return material != null and _lit_materials.has(material.get_instance_id())

static func _note_lit(id: int, on: bool) -> void:
	var count := int(_lit_materials.get(id,0)) + (1 if on else -1)
	if count > 0: _lit_materials[id] = count
	else: _lit_materials.erase(id)

func bind(view: Node) -> void:
	_view = view
	Globals.ensure()
	if view.has_signal("geometry_rebuilt"): view.geometry_rebuilt.connect(_on_geometry_rebuilt)

## Turn night on or off. `instant` skips the dusk/dawn fade.
func set_enabled(on: bool, instant: bool = false) -> void:
	if on != enabled:
		enabled = on
		changed.emit(on)
	if not on or instant:
		if _dusk != null: _incomplete_dusk = true
		_cancel_dusk()
	if instant:
		var finish_setup := on and _incomplete_dusk and amount > 0.0
		_incomplete_dusk = false
		_paced_night = false
		if finish_setup:
			_collect(_world())
			_rebuild_effects()
		_set_amount(1.0 if on else 0.0)
	set_process(true)

func is_transitioning() -> bool:
	return amount != (1.0 if enabled else 0.0) or (enabled and _incomplete_dusk)

func _ready() -> void:
	set_process(true)

func _exit_tree() -> void:
	_set_amount(0.0)
	_watch(false)

func _process(delta: float) -> void:
	var target := 1.0 if enabled else 0.0
	if amount != target:
		var step := delta/FADE_SECONDS if delta > 0.0 else 0.0
		_set_amount(move_toward(amount,target,step),true)
	if _dusk == null and enabled and amount > 0.0:
		if _incomplete_dusk:
			_dusk = NightBudget.new(get_tree())
			_build_dusk(_dusk)
		elif _casinos_dirty:
			_casinos_dirty = false
			if _paced_night:
				_dusk = NightBudget.new(get_tree())
				_refresh_dusk(_dusk)
			else:
				_ensure_casinos().refresh()
				_ensure_spheroid().refresh()
				_ensure_drive_ins().refresh()
	if _dusk == null and not _pending.is_empty():
		_prepare_pending(Time.get_ticks_usec()+NightBudget.SLICE_USEC)
	# Mods and Explore entry replace the camera environment; restate night.
	var explore := _explore_environment()
	if explore != null and explore != _applied_explore and (amount > 0.0 or _applied_explore != null):
		_apply_environment()
	if amount == target and _pending.is_empty() and amount == 0.0: set_process(false)

func _cancel_dusk() -> void:
	if _dusk == null: return
	_dusk.active = false
	_dusk = null


func _build_dusk(budget: NightBudget) -> void:
	# The world remains live during dusk. Traverse only current nodes, with
	# additions covered by the ordinary node-added watcher.
	var world := _world()
	var stack: Array[Node] = []
	var seen_meshes := {}
	if world != null: stack.append(world)
	while not stack.is_empty():
		if budget.due() and not (await budget.next_frame()): return
		var node: Variant = stack.pop_back()
		if not is_instance_valid(world): break
		if not is_instance_valid(node) or (node != world and not world.is_ancestor_of(node)): continue
		if node is GeometryInstance3D: _collect_instance(node,_code_of(node,world),seen_meshes)
		var children: Array[Node] = node.get_children()
		for i: int in range(children.size()-1,-1,-1): stack.append(children[i])
	if not (await budget.next_frame()): return
	await _ensure_casinos().refresh_during_dusk(budget)
	if not budget.active or not (await budget.next_frame()): return
	_ensure_spheroid().rebuild()
	if not (await budget.next_frame()): return
	await _ensure_drive_ins().rebuild(budget)
	if not budget.active: return
	_incomplete_dusk = false
	_dusk = null


func _refresh_dusk(budget: NightBudget) -> void:
	await _ensure_casinos().refresh_during_dusk(budget)
	if not budget.active: return
	_ensure_spheroid().refresh()
	await _ensure_drive_ins().refresh_during_dusk(budget)
	if budget.active: _dusk = null


func _rebuild_effects() -> void:
	_ensure_casinos().refresh()
	_ensure_spheroid().rebuild()
	_ensure_drive_ins().rebuild()


func _set_amount(value: float, staged: bool = false) -> void:
	value = clampf(value,0.0,1.0)
	var entering := value > 0.0 and amount == 0.0
	if entering:
		_watch(true)
		if staged:
			_incomplete_dusk = true
			_paced_night = true
		else:
			_collect(_world())
	amount = value
	if not staged: _prepare_pending()
	Globals.set_night(amount)
	_apply_environment()
	if entering: _refresh_stadiums()
	if is_instance_valid(_stadium_floodlights):
		if amount > 0.0: _stadium_floodlights.set_amount(amount)
		else: _stadium_floodlights.clear()
	for record: Dictionary in _prepared.values(): _apply_material(record)
	if entering and not staged: _rebuild_effects()
	if amount == 0.0:
		_cancel_dusk()
		_incomplete_dusk = false
		_restore_all()
		_watch(false)
		_casinos_dirty = false
		if casinos != null and is_instance_valid(casinos): casinos.clear()
		if is_instance_valid(spheroid): spheroid.clear()
		if is_instance_valid(drive_ins): drive_ins.clear()
	_applied_amount = amount

## Night-related lighting factors for RenderQuality.
func sun_scale() -> float: return lerpf(1.0,SUN_NIGHT_SCALE,amount)
func ambient_scale() -> float: return lerpf(1.0,AMBIENT_NIGHT_SCALE,amount)

func _ensure_casinos() -> CityCasinoLights3D:
	if casinos == null:
		casinos = CityCasinoLights3D.new()
		casinos.name = "CasinoNightLights"
		casinos.bind(_view)
		var world := _world()
		if world != null: world.add_child(casinos)
	return casinos

func _on_geometry_rebuilt(_revision: int) -> void:
	_mark_casinos()
	if amount > 0.0: _refresh_stadiums()


func _refresh_stadiums() -> void:
	if not is_instance_valid(_view) or not ("buildings" in _view): return
	var buildings := _view.buildings as CityBuildings3D
	if not is_instance_valid(buildings): return
	if not is_instance_valid(_stadium_floodlights):
		if buildings.stadium_lots.is_empty(): return
		_stadium_floodlights = StadiumFloodlights.new()
		_stadium_floodlights.name = "StadiumFloodlights"
		buildings.visibility_changed.connect(func() -> void:
			if is_instance_valid(_stadium_floodlights): _stadium_floodlights.visible = buildings.visible)
		_world().add_child(_stadium_floodlights)
	_stadium_floodlights.visible = buildings.visible
	_stadium_floodlights.refresh(buildings.stadium_lots, buildings.global_transform)
	_stadium_floodlights.set_amount(amount)


func _mark_casinos() -> void:
	if amount <= 0.0: return
	_casinos_dirty = true
	set_process(true)

func _ensure_spheroid() -> Node3D:
	if not is_instance_valid(spheroid):
		spheroid = SpheroidShow.new()
		spheroid.name = "SpheroidNightShow"
		spheroid.bind(_view)
		var world := _world()
		if world != null: world.add_child(spheroid)
	return spheroid

func _ensure_drive_ins() -> DriveInNightShow:
	if not is_instance_valid(drive_ins):
		drive_ins = DriveInShow.new()
		drive_ins.name = "DriveInNightShow"
		drive_ins.bind(_view)
		var world := _world()
		if world != null: world.add_child(drive_ins)
	return drive_ins

func _world() -> Node:
	return _view.world if _view != null and "world" in _view else null

func _explore_environment() -> Environment:
	if _view == null or not _view.has_method("exploration_camera"): return null
	var camera: Camera3D = _view.exploration_camera()
	return camera.environment if is_instance_valid(camera) else null

# --- lighting -------------------------------------------------------------

func _apply_environment() -> void:
	var world := _world()
	if world == null: return
	var mobile := RenderingServer.get_current_rendering_method() == "mobile"
	for child: Node in world.get_children():
		if child is DirectionalLight3D:
			var sun := child as DirectionalLight3D
			sun.light_color = Color.WHITE.lerp(MOON,amount)
			sun.light_energy = (0.7 if mobile else 0.325)*sun_scale()
			for part: Node in sun.get_children():
				if part is DirectionalLight3D and part.sky_mode == DirectionalLight3D.SKY_MODE_SKY_ONLY:
					# The sky's sun disc becomes the full moon.
					part.light_color = Color(1.0,.96,.88).lerp(Color(.94,.96,1.0),amount)
					part.light_energy = lerpf(1.0,.9,amount)
		elif child is WorldEnvironment and child.environment != null:
			var environment: Environment = child.environment
			environment.background_color = DAY_BACKGROUND.lerp(NIGHT_BACKGROUND,amount)
			_apply_shared(environment,mobile)
	var explore := _explore_environment()
	if explore != null:
		_apply_shared(explore,mobile)
		if amount > 0.0:
			if _night_sky == null: _night_sky = _make_night_sky()
			_tint_sky(_night_sky)
			explore.sky = _night_sky
		elif _night_sky != null and explore.sky == _night_sky:
			explore.sky = preload("res://assets/environment/desert_day_sky.tres")
		_applied_explore = explore if amount > 0.0 else null
	# A headset tier keeps glow off and tints its haze with the night; so does
	# the haze that ends a Balanced or Performance Explore view on a screen.
	if _view.has_method("update_explore_haze"): _view.update_explore_haze()
	VrRenderProfile.reimpose(_view)

func _apply_shared(environment: Environment, mobile: bool) -> void:
	# A mod's daylight preset owns ambient colour by day; night tints it.
	if not environment.has_meta(&"night_day_ambient"):
		environment.set_meta(&"night_day_ambient",environment.ambient_light_color)
	var day_ambient: Color = environment.get_meta(&"night_day_ambient")
	environment.ambient_light_color = day_ambient.lerp(day_ambient*NIGHT_AMBIENT,amount)
	environment.ambient_light_energy = (0.4 if mobile else 0.195)*ambient_scale()
	if amount == 0.0: environment.remove_meta(&"night_day_ambient")
	environment.glow_enabled = amount > 0.0
	if amount > 0.0:
		environment.glow_intensity = .75*amount
		environment.glow_strength = 1.0
		environment.glow_bloom = 0.0
		environment.glow_hdr_threshold = .9
		environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
		for level: int in 7: environment.set_glow_level(level,1.0 if level in [1,2,3,4] else 0.0)

func _make_night_sky() -> Sky:
	var day: Sky = preload("res://assets/environment/desert_day_sky.tres")
	var sky := day.duplicate(true) as Sky
	var material := sky.sky_material as ProceduralSkyMaterial
	if material != null:
		material.resource_name = "Nevada night"
		material.sky_cover = star_texture()
	return sky

func _tint_sky(sky: Sky) -> void:
	var material := sky.sky_material as ProceduralSkyMaterial
	var day := preload("res://assets/environment/desert_day_sky.tres").sky_material as ProceduralSkyMaterial
	if material == null or day == null: return
	var t := amount
	# Moonlit sky: deep blue rather than black.
	material.sky_top_color = day.sky_top_color.lerp(Color(0.03,0.06,0.15),t)
	# The city's own glow warms just the horizon: the Las Vegas light dome.
	material.sky_horizon_color = day.sky_horizon_color.lerp(Color(0.20,0.15,0.20),t)
	material.sky_curve = lerpf(day.sky_curve,.06,t)
	material.ground_horizon_color = day.ground_horizon_color.lerp(Color(0.14,0.10,0.11),t)
	material.ground_bottom_color = day.ground_bottom_color.lerp(Color(0.03,0.025,0.03),t)
	material.sky_energy_multiplier = lerpf(day.sky_energy_multiplier,.8,t)
	material.sky_cover_modulate = Color(1,1,1,t)
	# A crisp lunar disc with a soft halo.
	material.sun_angle_max = lerpf(day.sun_angle_max,1.6,t)
	material.sun_curve = lerpf(day.sun_curve,.04,t)

# --- materials ------------------------------------------------------------

static func role_for(material_name: String) -> int:
	var base := material_name.get_slice(" • ",0).strip_edges()
	var dot := base.rfind(".")
	if dot > 0 and base.substr(dot+1).is_valid_int(): base = base.substr(0,dot)
	return int(ROLE_NAMES.get(base,Role.NONE))

func _watch(on: bool) -> void:
	if on == _watching or not is_inside_tree(): return
	_watching = on
	if on: get_tree().node_added.connect(_node_added)
	elif get_tree().node_added.is_connected(_node_added): get_tree().node_added.disconnect(_node_added)

func _node_added(node: Node) -> void:
	if node is GeometryInstance3D: _pending.append(node)
	elif node.has_meta("code") and (Signatures.has(int(node.get_meta("code"))) or int(node.get_meta("code")) in [Buildings.NEON_DOME,DriveInShow.code()]): _mark_casinos()
	set_process(true)

func _prepare_pending(deadline: int = -1) -> void:
	var world := _world()
	while _pending_head < _pending.size():
		var node: Variant = _pending[_pending_head]
		_pending_head += 1
		if is_instance_valid(node) and world != null and world.is_ancestor_of(node): _collect_instance(node,_code_of(node,world))
		if deadline >= 0 and Time.get_ticks_usec() >= deadline: break
	if _pending_head == _pending.size():
		_pending.clear()
		_pending_head = 0

## The building code of the lot holding `node`, or -1.
static func _code_of(node: Node, world: Node) -> int:
	var at := node
	while at != null and at != world:
		if at.has_meta("code"): return int(at.get_meta("code"))
		at = at.get_parent()
	return -1

func _collect(root: Node, code: int = -1) -> void:
	if root == null: return
	if root.has_meta("code"): code = int(root.get_meta("code"))
	if root is GeometryInstance3D: _collect_instance(root,code)
	for child: Node in root.get_children(): _collect(child,code)

func _collect_instance(node: Node, code: int = -1, seen_meshes: Variant = null) -> void:
	var instance := node as GeometryInstance3D
	if instance == null or instance.layers & INTERIOR_LAYER: return
	if instance.material_override != null: _consider(instance.material_override,code)
	var mesh: Mesh = null
	if instance is MeshInstance3D:
		mesh = (instance as MeshInstance3D).mesh
		for surface: int in (instance as MeshInstance3D).get_surface_override_material_count():
			_consider((instance as MeshInstance3D).get_surface_override_material(surface),code)
	elif instance is MultiMeshInstance3D and (instance as MultiMeshInstance3D).multimesh != null:
		mesh = (instance as MultiMeshInstance3D).multimesh.mesh
	if mesh != null:
		if seen_meshes != null and not Signatures.has(code):
			# A repeated ordinary mesh contributes the same base materials.
			# Casino roles and instance overrides keep their own checks.
			if seen_meshes.has(mesh): return
			seen_meshes[mesh] = true
		for surface: int in mesh.get_surface_count(): _consider(mesh.surface_get_material(surface),code)

func _consider(material: Material, code: int = -1) -> void:
	var base := material as BaseMaterial3D
	if base == null: return
	var casino := Signatures.has(code)
	if _casino_glass.has(base.get_instance_id()): return
	var existing: Dictionary = _prepared.get(base.get_instance_id(),{})
	# Casino glass is lit pane by pane by CityCasinoLights3D, not by material.
	if casino and role_for(base.resource_name) in [Role.WINDOW, Role.WINDOW_DIM]:
		_casino_glass[base.get_instance_id()] = true
		if not existing.is_empty():
			for key: String in existing.saved: base.set(key,existing.saved[key])
			_prepared.erase(base.get_instance_id())
			_modified_count -= 1
			_note_lit(base.get_instance_id(),false)
		return
	if not existing.is_empty():
		# A batch can reach a casino material before its lot does.
		if casino and int(existing.code) != code:
			for key: String in existing.saved: base.set(key,existing.saved[key])
			existing.code = code
			_setup(base,existing.role,existing.saved,code)
			_apply_material(existing)
		return
	var role := role_for(base.resource_name)
	if role == Role.NONE: return
	var record := {"material":base,"role":role,"saved":_save(base),"code":code if casino else -1}
	_prepared[base.get_instance_id()] = record
	_modified_count += 1
	_note_lit(base.get_instance_id(),true)
	_setup(base,role,record.saved,record.code)
	_apply_material(record)

const _SAVED := ["emission_enabled","emission","emission_energy_multiplier","emission_operator","emission_texture",
	"uv1_triplanar","uv1_world_triplanar","uv1_scale","uv1_triplanar_sharpness"]

static func _save(material: BaseMaterial3D) -> Dictionary:
	var saved := {}
	for key: String in _SAVED: saved[key] = material.get(key)
	return saved

static func _setup(material: BaseMaterial3D, role: int, saved: Dictionary, code: int = -1) -> void:
	var signature: Dictionary = Signatures.of(code)
	match role:
		Role.WINDOW, Role.WINDOW_DIM:
			material.emission_enabled = true
			material.emission = WINDOW_WARMTH
			# Windows light by world position, so no two buildings match.
			# Glass has no other texture, so world triplanar only places these.
			if material.albedo_texture == null and material.normal_texture == null:
				material.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				material.emission_texture = window_texture()
				material.uv1_triplanar = true
				material.uv1_world_triplanar = true
				material.uv1_scale = WINDOW_SCALE
				material.uv1_triplanar_sharpness = 8.0
		Role.NEON:
			material.emission_enabled = true
			if not signature.is_empty() and material.emission == Color.BLACK: material.emission = signature.a
			if not bool(saved.emission_enabled) or material.emission == Color.BLACK:
				material.emission = material.albedo_color
		Role.LOGO:
			if Buildings.is_arcology(code) and material.albedo_texture != null \
					and material.emission_texture != null and material.next_pass == null:
				# Only the illustrated faces need a pass to remove at dawn.
				saved.next_pass = material.next_pass
				var panel := ShaderMaterial.new()
				panel.shader = SIGN_BACKLIGHT
				panel.set_shader_parameter("artwork",material.albedo_texture)
				panel.set_shader_parameter("lights",material.emission_texture)
				panel.set_shader_parameter("pale_panel",code in [Buildings.ARCOLOGY_JUNCTION,Buildings.ARCOLOGY_WOOLIER])
				panel.set_shader_parameter("ribbon",code == Buildings.ARCOLOGY_ALIBI)
				panel.set_shader_parameter("portrait",code in [
					Buildings.ARCOLOGY_COMSTOCK,Buildings.ARCOLOGY_BODDY,Buildings.ARCOLOGY_STOCKGROWERS])
				material.next_pass = panel
			else:
				material.emission_enabled = true
		Role.HEADLIGHT:
			material.emission_enabled = true
			material.emission = Color(1.0,.93,.78)
		Role.TAILLIGHT:
			material.emission_enabled = true
			material.emission = Color(1.0,.12,.06)
		Role.INDICATOR:
			material.emission_enabled = true
			material.emission = Color(1.0,.55,.12)
		Role.STREET_LAMP:
			material.emission_enabled = true
			material.emission = Color(1.0,.82,.58)
		_:
			material.emission_enabled = true
			material.emission = material.albedo_color

func _apply_material(record: Dictionary) -> void:
	var material: BaseMaterial3D = record.material
	if not is_instance_valid(material): return
	var role: int = record.role
	var boost: float = CASINO_BOOST.get(role,1.0) if int(record.get("code",-1)) >= 0 else 1.0
	if role == Role.NEON:
		var day: float = record.saved.emission_energy_multiplier if record.saved.emission_enabled else 0.0
		material.emission_energy_multiplier = lerpf(day,maxf(day,1.0)*float(ENERGY[role])*boost,amount)
	elif role == Role.LOGO:
		# The panel fades with scdd_night. Leave its day emission alone.
		if record.saved.has("next_pass"): return
		var day: float = record.saved.emission_energy_multiplier if record.saved.emission_enabled else 0.0
		# The importer may fold a sub-unit glTF emission strength into its
		# color. Fade that dim day color toward full gain for a light map, or
		# the glass's own color, instead of multiplying a permanently dim tint.
		var target := Color.WHITE if material.emission_texture != null else material.albedo_color
		material.emission = (record.saved.emission as Color).lerp(target,amount)
		material.emission_energy_multiplier = lerpf(day,3.2 if material.emission_texture != null else 1.8,amount)
	else:
		material.emission_energy_multiplier = float(ENERGY[role])*boost*amount

func _restore_all() -> void:
	for record: Dictionary in _prepared.values():
		var material: BaseMaterial3D = record.material
		if not is_instance_valid(material): continue
		for key: String in record.saved: material.set(key,record.saved[key])
	_modified_count -= _prepared.size()
	for id: int in _prepared: _note_lit(id,false)
	_prepared.clear()
	_casino_glass.clear()
	_pending.clear()
	_pending_head = 0

# --- textures -------------------------------------------------------------

## A tileable 8×8 block of windows: most lit warm, some cool or dark, with
## thin mullions and floor slabs. Fixed seed; never touches the game's RNG.
static func window_texture() -> ImageTexture:
	if _window_texture != null: return _window_texture
	var rng := RandomNumberGenerator.new()
	rng.seed = 6035223
	var image := Image.create(64,64,false,Image.FORMAT_RGBA8)
	for cy: int in 8:
		for cx: int in 8:
			var roll := rng.randf()
			var color := Color(0.04,0.04,0.05)
			if roll > .30:
				var bright := rng.randf_range(.55,1.0)
				var tint := Color(1.0,.92,.78) if roll < .82 else (Color(.72,.86,1.0) if roll < .93 else Color(.70,1.0,.90))
				color = tint*bright
			for py: int in 8:
				for px: int in 8:
					var frame := px == 0 or py == 0 or py == 7
					image.set_pixel(cx*8+px,cy*8+py,Color(color.r*.25,color.g*.25,color.b*.25) if frame else color)
	image.generate_mipmaps()
	_window_texture = ImageTexture.create_from_image(image)
	return _window_texture

## Equirectangular star field for the night sky's cover texture. Only the
## brighter stars: full moonlight washes out the faint ones.
static func star_texture() -> ImageTexture:
	if _star_texture != null: return _star_texture
	var rng := RandomNumberGenerator.new()
	rng.seed = 358949
	var width := 2048
	var height := 1024
	var image := Image.create(width,height,false,Image.FORMAT_RGBA8)
	image.fill(Color(0,0,0,0))
	for i: int in 1100:
		# Uniform over the upper sky; the lower half stays under the horizon.
		var y := int(acos(rng.randf_range(0.04,1.0))/PI*height)
		var x := rng.randi_range(0,width-1)
		var level := pow(rng.randf(),3.0)*.7+.25
		var tint := Color(1.0,.95,.85) if rng.randf() < .6 else Color(.80,.88,1.0)
		image.set_pixel(x,y,Color(tint.r,tint.g,tint.b,level))
		if level > .8 and x+1 < width: image.set_pixel(x+1,y,Color(tint.r,tint.g,tint.b,level*.5))
	_star_texture = ImageTexture.create_from_image(image)
	return _star_texture
