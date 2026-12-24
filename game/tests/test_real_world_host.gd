# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.
extends "res://tests/exploration/async_test_case.gd"
const MainScene := preload("res://scenes/main.tscn")
const Fixtures := preload("res://tests/real_world/terrain_source_fixtures.gd")
const PortSystem := preload("res://scripts/sim/port_system.gd")
const Fake := preload("res://tests/real_world/fake_terrain_transport.gd")
const FakeMap := preload("res://tests/real_world/fake_map_backend.gd")
const SAVE := "user://saves/real-world-host-active.sc2d"
var host: GameHost
var fake: RefCounted
var candidate: Dictionary
func before_each() -> void:
 host=MainScene.instantiate()
 host.preferences_path="user://real-world-host.cfg"
 check_eq(ViewPreferences.write({"measurement_system":MeasurementUnits.METRIC},host.preferences_path),OK)
 root.add_child(host)
 fake=Fake.new()
 fake.install_flat_objects()
 host.new_city_dialog.terrain_transport_factory=fake.make_transport
 candidate=RealWorldTerrain.convert(Fixtures.packet(),Fixtures.controls(),Fixtures.metadata())
 check(candidate.ok)
func after_each() -> void:
 host.new_city_dialog.close()
 if host.new_city_dialog.terrain_importer!=null:
  host.new_city_dialog.terrain_importer.suspend()
  while not host.new_city_dialog.terrain_importer.is_drained(): await process_frame
 host.free()
 DirAccess.remove_absolute(SAVE)
 await process_frame
 fake=null
func online() -> void:
 # The online check starts only once Real-world terrain is chosen.
 host.new_city_dialog.set_source("real_world")
 for frame in 16:
  fake.advance_clock(0); fake.serve_pending()
  await process_frame
 check(host.new_city_dialog.terrain_importer.is_online_fresh())
func _active() -> void:
 host.start_new_city({"name":"Keep active", "seed":8765})
 host.found_city()
 host.sim.set_speed(GameClock.Speed.FAST)
 host.save_path=SAVE
 check_eq(host.save_city(),OK)
func test_accepted_prebuilt_identity_and_modal_speed_restore() -> void:
 _active()
 var original_active_city := host.sim.city
 host.open_new_city_dialog()
 check_eq(host.modal_depth,1)
 check_eq(host.sim.speed,GameClock.Speed.PAUSED)
 await online()
 host.new_city_dialog.open_real_world()
 check_eq(host.modal_depth,1)
 host.escape()
 check(not host.new_city_dialog.terrain_dialog.visible)
 check(host.new_city_dialog.visible)
 check_eq(host.modal_depth,1)
 check_eq(host.sim.city,original_active_city)
 host.new_city_dialog.accept_real_world(candidate)
 var accepted_preview_city := host.new_city_dialog.preview_city
 host.new_city_dialog.name_edit.text="Terrain handoff"
 host.new_city_dialog.name_edit.text_changed.emit("Terrain handoff")
 check_eq(host.sim.city,original_active_city,"preview metadata never mutates the active city")
 host.new_city_dialog.start()
 var shaped_city := host.sim.city
 check_eq(shaped_city,accepted_preview_city)
 check_eq(host.stage,GameHost.Stage.EDITING)
 check_eq(host.sim.speed,GameClock.Speed.PAUSED)
 check_eq(host.modal_depth,0)
 check_eq(host.editing_params.source,"real_world")
 check_eq(host.editing_params.baseline_base64,Marshalls.raw_to_base64(candidate.baseline))
 check_eq(host.toolbar.regenerate_button.text,"Reset imported terrain")
 check_eq(host.sim.city.name,"Terrain handoff")
