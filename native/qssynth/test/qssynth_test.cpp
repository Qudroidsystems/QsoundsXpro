// Offline checks of the synth engine: pitch, filter, envelopes, voices, mono, MPE, tuning, every
// wave and effect. Run: cmake --build build --target qssynth_test && ./build/qssynth_test
#include "qssynth.h"

#include <cmath>
#include <cstdio>
#include <vector>

static int failures = 0;
#define CHECK(cond, ...)                         \
	do {                                         \
		if (!(cond)) {                           \
			failures++;                          \
			std::printf("FAIL %s:%d ", __FILE__, __LINE__); \
			std::printf(__VA_ARGS__);            \
			std::printf("\n");                   \
		}                                        \
	} while (0)

static const double R = 48000;

static std::vector<float> render(int s, double seconds)
{
	std::vector<float> b(static_cast<size_t>(seconds * R) * 2);
	qs_synth_render(s, b.data(), static_cast<int>(b.size() / 2));
	return b;
}

static double rms(const std::vector<float>& b, size_t from = 0)
{
	double a = 0;
	size_t n = 0;
	for (size_t i = from * 2; i < b.size(); i += 2, n++) a += b[i] * b[i];
	return n ? std::sqrt(a / n) : 0;
}

static bool clean(const std::vector<float>& b)
{
	for (float x : b)
		if (!std::isfinite(x) || std::fabs(x) > 4) return false;
	return true;
}

/// Zero crossings per second of the left channel.
static double crossings(const std::vector<float>& b)
{
	int c = 0;
	for (size_t i = 2; i < b.size(); i += 2)
		if ((b[i - 2] < 0) != (b[i] < 0)) c++;
	return c / (b.size() / 2 / R);
}

static int sine()
{
	const int s = qs_synth_create(R);
	qs_synth_param(s, QS_OSC + QS_OSC_WAVE, 0);
	qs_synth_param(s, QS_AMP_A, 0.001f);
	qs_synth_param(s, QS_AMP_S, 1);
	return s;
}

