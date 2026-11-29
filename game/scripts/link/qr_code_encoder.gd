# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## QR codes for joining a Build device from a headset camera.
##
## Written from the QR code specification (ISO/IEC 18004): byte mode, error
## correction level M, versions 1 to 10 (up to 213 bytes), with the mask
## chosen by the specification's penalty rules. That covers a join address
## with room to spare; anything longer is refused.
class_name QrCodeEncoder
extends RefCounted

const MAX_VERSION := 10
## Level M per version: [error correction codewords per block, blocks in
## group 1, data codewords per group 1 block, blocks in group 2, data
## codewords per group 2 block].
const BLOCKS := [[], [10, 1, 16, 0, 0], [16, 1, 28, 0, 0], [26, 1, 44, 0, 0], [18, 2, 32, 0, 0],
	[24, 2, 43, 0, 0], [16, 4, 27, 0, 0], [18, 4, 31, 0, 0], [22, 2, 38, 2, 39], [22, 3, 36, 2, 37],
	[26, 4, 43, 1, 44]]
## Row and column centres of the alignment patterns per version.
const ALIGNMENT := [[], [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42],
	[6, 26, 46], [6, 28, 50]]
## Level M's two-bit indicator in the format information.
const LEVEL_M := 0b00
const FORMAT_MASK := 0x5412
const FORMAT_GENERATOR := 0x537
const VERSION_GENERATOR := 0x1F25
const FIELD_POLYNOMIAL := 0x11D
const PADDING := [0xEC, 0x11]


## A square of modules being laid out: one flat buffer, so every write lands
## in place, and a second marking the modules no data may use.
class Matrix:
	extends RefCounted
	var size := 0
	var cells := PackedByteArray()
	var fixed := PackedByteArray()

	func _init(side: int) -> void:
		size = side
		cells.resize(side * side)
		fixed.resize(side * side)

	func put(x: int, y: int, dark: bool) -> void:
		cells[y * size + x] = 1 if dark else 0
		fixed[y * size + x] = 1

	func copy() -> Matrix:
		var out := Matrix.new(size)
		out.cells = cells.duplicate()
		out.fixed = fixed.duplicate()
		return out

	func rows() -> Array:
		var out: Array = []
		for y in size:
			out.append(cells.slice(y * size, (y + 1) * size))
		return out


## The QR code for `text` as rows of modules (1 = dark), or [] when it does
## not fit in version 10. `mask` forces a mask pattern 0..7; the default picks
## the one the specification prefers.
static func encode(text: String, mask: int = -1) -> Array:
	var bytes := text.to_utf8_buffer()
	var version := smallest_version(bytes.size())
	if version == 0:
		return []
	var stream := codewords(bytes, version)
	var matrix := Matrix.new(version * 4 + 17)
	_draw_function_patterns(matrix, version)
	_place_data(matrix, stream)
	var chosen := mask
	if chosen < 0 or chosen > 7:
		var best := -1
		for candidate in 8:
			var score := penalty(_masked(matrix, candidate))
			if best < 0 or score < best:
				best = score
				chosen = candidate
	return _masked(matrix, chosen)


## Image of `modules`: `scale` pixels per module and a light border of
## `quiet_zone` modules (the specification asks for four), dark on light, L8.
static func to_image(modules: Array, scale: int, quiet_zone: int = 4) -> Image:
	if modules.is_empty() or scale < 1 or quiet_zone < 0:
		return null
	var count := modules.size()
	var side := (count + quiet_zone * 2) * scale
	var image := Image.create(side, side, false, Image.FORMAT_L8)
	image.fill(Color.WHITE)
	for y in count:
		var row: PackedByteArray = modules[y]
		for x in count:
			if row[x] == 1:
				image.fill_rect(Rect2i((x + quiet_zone) * scale, (y + quiet_zone) * scale, scale, scale), Color.BLACK)
	return image


# ── Data ─────────────────────────────────────────────────────────────────

static func data_capacity(version: int) -> int:
	var b: Array = BLOCKS[version]
	return int(b[1]) * int(b[2]) + int(b[3]) * int(b[4])


static func _count_bits(version: int) -> int:
	return 8 if version < 10 else 16


## The smallest version that holds `length` bytes, or 0.
static func smallest_version(length: int) -> int:
	for version in range(1, MAX_VERSION + 1):
		if 4 + _count_bits(version) + length * 8 <= data_capacity(version) * 8:
			return version
	return 0