func test_cancel_preserves_exact_active_save_and_rng() -> void:
 _active()
 var identity := host.sim.city
 var original_content := FileAccess.get_file_as_bytes(SAVE)
 var original_city := SaveFormat.encode_city(identity)
 var original_snapshot := host.sim.snapshot().duplicate(true)
 var original_rng := host.sim.rng.state()
 var original_path := host.save_path
 host.open_new_city_dialog()
 await online()
 host.new_city_dialog.open_real_world()
 host.new_city_dialog.terrain_dialog.download() # current Ready extraction remains cancellable
 host.escape()
 check_eq(host.modal_depth,1)
 host.escape()
 var cancelled_content := FileAccess.get_file_as_bytes(SAVE)
 check_eq(cancelled_content,original_content)
 check_eq(host.sim.city,identity)
 check_eq(SaveFormat.encode_city(identity),original_city)
 check_eq(host.sim.snapshot(),original_snapshot)
 check_eq(host.sim.rng.state(),original_rng)
 check_eq(host.save_path,original_path)
 check_eq(host.sim.speed,GameClock.Speed.FAST)
 check_eq(host.modal_depth,0)
func test_previous_imported_city_reentry_metadata_cancel_is_detached() -> void:
 host.open_new_city_dialog()
 host.new_city_dialog.accept_real_world(candidate)
 host.new_city_dialog.start()
 var identity := host.sim.city
 var encoded := SaveFormat.encode_city(identity)
 var snapshot := host.sim.snapshot().duplicate(true)
 var rng_state := host.sim.rng.state()
 host.open_new_city_dialog()
 check_eq(host.new_city_dialog.preview_city,null)
 check(host.new_city_dialog.terrain_importer.candidate.is_empty())
 host.new_city_dialog.name_edit.text="Must not reach active city"
 host.new_city_dialog.name_edit.text_changed.emit(host.new_city_dialog.name_edit.text)
 host.new_city_dialog.set_source("real_world")
 host.new_city_dialog.difficulty_button.select(2)
 host.new_city_dialog.difficulty_button.item_selected.emit(2)
 host.new_city_dialog.close()
 check_eq(host.sim.city,identity)
 check_eq(SaveFormat.encode_city(identity),encoded)
 check_eq(host.sim.snapshot(),snapshot)
 check_eq(host.sim.rng.state(),rng_state)
func test_desktop_focus_keeps_online_work_and_drops_gestures() -> void:
 _active()
 host.open_new_city_dialog()
 await online()
 host.new_city_dialog.open_real_world()
 var map := host.new_city_dialog.terrain_dialog.extent_map
 var contact := InputEventScreenTouch.new()
 contact.index=0; contact.position=Vector2(80,80); contact.pressed=true
 map._gui_input(contact)
 check(not map._touches.is_empty())
 host.notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
 check(map._touches.is_empty())
 check(not host._application_suspended,"desktop focus never invokes mobile recovery policy")
 check(host.new_city_dialog.terrain_importer.is_online_fresh(),"switching windows keeps terrain work going")
 host.notification(NOTIFICATION_APPLICATION_FOCUS_IN)
 check_eq(Engine.max_fps,0,"focus restores the full frame rate")
 check_eq(host.modal_depth,1)

func test_cancel_during_planning_drains_without_replacing_active_city() -> void:
 _active()
 var active := host.sim.city
 var encoded := SaveFormat.encode_city(active)
 var rng_state := host.sim.rng.state()
 var saved := FileAccess.get_file_as_bytes(SAVE)
 host.open_new_city_dialog()
 host.new_city_dialog.set_source("real_world")
 for frame in 16:
  fake.advance_clock(0); fake.serve_pending()
  await process_frame
 check(host.new_city_dialog.terrain_importer.is_online_fresh())
 await online()
 host.new_city_dialog.open_real_world()
 var child := host.new_city_dialog.terrain_dialog
 child.fields.side_km.value=0.5
 child.download()
 await process_frame
 check_eq(child._operation,"download")
 check_eq(host.modal_depth,1)
 host.escape()
 check(not child.visible)
 check(host.new_city_dialog.visible)
 check_eq(host.modal_depth,1)
 while not host.new_city_dialog.terrain_importer.is_drained(): await process_frame
 host.escape()
 check_eq(host.modal_depth,0)
 check_eq(host.sim.speed,GameClock.Speed.FAST)
 check_eq(host.sim.city,active)
 check_eq(SaveFormat.encode_city(active),encoded)
 check_eq(host.sim.rng.state(),rng_state)
 check_eq(FileAccess.get_file_as_bytes(SAVE),saved)

