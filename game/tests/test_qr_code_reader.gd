# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## QrCodeReader reads real QR images through the native quirc library: plain,
## scaled, rotated, low contrast, noisy, mirrored, in several image formats and
## inside a busy camera-sized frame. The module matrices below are fixed
## level-M codes of known text, encoded once outside the game (independent of
## its own encoder); a test re-checks their format information by hand.
extends "res://tests/test_case.gd"

const JOIN_TEXT := "scdd-vr://join?a=192.168.4.48,10.0.0.5&p=47240&c=377003&v=0.7&n=Studio%20Mac"
const HELLO_TEXT := "HELLO DESERT"
const UTF8_TEXT := "Café ☀ desert"
## Encoded as Latin-1 bytes (not UTF-8), the QR byte-mode default.
const LATIN1_TEXT := "Café olé"

const HELLO := [
	"#######.###.#.#######",
	"#.....#.#.....#.....#",
	"#.###.#.#####.#.###.#",
	"#.###.#...#...#.###.#",
	"#.###.#.#####.#.###.#",
	"#.....#..##...#.....#",
	"#######.#.#.#.#######",
	"..........#..........",
	"#..#######.#.#..#.###",
	"#.####..#####..#####.",
	"##....##.#.###.##....",
	"####....##..#.#..#...",
	"..###.#..#######.####",
	"........#...######...",
	"#######.####.#...###.",
	"#.....#.###...#.#.#..",
	"#.###.#.###...#.#.###",
	"#.###.#.#...####..#..",
	"#.###.#...####.#...##",
	"#.....#..#.##...#.##.",
	"#######.#...##.#####.",
]
const JOIN := [
	"#######.##...#..#####...##.##.#######",
	"#.....#.##.#..#.#..##.#.###...#.....#",
	"#.###.#.##.##.####.#...######.#.###.#",
	"#.###.#...###.......##..#####.#.###.#",
	"#.###.#.#.#..#....#.##.##...#.#.###.#",
	"#.....#..#######.......#.##...#.....#",
	"#######.#.#.#.#.#.#.#.#.#.#.#.#######",
	"...........###.#.##..#..##.##........",
	"#..########.##.....#..##.#...#..#.###",
	".#.#.#.#.##.....#.#.#..###..#...###..",
	"#...########...##..#.#..#......#.##.#",
	"###.#..#.###.#..###.....#.##...##.#..",
	"#.##..#.###....######...#.#..###.####",
	"..##.#..#....#....##..#...##...###..#",
	"#...#.##.#...#..#.#.#..##..##.#####..",
	"#.###...#.#.##.#.....#...#.#..#..##..",
	"#.#.########.#.#.##..#....#.###..##.#",
	".####..#.####.#..#.#.#..#.#.#.#..###.",
	"#.###.##...####.##..########.....##.#",
	"...#.#.####.#..###.###.#####.#.#####.",
	"#..#..##..#.....#..#.####.#.###.###.#",
	"#####...#.##...####.#.#...##....###.#",
	"..#..###..#.#...#...#...######...#..#",
	".##....#.#.#..##..#######.#.##....##.",
	"##.#.##.#...#..#.#.#.###..#..#####..#",
	"#.##.#.###..#.....#.#.####.#..######.",
	"#######.#..###.#.#....##.#.#...######",
	"#.###..#...####.####.##.#.###...#####",
	"#.##.##..#..#.##..#.##..#############",
	"........#.#####.####.####.#.#...##.#.",
	"#######.#.##...########.#...#.#.#.#..",
	"#.....#.#..#.#.##.....#.##.##...##...",
	"#.###.#.###.##..#.##.##.##.######..##",
	"#.###.#.#.####.....##..##..#.###.####",
	"#.###.#..######..#..###.##..##.##.###",
	"#.....#..###.#.#..#..#.....###..#..##",
	"#######.#.###.#.##..###..###.#..##..#",
]
const UTF8 := [
	"#######.###.####..#######",
	"#.....#.#.#.####..#.....#",
	"#.###.#.#.#####...#.###.#",
	"#.###.#..#....###.#.###.#",
	"#.###.#.##..##.#..#.###.#",
	"#.....#..#..###.#.#.....#",
	"#######.#.#.#.#.#.#######",
	".........#.##.#.#........",
	"#..######.##.###.#..#.###",
	"....#..###.#..##....###..",
	"##..###.###...##.##.###.#",
	".#.##....###..#####..#..#",
	"#.#..##...##.###..#######",
	"#.#.#...###.#..##..#.....",
	"##.#.######...##.###...##",
	"#.#.#...#.#.###...#....#.",
	"#..#..###.###..##########",
	"........##.#....#...#..##",
	"#######.#...###.#.#.#.#.#",
	"#.....#.####.#.##...#...#",
	"#.###.#.##.#.#.#######..#",
	"#.###.#.#.#.##.#.####.###",
	"#.###.#...##.#.#.#...#.##",
	"#.....#...####.#..#.##.##",
	"#######.#.####..#.####..#",
]
const LATIN1 := [
	"#######..#.#..#######",
	"#.....#..#..#.#.....#",
	"#.###.#.#..#..#.###.#",
	"#.###.#.#####.#.###.#",
	"#.###.#.##.##.#.###.#",
	"#.....#.##..#.#.....#",
	"#######.#.#.#.#######",
	"........#.###........",
	"#.#####..#..#.#####..",
	".##.#..#....#.###.#.#",
	"...#..#...##.#..####.",
	".##.#....#.....#.####",
	"#.###.####.#....#....",
	"........#..########..",
	"#######..##.#.#....#.",
	"#.....#.#..####.##...",
	"#.###.#.###.#...#...#",
	"#.###.#.##..#..##....",
	"#.###.#.##.#.#...##..",
	"#.....#...#....#..#..",
	"#######.#.##.#.#...#.",
]


