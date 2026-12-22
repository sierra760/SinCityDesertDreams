# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The authored models share one sand, one set of greens and matte surfaces with
## reflecting glass, and their source materials are never changed.
extends "res://tests/test_case.gd"

const Catalog := preload("res://scripts/view/city_model_catalog.gd")
const Finish := preload("res://scripts/view/city_model_finish.gd")
const Lamps := preload("res://scripts/view/city_street_lamps_3d.gd")
const DRY := [138, 139, 170, 171, 172, 173, 196, 197]

func _materials(node: Node, out: Array[StandardMaterial3D]) -> void:
	if node is MeshInstance3D and node.mesh != null and node.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
		for surface: int in node.mesh.get_surface_count():
			var material := node.get_active_material(surface) as StandardMaterial3D
			if material != null and not out.has(material): out.append(material)
	for child: Node in node.get_children(): _materials(child, out)

func _near(color: Color, linear: Color) -> bool:
	var got := color.srgb_to_linear()
	return absf(got.r - linear.r) < .004 and absf(got.g - linear.g) < .004 and absf(got.b - linear.b) < .004

func test_every_catalog_model_is_finished() -> void:
	var catalog := Catalog.new()
	catalog.compiled_cache_enabled = false
	check_eq(catalog.load_manifest(Catalog.ROOT + "catalog.json"), OK)
	var seen := {"sand": 0, "green": 0, "lawn": 0, "glass": 0, "dry": 0}
	for code: int in catalog.entries:
		var model := catalog.instantiate_model(code)
		check(model != null, "model %d loads" % code)
		if model == null: continue
		var materials: Array[StandardMaterial3D] = []
		_materials(model, materials)
		for material: StandardMaterial3D in materials:
			var name := material.resource_name
			var label := "%d %s" % [code, name]
			if Finish.reflects(name):
				seen.glass += 1
				check(material.metallic_specular > 0.0, label + " still reflects")
			elif not Finish.keeps_authored(name):
				check(material.metallic_specular == 0.0 and material.metallic == 0.0, label + " is matte")
			if name.begins_with("sand ") or name.begins_with("sand."):
				seen.sand += 1
				check(_near(material.albedo_color, Finish.SAND), label + " has the desert's colour")
				if code != Finish.ZOO: check_eq(material.albedo_texture, Finish.SAND_TEXTURE, label + " uses the one sand image")
			elif name.begins_with("foliage"):
				var linear := material.albedo_color.srgb_to_linear()
				if code in DRY:
					seen.dry += 1
					check(linear.r > linear.g * .9, label + " stays dry")
				elif code == Finish.MAYORS_HOUSE:
					seen.lawn += 1
					check(_near(material.albedo_color, Finish.LAWN), label + " is a lawn")
				else:
					seen.green += 1
					check(_near(material.albedo_color, Finish.SHRUB), label + " is the shared shrub green")
			elif name.begins_with("turf") and not name.begins_with("turf_light"):
				seen.lawn += 1
				check(_near(material.albedo_color, Finish.LAWN), label + " is a lawn")
		model.free()
	for kind: String in seen: check(seen[kind] > 0, "the catalog has %s to check" % kind)

func test_source_materials_and_names_are_kept() -> void:
	var source := StandardMaterial3D.new()
	source.resource_name = "copper"
	source.albedo_color = Color(.5, .4, .3).linear_to_srgb()
	source.metallic = .5
	var copy := Finish.matte(source)
	check(copy != source and source.metallic == .5 and _near(source.albedo_color, Color(.5, .4, .3)), "the source is untouched")
	check_eq(copy.resource_name, "copper", "night mode still finds the material by name")
	check(_near(copy.albedo_color, Color(.25, .2, .15)), "a metal keeps its lit colour")
	for name: String in ["glass.001", "Teal canopy", "sign_gold", "sign_logo_metal", "Ivory lamp", "street_lamp_glow"]:
		source.resource_name = name
		check_eq(Finish.matte(source), source, name + " is left alone")
	for name: String in ["glass_dead", "red_canopy", "teal"]:
		source.resource_name = name
		check(Finish.matte(source) != source, name + " becomes matte")

func test_lamps_and_vehicles_share_the_finish() -> void:
	var meshes: Array[Mesh] = [Lamps._load_mesh(Lamps.ROOT + "street_lamp.glb"), CityTrafficCatalog.mesh_for(&"car")]
	for mesh: Mesh in meshes:
		check(mesh != null, "the mesh loads")
		if mesh == null: continue
		for surface: int in mesh.get_surface_count():
			var material := mesh.surface_get_material(surface) as StandardMaterial3D
			if material == null or Finish.reflects(material.resource_name) or Finish.keeps_authored(material.resource_name): continue
			check_eq(material.metallic_specular, 0.0, material.resource_name + " is matte")