func test_damaged_imported_reset_has_touch_readable_reason() -> void:
 host.start_new_city(RealWorldManifest.editing_settings(candidate),candidate.city)
 host.editing_params.baseline_sha256="0".repeat(64)
 host.refresh_toolbar()
 check(host.toolbar.regenerate_button.disabled)
 check_eq(host.toolbar.regenerate_button.text,"Reset imported terrain")
 check("reset_reason_label" in host.toolbar,"disabled imported reset explains itself without hover")
 if not "reset_reason_label" in host.toolbar: return
 var label: Label=host.toolbar.get("reset_reason_label")
 check(label.visible)
 check(label.text.contains("baseline"))
 check_eq(label.autowrap_mode,TextServer.AUTOWRAP_WORD_SMART)
 host.toolbar.set_procedural_regeneration()
 check(not label.visible)
 check_eq(host.toolbar.regenerate_button.text,"Regenerate")

func test_imported_new_city_credits_preferred_mayor_without_rewriting_loaded_author() -> void:
 _active()
 var previous: City=host.sim.city
 var previous_bytes := SaveFormat.encode_city(previous)
 var previous_rng := host.sim.rng.state()
 var previous_state := host.sim.snapshot().duplicate(true)
 host.preferences["mayor_name"]="  River Mayor  "
 host.open_new_city_dialog()
 host.new_city_dialog.accept_real_world(candidate)
 check_eq(host.sim.rng.state(),previous_rng,"acceptance preserves previous simulation RNG")
 var paused_state := host.sim.snapshot().duplicate(true)
 paused_state["speed"]=previous_state["speed"]
 check_eq(paused_state,previous_state,"only established modal speed changes before handoff")
 host.new_city_dialog.start()
 check_eq(host.sim.city,candidate.city)
 check_eq(host.sim.city.mayor,"River Mayor","new imported Shape uses the preferred mayor")
 check_eq(SaveFormat.encode_city(previous),previous_bytes,"new imported creation never edits previous City")
 check(host.regenerate()!=null)
 check_eq(host.sim.city.mayor,"River Mayor","reset retains imported mayor")
 check(host.found_city())
 host.sim.set_speed(GameClock.Speed.PAUSED)
 check_eq(host.sim.city.mayor,"River Mayor","Found retains preferred mayor")
 host.save_path=SAVE
 check_eq(host.save_city(),OK)
 host.preferences["mayor_name"]="Another Mayor"
 check(host.load_city(SAVE))
 check_eq(host.sim.city.mayor,"River Mayor","native load retains stored author")
 check_eq(SaveFormat.encode_city(previous),previous_bytes)

## From the converted coast to a ship at the quay: accept the terrain, found the
## city, zone a shore strip, power it and let the ordinary clock run.
func test_seaport_on_a_real_coast_opens() -> void:
 var coast := RealWorldTerrain.convert(Fixtures.coast_packet(),Fixtures.controls(),Fixtures.metadata())
 check(coast.ok,coast.error)
 if not coast.ok: return
 host.open_new_city_dialog()
 host.new_city_dialog.accept_real_world(coast)
 host.new_city_dialog.start()
 check(host.found_city())
 host.sim.set_speed(GameClock.Speed.PAUSED)
 var city := host.sim.city
 check_eq(city,coast.city,"the founded city is the accepted terrain")
 host.sim.stats.disasters_enabled=false
 city.funds=1000000
 # The first stretch of shore with room for a pier.
 var pier := Vector2i(-1,-1)
 for y in range(40,90):
  for x in range(50,80):
   if pier.x<0 and city.is_flat(x,y) and not city.is_water(x,y) and PortSystem._pier_direction(city,Vector2i(x,y))==Vector2i.RIGHT: pier=Vector2i(x,y)
 check(pier.x>0,"the coast has room for a pier")
 if pier.x<0: return
 check(host.builder.apply(Tools.Kind.SEAPORT,pier-Vector2i(4,3),pier+Vector2i(1,3)).get("applied",false),"seaport zoned")
 check(host.builder.apply(Tools.Kind.COAL_PLANT,pier-Vector2i(8,1)).get("applied",false),"plant built")
 var ports: PortSystem=host.sim.get_system(&"ports")
 var opened := false
 var visited := false
 for month in 120:
  host.sim.advance_days(GameClock.DAYS_PER_MONTH)
  opened=opened or ports.port_report().any(func(report: Dictionary) -> bool: return report.kind==Zones.SEAPORT and report.operating)
  visited=visited or ports.vehicles().any(func(vehicle: Dictionary) -> bool: return vehicle.kind==&"ship")
  if visited: break
 check(city.building.count(Buildings.CRANE)>0,"a crane is built")
 check(opened,"the seaport opens")
 check(visited,"a ship calls")