## Every codeword in transmission order: data then error correction, each
## interleaved across the blocks.
static func codewords(bytes: PackedByteArray, version: int) -> PackedByteArray:
	var data := data_codewords(bytes, version)
	var layout: Array = BLOCKS[version]
	var ec_count := int(layout[0])
	var blocks: Array = []
	var at := 0
	for group in 2:
		for _i in int(layout[1 + group * 2]):
			var length := int(layout[2 + group * 2])
			blocks.append(data.slice(at, at + length))
			at += length
	var corrections: Array = []
	for block: PackedByteArray in blocks:
		corrections.append(error_correction(block, ec_count))
	var out := PackedByteArray()
	var longest := int(layout[4]) if int(layout[3]) > 0 else int(layout[2])
	for i in longest:
		for block: PackedByteArray in blocks:
			if i < block.size(): out.append(block[i])
	for i in ec_count:
		for correction: PackedByteArray in corrections:
			out.append(correction[i])
	return out


## The data codewords: byte mode indicator, count, the bytes, terminator and
## padding up to the version's capacity.
static func data_codewords(bytes: PackedByteArray, version: int) -> PackedByteArray:
	var capacity := data_capacity(version) * 8
	var bits := PackedByteArray()
	_append_bits(bits, 0b0100, 4)
	_append_bits(bits, bytes.size(), _count_bits(version))
	for b in bytes:
		_append_bits(bits, b, 8)
	_append_bits(bits, 0, mini(4, capacity - bits.size()))
	while bits.size() % 8 != 0:
		bits.append(0)
	var out := PackedByteArray()
	for i in range(0, bits.size(), 8):
		var value := 0
		for j in 8:
			value = (value << 1) | bits[i + j]
		out.append(value)
	var pad := 0
	while out.size() < capacity / 8:
		out.append(PADDING[pad % 2])
		pad += 1
	return out


static func _append_bits(bits: PackedByteArray, value: int, count: int) -> void:
	for i in range(count - 1, -1, -1):
		bits.append((value >> i) & 1)


# ── Reed-Solomon ─────────────────────────────────────────────────────────

## `count` error correction codewords for `data` (GF(256), polynomial 0x11D,
## generator roots 2^0 .. 2^(count-1)).
static func error_correction(data: PackedByteArray, count: int) -> PackedByteArray:
	# The generator's coefficients below its leading 1, highest degree first.
	var divisor := PackedByteArray()
	divisor.resize(count)
	divisor[count - 1] = 1
	var root := 1
	for _i in count:
		for j in count:
			divisor[j] = _multiply(divisor[j], root)
			if j + 1 < count:
				divisor[j] ^= divisor[j + 1]
		root = _multiply(root, 2)
	var remainder := PackedByteArray()
	remainder.resize(count)
	for b in data:
		var factor := b ^ remainder[0]
		for j in count - 1:
			remainder[j] = remainder[j + 1]
		remainder[count - 1] = 0
		for j in count:
			remainder[j] ^= _multiply(divisor[j], factor)
	return remainder


static func _multiply(a: int, b: int) -> int:
	var product := 0
	for i in range(7, -1, -1):
		product = (product << 1) ^ ((product >> 7) * FIELD_POLYNOMIAL)
		product ^= ((b >> i) & 1) * a
	return product & 0xFF


# ── Format and version information ───────────────────────────────────────

## The 15 format bits for level M and `mask`, most significant first.
static func format_bits(mask: int) -> int:
	var data := (LEVEL_M << 3) | mask
	var remainder := data
	for _i in 10:
		remainder = (remainder << 1) ^ ((remainder >> 9) * FORMAT_GENERATOR)
	return ((data << 10) | (remainder & 0x3FF)) ^ FORMAT_MASK


## The 18 version bits (versions 7 and up).
static func version_bits(version: int) -> int:
	var remainder := version
	for _i in 12:
		remainder = (remainder << 1) ^ ((remainder >> 11) * VERSION_GENERATOR)
	return (version << 12) | (remainder & 0xFFF)


# ── Layout ───────────────────────────────────────────────────────────────

static func _draw_function_patterns(m: Matrix, version: int) -> void:
	var size := m.size
	for i in size:
		m.put(6, i, i % 2 == 0)
		m.put(i, 6, i % 2 == 0)
	for corner: Vector2i in [Vector2i(3, 3), Vector2i(size - 4, 3), Vector2i(3, size - 4)]:
		for dy in range(-4, 5):
			for dx in range(-4, 5):
				var x := corner.x + dx
				var y := corner.y + dy
				if x < 0 or y < 0 or x >= size or y >= size:
					continue
				var ring := maxi(absi(dx), absi(dy))
				m.put(x, y, ring != 2 and ring != 4)
	var centres: Array = ALIGNMENT[version]
	var last := centres.size() - 1
	for i in centres.size():
		for j in centres.size():
			if (i == 0 and j == 0) or (i == 0 and j == last) or (i == last and j == 0):
				continue
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					m.put(int(centres[i]) + dx, int(centres[j]) + dy, maxi(absi(dx), absi(dy)) != 1)
	# Reserve the format areas now; their bits are written once the mask is known.
	_draw_format(m, 0)
	if version >= 7:
		var bits := version_bits(version)
		for i in 18:
			var dark := (bits >> i) & 1 == 1
			var a := size - 11 + i % 3
			var b := i / 3
			m.put(a, b, dark)
			m.put(b, a, dark)


