# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The shared finish of the authored models, applied when they load: lot sand in
## the desert's colour, one set of greens, and reflections kept to glass. The
## source GLBs and their imported materials are never changed; a finished
## material is a copy that keeps the original's name, which night mode reads.
extends RefCounted

const Roles := preload("res://scripts/view/city_material_roles.gd")
## Bump whenever finished output changes; it keys the on-disk compiled cache.
const VERSION := 1

const SAND_TEXTURE := preload("res://assets/desert-dreams-3d/surfaces/2f1cf594f7a43cda14a41dab3d5db8e47e749510ed35d4268adbd6475f10a658.jpg")
## Linear tint from the sand image's own average to the desert floor around the
## lots (CityGeometry3D.cell_sand_color over the same image).
const SAND := Color(0.849, 1.03, 1.466)
## Lots map this image over 182 m (some map the unmirrored half over 91 m),
## which is a blur at street level. Both end at 61 m, from the one image.
const SAND_DETAIL := 3.0
const SAND_HALF := "e8ff86d8"
## The zoo maps its sand at its own, finer scale.
const ZOO := 218
const MAYORS_HOUSE := 243

## Linear colours. Shrubs sit with the palms' olive; lawns with the zoo's grass.
const SHRUB := Color(0.085, 0.17, 0.055)
const SHRUB_LIGHT := Color(0.16, 0.25, 0.085)
const LAWN := Color(0.195, 0.296, 0.075)
const LAWN_LIGHT := Color(0.27, 0.37, 0.10)
const LAWN_DARK := Color(0.12, 0.22, 0.065)
## Vacant buildings (red at least 90% of green) keep their dry shrubs.
const DRY := 0.9

## Source material -> matte copy for models that are not compiled per catalog.
static var _matte: Dictionary[Material, Material] = {}


## Finish every surface of a building model that is about to be compiled.
static func apply(root: Node, code: int) -> void:
	_override(root, code, {})


static func _override(node: Node, code: int, done: Dictionary) -> void:
	var part := node as MeshInstance3D
	if part != null and part.mesh != null and part.material_override == null:
		for surface: int in part.mesh.get_surface_count():
			var source := part.get_active_material(surface) as StandardMaterial3D
			if source == null: continue
			if not done.has(source): done[source] = finished(source, code)
			if done[source] != source: part.set_surface_override_material(surface, done[source])
	for child: Node in node.get_children(): _override(child, code, done)


## The finished copy of `source`, or `source` itself when nothing changes.
static func finished(source: StandardMaterial3D, code: int) -> StandardMaterial3D:
	var name := source.resource_name
	if name.begins_with("sand ") or name.begins_with("sand."):
		var sand := _copy_matte(source)
		sand.albedo_color = SAND.linear_to_srgb()
		if code != ZOO and source.albedo_texture != null:
			var half := source.albedo_texture.resource_path.get_file().begins_with(SAND_HALF)
			sand.uv1_scale = source.uv1_scale * (SAND_DETAIL * (0.5 if half else 1.0))
			sand.albedo_texture = SAND_TEXTURE
		return sand
	var green := _green(name, source.albedo_color, code)
	if green.a > 0.0:
		var plant := _copy_matte(source)
		plant.albedo_color = green.linear_to_srgb()
		return plant
	return matte(source)


## A linear green for planting and lawns; alpha 0 leaves the material alone.
static func _green(name: String, authored: Color, code: int) -> Color:
	if name.begins_with("turf_light"): return LAWN_LIGHT
	if name.begins_with("turf") or name == "grass": return LAWN
	if name.begins_with("grass_dark"): return LAWN_DARK
	var linear := authored.srgb_to_linear()
	if linear.r >= linear.g * DRY: return Color(0, 0, 0, 0)
	# The Mayor's House lawn was authored with the shrub material.
	if code == MAYORS_HOUSE and name.begins_with("foliage"): return LAWN
	if name.begins_with("foliage"): return SHRUB
	if name.begins_with("leaflight"): return SHRUB_LIGHT
	return Color(0, 0, 0, 0)


## Explore reflects the sky in glass only. Everything else gives up its
## reflection and keeps its lit colour: a metal's unlit share moves from
## `metallic` into the colour. Glass, signs and night-lit parts are returned as is.
static func matte(source: StandardMaterial3D) -> StandardMaterial3D:
	if reflects(source.resource_name) or keeps_authored(source.resource_name): return source
	return _copy_matte(source)


## Window glass of any model; "Teal canopy" is the cars' and helicopter's.
## Boarded-up `glass_dead` is dusty and stays matte.
static func reflects(name: String) -> bool:
	return (name.contains("glass") and not name.contains("glass_dead")) or name == "Teal canopy"


static func _copy_matte(source: StandardMaterial3D) -> StandardMaterial3D:
	var copy := source.duplicate() as StandardMaterial3D
	copy.albedo_color = _gain(source.albedo_color, Vector3.ONE * (1.0 - source.metallic))
	copy.metallic = 0.0
	copy.metallic_specular = 0.0
	return copy


static func _gain(color: Color, gain: Vector3) -> Color:
	var linear := color.srgb_to_linear()
	return Color(linear.r * gain.x, linear.g * gain.y, linear.b * gain.z, color.a).linear_to_srgb()


## Signs, and everything that lights up at night, look as they were made.
static func keeps_authored(name: String) -> bool:
	return name.begins_with("sign_") or Roles.role_for(name) != Roles.Role.NONE


## One shared matte copy per source, for vehicles and street lamps.
static func shared_matte(source: Material) -> Material:
	var standard := source as StandardMaterial3D
	if standard == null: return source
	if not _matte.has(source): _matte[source] = matte(standard)
	return _matte[source]


static func matte_visual(node: Node) -> void:
	var part := node as MeshInstance3D
	if part != null and part.mesh != null:
		for surface: int in part.mesh.get_surface_count():
			var source := part.get_active_material(surface)
			var shared := shared_matte(source)
			if shared != source: part.set_surface_override_material(surface, shared)
	for child: Node in node.get_children(): matte_visual(child)
