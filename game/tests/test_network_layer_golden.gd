# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Complete chunked network-layer output of three bundled cities, as actual
## Main projects it. Performance work must not move a vertex: regenerate these
## hashes with tools/golden_networks.gd only for a deliberate geometry change.
##
## Vertex colours are hashed as the 8-bit channels the engine stores in the
## mesh (it truncates each channel to 0..255), not as the floats that feed it.
## The floats can differ in their last bit between platforms where engine
## colour maths goes through the C library: the rubble drapes convert their
## glTF colours with Color.linear_to_srgb(), whose result differs between
## arm64 and x86_64 builds, while the stored colours agree.
extends "res://tests/test_case.gd"
const Hashes := preload("res://tests/fixtures/output_hashes.gd")

const GOLDEN := {
	"La Presa": ["e006975fd60db56edbec5b06fd1ae04c575c5b09bcec8252209bd2d2a6f5620f", "9451ca471f7909beadd1363d70e211490b70143919e95ffda75dff8a8c12d6f6", "18174c539fabfd4e7e900ee7c506236ac2de57a33decbdce9efcb02bd996704f", "6b3e9fc03db3fdb52d5111c96d2953ca44065f800a99bf7d1257fff062ecd181", "ba99c6405c1981c1b353a3badbfc5299c6fa9e735860adce2759c4744733b950"],
	"Valle del Mar": ["543cd621f71660a2d57c7ada60c58bb445d81c40a38f14bd89b17a78fdb7fb39", "49bc235b7c415e6a7af95c84214755a8ca1e86bde84f95b3f23846de9393a9e8", "fc6236867a6dc085777731ed04b06e6e5f017f4a3e6f894ef3af713ccc89c482", "7286b03cdb6d7d05c40c5133843f1745aa7568879a0494ab8f95a64a16557660", "3be36d4e1ba5f900427641ee086ece82254068ef56dec1677d546b5055e5a90c"],
	"Salton Shores": ["7e9da62414fc8f104e57fc2e3e4820061596336dbf611e85a497a87a887c6ab0", "49731b0fde520c35996745ea5526b4fb2454dc86b6bfe3a743d8e054899c24e0", "a3a8a01a3e0e6d028b107248ce93bc37f009c594df5b860e6a08f73ec09aa6c3", "211e9ec6b3881a2a513f888bfb7695136c34ee08d33243a225f1c35e6f6d74ed", "02f934e946da78e65b171f52adc79c12feb548d211a95ebfcbb008104b09c331"],
}
# Outputs that differ on one platform, keyed by OS.get_name(). None do now:
# the only known difference was in colour bits the mesh does not store.
const PLATFORM_GOLDEN := {}

static func sha(value: Variant) -> String:
	var h := HashingContext.new()
	h.start(HashingContext.HASH_SHA256)
	h.update(var_to_bytes(value))
	return h.finish().hex_encode()

## Colours as the mesh stores them: each channel truncated to 0..255.
static func stored_colors(colors: PackedColorArray) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(colors.size() * 4)
	var i := 0
	for c: Color in colors:
		out[i] = clampi(int(c.r * 255.0), 0, 255)
		out[i + 1] = clampi(int(c.g * 255.0), 0, 255)
		out[i + 2] = clampi(int(c.b * 255.0), 0, 255)
		out[i + 3] = clampi(int(c.a * 255.0), 0, 255)
		i += 4
	return out

## [visible, tunnels, physical, boxes, obstacles] hashes of one city's chunked projection.
static func hashes(city: City) -> Array[String]:
	var root := CityNetworks3D.new()
	var sampling := CityGeometry3D.begin_ground_sampling(city)
	root.update_regions(city, [], 16)
	CityGeometry3D.end_ground_sampling(sampling)
	var origins: Array = root._regions.keys()
	origins.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	var faces := PackedVector3Array()
	var colors := PackedColorArray()
	var cells: Array[Vector2i] = []
	var tunnel := [PackedVector3Array(), PackedColorArray(), [], PackedVector3Array(), PackedColorArray(), []]
	for origin: Vector2i in origins:
		var part: CityNetworks3D = root._regions[origin]
		faces.append_array(part._faces)
		colors.append_array(part._colors)
		cells.append_array(part._cells)
		tunnel[0].append_array(part._tunnel_faces)
		tunnel[1].append_array(part._tunnel_colors)
		tunnel[2].append_array(part._tunnel_cells)
		tunnel[3].append_array(part._tunnel_shell_faces)
		tunnel[4].append_array(part._tunnel_shell_colors)
		tunnel[5].append_array(part._tunnel_shell_cells)
	tunnel[1] = stored_colors(tunnel[1])
	tunnel[4] = stored_colors(tunnel[4])
	var result: Array[String] = [sha([faces, stored_colors(colors), cells]), sha(tunnel),
		sha([root._physical_cells, root._physical_groups, root._physical_roles, root._physical_depths, root._physical_triangles]),
		sha(root._physical_boxes), sha(root._physical_obstacles)]
	root.free()
	return result

func test_bundled_cities_project_exactly() -> void:
	var golden: Dictionary = Hashes.for_platform(GOLDEN, PLATFORM_GOLDEN)
	for name: String in golden:
		var loaded := Sc2Import.load("res://assets/cities/%s.sc2" % name)
		check(loaded.ok, "%s imports" % name)
		if not loaded.ok: continue
		var actual := hashes(loaded.city)
		var expected: Array = golden[name]
		for i: int in expected.size():
			if String(expected[i]).is_empty(): continue
			check_eq(actual[i], expected[i], "%s %s hash" % [name, ["visible", "tunnels", "physical", "boxes", "obstacles"][i]])
		print("NETWORK_GOLDEN %s %s" % [name, actual])

## The hash's colour bytes are the ones a mesh keeps: a surface built from
## arbitrary float colours reads back as exactly those truncated channels.
func test_stored_colors_match_mesh_storage() -> void:
	var colors := PackedColorArray()
	var vertices := PackedVector3Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = 255
	for i: int in 300:
		var c := Color(rng.randf(), rng.randf(), rng.randf(), rng.randf())
		if i % 5 == 0: c = Color(float(i % 256) / 255.0, 0.3, 0.99999, 1.0)
		colors.append(c)
		vertices.append(Vector3(i, i % 3, 0))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var stored: PackedColorArray = mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	check_eq(stored_colors(stored), stored_colors(colors), "truncated channels equal the mesh's stored colours")
	var exact := true
	for c: Color in stored:
		for channel: float in [c.r, c.g, c.b, c.a]:
			if not is_equal_approx(channel * 255.0, roundf(channel * 255.0)): exact = false
	check(exact, "the mesh stores whole 8-bit channels")

## The rubble drape colours come from Color.linear_to_srgb(), whose last bit
## differs between builds. Each stored channel must sit well clear of a
## truncation boundary so that difference can never change a stored byte.
func test_rubble_colours_are_clear_of_truncation_boundaries() -> void:
	const Rubble := preload("res://scripts/view/city_rubble_3d.gd")
	var closest := 1.0
	for code: int in range(Buildings.RUBBLE_1, Buildings.RUBBLE_1 + Rubble.VARIANTS.size()):
		for drape: Array in Rubble.variant(code).drapes:
			for c: Color in drape[1]:
				for channel: float in [c.r, c.g, c.b, c.a]:
					if channel == 0.0 or channel == 1.0: continue
					var fraction := channel * 255.0 - floorf(channel * 255.0)
					closest = minf(closest, minf(fraction, 1.0 - fraction))
	check_gt(closest, 0.001, "every rubble colour channel is at least 0.001/255 from a truncation boundary")