static func _draw_format(m: Matrix, mask: int) -> void:
	var size := m.size
	var bits := format_bits(mask)
	for i in 15:
		var dark := (bits >> i) & 1 == 1
		# Around the top-left finder.
		if i < 6: m.put(8, i, dark)
		elif i < 8: m.put(8, i + 1, dark)
		elif i == 8: m.put(7, 8, dark)
		else: m.put(14 - i, 8, dark)
		# Split between the other two finders.
		if i < 8: m.put(size - 1 - i, 8, dark)
		else: m.put(8, size - 15 + i, dark)
	m.put(8, size - 8, true)


## Place the codewords in two-module columns from the bottom right, up and
## down in turn, skipping the vertical timing pattern and reserved modules.
static func _place_data(m: Matrix, stream: PackedByteArray) -> void:
	var size := m.size
	var total := stream.size() * 8
	var bit := 0
	var right := size - 1
	while right >= 1:
		if right == 6:
			right = 5
		var upward := ((right + 1) & 2) == 0
		for step in size:
			var y := size - 1 - step if upward else step
			for x: int in [right, right - 1]:
				var index := y * size + x
				if m.fixed[index] == 1:
					continue
				var dark := 0
				if bit < total:
					dark = (stream[bit >> 3] >> (7 - (bit & 7))) & 1
				m.cells[index] = dark
				bit += 1
		right -= 2


static func _mask_hit(mask: int, x: int, y: int) -> bool:
	match mask:
		0: return (x + y) % 2 == 0
		1: return y % 2 == 0
		2: return x % 3 == 0
		3: return (x + y) % 3 == 0
		4: return (x / 3 + y / 2) % 2 == 0
		5: return x * y % 2 + x * y % 3 == 0
		6: return (x * y % 2 + x * y % 3) % 2 == 0
		_: return ((x + y) % 2 + x * y % 3) % 2 == 0


## The modules with `mask` applied to the data and its format information drawn.
static func _masked(source: Matrix, mask: int) -> Array:
	var m := source.copy()
	var size := m.size
	for y in size:
		for x in size:
			var index := y * size + x
			if m.fixed[index] == 0 and _mask_hit(mask, x, y):
				m.cells[index] ^= 1
	_draw_format(m, mask)
	return m.rows()


# ── Mask penalty ─────────────────────────────────────────────────────────

## The specification's penalty score: long runs, 2×2 blocks, finder-like
## patterns and an unbalanced share of dark modules all count against a mask.
static func penalty(modules: Array) -> int:
	var size := modules.size()
	var score := 0
	var dark := 0
	for pass_index in 2:
		for a in size:
			var run := 0
			var colour := -1
			var line := PackedByteArray()
			line.resize(size)
			for b in size:
				var value: int = (modules[a] as PackedByteArray)[b] if pass_index == 0 else (modules[b] as PackedByteArray)[a]
				line[b] = value
				if value == colour:
					run += 1
				else:
					if run >= 5: score += run - 2
					colour = value
					run = 1
			if run >= 5: score += run - 2
			score += _finder_like(line) * 40
	for y in size:
		var row: PackedByteArray = modules[y]
		for x in size:
			dark += row[x]
			if x + 1 < size and y + 1 < size:
				var below: PackedByteArray = modules[y + 1]
				var v := row[x]
				if row[x + 1] == v and below[x] == v and below[x + 1] == v:
					score += 3
	var total := size * size
	score += 10 * (absi(dark * 100 - total * 50) / (total * 5))
	return score


static func _finder_like(line: PackedByteArray) -> int:
	const A := [1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0]
	const B := [0, 0, 0, 0, 1, 0, 1, 1, 1, 0, 1]
	var found := 0
	for start in line.size() - 10:
		var a := true
		var b := true
		for k in 11:
			var v := line[start + k]
			if v != A[k]: a = false
			if v != B[k]: b = false
			if not a and not b: break
		if a: found += 1
		if b: found += 1
	return found