func before_all() -> void:
	QrCodeReader.force_unavailable = false


func after_all() -> void:
	QrCodeReader.force_unavailable = false


## An L8 image of the code, `scale` pixels per module, with a light margin of
## `quiet` modules.
func _render(modules: Array, scale: int = 4, quiet: int = 4, dark: int = 0, light: int = 255) -> Image:
	var count := modules.size()
	var side := (count + quiet * 2) * scale
	var pixels := PackedByteArray()
	pixels.resize(side * side)
	pixels.fill(light)
	for y: int in count:
		var row: String = modules[y]
		for x: int in count:
			if row[x] != "#": continue
			for dy: int in scale:
				var base := ((y + quiet) * scale + dy) * side + (x + quiet) * scale
				for dx: int in scale:
					pixels[base + dx] = dark
	return Image.create_from_data(side, side, false, Image.FORMAT_L8, pixels)


## Draws the code (with a 4-module margin) into an L8 buffer, centred at
## `centre`, `module_px` pixels per module, turned by `degrees`, with uniform
## noise of +-`noise` when `rng` is given.
func _draw(pixels: PackedByteArray, width: int, height: int, modules: Array, centre: Vector2, module_px: float, degrees: float,
		dark: int = 0, light: int = 255, noise: int = 0, rng: RandomNumberGenerator = null) -> void:
	var count := modules.size()
	var half := (count + 8) * module_px * 0.5
	var reach := int(ceil(half * 1.5))
	var turn := deg_to_rad(degrees)
	var cos_t := cos(turn)
	var sin_t := sin(turn)
	for py: int in range(maxi(0, int(centre.y) - reach), mini(height, int(centre.y) + reach)):
		for px: int in range(maxi(0, int(centre.x) - reach), mini(width, int(centre.x) + reach)):
			var dx := px + 0.5 - centre.x
			var dy := py + 0.5 - centre.y
			# Inverse rotation into the code's own axes, in modules from its corner.
			var u := (dx * cos_t + dy * sin_t + half) / module_px - 4.0
			var v := (-dx * sin_t + dy * cos_t + half) / module_px - 4.0
			if u < -4.0 or v < -4.0 or u >= count + 4.0 or v >= count + 4.0: continue
			var value := light
			if u >= 0.0 and v >= 0.0 and u < count and v < count:
				var row: String = modules[int(v)]
				if row[int(u)] == "#": value = dark
			if rng != null and noise > 0: value = clampi(value + rng.randi_range(-noise, noise), 0, 255)
			pixels[py * width + px] = value