int main()
{
	{  // Pitch: a sine at A4 crosses zero 880 times a second.
		const int s = sine();
		qs_synth_midi(s, 0x90, 69, 100);
		render(s, 0.1);
		const auto b = render(s, 1.0);
		CHECK(clean(b), "sine not clean");
		CHECK(std::fabs(crossings(b) - 880) < 4, "A4 crossings %.1f", crossings(b));
		qs_synth_destroy(s);
	}
	{  // Microtuning: A4 = 432 Hz.
		const int s = sine();
		std::vector<float> t(128);
		for (int n = 0; n < 128; n++) t[n] = 432.f * std::pow(2.f, (n - 69) / 12.f);
		qs_synth_tuning(s, t.data());
		qs_synth_midi(s, 0x90, 69, 100);
		render(s, 0.1);
		const auto b = render(s, 1.0);
		CHECK(std::fabs(crossings(b) - 864) < 4, "432 tuning crossings %.1f", crossings(b));
		qs_synth_destroy(s);
	}
	{  // Pitch bend: +2 semitones at full wheel.
		const int s = sine();
		qs_synth_midi(s, 0x90, 69, 100);
		qs_synth_midi(s, 0xE0, 127, 127);
		render(s, 0.1);
		const auto b = render(s, 1.0);
		const double want = 880 * std::pow(2.0, 2 * (8191.0 / 8192) / 12);
		CHECK(std::fabs(crossings(b) - want) < 5, "bend crossings %.1f want %.1f", crossings(b), want);
		qs_synth_destroy(s);
	}
	{  // MPE: a bend on note 1's channel moves only note 1.
		const int s = sine();
		qs_synth_param(s, QS_MPE, 1);
		qs_synth_midi(s, 0x91, 69, 100);  // channel 2
		qs_synth_midi(s, 0xE1, 0, 72);    // 9216: +1/8 of 48 = +6 semitones on channel 2
		render(s, 0.1);
		auto b = render(s, 1.0);
		CHECK(std::fabs(crossings(b) - 880 * std::pow(2.0, 6.0 / 12)) < 8, "MPE bend crossings %.1f", crossings(b));
		qs_synth_destroy(s);
	}
	{  // Envelope: the note ends after its release; voices free up.
		const int s = qs_synth_create(R);
		qs_synth_param(s, QS_AMP_R, 0.2f);
		qs_synth_midi(s, 0x90, 60, 100);
		const auto on = render(s, 0.5);
		CHECK(rms(on) > 0.02, "note too quiet %.4f", rms(on));
		CHECK(qs_synth_voices(s) == 1, "voices %d", qs_synth_voices(s));
		qs_synth_midi(s, 0x80, 60, 0);
		render(s, 0.6);
		CHECK(qs_synth_voices(s) == 0, "voice still on after release: %d", qs_synth_voices(s));
		qs_synth_destroy(s);
	}
	{  // Sustain pedal holds released notes.
		const int s = qs_synth_create(R);
		qs_synth_param(s, QS_AMP_R, 0.05f);
		qs_synth_midi(s, 0xB0, 64, 127);
		qs_synth_midi(s, 0x90, 60, 100);
		render(s, 0.1);
		qs_synth_midi(s, 0x80, 60, 0);
		render(s, 0.5);
		CHECK(qs_synth_voices(s) == 1, "pedal did not hold");
		qs_synth_midi(s, 0xB0, 64, 0);
		render(s, 0.5);
		CHECK(qs_synth_voices(s) == 0, "pedal up did not release");
		qs_synth_destroy(s);
	}
	{  // Polyphony limit and mono.
		const int s = qs_synth_create(R);
		qs_synth_param(s, QS_POLY, 6);
		for (int n = 40; n < 60; n++) qs_synth_midi(s, 0x90, n, 100);
		render(s, 0.1);
		CHECK(qs_synth_voices(s) <= 6, "poly 6 but %d voices", qs_synth_voices(s));
		qs_synth_param(s, QS_MONO, 1);
		qs_synth_midi(s, 0xB0, 123, 0);
		render(s, 1.0);
		qs_synth_midi(s, 0x90, 60, 100);
		qs_synth_midi(s, 0x90, 64, 100);
		render(s, 0.1);
		CHECK(qs_synth_voices(s) == 1, "mono but %d voices", qs_synth_voices(s));
		qs_synth_destroy(s);
	}
	{  // Glide: halfway there after a short while, there in the end.
		const int s = sine();
		qs_synth_param(s, QS_MONO, 1);
		qs_synth_param(s, QS_GLIDE, 0.5f);
		qs_synth_midi(s, 0x90, 57, 100);  // A3
		render(s, 0.2);
		qs_synth_midi(s, 0x90, 69, 100);  // A4, legato
		const auto early = render(s, 0.1);
		render(s, 1.0);
		const auto late = render(s, 0.5);
		CHECK(crossings(early) > 450 && crossings(early) < 860, "glide early %.1f", crossings(early));
		CHECK(std::fabs(crossings(late) - 880) < 6, "glide end %.1f", crossings(late));
		qs_synth_destroy(s);
	}
	{  // Filter: a low-pass at 200 Hz takes most of a bright saw away.
		const int s = qs_synth_create(R);
		qs_synth_param(s, QS_OSC + QS_OSC_SHAPE, 1);
		qs_synth_midi(s, 0x90, 72, 100);  // C5: everything well above the cutoff
		render(s, 0.1);
		const auto open = render(s, 0.5);
		qs_synth_param(s, QS_FILTER_ON, 1);
		qs_synth_param(s, QS_CUTOFF, 200);
		qs_synth_param(s, QS_KEYTRACK, 0);
		qs_synth_param(s, QS_FILTER_TYPE, 1);
		render(s, 0.1);
		const auto closed = render(s, 0.5);
		// Brightness: the size of sample-to-sample steps.
		auto edge = [](const std::vector<float>& b) {
			double e = 0;
			for (size_t i = 2; i < b.size(); i += 2) e += std::fabs(b[i] - b[i - 2]);
			return e;
		};
		CHECK(edge(closed) < edge(open) * 0.3, "low-pass did little: %.2f vs %.2f", edge(closed), edge(open));
		qs_synth_destroy(s);
	}
	{  // Mod matrix: LFO 1 → pitch makes the pitch move.
		const int s = sine();
		qs_synth_param(s, QS_LFO + QS_LFO_RATE, 2);
		qs_synth_mod(s, 0, QS_SRC_LFO1, QS_DST_PITCH, 0.5f);  // ±12 semitones
		qs_synth_midi(s, 0x90, 69, 100);
		std::vector<double> c;
		for (int i = 0; i < 8; i++) c.push_back(crossings(render(s, 0.0625)));
		double lo = 1e9, hi = 0;
		for (double x : c) lo = std::min(lo, x), hi = std::max(hi, x);
		CHECK(hi / lo > 2.5, "LFO vibrato too small: %.1f..%.1f", lo, hi);
		qs_synth_destroy(s);
	}
	{  // Drawn envelope → volume: silent, then loud, then silent, as drawn; looping repeats it.
		for (int loop = 0; loop < 2; loop++) {
			const int s = sine();
			const float pts[] = {0, -1, 0.4f, -1, 0.5f, 0, 0.9f, 0, 1, -1};
			qs_synth_mseg(s, pts, 5);
			qs_synth_param(s, QS_MSEG_LENGTH, 1);
			qs_synth_param(s, QS_MSEG_LOOP, static_cast<float>(loop));
			qs_synth_mod(s, 0, QS_SRC_MSEG, QS_DST_AMP, 1);
			qs_synth_midi(s, 0x90, 69, 100);
			std::vector<double> lv;
			for (int i = 0; i < 16; i++) lv.push_back(rms(render(s, 0.1)));
			// 0..0.4 s quiet, 0.5..0.9 s loud, after 1 s: quiet (held) or the shape again (loop).
			CHECK(lv[1] < lv[6] * 0.2, "drawn envelope start not quiet: %.4f vs %.4f", lv[1], lv[6]);
			CHECK(lv[6] > 0.01, "drawn envelope middle silent");
			if (loop) CHECK(lv[16 - 1] > lv[6] * 0.5 && lv[11] < lv[6] * 0.2, "drawn envelope does not loop: %.4f %.4f", lv[11], lv[15]);
			else CHECK(lv[15] < lv[6] * 0.2, "drawn envelope does not hold its end: %.4f", lv[15]);
			qs_synth_destroy(s);
		}
	}
	{  // Every wave, filter type and effect, with unison and modulation: clean output.
		for (int wave = 0; wave < 6; wave++)
			for (int ft = 0; ft < 5; ft++) {
				const int s = qs_synth_create(R);
				qs_synth_param(s, QS_OSC + QS_OSC_WAVE, static_cast<float>(wave));
				qs_synth_param(s, QS_OSC + QS_OSC_UNISON, 7);
				qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_ON, 1);
				qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_WAVE, static_cast<float>((wave + 3) % 6));
				qs_synth_param(s, QS_SUB, 0.5f);
				qs_synth_param(s, QS_NOISE, 0.3f);
				qs_synth_param(s, QS_FILTER_ON, 1);
				qs_synth_param(s, QS_FILTER_TYPE, static_cast<float>(ft));
				qs_synth_param(s, QS_RESONANCE, 0.95f);
				qs_synth_param(s, QS_FILTER_ENV, 4);
				qs_synth_param(s, QS_DRIVE, 0.7f);
				qs_synth_param(s, QS_DELAY_MIX, 0.4f);
				qs_synth_param(s, QS_REVERB_MIX, 0.4f);
				qs_synth_mod(s, 0, QS_SRC_LFO2, QS_DST_CUTOFF, 0.6f);
				qs_synth_mod(s, 1, QS_SRC_VELOCITY, QS_DST_OSC1_SHAPE, 0.5f);
				for (int n : {24, 48, 60, 64, 67, 96, 120}) qs_synth_midi(s, 0x90, n, 110);
				const auto b = render(s, 0.8);
				CHECK(clean(b), "wave %d filter %d not clean", wave, ft);
				CHECK(rms(b) > 0.001, "wave %d filter %d silent", wave, ft);
				qs_synth_destroy(s);
			}
	}
	{  // Speed: 16 notes × 2 oscillators × 7 unison voices, filter, delay, reverb.
		const int s = qs_synth_create(R);
		qs_synth_param(s, QS_OSC + QS_OSC_UNISON, 7);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_ON, 1);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_UNISON, 7);
		qs_synth_param(s, QS_FILTER_ON, 1);
		qs_synth_param(s, QS_FILTER_TYPE, 1);
		qs_synth_param(s, QS_DELAY_MIX, 0.3f);
		qs_synth_param(s, QS_REVERB_MIX, 0.3f);
		for (int n = 0; n < 16; n++) qs_synth_midi(s, 0x90, 48 + n, 100);
		const auto t0 = std::clock();
		render(s, 2.0);
		const double cpu = double(std::clock() - t0) / CLOCKS_PER_SEC;
		std::printf("16 notes x 14 unison voices: %.0f%% of one core\n", cpu / 2.0 * 100);
		CHECK(cpu < 1.0, "too slow: %.2fs for 2s", cpu);
		qs_synth_destroy(s);
	}
	std::printf(failures ? "%d FAILED\n" : "All synth checks passed\n", failures);
	return failures ? 1 : 0;
}
