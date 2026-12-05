# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Run after changing a casino GLB, the mesh compiler or the pane extractor.
## godot --headless --path game --script res://tools/bake_casino_window_panes.gd
extends SceneTree


func _initialize() -> void:
	_bake.call_deferred()


func _bake() -> void:
	var catalog := CityModelCatalog.new()
	catalog.compiled_cache_enabled = false
	if catalog.load_manifest(CityModelCatalog.ROOT+"catalog.json") != OK:
		quit(1)
		return
	var signatures := preload("res://scripts/view/casino_night_signatures.gd")
	var entries := {}
	for code: int in catalog.entries:
		if not signatures.has(code): continue
		var wrapper := catalog.instantiate_model(code)
		if wrapper == null:
			quit(1)
			return
		root.add_child(wrapper)
		var model := wrapper.get_child(0) as Node3D
		var source: String = model.get_meta("night_geometry_source","")
		entries[code] = {"source":source,"sources":CityCasinoLights3D.bake_pane_sources(model)}
		wrapper.free()
	var resource := Resource.new()
	resource.set_meta("version",CityCasinoLights3D.PANE_BAKE_VERSION)
	resource.set_meta("entries",entries)
	var error := ResourceSaver.save(resource,CityCasinoLights3D.PANE_BAKE_PATH,ResourceSaver.FLAG_COMPRESS)
	print("BAKED_CASINO_WINDOW_PANES: ",entries.size()," models; error=",error)
	quit(0 if error == OK and entries.size() == 15 else 1)