func _frame(width: int, height: int, fill: int = 255) -> PackedByteArray:
	var pixels := PackedByteArray()
	pixels.resize(width * height)
	pixels.fill(fill)
	return pixels


func _l8(pixels: PackedByteArray, width: int, height: int) -> Image:
	return Image.create_from_data(width, height, false, Image.FORMAT_L8, pixels)


## Format information read from the matrix: [error level bits, mask], or []
## when the 15 bits are not a valid BCH codeword (checked independently of
## any encoder or decoder).
func _format_info(modules: Array) -> Array:
	var n := modules.size()
	var dark := func(x: int, y: int) -> int: return 1 if String(modules[y])[x] == "#" else 0
	var bits := 0
	# Copy around the top-left finder, most significant bit first.
	for x: int in [0, 1, 2, 3, 4, 5, 7, 8]: bits = (bits << 1) | int(dark.call(x, 8))
	for y: int in [7, 5, 4, 3, 2, 1, 0]: bits = (bits << 1) | int(dark.call(8, y))
	# The second copy: column 8 from the bottom, then row 8 from the right.
	var second := 0
	for y: int in range(n - 1, n - 8, -1): second = (second << 1) | int(dark.call(8, y))
	for x: int in range(n - 8, n): second = (second << 1) | int(dark.call(x, 8))
	if bits != second: return []
	var unmasked := bits ^ 0b101010000010010
	var remainder := unmasked
	for shift: int in range(14, 9, -1):
		if remainder & (1 << shift): remainder ^= 0b10100110111 << (shift - 10)
	if remainder != 0: return []
	return [unmasked >> 13, (unmasked >> 10) & 0b111]


func test_fixtures_are_valid_level_m_codes() -> void:
	for fixture: Array in [[HELLO, 21], [JOIN, 37], [UTF8, 25], [LATIN1, 21]]:
		var modules: Array = fixture[0]
		check_eq(modules.size(), fixture[1], "matrix size")
		for row: String in modules: check_eq(row.length(), modules.size(), "square matrix")
		var info := _format_info(modules)
		check_eq(info.size(), 2, "format information is a valid codeword and matches its copy")
		if info.size() == 2: check_eq(info[0], 0b00, "error correction level M")


func test_library_is_available_here() -> void:
	check(QrCodeReader.supported_platform(), "macOS has the reader")
	check(QrCodeReader.available(), "the native reader loads")
	var decoder: Object = ClassDB.instantiate(QrCodeReader.NATIVE_CLASS)
	check(decoder != null)
	if decoder != null: check(not String(decoder.call("library_version")).is_empty(), "quirc reports its version string")


func test_reads_plain_codes() -> void:
	check_eq(QrCodeReader.decode(_render(HELLO)), PackedStringArray([HELLO_TEXT]))
	check_eq(QrCodeReader.decode(_render(JOIN)), PackedStringArray([JOIN_TEXT]))
	check_eq(QrCodeReader.decode(_render(JOIN, 2, 4)), PackedStringArray([JOIN_TEXT]), "two pixels per module")
	check_eq(QrCodeReader.decode(_render(HELLO, 9, 2)), PackedStringArray([HELLO_TEXT]), "large, with a narrow margin")


func test_reads_utf8_and_latin1_text() -> void:
	check_eq(QrCodeReader.decode(_render(UTF8)), PackedStringArray([UTF8_TEXT]))
	check_eq(QrCodeReader.decode(_render(LATIN1)), PackedStringArray([LATIN1_TEXT]))