## Opens the terrain chooser at a size in points; `scale` above 1 is a touch
## device with that backing scale.
func _chooser(points: Vector2i, scale: int, keyboard: int = 0) -> void:
 if scale>1: host.display_layout.refresh_with_mobile_metrics(points*scale,scale,Rect2i(Vector2i.ZERO,points*scale),keyboard*scale,"iOS")
 else: host.display_layout.refresh_with_metrics(points,1.0)
 await _frames(6)
func _frames(count: int) -> void:
 for frame in count: await process_frame
func _shown_share(control: Control) -> float:
 var scroll: Control=host.new_city_dialog.terrain_dialog.panel.get_meta("window_chrome").body_scroll
 var rect := control.get_global_rect()
 return scroll.get_global_rect().grow(0.5).intersection(rect).get_area()/rect.get_area()

func test_chooser_opens_at_its_search_and_shows_a_chosen_place() -> void:
 var child := host.new_city_dialog.terrain_dialog
 var maps := FakeMap.new()
 for part: Object in [child.basemap,child.place_search,child.map_config]: part.request_factory=maps.factory
 child.basemap.configure_disk("")
 child.map_config.configure_cache("")
 var before := InputDevice.last
 for case: Array in [[Vector2i(390,844),3],[Vector2i(375,667),2],[Vector2i(844,390),3],[Vector2i(1024,768),2],[Vector2i(768,1024),2],[Vector2i(1280,720),1],[Vector2i(1280,800),1]]:
  var points: Vector2i=case[0]
  var scale: int=case[1]
  var touch := scale>1
  InputDevice.last=InputDevice.Kind.TOUCH if touch else InputDevice.Kind.KEYBOARD_MOUSE
  root.size=points*scale
  await _chooser(points,scale)
  host.open_new_city_dialog()
  await online()
  if not child.visible: host.new_city_dialog.open_real_world()
  await _frames(6)
  check(_shown_share(child.search_field)>0.99,"%s: the search box is in view on opening"%points)
  var focus := root.gui_get_focus_owner()
  check_eq(focus,child.search_button if touch else child.search_field,"%s: focus does not raise the on-screen keyboard"%points)
  # Type with the on-screen keyboard up, choose the first place, lower it.
  child.search_field.grab_focus()
  if touch: await _chooser(points,scale,200 if points.x>points.y else 330)
  child._search_text_changed("")
  child.search_field.text="Henderson, NV"
  child.search_field.text_changed.emit(child.search_field.text)
  await _frames(6)
  (child.search_results.get_child(0) as Button).pressed.emit()
  await _frames(6)
  check(_shown_share(child.search_status)>0.99,"%s: the confirmation shows at once"%points)
  await _chooser(points,scale)
  await _frames(6)
  check(child.search_status.text.begins_with("Square moved to Henderson"))
  check(_shown_share(child.search_status)>0.99,"%s: the confirmation is in view"%points)
  check(_shown_share(child.extent_map)>(0.6 if points.y<400 else 0.99),"%s: %d%% of the map is in view"%[points,roundi(100*_shown_share(child.extent_map))])
  # Scrolled away, a repeated service check leaves the view alone.
  var scroll: ScrollContainer=child.panel.get_meta("window_chrome").body_scroll
  var touched := InputEventScreenTouch.new()
  touched.pressed=true
  root.push_input(touched,true)
  scroll.scroll_vertical=100000
  await _frames(2)
  var bottom := scroll.scroll_vertical
  child._availability("Checking","Checking terrain services")
  child._availability("Online","Both terrain services are available")
  await _frames(6)
  check(absi(scroll.scroll_vertical-bottom)<=2,"%s: a repeated check does not scroll"%points)
  host.new_city_dialog.close()
  await _frames(3)
 InputDevice.last=before
 root.size=Vector2i(1280,900)
