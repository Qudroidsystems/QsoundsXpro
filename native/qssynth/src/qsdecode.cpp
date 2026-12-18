/*
 * qs_decode: reads an audio file (MP3, WAV, FLAC) into stereo float at a chosen sample rate, with
 * miniaudio's decoder and resampler. Used by stem separation on Windows, where the app can't reach
 * the decoder inside flutter_soloud (see lib/audio/separator/audio_decode.dart).
 */
#include "miniaudio.h"
#include "qssynth.h"

#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

namespace {
std::string g_decodeError;
}

extern "C" {

QS_API float* qs_decode_file(const char* pathUtf8, int sampleRate, unsigned long long* framesOut)
{
	*framesOut = 0;
	ma_decoder_config cfg = ma_decoder_config_init(ma_format_f32, 2, static_cast<ma_uint32>(sampleRate));
	ma_decoder dec;
	ma_result r;
#ifdef _WIN32
	// The path comes as UTF-8; Windows wants it as UTF-16 for names outside the code page.
	std::wstring wide;
	{
		const char* s = pathUtf8;
		while (*s) {
			unsigned int c = static_cast<unsigned char>(*s++);
			int extra = c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : c >= 0xC0 ? 1 : 0;
			c &= extra == 3 ? 0x07 : extra == 2 ? 0x0F : extra == 1 ? 0x1F : 0x7F;
			for (int i = 0; i < extra && *s; i++) c = (c << 6) | (static_cast<unsigned char>(*s++) & 0x3F);
			if (c >= 0x10000) {
				c -= 0x10000;
				wide.push_back(static_cast<wchar_t>(0xD800 + (c >> 10)));
				wide.push_back(static_cast<wchar_t>(0xDC00 + (c & 0x3FF)));
			} else {
				wide.push_back(static_cast<wchar_t>(c));
			}
		}
	}
	r = ma_decoder_init_file_w(wide.c_str(), &cfg, &dec);
#else
	r = ma_decoder_init_file(pathUtf8, &cfg, &dec);
#endif
	if (r != MA_SUCCESS) {
		g_decodeError = "This file could not be opened as audio (error " + std::to_string(r) + ").";
		return nullptr;
	}
	std::vector<float> all;
	std::vector<float> block(32768 * 2);
	for (;;) {
		ma_uint64 got = 0;
		r = ma_decoder_read_pcm_frames(&dec, block.data(), 32768, &got);
		all.insert(all.end(), block.begin(), block.begin() + static_cast<size_t>(got) * 2);
		if (got < 32768 || r != MA_SUCCESS) break;
	}
	ma_decoder_uninit(&dec);
	if (all.empty()) {
		g_decodeError = "The file has no sound in it.";
		return nullptr;
	}
	auto* out = static_cast<float*>(std::malloc(all.size() * sizeof(float)));
	if (!out) {
		g_decodeError = "Not enough memory to open the song.";
		return nullptr;
	}
	std::memcpy(out, all.data(), all.size() * sizeof(float));
	*framesOut = all.size() / 2;
	return out;
}

QS_API void qs_decode_free(float* samples) { std::free(samples); }

QS_API const char* qs_decode_error(void) { return g_decodeError.c_str(); }

}