func test_reads_every_image_format() -> void:
	var base := _render(JOIN, 3)
	for format: int in [Image.FORMAT_R8, Image.FORMAT_LA8, Image.FORMAT_RG8, Image.FORMAT_RGB8, Image.FORMAT_RGBA8, Image.FORMAT_RGBAF, Image.FORMAT_RGBH]:
		var image: Image = base.duplicate()
		image.convert(format)
		check_eq(QrCodeReader.decode(image), PackedStringArray([JOIN_TEXT]), "format %d" % format)
	var mipmapped: Image = base.duplicate()
	mipmapped.generate_mipmaps()
	check_eq(QrCodeReader.decode(mipmapped), PackedStringArray([JOIN_TEXT]), "with mipmaps")
	# Black modules on a transparent background read as printed on white.
	var transparent := Image.create_empty(base.get_width(), base.get_height(), false, Image.FORMAT_RGBA8)
	for y: int in base.get_height():
		for x: int in base.get_width():
			if base.get_pixel(x, y).r < 0.5: transparent.set_pixel(x, y, Color.BLACK)
	check_eq(QrCodeReader.decode(transparent), PackedStringArray([JOIN_TEXT]), "transparent background")
	var coloured := base.duplicate()
	coloured.convert(Image.FORMAT_RGB8)
	for y: int in coloured.get_height():
		for x: int in coloured.get_width():
			coloured.set_pixel(x, y, Color(0.1, 0.15, 0.4) if base.get_pixel(x, y).r < 0.5 else Color(1.0, 0.92, 0.75))
	check_eq(QrCodeReader.decode(coloured), PackedStringArray([JOIN_TEXT]), "navy on cream")


func test_reads_rotated_and_mirrored_codes() -> void:
	for turns: int in [ClockDirection.CLOCKWISE, ClockDirection.COUNTERCLOCKWISE]:
		var image := _render(JOIN)
		image.rotate_90(turns)
		check_eq(QrCodeReader.decode(image), PackedStringArray([JOIN_TEXT]), "quarter turn")
	var upside := _render(JOIN)
	upside.rotate_180()
	check_eq(QrCodeReader.decode(upside), PackedStringArray([JOIN_TEXT]), "upside down")
	for degrees: float in [12.0, 33.0, -47.0, 70.0]:
		var pixels := _frame(400, 400)
		_draw(pixels, 400, 400, JOIN, Vector2(200, 200), 6.0, degrees)
		check_eq(QrCodeReader.decode(_l8(pixels, 400, 400)), PackedStringArray([JOIN_TEXT]), "turned %d degrees" % degrees)
	var mirrored := _render(JOIN)
	mirrored.flip_x()
	check_eq(QrCodeReader.decode(mirrored), PackedStringArray([JOIN_TEXT]), "seen in a mirror")


func test_reads_scaled_low_contrast_and_noisy_codes() -> void:
	var smooth := _render(JOIN, 8)
	smooth.resize(int(smooth.get_width() * 0.36), int(smooth.get_height() * 0.36), Image.INTERPOLATE_BILINEAR)
	check_eq(QrCodeReader.decode(smooth), PackedStringArray([JOIN_TEXT]), "scaled down to under three pixels per module")
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026
	var pixels := _frame(320, 320, 150)
	_draw(pixels, 320, 320, JOIN, Vector2(160, 160), 4.5, 21.0, 70, 190, 45, rng)
	check_eq(QrCodeReader.decode(_l8(pixels, 320, 320)), PackedStringArray([JOIN_TEXT]), "grey, turned and noisy")
	var blurred := _l8(pixels, 320, 320)
	blurred.resize(200, 200, Image.INTERPOLATE_CUBIC)
	blurred.resize(320, 320, Image.INTERPOLATE_BILINEAR)
	check_eq(QrCodeReader.decode(blurred), PackedStringArray([JOIN_TEXT]), "soft focus")


## A distant, tilted code (five pixels per module, drawn smooth as a camera
## sees it) is missed at its own size and found by the enlarged second reading.
func test_enlarged_retry_finds_small_tilted_codes() -> void:
	var pixels := _frame(720, 720)
	_draw(pixels, 720, 720, JOIN, Vector2(360, 360), 10.0, -47.0)
	var image := _l8(pixels, 720, 720)
	image.shrink_x2()
	var before := image.get_data()
	check_eq(QrCodeReader.decode(image, false), PackedStringArray(), "missed at its own size")
	check_eq(QrCodeReader.decode(image), PackedStringArray([JOIN_TEXT]), "found when enlarged")
	check_eq(image.get_data(), before, "the caller's image is left as it was")
	check_eq(image.get_size(), Vector2i(360, 360))


