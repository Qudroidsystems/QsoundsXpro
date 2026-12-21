// Offline checks of the synth engine: pitch, filter, envelopes, voices, mono, MPE, tuning, every
// wave and effect. Run: cmake --build build --target qssynth_test && ./build/qssynth_test
#include "qssynth.h"

#include <cmath>
#include <cstdio>
#include <ctime>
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
	{  // Every new wave on osc 3 and every filter type on both filters, every routing and shaper.
		for (int wave = 6; wave <= 9; wave++)
			for (int ft = 0; ft <= 9; ft++)
				for (int route = 0; route <= 2; route++) {
					const int s = qs_synth_create(R);
					qs_synth_param(s, QS_OSC + QS_OSC_ON, 0);
					qs_synth_param(s, QS_OSC3 + QS_OSC_ON, 1);
					qs_synth_param(s, QS_OSC3 + QS_OSC_WAVE, static_cast<float>(wave));
					qs_synth_param(s, QS_OSC3 + QS_OSC_UNISON, 3);
					qs_synth_param(s, QS_FILTER_ON, 1);
					qs_synth_param(s, QS_FILTER_TYPE, static_cast<float>(ft));
					qs_synth_param(s, QS_RESONANCE, 0.9f);
					qs_synth_param(s, QS_F2_ON, 1);
					qs_synth_param(s, QS_F2_TYPE, static_cast<float>(9 - ft));
					qs_synth_param(s, QS_F2_CUTOFF, 800);
					qs_synth_param(s, QS_F2_RESONANCE, 0.7f);
					qs_synth_param(s, QS_FILTER_ROUTE, static_cast<float>(route));
					qs_synth_param(s, QS_SHAPER_TYPE, static_cast<float>((ft % 5) + 1));
					qs_synth_param(s, QS_SHAPER_DRIVE, 0.6f);
					qs_synth_param(s, QS_AMP_S, 1);
					for (int n : {24, 48, 60, 72, 96}) qs_synth_midi(s, 0x90, n, 110);
					const auto b = render(s, 0.5);
					CHECK(clean(b), "osc3 wave %d filter %d route %d not clean", wave, ft, route);
					CHECK(rms(b) > 0.001, "osc3 wave %d filter %d route %d silent", wave, ft, route);
					qs_synth_destroy(s);
				}
	}
	{  // FM: osc 2 into osc 1 adds overtones to a sine (more zero crossings); every route is clean.
		auto run = [](int route, float depth) {
			const int s = sine();
			qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_ON, 1);
			qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_WAVE, 0);
			qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_LEVEL, 0);
			qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_OCT, 1);
			qs_synth_param(s, QS_OSC3 + QS_OSC_ON, 1);
			qs_synth_param(s, QS_OSC3 + QS_OSC_WAVE, 0);
			qs_synth_param(s, QS_OSC3 + QS_OSC_LEVEL, 0);
			qs_synth_param(s, QS_FM_ROUTE, static_cast<float>(route));
			qs_synth_param(s, QS_FM_DEPTH, depth);
			qs_synth_midi(s, 0x90, 57, 100);
			render(s, 0.05);
			const auto b = render(s, 0.5);
			CHECK(clean(b), "fm route %d not clean", route);
			qs_synth_destroy(s);
			return crossings(b);
		};
		const double plain = run(1, 0), fm = run(1, 0.8);
		CHECK(std::fabs(plain - 440) < 4, "fm off crossings %.1f", plain);
		CHECK(fm > plain * 1.5, "fm adds nothing: %.1f vs %.1f", fm, plain);
		for (int route = 2; route <= 3; route++) CHECK(run(route, 0.8) > plain * 1.2, "fm route %d adds nothing", route);
	}
	{  // Hard sync: osc 2 a fifth up, synced to osc 1, repeats at osc 1's pitch.
		const int s = qs_synth_create(R);
		qs_synth_param(s, QS_OSC + QS_OSC_WAVE, 0);
		qs_synth_param(s, QS_OSC + QS_OSC_LEVEL, 0);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_ON, 1);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_WAVE, 2);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_SEMI, 7);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_SHAPE, 1);
		qs_synth_param(s, QS_SYNC2, 1);
		qs_synth_param(s, QS_AMP_A, 0.001f);
		qs_synth_param(s, QS_AMP_S, 1);
		qs_synth_midi(s, 0x90, 45, 100);  // 110 Hz
		render(s, 0.1);
		const auto b = render(s, 0.2);
		// One period of the note (436.36 samples at 110 Hz): the wave repeats every period.
		double diff = 0, energy = 0;
		const int per = static_cast<int>(R / 110.0 + 0.5);
		for (int i = 0; i < 4000; i++) {
			diff += std::fabs(b[(i + per) * 2] - b[i * 2]);
			energy += std::fabs(b[i * 2]);
		}
		CHECK(energy > 1 && diff / energy < 0.35, "sync not at the note's pitch: %.2f", diff / energy);
		qs_synth_destroy(s);
	}
	{  // Ring modulation: two sines at 220 and 330 Hz, only the ring: sum and difference (550, 110).
		const int s = sine();
		qs_synth_param(s, QS_OSC + QS_OSC_LEVEL, 0);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_ON, 1);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_WAVE, 0);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_SEMI, 7);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_FINE, 1.955f);
		qs_synth_param(s, QS_OSC + QS_OSC_STRIDE + QS_OSC_LEVEL, 0);
		qs_synth_param(s, QS_RING12, 1);
		qs_synth_midi(s, 0x90, 57, 100);
		render(s, 0.05);
		const auto b = render(s, 1.0);
		CHECK(clean(b) && rms(b) > 0.01, "ring silent");
		// 110 Hz and 550 Hz together cross zero about 1100 times a second.
		CHECK(std::fabs(crossings(b) - 1100) < 60, "ring crossings %.1f", crossings(b));
		qs_synth_destroy(s);
	}
	{  // A tempo-synced LFO: one cycle a beat at 120 BPM (A3, 220 Hz, moved ±1 octave).
		const int s = sine();
		qs_synth_param(s, QS_TEMPO, 120);
		qs_synth_param(s, QS_LFO3 + QS_LFO_SHAPE, 3);  // square: up half the beat, down the other
		qs_synth_param(s, QS_LFO3 + QS_LFO_SYNC, 1);
		qs_synth_param(s, QS_LFO3 + QS_LFO_RETRIG, 1);
		qs_synth_mod(s, 0, QS_SRC_LFO3, QS_DST_PITCH, 0.5f);  // ±1 octave
		qs_synth_midi(s, 0x90, 57, 100);
		const auto b = render(s, 1.0);
		// The first quarter second an octave up (440 Hz: 880 crossings), the next an octave down.
		std::vector<float> up(b.begin() + 2000, b.begin() + 2 * 11000), down(b.begin() + 2 * 14000, b.begin() + 2 * 23000);
		CHECK(std::fabs(crossings(up) - 880) < 20, "synced lfo up %.1f", crossings(up));
		CHECK(std::fabs(crossings(down) - 220) < 15, "synced lfo down %.1f", crossings(down));
		qs_synth_destroy(s);
	}
	{  // Step sequencer: steps of +1 and -1 octave; a macro scales the pitch too.
		const int s = sine();
		const float st[2] = {1, -1};
		qs_synth_lfo_steps(s, 5, st, 2);
		qs_synth_param(s, QS_LFO3 + 3 * 4 + QS_LFO_SHAPE, 5);
		qs_synth_param(s, QS_LFO3 + 3 * 4 + QS_LFO_RATE, 2);
		qs_synth_param(s, QS_LFO3 + 3 * 4 + QS_LFO_RETRIG, 1);
		qs_synth_mod(s, 0, QS_SRC_LFO6, QS_DST_PITCH, 0.5f);
		qs_synth_midi(s, 0x90, 57, 100);
		render(s, 0.01);  // the steps arrive with the next block
		const auto b = render(s, 0.5);
		std::vector<float> up(b.begin() + 2000, b.begin() + 2 * 10000), down(b.begin() + 2 * 14000, b.begin() + 2 * 22000);
		CHECK(std::fabs(crossings(up) - 880) < 30, "steps up %.1f", crossings(up));
		CHECK(std::fabs(crossings(down) - 220) < 20, "steps down %.1f", crossings(down));
		qs_synth_destroy(s);

		const int m = sine();
		qs_synth_param(m, QS_MACRO + 2, 1);
		qs_synth_mod(m, 0, QS_SRC_MACRO3, QS_DST_PITCH, 0.5f);
		qs_synth_midi(m, 0x90, 57, 100);
		render(m, 0.05);
		const auto c = render(m, 0.5);
		CHECK(std::fabs(crossings(c) - 880) < 10, "macro pitch %.1f", crossings(c));
		qs_synth_destroy(m);
	}
	{  // Every effect at strong settings stays clean and keeps sound coming.
		for (int type = 1; type <= 14; type++) {
			const int s = qs_synth_create(R);
			qs_synth_param(s, QS_AMP_S, 1);
			for (int k = 0; k < QS_FX_SLOTS; k++) {
				const int b = QS_FX + k * QS_FX_STRIDE;
				qs_synth_param(s, b + QS_FX_TYPE, static_cast<float>(k == 0 ? type : (type + k) % 15));
				qs_synth_param(s, b + QS_FX_MIX, 1);
				qs_synth_param(s, b + QS_FX_A, 0.9f);
				qs_synth_param(s, b + QS_FX_B, 0.9f);
				qs_synth_param(s, b + QS_FX_C, 0.95f);
				qs_synth_param(s, b + QS_FX_D, k == 0 ? 0.8f : 0.5f);
			}
			for (int n : {36, 60, 72}) qs_synth_midi(s, 0x90, n, 110);
			const auto b = render(s, 1.0);
			// Boosts stack up across four slots (EQ after distortion), so only check it never runs away.
			float peak = 0;
			bool finite = true;
			for (float x : b) {
				finite = finite && std::isfinite(x);
				peak = std::fmax(peak, std::fabs(x));
			}
			CHECK(finite && peak < 16, "fx %d runs away: peak %.1f", type, peak);
			CHECK(rms(b) > 0.001, "fx %d silent", type);
			qs_synth_destroy(s);
		}
	}
	{  // EQ: a +12 dB low shelf makes a 60 Hz sine louder; 0.5 everywhere leaves it alone.
		auto level = [](float low) {
			const int s = sine();
			qs_synth_param(s, QS_FX + QS_FX_TYPE, 6);
			qs_synth_param(s, QS_FX + QS_FX_MIX, 1);
			qs_synth_param(s, QS_FX + QS_FX_A, low);
			qs_synth_midi(s, 0x90, 35, 100);  // B1, 61.7 Hz
			render(s, 0.1);
			const double r = rms(render(s, 0.5));
			qs_synth_destroy(s);
			return r;
		};
		const double flat = level(0.5), boost = level(1.0);
		CHECK(boost > flat * 3, "eq low shelf %.3f vs %.3f", boost, flat);
	}
	{  // Frequency shifter: a 440 Hz sine shifted up by 250 Hz sounds at about 690 Hz.
		const int s = sine();
		qs_synth_param(s, QS_FX + QS_FX_TYPE, 7);
		qs_synth_param(s, QS_FX + QS_FX_MIX, 1);
		qs_synth_param(s, QS_FX + QS_FX_A, 0.75f);  // (0.5)^2 * 1000 = 250 Hz
		qs_synth_param(s, QS_FX + QS_FX_B, 0);
		qs_synth_midi(s, 0x90, 69, 100);
		render(s, 0.1);
		const auto b = render(s, 1.0);
		CHECK(std::fabs(crossings(b) - 1380) < 40, "freq shift crossings %.1f", crossings(b));
		qs_synth_destroy(s);
	}
	{  // Plucked string: in tune from low to high, rings out, and a higher shape rings longer.
		auto pluck = [](int note, float shape, double wait) {
			const int s = qs_synth_create(R);
			qs_synth_param(s, QS_OSC + QS_OSC_WAVE, 9);
			qs_synth_param(s, QS_OSC + QS_OSC_SHAPE, shape);
			qs_synth_param(s, QS_AMP_A, 0.001f);
			qs_synth_param(s, QS_AMP_S, 1);
			qs_synth_midi(s, 0x90, note, 100);
			if (wait > 0) render(s, wait);
			const auto b = render(s, 0.4);
			CHECK(clean(b), "string note %d not clean", note);
			qs_synth_destroy(s);
			return b;
		};
		for (int note : {33, 45, 57, 69, 81}) {
			const auto b = pluck(note, 0.7f, 0.2);
			// The lag (in samples, with parabolic interpolation) where the sound repeats best.
			const double want = R / (440 * std::pow(2.0, (note - 69) / 12.0));
			auto corr = [&](int lag) {
				double a = 0, e = 0, f = 0;
				for (int i = 0; i < 8000; i++) {
					a += b[i * 2] * b[(i + lag) * 2];
					e += b[i * 2] * b[i * 2];
					f += b[(i + lag) * 2] * b[(i + lag) * 2];
				}
				return a / std::sqrt(e * f + 1e-12);
			};
			int best = 0;
			double top = -1;
			for (int lag = static_cast<int>(want * 0.9); lag <= static_cast<int>(want * 1.1) + 1; lag++)
				if (const double c = corr(lag); c > top) top = c, best = lag;
			const double l = corr(best - 1), r = corr(best + 1);
			const double at = best + 0.5 * (l - r) / (l - 2 * top + r);
			const double cents = 1200 * std::log2(want / at);
			CHECK(top > 0.9, "string note %d does not repeat: %.2f", note, top);
			CHECK(std::fabs(cents) < 8, "string note %d is %.1f cents off", note, cents);
		}
		const double early = rms(pluck(57, 0.3f, 0)), late = rms(pluck(57, 0.3f, 1.5)), longer = rms(pluck(57, 0.9f, 1.5));
		CHECK(early > 0.01, "string too quiet %.4f", early);
		CHECK(late < early * 0.3, "string does not ring out: %.4f then %.4f", early, late);
		CHECK(longer > late * 2, "a longer string does not ring longer: %.4f vs %.4f", longer, late);
	}
	{  // LFO delay and fade-in: no vibrato at first, full vibrato later; slot 16 of the matrix works.
		const int s = sine();
		qs_synth_param(s, QS_LFO + QS_LFO_SHAPE, 3);
		qs_synth_param(s, QS_LFO + QS_LFO_RATE, 1);
		qs_synth_param(s, QS_LFO + QS_LFO_RETRIG, 1);
		qs_synth_param(s, QS_LFO_DELAY, 1);
		qs_synth_param(s, QS_LFO_FADE, 0.5f);
		qs_synth_mod(s, QS_MOD_SLOTS - 1, QS_SRC_LFO1, QS_DST_PITCH, 0.5f);
		qs_synth_midi(s, 0x90, 57, 100);
		render(s, 0.1);
		const double before = crossings(render(s, 0.3));
		render(s, 1.7);  // 2.1 s in: the square LFO is up, all of it
		const double after = crossings(render(s, 0.3));
		CHECK(std::fabs(before - 440) < 8, "lfo not held back: %.1f", before);
		CHECK(std::fabs(after - 880) < 12, "lfo not faded in: %.1f", after);
		qs_synth_destroy(s);
	}
	{  // Ring modulator: a 440 Hz sine times 1 kHz or so leaves the sum and difference, not 440.
		const int s = sine();
		qs_synth_param(s, QS_FX + QS_FX_TYPE, 8);
		qs_synth_param(s, QS_FX + QS_FX_MIX, 1);
		qs_synth_param(s, QS_FX + QS_FX_A, static_cast<float>(std::log(50.0) / std::log(250.0)));  // 1 kHz
		qs_synth_param(s, QS_FX + QS_FX_B, 0);
		qs_synth_midi(s, 0x90, 69, 100);
		render(s, 0.1);
		const auto b = render(s, 1.0);
		// The product crosses zero wherever either sine does: 2000 + 880 times, less where they meet.
		CHECK(crossings(b) > 2600 && crossings(b) < 2900, "ring fx crossings %.1f", crossings(b));
		qs_synth_destroy(s);
	}
	{  // A wavetable from outside: a sine frame and one at twice the pitch; the shape picks.
		std::vector<float> w(2 * QS_WT_SIZE);
		for (int i = 0; i < QS_WT_SIZE; i++) {
			w[i] = 0.2f + 0.3f * static_cast<float>(std::sin(2 * M_PI * i / QS_WT_SIZE));  // quiet, off centre
			w[QS_WT_SIZE + i] = 0.3f * static_cast<float>(std::sin(4 * M_PI * i / QS_WT_SIZE));
		}
		auto play = [&](float shape, int count, int note) {
			const int s = sine();
			qs_synth_param(s, QS_OSC + QS_OSC_WAVE, 4);
			qs_synth_param(s, QS_OSC + QS_OSC_SHAPE, shape);
			qs_synth_wavetable(s, 0, w.data(), count);
			qs_synth_midi(s, 0x90, note, 100);
			render(s, 0.1);
			const auto b = render(s, 1.0);
			CHECK(clean(b) && rms(b) > 0.05, "own wavetable not clean or too quiet: %.4f", rms(b));
			// Back to the built-in table while the note sounds.
			qs_synth_wavetable(s, 0, nullptr, 0);
			CHECK(clean(render(s, 0.1)), "taking a wavetable away is not clean");
			qs_synth_destroy(s);
			return crossings(b);
		};
		CHECK(std::fabs(play(0, 2, 69) - 880) < 4, "own wavetable, first frame");
		CHECK(std::fabs(play(1, 2, 69) - 1760) < 6, "own wavetable, last frame");
		CHECK(std::fabs(play(1, 1, 69) - 880) < 4, "own wavetable, one frame");
		// High notes of a bright table stay free of aliases: a saw at C8 (4186 Hz) has 5 harmonics
		// below 24 kHz, all multiples of its pitch, so it repeats every period.
		for (int i = 0; i < QS_WT_SIZE; i++) w[i] = 2.f * i / QS_WT_SIZE - 1;
		const int s = sine();
		qs_synth_param(s, QS_OSC + QS_OSC_WAVE, 4);
		qs_synth_wavetable(s, 0, w.data(), 1);
		qs_synth_midi(s, 0x90, 108, 100);
		render(s, 0.1);
		const auto b = render(s, 1.0);
		double low = 0, re = 0, im = 0, all = 0;
		for (size_t i = 0; i < b.size() / 2; i++) all += b[i * 2] * b[i * 2];
		for (double hz = 200; hz < 3900; hz += 100) {
			re = im = 0;
			for (size_t i = 0; i < b.size() / 2; i++) {
				re += b[i * 2] * std::cos(2 * M_PI * hz * i / R);
				im += b[i * 2] * std::sin(2 * M_PI * hz * i / R);
			}
			low = std::max(low, 2 * (re * re + im * im) / (b.size() / 2) / all);
		}
		CHECK(low < 1e-3, "own wavetable aliases below the note: %.5f", low);
		qs_synth_destroy(s);
	}
	{  // The new rack effects do what they say.
		auto setFx = [](int s, int type, float a, float b, float c, float d) {
			qs_synth_param(s, QS_FX + QS_FX_TYPE, static_cast<float>(type));
			qs_synth_param(s, QS_FX + QS_FX_MIX, 1);
			qs_synth_param(s, QS_FX + QS_FX_A, a);
			qs_synth_param(s, QS_FX + QS_FX_B, b);
			qs_synth_param(s, QS_FX + QS_FX_C, c);
			qs_synth_param(s, QS_FX + QS_FX_D, d);
		};
		auto power = [](const std::vector<float>& b, double hz) {
			double re = 0, im = 0;
			for (size_t i = 0; i < b.size() / 2; i++) {
				re += b[i * 2] * std::cos(2 * M_PI * hz * i / R);
				im += b[i * 2] * std::sin(2 * M_PI * hz * i / R);
			}
			return (re * re + im * im) / (b.size() / 2);
		};
		{  // Spring: still sounding half a second after a short note has stopped.
			const int s = sine();
			qs_synth_param(s, QS_AMP_R, 0.01f);
			setFx(s, 11, 0.7f, 0.5f, 0.6f, 0.5f);
			qs_synth_midi(s, 0x90, 60, 100);
			render(s, 0.1);
			qs_synth_midi(s, 0x80, 60, 0);
			render(s, 0.5);
			const auto tail = render(s, 0.2);
			CHECK(clean(tail) && rms(tail) > 0.003, "spring: no tail %.4f", rms(tail));
			qs_synth_destroy(s);
		}
		{  // Combulator on noise: rings at its pitch (A = 0.5: 55 * 32^0.5 = 311 Hz).
			const int s = qs_synth_create(R);
			qs_synth_param(s, QS_OSC + QS_OSC_ON, 0);
			qs_synth_param(s, QS_NOISE, 1);
			qs_synth_param(s, QS_AMP_S, 1);
			setFx(s, 12, 0.5f, 0.95f, 0, 1);
			qs_synth_midi(s, 0x90, 60, 100);
			render(s, 0.2);
			const auto b = render(s, 1.0);
			const double hz = 55 * std::sqrt(32.0);
			CHECK(clean(b) && power(b, hz) > 20 * power(b, hz * 1.5), "combulator not tuned: %.5f vs %.5f", power(b, hz), power(b, hz * 1.5));
			qs_synth_destroy(s);
		}
		{  // Crusher at 2 bits: the sound jumps between a few levels and stays flat in between.
			const int s = sine();
			setFx(s, 13, 1, 0, 1, 0.5f);
			qs_synth_midi(s, 0x90, 60, 127);
			render(s, 0.1);
			const auto b = render(s, 0.2);
			int flat = 0, total = 0;
			for (size_t i = 2; i < b.size(); i += 2, total++)
				if (std::fabs(b[i] - b[i - 2]) < 0.001f) flat++;
			CHECK(clean(b) && flat > total * 0.9 && rms(b) > 0.01, "crusher: %d of %d flat, rms %.3f", flat, total, rms(b));
			qs_synth_destroy(s);
		}
		{  // Limiter: a loud chord driven +24 dB stays under the ceiling; width 0 makes mono.
			const int s = qs_synth_create(R);
			qs_synth_param(s, QS_AMP_S, 1);
			qs_synth_param(s, QS_OSC + QS_OSC_UNISON, 5);
			setFx(s, 14, 1, 0.3f, 0, 0.5f);
			for (int n : {48, 55, 60, 64, 67}) qs_synth_midi(s, 0x90, n, 127);
			const auto b = render(s, 1.0);
			float peak = 0, side = 0;
			for (size_t i = 0; i < b.size(); i += 2) {
				peak = std::fmax(peak, std::fmax(std::fabs(b[i]), std::fabs(b[i + 1])));
				side = std::fmax(side, std::fabs(b[i] - b[i + 1]));
			}
			CHECK(peak <= 0.891f && rms(b) > 0.3 && side < 1e-5f, "limiter: peak %.3f, rms %.3f, side %.5f", peak, rms(b), side);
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
