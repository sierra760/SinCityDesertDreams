// SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// See LICENSE and LICENSING.md in the repository root.

// SCDDQrDecoder: finds and reads QR codes in an 8-bit luma image with the
// unmodified quirc library (vendor/quirc, ISC license). Used by the headset to
// read the join code shown on the Build device. Each instance owns one quirc
// recognizer, so separate instances may decode on separate threads.
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include <cstdint>
#include <cstring>

#include "vendor/quirc/quirc.h"

using namespace godot;

namespace {

// Larger frames are refused rather than allocating several hundred megabytes.
constexpr int64_t MAX_SIDE = 8192;
constexpr int64_t MAX_PIXELS = 4096 * 4096;

// Strict UTF-8 check, so invalid text never reaches the engine's UTF-8 parser
// (which reports errors). QR byte mode is Latin-1 unless it is valid UTF-8.
bool is_utf8(const uint8_t *text, int length) {
	int i = 0;
	while (i < length) {
		const uint8_t c = text[i];
		int extra = 0;
		uint32_t code = 0;
		if (c < 0x80) {
			i += 1;
			continue;
		} else if ((c & 0xE0) == 0xC0) {
			extra = 1;
			code = c & 0x1F;
		} else if ((c & 0xF0) == 0xE0) {
			extra = 2;
			code = c & 0x0F;
		} else if ((c & 0xF8) == 0xF0) {
			extra = 3;
			code = c & 0x07;
		} else {
			return false;
		}
		if (i + extra >= length) return false;
		for (int k = 1; k <= extra; k++) {
			const uint8_t next = text[i + k];
			if ((next & 0xC0) != 0x80) return false;
			code = (code << 6) | (next & 0x3F);
		}
		if ((extra == 1 && code < 0x80) || (extra == 2 && code < 0x800) || (extra == 3 && code < 0x10000)) return false;
		if (code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) return false;
		i += extra + 1;
	}
	return true;
}

String payload_text(const quirc_data &data) {
	const uint8_t *bytes = data.payload;
	const int length = data.payload_len;
	if (is_utf8(bytes, length)) return String::utf8(reinterpret_cast<const char *>(bytes), length);
	// Latin-1: each byte is its own code point.
	String text;
	for (int i = 0; i < length; i++) text += String::chr(bytes[i]);
	return text;
}

} // namespace

class SCDDQrDecoder : public RefCounted {
	GDCLASS(SCDDQrDecoder, RefCounted);

	struct quirc *recognizer = nullptr;
	int recognizer_width = 0;
	int recognizer_height = 0;
	// Both are several kilobytes; kept in the object rather than on the small
	// stacks of worker threads.
	quirc_code code = {};
	quirc_data data = {};

protected:
	static void _bind_methods() {
		ClassDB::bind_method(D_METHOD("decode_luma", "width", "height", "luma"), &SCDDQrDecoder::decode_luma);
		ClassDB::bind_static_method("SCDDQrDecoder", D_METHOD("library_version"), &SCDDQrDecoder::library_version);
	}

public:
	~SCDDQrDecoder() {
		if (recognizer != nullptr) quirc_destroy(recognizer);
	}

	static String library_version() {
		return String(quirc_version());
	}

	// Every readable code in a width x height 8-bit luma image (row-major, no
	// padding), in the order quirc finds them, without duplicates. Bad sizes
	// or a short buffer give an empty result.
	PackedStringArray decode_luma(int64_t width, int64_t height, const PackedByteArray &luma) {
		PackedStringArray found;
		if (width < 1 || height < 1 || width > MAX_SIDE || height > MAX_SIDE || width * height > MAX_PIXELS) return found;
		if (luma.size() < width * height) return found;
		if (recognizer == nullptr) {
			recognizer = quirc_new();
			if (recognizer == nullptr) return found;
		}
		if (recognizer_width != width || recognizer_height != height) {
			if (quirc_resize(recognizer, (int)width, (int)height) < 0) {
				quirc_destroy(recognizer);
				recognizer = nullptr;
				recognizer_width = 0;
				recognizer_height = 0;
				return found;
			}
			recognizer_width = (int)width;
			recognizer_height = (int)height;
		}
		uint8_t *buffer = quirc_begin(recognizer, nullptr, nullptr);
		std::memcpy(buffer, luma.ptr(), (size_t)(width * height));
		quirc_end(recognizer);
		const int count = quirc_count(recognizer);
		for (int index = 0; index < count; index++) {
			quirc_extract(recognizer, index, &code);
			quirc_decode_error_t error = quirc_decode(&code, &data);
			if (error == QUIRC_ERROR_DATA_ECC) {
				// A mirrored code (seen from behind, or a mirrored camera).
				quirc_flip(&code);
				error = quirc_decode(&code, &data);
			}
			if (error != QUIRC_SUCCESS) continue;
			const String text = payload_text(data);
			if (!found.has(text)) found.push_back(text);
		}
		return found;
	}
};

static void initialize_qr(ModuleInitializationLevel level) {
	if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
		ClassDB::register_class<SCDDQrDecoder>();
	}
}

extern "C" GDExtensionBool GDE_EXPORT scdd_qr_init(GDExtensionInterfaceGetProcAddress get_proc_address, GDExtensionClassLibraryPtr library, GDExtensionInitialization *initialization) {
	GDExtensionBinding::InitObject init(get_proc_address, library, initialization);
	init.register_initializer(initialize_qr);
	init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init.init();
}