## A camera-sized frame with clutter and two codes; also measures the time a
## 1280x960 frame takes on this machine.
func test_finds_codes_in_a_busy_camera_frame() -> void:
	var width := 1280
	var height := 960
	var rng := RandomNumberGenerator.new()
	rng.seed = 960
	var room := Image.create_empty(width, height, false, Image.FORMAT_L8)
	room.fill(Color(0.45, 0.45, 0.45))
	for i: int in 400:
		var size := Vector2i(rng.randi_range(4, 90), rng.randi_range(4, 90))
		var at := Vector2i(rng.randi_range(0, width - 1), rng.randi_range(0, height - 1))
		room.fill_rect(Rect2i(at, size), Color.from_hsv(0.0, 0.0, rng.randf()))
	var pixels := room.get_data()
	_draw(pixels, width, height, JOIN, Vector2(420, 430), 4.0, 8.0, 30, 225, 25, rng)
	_draw(pixels, width, height, HELLO, Vector2(1000, 600), 5.0, -15.0, 30, 225, 25, rng)
	var frame := _l8(pixels, width, height)
	var found := QrCodeReader.decode(frame)
	check_eq(found.size(), 2, "both codes in the frame")
	check(found.has(JOIN_TEXT) and found.has(HELLO_TEXT))
	var times: Array[int] = []
	for i: int in 7:
		var started := Time.get_ticks_usec()
		QrCodeReader.decode(frame)
		times.append(Time.get_ticks_usec() - started)
	times.sort()
	var rgba: Image = frame.duplicate()
	rgba.convert(Image.FORMAT_RGBA8)
	var rgba_start := Time.get_ticks_usec()
	check_eq(QrCodeReader.decode(rgba).size(), 2, "RGBA camera frame")
	var rgba_time := Time.get_ticks_usec() - rgba_start
	print("    decode 1280x960 L8: median %.1f ms (min %.1f, max %.1f); RGBA with conversion %.1f ms" % [
		times[3] / 1000.0, times[0] / 1000.0, times[6] / 1000.0, rgba_time / 1000.0])
	check_lt(times[3], 1000000, "a frame decodes well within a second")
	# The worst case: a frame with no code is read twice (once enlarged).
	var empty := Image.create_empty(width, height, false, Image.FORMAT_L8)
	empty.set_data(width, height, false, Image.FORMAT_L8, room.get_data())
	var empty_times: Array[int] = []
	for i: int in 5:
		var started := Time.get_ticks_usec()
		check_eq(QrCodeReader.decode(empty), PackedStringArray(), "clutter alone has no code")
		empty_times.append(Time.get_ticks_usec() - started)
	empty_times.sort()
	print("    1280x960 frame without a code (read twice): median %.1f ms" % [empty_times[2] / 1000.0])


func test_finds_nothing_where_there_is_no_code() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var noise := PackedByteArray()
	noise.resize(640 * 480)
	for i: int in noise.size(): noise[i] = rng.randi_range(0, 255)
	check_eq(QrCodeReader.decode(_l8(noise, 640, 480)), PackedStringArray(), "noise")
	var blank := Image.create_empty(640, 480, false, Image.FORMAT_RGB8)
	blank.fill(Color.WHITE)
	check_eq(QrCodeReader.decode(blank), PackedStringArray(), "blank")
	check_eq(QrCodeReader.decode(Image.create_empty(1, 1, false, Image.FORMAT_L8)), PackedStringArray(), "one pixel")
	check_eq(QrCodeReader.decode(Image.new()), PackedStringArray(), "empty image")
	check_eq(QrCodeReader.decode(null), PackedStringArray(), "no image")
	# Half a code is not a code.
	var half := _render(JOIN)
	half.fill_rect(Rect2i(0, half.get_height() / 2, half.get_width(), half.get_height() / 2), Color.WHITE)
	check_eq(QrCodeReader.decode(half), PackedStringArray(), "half a code")


func test_native_reader_refuses_bad_input_quietly() -> void:
	var decoder: Object = ClassDB.instantiate(QrCodeReader.NATIVE_CLASS)
	if decoder == null:
		check(false, "native reader")
		return
	var luma := _render(HELLO).get_data()
	check_eq(decoder.call("decode_luma", 0, 0, luma), PackedStringArray(), "zero size")
	check_eq(decoder.call("decode_luma", -5, 10, luma), PackedStringArray(), "negative size")
	check_eq(decoder.call("decode_luma", 1000, 1000, luma), PackedStringArray(), "buffer too short")
	check_eq(decoder.call("decode_luma", 9000, 1, PackedByteArray()), PackedStringArray(), "too wide")
	check_eq(decoder.call("decode_luma", 4100, 4100, PackedByteArray()), PackedStringArray(), "too many pixels")
	# The same decoder keeps working across sizes afterwards.
	var side := (21 + 8) * 4
	check_eq(decoder.call("decode_luma", side, side, luma), PackedStringArray([HELLO_TEXT]))
	var join := _render(JOIN)
	check_eq(decoder.call("decode_luma", join.get_width(), join.get_height(), join.get_data()), PackedStringArray([JOIN_TEXT]))
	var oversized := Image.create_empty(QrCodeReader.MAX_SIDE + 1, 1, false, Image.FORMAT_L8)
	check_eq(QrCodeReader.decode(oversized), PackedStringArray(), "the reader refuses oversized images")


func test_decodes_on_worker_threads() -> void:
	check(QrCodeReader.available())
	var image := _render(JOIN)
	var results: Array = []
	results.resize(4)
	var task := WorkerThreadPool.add_group_task(func(index: int) -> void: results[index] = QrCodeReader.decode(image), 4)
	WorkerThreadPool.wait_for_group_task_completion(task)
	for result: Variant in results: check_eq(result, PackedStringArray([JOIN_TEXT]), "worker result")


func test_unavailable_reader_finds_nothing() -> void:
	QrCodeReader.force_unavailable = true
	check(not QrCodeReader.available())
	check_eq(QrCodeReader.decode(_render(JOIN)), PackedStringArray())
	QrCodeReader.force_unavailable = false
	check(QrCodeReader.available())


func test_supported_platforms() -> void:
	check(QrCodeReader.supported_platform("macOS", false, true))
	check(QrCodeReader.supported_platform("Windows", true, false))
	check(not QrCodeReader.supported_platform("Windows", false, true), "Windows on ARM has no library")
	check(QrCodeReader.supported_platform("Android", false, true))
	check(not QrCodeReader.supported_platform("Android", true, false))
	for os_name: String in ["iOS", "Linux", "Web"]: check(not QrCodeReader.supported_platform(os_name, true, true), os_name)


func test_exports_ship_the_library_and_license() -> void:
	var exporter: Script = preload("res://addons/scdd_qr/export_plugin.gd")
	var base := "res://addons/scdd_qr/bin/"
	check_eq(exporter.call("export_plan", PackedStringArray(["macos", "arm64"])), {"library": base + "libSCDDQr.dylib", "tags": PackedStringArray(["macos"])})
	check_eq(exporter.call("export_plan", PackedStringArray(["windows", "x86_64"])), {"library": base + "SCDDQr.windows.x86_64.dll", "tags": PackedStringArray(["windows", "x86_64"])})
	for features: PackedStringArray in [PackedStringArray(["android", "arm64"]), PackedStringArray(["android", "arm64", "vr"])]:
		check_eq(exporter.call("export_plan", features), {"library": base + "libSCDDQr.android.arm64.so", "tags": PackedStringArray(["android", "arm64"])})
	for features: PackedStringArray in [PackedStringArray(["ios", "arm64"]), PackedStringArray(["windows", "arm64"]), PackedStringArray(["android", "x86_64"]),
			PackedStringArray(["linux", "x86_64"]), PackedStringArray(["web", "wasm32"])]:
		check_eq(exporter.call("export_plan", features), {}, "no library for %s" % str(features))
	var config := ConfigFile.new()
	check_eq(config.load(QrCodeReader.CONFIG), OK)
	for key: String in ["macos", "windows.x86_64", "android.arm64"]:
		var library: String = config.get_value("libraries", key, "")
		check(FileAccess.file_exists(library), "the %s library is built and named" % key)
	check(FileAccess.get_file_as_string("res://addons/scdd_qr/QUIRC-LICENSE.txt").contains("ISC License"), "quirc's license is bundled")
	var project := ConfigFile.new()
	check_eq(project.load("res://project.godot"), OK)
	check(Array(project.get_value("editor_plugins", "enabled", PackedStringArray())).has("res://addons/scdd_qr/plugin.cfg"), "the exporter is enabled")
