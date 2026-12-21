// qssynth — the live synth engine of QsoundsXpro's Keys. See qssynth.h.
//
// Threads: the app calls the C functions from its own thread. Parameters are atomics, read by the
// audio thread at the start of each block. MIDI goes through a small queue per instance. The list
// of instances is guarded by a mutex that the audio thread only try-locks (a block of silence is
// better than a glitch while an instance is being added or removed).
//
// Signal path per note: 3 oscillators (each up to 7 unison voices, spread across the stereo field;
// FM, hard sync and ring modulation between them) + sub + noise → drive → filter 1 and filter 2
// (serial, parallel or stereo) with a waveshaper → amp envelope → pan. Per instance: delay →
// reverb → volume.
// Modulation is computed every 32 samples (control rate); audio is per sample.

#include "qssynth.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <complex>
#include <cstdint>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <random>
#include <string>
#include <vector>

#include "miniaudio.h"

namespace {

constexpr float kPi = 3.14159265358979f;
constexpr int kControl = 32;      // samples between modulation updates
constexpr int kMaxVoices = 32;
constexpr int kMaxUnison = 7;
constexpr int kOscs = 3;

std::string g_error;
void setError(const std::string& e) { g_error = e; }

// ---------------------------------------------------------------- wavetables

// Six frames (sine, triangle, saw, square, "aah", organ), each band-limited at 11 octave levels.
constexpr int kTable = 2048;
constexpr int kFrames = 6;
constexpr int kLevels = 11;
struct Tables {
	// [frame][level][kTable + 1]
	std::vector<float> data;
	float* at(int f, int l) { return &data[(static_cast<size_t>(f) * kLevels + l) * (kTable + 1)]; }
	Tables()
	{
		data.assign(static_cast<size_t>(kFrames) * kLevels * (kTable + 1), 0.f);
		const float aah[3][3] = {{700, 130, 1}, {1220, 140, .5f}, {2600, 180, .25f}};
		const float organ[8] = {1, .7f, .55f, .65f, 0, .45f, 0, .4f};
		for (int l = 0; l < kLevels; l++) {
			// Level l is safe up to a fundamental of 20 Hz · 2^(l+1) at 48 kHz.
			const int kmax = std::max(1, std::min(kTable / 2 - 1, static_cast<int>(24000.f / (20.f * std::pow(2.f, l + 1)))));
			for (int f = 0; f < kFrames; f++) {
				float* t = at(f, l);
				std::vector<double> acc(kTable, 0.0);
				for (int k = 1; k <= kmax; k++) {
					double a = 0;
					switch (f) {
					case 0: a = k == 1 ? 1 : 0; break;
					case 1: a = (k % 2) ? (((k / 2) % 2) ? -1.0 : 1.0) / (k * k) : 0; break;
					case 2: a = 1.0 / k; break;
					case 3: a = (k % 2) ? 1.0 / k : 0; break;
					case 4: {
						// The vowel at an assumed 220 Hz: the formants sit on these harmonics.
						const double hz = 220.0 * k;
						for (auto& fm : aah) a += fm[2] * std::exp(-std::pow((hz - fm[0]) / fm[1], 2) / 2);
						a = (a + 0.02) / std::sqrt(static_cast<double>(k));
						break;
					}
					case 5: a = k <= 8 ? organ[k - 1] : 0; break;
					}
					if (a == 0) continue;
					for (int i = 0; i < kTable; i++) acc[i] += a * std::sin(2 * M_PI * k * i / kTable);
				}
				double peak = 1e-9;
				for (double v : acc) peak = std::max(peak, std::fabs(v));
				for (int i = 0; i < kTable; i++) t[i] = static_cast<float>(acc[i] / peak);
				t[kTable] = t[0];
			}
		}
	}
};
Tables& tables()
{
	static Tables t;
	return t;
}

// In place, radix 2; not scaled.
void fft(std::vector<std::complex<double>>& x, bool inverse)
{
	const size_t n = x.size();
	for (size_t i = 1, j = 0; i < n; i++) {
		size_t bit = n >> 1;
		for (; j & bit; bit >>= 1) j ^= bit;
		j ^= bit;
		if (i < j) std::swap(x[i], x[j]);
	}
	for (size_t len = 2; len <= n; len <<= 1) {
		const double a = (inverse ? 2 : -2) * M_PI / static_cast<double>(len);
		std::vector<std::complex<double>> w(len / 2);
		for (size_t k = 0; k < len / 2; k++) w[k] = std::polar(1.0, a * static_cast<double>(k));
		for (size_t i = 0; i < n; i += len)
			for (size_t k = 0; k < len / 2; k++) {
				const auto u = x[i + k], v = x[i + k + len / 2] * w[k];
				x[i + k] = u + v;
				x[i + k + len / 2] = u - v;
			}
	}
}

// A wavetable from outside, band-limited at the same octave levels as the built-in one.
struct UserTable {
	int frames = 0;  // at least 2 (a single frame is doubled)
	std::vector<float> data;
	const float* at(int f, int l) const { return &data[(static_cast<size_t>(f) * kLevels + l) * (kTable + 1)]; }
	UserTable(const float* in, int count)
	{
		frames = std::max(2, count);
		data.assign(static_cast<size_t>(frames) * kLevels * (kTable + 1), 0.f);
		float peak = 1e-6f;
		for (int f = 0; f < frames; f++) {
			const float* src = in + static_cast<size_t>(std::min(f, count - 1)) * kTable;
			std::vector<std::complex<double>> spec(kTable), x;
			for (int i = 0; i < kTable; i++) spec[i] = std::isfinite(src[i]) ? src[i] : 0.f;
			fft(spec, false);
			for (int l = 0; l < kLevels; l++) {
				const int kmax = std::max(1, std::min(kTable / 2 - 1, static_cast<int>(24000.f / (20.f * std::pow(2.f, l + 1)))));
				x.assign(kTable, 0.0);
				for (int k = 1; k <= kmax; k++) {
					x[k] = spec[k];
					x[kTable - k] = spec[kTable - k];
				}
				fft(x, true);
				float* t = &data[(static_cast<size_t>(f) * kLevels + l) * (kTable + 1)];
				for (int i = 0; i < kTable; i++) {
					t[i] = static_cast<float>(x[i].real() / kTable);
					peak = std::max(peak, std::fabs(t[i]));
				}
				t[kTable] = t[0];
			}
		}
		for (auto& v : data) v /= peak;
	}
};

inline float readTable(const float* t, float phase)
{
	const float p = phase * kTable;
	const int i = static_cast<int>(p);
	const float fr = p - i;
	return t[i] + (t[i + 1] - t[i]) * fr;
}

// ---------------------------------------------------------------- building blocks

inline float polyBlep(float t, float dt)
{
	if (t < dt) {
		t /= dt;
		return t + t - t * t - 1.f;
	}
	if (t > 1.f - dt) {
		t = (t - 1.f) / dt;
		return t * t + t + t + 1.f;
	}
	return 0.f;
}

struct Env {
	enum Stage { Idle, Attack, Decay, Sustain, Release } stage = Idle;
	float level = 0;
	void gate(bool on)
	{
		if (on) stage = Attack;
		else if (stage != Idle) stage = Release;
	}
	// a, d, r in seconds; s 0..1. Linear attack, exponential decay and release.
	float next(float a, float d, float s, float r, float rate)
	{
		switch (stage) {
		case Idle: return 0;
		case Attack:
			level += 1.f / std::max(1.f, a * rate);
			if (level >= 1) {
				level = 1;
				stage = Decay;
			}
			break;
		case Decay: {
			const float c = std::exp(-1.f / std::max(1.f, d * rate / 3.f));
			level = s + (level - s) * c;
			if (std::fabs(level - s) < 1e-4f) stage = Sustain;
			break;
		}
		case Sustain: level = s; break;
		case Release: {
			const float c = std::exp(-1.f / std::max(1.f, r * rate / 3.f));
			level *= c;
			if (level < 1e-4f) {
				level = 0;
				stage = Idle;
			}
			break;
		}
		}
		return level;
	}
};

// Zero-delay-feedback state-variable filter (two stages for 24 dB).
struct Svf {
	float ic1 = 0, ic2 = 0;
	inline void tick(float v0, float a1, float a2, float a3, float& lp, float& bp, float& hp, float k)
	{
		const float v3 = v0 - ic2;
		const float v1 = a1 * ic1 + a2 * v3;
		const float v2 = ic2 + a2 * ic1 + a3 * v3;
		ic1 = 2 * v1 - ic1;
		ic2 = 2 * v2 - ic2;
		lp = v2;
		bp = v1;
		hp = v0 - k * v1 - v2;
	}
};

// One of a note's two filters: every type's state, for both sides.
constexpr int kVowels = 5;
constexpr float kFormants[kVowels][3] = {{730, 1090, 2440}, {530, 1840, 2480}, {270, 2290, 3010}, {570, 840, 2410}, {300, 870, 2240}};
struct FilterState {
	Svf s1[2], s2[2];        // the SVF types (two stages for 24 dB)
	float ladder[2][4] = {}; // the ladder's four one-pole stages
	float ladderOut[2] = {};
	Svf vowel[2][3];         // three formants
	std::vector<float> comb[2];
	int combPos[2] = {};
	void reset()
	{
		for (int c = 0; c < 2; c++) {
			s1[c] = s2[c] = Svf{};
			for (auto& x : ladder[c]) x = 0;
			ladderOut[c] = 0;
			for (auto& f : vowel[c]) f = Svf{};
			std::fill(comb[c].begin(), comb[c].end(), 0.f);
		}
		combPos[0] = combPos[1] = 0;
	}
};

// A filter's coefficients for one control block.
struct FilterCoefs {
	bool on = false;
	int type = 0;
	float a1 = 0, a2 = 0, a3 = 0, k = 2;  // SVF stage 1 (resonant)
	float b1 = 0, b2 = 0, b3 = 0;         // SVF stage 2 (Butterworth, for 24 dB)
	float G = 0, fb = 0;                  // ladder: one-pole gain, feedback
	float delay = 1, combFb = 0;          // comb: delay in samples, feedback
	float va1[3] = {}, va2[3] = {}, va3[3] = {}, vk = 1;  // vowel formants

	static void svf(float hz, float rate, float k, float& a1, float& a2, float& a3)
	{
		const float g = std::tan(kPi * std::clamp(hz, 16.f, rate * 0.45f) / rate);
		a1 = 1.f / (1.f + g * (g + k));
		a2 = g * a1;
		a3 = g * a2;
	}

	void set(int t, float cutoff, float res, float rate, int combMax)
	{
		type = std::clamp(t, 0, 9);
		cutoff = std::clamp(cutoff, 16.f, rate * 0.45f);
		res = std::clamp(res, 0.f, 1.f);
		constexpr float k2 = 1.41421356f;
		switch (type) {
		case 5: {
			const float g = std::tan(kPi * cutoff / rate);
			G = g / (1.f + g);
			fb = res * 4.2f;
			break;
		}
		case 7:
		case 8:
			delay = std::clamp(rate / cutoff, 2.f, static_cast<float>(combMax - 2));
			combFb = (type == 7 ? 1.f : -1.f) * res * 0.97f;
			break;
		case 9: {
			// Where the cutoff sits between 16 Hz and 20 kHz picks the vowel.
			const float pos = std::clamp(std::log2(cutoff / 16.f) / std::log2(20000.f / 16.f), 0.f, 1.f) * (kVowels - 1);
			const int v0 = std::min(kVowels - 2, static_cast<int>(pos));
			const float w = pos - v0;
			vk = 0.5f - 0.42f * res;
			for (int f = 0; f < 3; f++) {
				const float hz = kFormants[v0][f] * (1 - w) + kFormants[v0 + 1][f] * w;
				svf(hz, rate, vk, va1[f], va2[f], va3[f]);
			}
			break;
		}
		default:
			k = 2.f - 1.96f * res;
			svf(cutoff, rate, k, a1, a2, a3);
			svf(cutoff, rate, k2, b1, b2, b3);
		}
	}

	float tick(FilterState& st, int c, float x) const
	{
		float lp, bp, hp;
		switch (type) {
		case 0: st.s1[c].tick(x, a1, a2, a3, lp, bp, hp, k); return lp;
		case 1: {
			st.s1[c].tick(x, a1, a2, a3, lp, bp, hp, k);
			float lp2, bp2, hp2;
			st.s2[c].tick(lp, b1, b2, b3, lp2, bp2, hp2, 1.41421356f);
			return lp2;
		}
		case 2: st.s1[c].tick(x, a1, a2, a3, lp, bp, hp, k); return hp;
		case 3: st.s1[c].tick(x, a1, a2, a3, lp, bp, hp, k); return bp;
		case 4: st.s1[c].tick(x, a1, a2, a3, lp, bp, hp, k); return x - k * bp;
		case 5: {
			// Four one-pole stages with a soft-clipped feedback loop; the input is boosted as the
			// resonance rises so the bass doesn't vanish.
			float in = std::tanh((x - fb * st.ladderOut[c]) * (1.f + fb * 0.25f));
			for (int i = 0; i < 4; i++) {
				const float v = (in - st.ladder[c][i]) * G;
				const float y = v + st.ladder[c][i];
				st.ladder[c][i] = y + v;
				in = y;
			}
			st.ladderOut[c] = in;
			return in;
		}
		case 6: {
			st.s1[c].tick(x, a1, a2, a3, lp, bp, hp, k);
			float lp2, bp2, hp2;
			st.s2[c].tick(hp, b1, b2, b3, lp2, bp2, hp2, 1.41421356f);
			return hp2;
		}
		case 7:
		case 8: {
			auto& b = st.comb[c];
			const int n = static_cast<int>(b.size());
			if (n < 4) return x;
			int& pos = st.combPos[c];
			float rp = pos - delay;
			if (rp < 0) rp += n;
			const int i0 = static_cast<int>(rp);
			const float fr = rp - i0;
			const float d = b[i0] + (b[(i0 + 1) % n] - b[i0]) * fr;
			const float y = x + combFb * d;
			b[pos] = std::clamp(y, -4.f, 4.f);
			pos = (pos + 1) % n;
			return (x + d * (combFb >= 0 ? 1.f : -1.f)) * 0.5f;
		}
		default: {
			float out = 0;
			const float gain[3] = {1.f, 0.6f, 0.35f};
			for (int f = 0; f < 3; f++) {
				st.vowel[c][f].tick(x, va1[f], va2[f], va3[f], lp, bp, hp, vk);
				out += bp * gain[f];
			}
			return out * 1.6f;
		}
		}
	}
};

// The waveshaper: 0 off, 1 soft, 2 hard clip, 3 asymmetric, 4 sine fold, 5 digital.
inline float shape(int type, float x, float drive)
{
	if (type <= 0) return x;
	const float g = std::pow(10.f, drive * 30.f / 20.f);  // up to +30 dB into the shaper
	const float y = x * g;
	switch (type) {
	case 1: return std::tanh(y);
	case 2: return std::clamp(y, -1.f, 1.f);
	case 3: return y >= 0 ? std::tanh(y) : std::tanh(y * 0.4f) * 1.6f;
	case 4: return std::sin(std::clamp(y, -8.f, 8.f) * kPi * 0.5f);
	default: {
		const float steps = std::pow(2.f, 8.f - drive * 6.f);
		return std::round(std::clamp(x * (1 + drive * 3), -1.f, 1.f) * steps) / steps;
	}
	}
}

constexpr int kLfos = QS_LFOS;
inline int lfoBase(int l) { return l < 2 ? QS_LFO + l * 4 : QS_LFO3 + (l - 2) * 4; }

// A step sequence: up to QS_LFO_STEPS values, read as stairs across the cycle.
struct Steps {
	float v[QS_LFO_STEPS] = {1, -1, 0.5f, -0.5f, 1, -1, 0.5f, -0.5f, 1, -1, 0.5f, -0.5f, 1, -1, 0.5f, -0.5f};
	int count = 8;
};

float lfoWave(int shape, float phase, float& hold, float prevPhase, std::minstd_rand& rng, const Steps* steps = nullptr)
{
	switch (shape) {
	case 5:
		if (!steps || steps->count < 1) return 0;
		return steps->v[std::min(steps->count - 1, static_cast<int>(phase * steps->count))];
	case 0: return std::sin(2 * kPi * phase);
	case 1: return 1.f - 4.f * std::fabs(phase - 0.5f);
	case 2: return 2.f * phase - 1.f;
	case 3: return phase < 0.5f ? 1.f : -1.f;
	default:
		if (phase < prevPhase) hold = std::uniform_real_distribution<float>(-1.f, 1.f)(rng);
		return hold;
	}
}

// Freeverb-style reverb (comb and all-pass delays tuned for 44.1 kHz, scaled to the rate).
struct Reverb {
	struct Comb {
		std::vector<float> b;
		int i = 0;
		float store = 0;
		float tick(float x, float fb, float damp)
		{
			const float y = b[i];
			store = y * (1 - damp) + store * damp;
			b[i] = x + store * fb;
			if (++i >= static_cast<int>(b.size())) i = 0;
			return y;
		}
	};
	struct All {
		std::vector<float> b;
		int i = 0;
		float tick(float x)
		{
			const float y = b[i];
			b[i] = x + y * 0.5f;
			if (++i >= static_cast<int>(b.size())) i = 0;
			return y - x;
		}
	};
	std::array<Comb, 8> cl, cr;
	std::array<All, 4> al, ar;
	void init(double rate)
	{
		const int combs[8] = {1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617};
		const int alls[4] = {556, 441, 341, 225};
		const double s = rate / 44100.0;
		for (int i = 0; i < 8; i++) {
			cl[i].b.assign(static_cast<size_t>(combs[i] * s) + 1, 0.f);
			cr[i].b.assign(static_cast<size_t>((combs[i] + 23) * s) + 1, 0.f);
		}
		for (int i = 0; i < 4; i++) {
			al[i].b.assign(static_cast<size_t>(alls[i] * s) + 1, 0.f);
			ar[i].b.assign(static_cast<size_t>((alls[i] + 23) * s) + 1, 0.f);
		}
	}
	void tick(float inL, float inR, float size, float damp, float& outL, float& outR)
	{
		const float fb = 0.7f + size * 0.28f;
		const float in = (inL + inR) * 0.015f;
		float l = 0, r = 0;
		for (int i = 0; i < 8; i++) {
			l += cl[i].tick(in, fb, damp * 0.4f);
			r += cr[i].tick(in, fb, damp * 0.4f);
		}
		for (int i = 0; i < 4; i++) {
			l = al[i].tick(l);
			r = ar[i].tick(r);
		}
		outL = l;
		outR = r;
	}
};

// ---------------------------------------------------------------- the effects rack

struct Biquad {
	float b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
	float z1[2] = {}, z2[2] = {};
	float tick(float x, int c)
	{
		const float y = b0 * x + z1[c];
		z1[c] = b1 * x - a1 * y + z2[c];
		z2[c] = b2 * x - a2 * y;
		return y;
	}
	// RBJ cookbook: 0 low shelf, 1 peak, 2 high shelf, 3 low-pass, 4 high-pass.
	void set(int kind, float hz, float q, float db, float rate)
	{
		const float A = std::pow(10.f, db / 40.f), w = 2 * kPi * std::clamp(hz, 10.f, rate * 0.45f) / rate;
		const float cs = std::cos(w), sn = std::sin(w), alpha = sn / (2 * q);
		float B0, B1, B2, A0, A1, A2;
		switch (kind) {
		case 0: {
			const float sq = 2 * std::sqrt(A) * alpha;
			B0 = A * ((A + 1) - (A - 1) * cs + sq); B1 = 2 * A * ((A - 1) - (A + 1) * cs); B2 = A * ((A + 1) - (A - 1) * cs - sq);
			A0 = (A + 1) + (A - 1) * cs + sq; A1 = -2 * ((A - 1) + (A + 1) * cs); A2 = (A + 1) + (A - 1) * cs - sq;
			break;
		}
		case 2: {
			const float sq = 2 * std::sqrt(A) * alpha;
			B0 = A * ((A + 1) + (A - 1) * cs + sq); B1 = -2 * A * ((A - 1) + (A + 1) * cs); B2 = A * ((A + 1) + (A - 1) * cs - sq);
			A0 = (A + 1) - (A - 1) * cs + sq; A1 = 2 * ((A - 1) - (A + 1) * cs); A2 = (A + 1) - (A - 1) * cs - sq;
			break;
		}
		case 3: B0 = (1 - cs) / 2; B1 = 1 - cs; B2 = B0; A0 = 1 + alpha; A1 = -2 * cs; A2 = 1 - alpha; break;
		case 4: B0 = (1 + cs) / 2; B1 = -(1 + cs); B2 = B0; A0 = 1 + alpha; A1 = -2 * cs; A2 = 1 - alpha; break;
		default: B0 = 1 + alpha * A; B1 = -2 * cs; B2 = 1 - alpha * A; A0 = 1 + alpha / A; A1 = -2 * cs; A2 = 1 - alpha / A;
		}
		b0 = B0 / A0; b1 = B1 / A0; b2 = B2 / A0; a1 = A1 / A0; a2 = A2 / A0;
	}
};

// A stereo delay line read at a fractional, moving position.
struct ModDelay {
	std::vector<float> b[2];
	int pos = 0;
	void init(int n) { b[0].assign(n, 0.f); b[1].assign(n, 0.f); pos = 0; }
	float read(int c, float samples) const
	{
		const int n = static_cast<int>(b[c].size());
		float rp = pos - std::clamp(samples, 1.f, static_cast<float>(n - 2));
		if (rp < 0) rp += n;
		const int i = static_cast<int>(rp);
		const float f = rp - i;
		return b[c][i] + (b[c][(i + 1) % n] - b[c][i]) * f;
	}
	void write(float l, float r)
	{
		b[0][pos] = l;
		b[1][pos] = r;
		if (++pos >= static_cast<int>(b[0].size())) pos = 0;
	}
};

// 90° phase difference across the audio band: two chains of first-order all-passes (the
// classic coefficients for a Hilbert pair), for the frequency shifter.
struct Hilbert {
	static constexpr float kA[4] = {0.6923878f, 0.9360654322959f, 0.9882295226860f, 0.9987488452737f};
	static constexpr float kB[4] = {0.4021921162426f, 0.8561710882420f, 0.9722909545651f, 0.9952884791278f};
	float xa[4][2] = {}, ya[4][2] = {}, xb[4][2] = {}, yb[4][2] = {}, delayB = 0;
	void tick(float x, float& re, float& im)
	{
		float a = x, b = x;
		for (int i = 0; i < 4; i++) {
			const float ya0 = kA[i] * kA[i] * (a + ya[i][1]) - xa[i][1];
			xa[i][1] = xa[i][0]; xa[i][0] = a;
			ya[i][1] = ya[i][0]; ya[i][0] = ya0;
			a = ya0;
			const float yb0 = kB[i] * kB[i] * (b + yb[i][1]) - xb[i][1];
			xb[i][1] = xb[i][0]; xb[i][0] = b;
			yb[i][1] = yb[i][0]; yb[i][0] = yb0;
			b = yb0;
		}
		re = a;
		im = delayB;  // the second chain one sample late lines the two up at 90°
		delayB = b;
	}
};

constexpr int kFxTypes = 14;

struct FxSlot {
	int type = 0;
	float lfo = 0;
	// phaser
	float apState[2][12] = {}, phFb[2] = {};
	// flanger, chorus, rotary
	ModDelay md;
	float flFb[2] = {};
	float rotSpeed = 0.8f, hornPhase = 0, drumPhase = 0;
	Biquad split;  // rotary crossover (low-pass; the horn gets the rest)
	// distortion, EQ
	Biquad tone, eq[3];
	// freq shifter
	Hilbert hil[2];
	float shPhase = 0, shFb[2] = {};
	// ring modulator, tape, resonator
	float ringPhase = 0, wowPhase = 0, flutterPhase = 0;
	uint32_t hissSeed = 0x1234567;
	Svf res[3][2];
	// spring reverb: a loop per side with a chain of all-passes that makes the chirp
	static constexpr int kSpringStages = 24;
	std::vector<float> spring[2];
	int springPos = 0;
	float springAp[2][kSpringStages] = {}, springLp[2] = {};
	// combulator
	std::vector<float> comb[3][2];
	int combPos = 0;
	float combLp[3][2] = {};
	// bit crusher, limiter
	float crushHold[2] = {}, crushPhase = 1, crushLp[2] = {}, crushEnv = 0, limGain = 1;

	void init(double rate)
	{
		md.init(static_cast<int>(rate * 0.05) + 8);
		for (auto& s : spring) s.assign(static_cast<size_t>(rate * 0.11) + 8, 0.f);
		for (auto& c : comb)
			for (auto& s : c) s.assign(static_cast<size_t>(rate / 50) + 8, 0.f);  // down to 55 Hz
	}
	void reset()
	{
		for (auto& c : apState)
			for (auto& x : c) x = 0;
		phFb[0] = phFb[1] = flFb[0] = flFb[1] = shFb[0] = shFb[1] = 0;
		std::fill(md.b[0].begin(), md.b[0].end(), 0.f);
		std::fill(md.b[1].begin(), md.b[1].end(), 0.f);
		split = tone = Biquad{};
		for (auto& e : eq) e = Biquad{};
		hil[0] = hil[1] = Hilbert{};
		for (auto& f : res) f[0] = f[1] = Svf{};
		for (auto& s : spring) std::fill(s.begin(), s.end(), 0.f);
		for (auto& c : springAp)
			for (auto& x : c) x = 0;
		springLp[0] = springLp[1] = 0;
		for (auto& c : comb)
			for (auto& s : c) std::fill(s.begin(), s.end(), 0.f);
		for (auto& c : combLp) c[0] = c[1] = 0;
		crushHold[0] = crushHold[1] = crushLp[0] = crushLp[1] = 0;
		crushPhase = 1;
		crushEnv = 0;
		limGain = 1;
	}

	// One block, in place. p: mix, a, b, c, d.
	void process(float* L, float* R, int n, float mix, float a, float b, float c, float d, float rate)
	{
		if (mix <= 0.0005f) return;
		const float fr = rate;
		auto lfoHz = [](float k) { return 0.05f * std::pow(160.f, k); };  // 0.05 .. 8 Hz
		switch (type) {
		case 1: {  // phaser
			const int stages = d < 0.34f ? 4 : d < 0.67f ? 8 : 12;
			const float inc = lfoHz(a) / fr, fb = c * 0.9f;
			for (int i = 0; i < n; i++) {
				lfo += inc;
				if (lfo >= 1) lfo -= 1;
				for (int ch = 0; ch < 2; ch++) {
					const float ph = lfo + (ch ? 0.25f : 0.f);
					const float m = 0.5f + 0.5f * std::sin(2 * kPi * ph);
					const float hz = 200.f * std::pow(2.f, m * b * 5.f);  // up to 6.4 kHz
					const float t = std::tan(kPi * std::min(hz, fr * 0.45f) / fr);
					const float co = (t - 1) / (t + 1);
					float* x = ch ? R : L;
					float y = x[i] + phFb[ch] * fb;
					for (int s2 = 0; s2 < stages; s2++) {
						const float o = co * y + apState[ch][s2];
						apState[ch][s2] = y - co * o;
						y = o;
					}
					phFb[ch] = y;
					x[i] = x[i] * (1 - mix * 0.5f) + y * mix * 0.5f;
				}
			}
			break;
		}
		case 2:    // flanger
		case 3: {  // chorus
			const bool fl = type == 2;
			const float inc = lfoHz(a) / fr * (fl ? 1.f : 0.6f);
			const float base = fl ? (0.5f + d * 9.5f) * fr / 1000 : (6 + d * 20) * fr / 1000;
			const float depth = fl ? base * 0.9f * b : (0.3f + b * 5.f) * fr / 1000;
			const float fb = fl ? (c - 0.5f) * 1.9f : 0.f;
			for (int i = 0; i < n; i++) {
				lfo += inc;
				if (lfo >= 1) lfo -= 1;
				float out[2];
				for (int ch = 0; ch < 2; ch++) {
					if (fl) {
						const float m = 0.5f + 0.5f * std::sin(2 * kPi * (lfo + ch * 0.25f));
						out[ch] = md.read(ch, base - depth * m);
					} else {
						// Three voices, spread across the field by C.
						float acc = 0;
						for (int v = 0; v < 3; v++) {
							const float m = std::sin(2 * kPi * (lfo + v / 3.f + ch * 0.5f * c));
							acc += md.read(ch, base + depth * m);
						}
						out[ch] = acc / 3.f;
					}
				}
				md.write(L[i] + out[0] * fb, R[i] + out[1] * fb);
				L[i] = L[i] * (1 - mix * 0.5f) + out[0] * mix * (fl ? 0.7f : 1.f);
				R[i] = R[i] * (1 - mix * 0.5f) + out[1] * mix * (fl ? 0.7f : 1.f);
			}
			break;
		}
		case 4: {  // rotary speaker
			split.set(3, 800, 0.707f, 0, fr);
			const float target = 0.8f + a * 5.9f;  // chorale 0.8 Hz .. tremolo 6.7 Hz
			const float drive = 1 + b * 8;
			const float width = d;
			for (int i = 0; i < n; i++) {
				rotSpeed += (target - rotSpeed) * (target > rotSpeed ? 1.2f : 0.6f) / fr;  // spins up faster than down
				hornPhase += rotSpeed / fr;
				drumPhase += rotSpeed * 0.85f / fr;
				hornPhase -= std::floor(hornPhase);
				drumPhase -= std::floor(drumPhase);
				const float in = std::tanh((L[i] + R[i]) * 0.5f * drive) / std::tanh(drive);
				const float low = split.tick(in, 0), high = in - low;
				const float hs = std::sin(2 * kPi * hornPhase), hc = std::cos(2 * kPi * hornPhase);
				const float ds = std::sin(2 * kPi * drumPhase);
				md.write(high, high);
				const float horn = md.read(0, (1.2f + 0.6f * hs) * fr / 1000) * (0.75f + 0.25f * hc);
				const float drum = low * (0.8f + 0.2f * ds);
				// The horn swings across the field with its rotation; the drum a little.
				const float hornL = horn * (1 + width * hs) * 0.5f, hornR = horn * (1 - width * hs) * 0.5f;
				const float drumL = drum * (1 + width * ds * 0.3f) * 0.5f, drumR = drum * (1 - width * ds * 0.3f) * 0.5f;
				const float bal = c;
				const float l = (hornL * bal + drumL * (1 - bal)) * 1.4f;
				const float r = (hornR * bal + drumR * (1 - bal)) * 1.4f;
				L[i] = L[i] * (1 - mix) + l * mix;
				R[i] = R[i] * (1 - mix) + r * mix;
			}
			break;
		}
		case 5: {  // distortion
			const float g = std::pow(10.f, a * 36.f / 20.f);
			tone.set(3, 800.f * std::pow(2.f, b * 4.5f), 0.707f, 0, fr);
			const int kind = c < 0.34f ? 0 : c < 0.67f ? 1 : 2;
			const float out = std::pow(10.f, (d - 0.5f) * 24.f / 20.f) / (1 + a * 1.5f);
			for (int i = 0; i < n; i++)
				for (int ch = 0; ch < 2; ch++) {
					float* x = ch ? R : L;
					float y = x[i] * g;
					y = kind == 0 ? std::tanh(y) : kind == 1 ? std::clamp(y, -1.f, 1.f) : std::sin(std::clamp(y, -8.f, 8.f) * kPi * 0.5f);
					y = tone.tick(y, ch) * out;
					x[i] = x[i] * (1 - mix) + y * mix;
				}
			break;
		}
		case 6: {  // EQ
			eq[0].set(0, 120, 0.707f, (a - 0.5f) * 24, fr);
			eq[1].set(1, 200.f * std::pow(25.f, c), 0.9f, (b - 0.5f) * 24, fr);
			eq[2].set(2, 6000, 0.707f, (d - 0.5f) * 24, fr);
			for (int i = 0; i < n; i++)
				for (int ch = 0; ch < 2; ch++) {
					float* x = ch ? R : L;
					float y = x[i];
					for (auto& e : eq) y = e.tick(y, ch);
					x[i] = x[i] * (1 - mix) + y * mix;
				}
			break;
		}
		case 7: {  // frequency shifter
			const float k = (a - 0.5f) * 2;
			const float hz = (k >= 0 ? 1.f : -1.f) * k * k * 1000.f;
			const float fb = b * 0.8f;
			for (int i = 0; i < n; i++) {
				shPhase += hz / fr;
				shPhase -= std::floor(shPhase);
				const float cs = std::cos(2 * kPi * shPhase), sn = std::sin(2 * kPi * shPhase);
				for (int ch = 0; ch < 2; ch++) {
					float* x = ch ? R : L;
					float re, im;
					hil[ch].tick(x[i] + shFb[ch] * fb, re, im);
					// Up for the left; the right goes the other way as C rises.
					const float dir = ch == 1 ? 1 - 2 * c : 1.f;
					const float y = re * cs + dir * im * sn;
					shFb[ch] = y;
					x[i] = x[i] * (1 - mix) + y * mix;
				}
			}
			break;
		}
		case 8: {  // ring modulator
			const float inc = 20.f * std::pow(250.f, a) / fr;  // 20 Hz .. 5 kHz
			const float sq = 1 + b * 12, norm = 1.f / std::tanh(sq);
			for (int i = 0; i < n; i++) {
				ringPhase += inc;
				ringPhase -= std::floor(ringPhase);
				for (int ch = 0; ch < 2; ch++) {
					float* x = ch ? R : L;
					float m = std::sin(2 * kPi * (ringPhase + (ch ? c * 0.25f : 0.f)));
					if (b > 0.001f) m = std::tanh(m * sq) * norm;
					x[i] = x[i] * (1 - mix) + x[i] * m * mix;
				}
			}
			break;
		}
		case 9: {  // tape: saturation, wow and flutter, the top rolled off, hiss
			const float g = 1 + a * 7, trim = 1.f / (1 + a * 1.8f);
			tone.set(3, 1500.f * std::pow(2.f, c * 3.7f), 0.707f, 0, fr);  // 1.5 .. 19 kHz
			const float depth = b * b * 0.0025f * fr;
			const float hiss = d * d * 0.02f;
			for (int i = 0; i < n; i++) {
				wowPhase += 0.7f / fr;
				wowPhase -= std::floor(wowPhase);
				flutterPhase += 7.3f / fr;
				flutterPhase -= std::floor(flutterPhase);
				const float wob = 0.5f + 0.42f * std::sin(2 * kPi * wowPhase) + 0.08f * std::sin(2 * kPi * flutterPhase);
				md.write(L[i], R[i]);
				for (int ch = 0; ch < 2; ch++) {
					float* x = ch ? R : L;
					hissSeed = hissSeed * 1664525u + 1013904223u;
					const float w = static_cast<float>(static_cast<int32_t>(hissSeed)) / 2147483648.f;
					float y = std::tanh(md.read(ch, 2 + depth * wob) * g) * trim;
					y = tone.tick(y + w * hiss, ch);
					x[i] = x[i] * (1 - mix) + y * mix;
				}
			}
			break;
		}
		case 10: {  // resonator: three tuned bands that ring
			const float hz = 55.f * std::pow(32.f, a);
			const float k = 1.f / (2.f * std::pow(150.f, b));  // Q 2 .. 300
			const float ratio[3] = {1, 1 + c, 1 + 2 * c};
			float a1[3], a2[3], a3[3];
			for (int v = 0; v < 3; v++) FilterCoefs::svf(hz * ratio[v], fr, k, a1[v], a2[v], a3[v]);
			const float boost = 1 + b * 5;  // narrow bands let little through
			for (int i = 0; i < n; i++)
				for (int ch = 0; ch < 2; ch++) {
					float* x = ch ? R : L;
					float y = 0, lp, bp, hp;
					for (int v = 0; v < 3; v++) {
						res[v][ch].tick(x[i], a1[v], a2[v], a3[v], lp, bp, hp, k);
						y += bp * k;
					}
					x[i] = x[i] * (1 - mix) + std::tanh(y * boost * 0.7f) * mix;
				}
			break;
		}
		case 11: {  // spring reverb: a loop per side, through all-passes that spread the highs (the "boing")
			const int size = static_cast<int>(spring[0].size());
			const float fb = 0.55f + a * 0.42f;
			const float lpC = 1.f - std::exp(-2 * kPi * (1200.f * std::pow(8.f, b)) / fr);  // 1.2 .. 9.6 kHz
			const float g = 0.35f + c * 0.5f;
			const float len[2] = {(0.03f + d * 0.06f) * fr, (0.03f + d * 0.06f) * fr * 1.13f};
			for (int i = 0; i < n; i++) {
				for (int ch = 0; ch < 2; ch++) {
					float* x = ch ? R : L;
					float rp = springPos - std::clamp(len[ch], 2.f, static_cast<float>(size - 2));
					if (rp < 0) rp += size;
					const int k = static_cast<int>(rp);
					const float f = rp - k;
					float y = spring[ch][k] + (spring[ch][(k + 1) % size] - spring[ch][k]) * f;
					for (int s = 0; s < kSpringStages; s++) {  // first-order all-passes
						const float v = y - g * springAp[ch][s];
						y = springAp[ch][s] + g * v;
						springAp[ch][s] = v;
					}
					springLp[ch] += (y - springLp[ch]) * lpC;
					spring[ch][springPos] = std::tanh(x[i] * 0.6f + springLp[ch] * fb);
					x[i] = x[i] * (1 - mix) + springLp[ch] * mix;
				}
				if (++springPos >= size) springPos = 0;
			}
			break;
		}
		case 12: {  // combulator: three tuned combs that feed back
			const int size = static_cast<int>(comb[0][0].size());
			const float hz = 55.f * std::pow(32.f, a);
			const float fb = b * 0.97f;
			const float ratio[3] = {1, 1 + c * 0.5f, 1 + c};
			const float lpC = 1.f - std::exp(-2 * kPi * (800.f * std::pow(20.f, d)) / fr);  // 0.8 .. 16 kHz
			const float trim = (1 - fb) * 1.6f + 0.08f;
			for (int i = 0; i < n; i++) {
				for (int ch = 0; ch < 2; ch++) {
					float* x = ch ? R : L;
					float y = 0;
					for (int v = 0; v < 3; v++) {
						auto& buf = comb[v][ch];
						float rp = combPos - std::clamp(fr / (hz * ratio[v]), 2.f, static_cast<float>(size - 2));
						if (rp < 0) rp += size;
						const int k = static_cast<int>(rp);
						const float f = rp - k;
						const float o = buf[k] + (buf[(k + 1) % size] - buf[k]) * f;
						combLp[v][ch] += (o - combLp[v][ch]) * lpC;
						buf[combPos] = x[i] + combLp[v][ch] * fb;
						y += o;
					}
					x[i] = x[i] * (1 - mix) + std::tanh(y * trim / 3 * 1.5f) * mix;
				}
				if (++combPos >= size) combPos = 0;
			}
			break;
		}
		case 13: {  // bit crusher: fewer levels, a lower sample rate, then a tone control. The levels
			// follow the sound's own loudness, so a quiet note is crushed too, not cut to silence.
			const float envRel = std::exp(-1.f / (0.2f * fr));
			const float levels = std::pow(2.f, 16.f - a * 14.f);  // 16 .. 2 bits
			const float step = std::min(1.f, 500.f * std::pow(fr / 500.f, 1 - b) / fr);  // full rate .. 500 Hz
			const float lpC = 1.f - std::exp(-2 * kPi * (1000.f * std::pow(20.f, c)) / fr);
			const float out = std::pow(10.f, (d - 0.5f) * 24.f / 20.f);
			for (int i = 0; i < n; i++) {
				crushPhase += step;
				const bool take = crushPhase >= 1;
				if (take) crushPhase -= 1;
				const float peak = std::max(std::fabs(L[i]), std::fabs(R[i]));
				crushEnv = peak > crushEnv ? peak : crushEnv * envRel;
				const float scale = std::clamp(crushEnv, 1.f / 64, 4.f);
				for (int ch = 0; ch < 2; ch++) {
					float* x = ch ? R : L;
					if (take) crushHold[ch] = std::round(std::clamp(x[i] / scale, -1.f, 1.f) * levels / 2) / (levels / 2) * scale;
					crushLp[ch] += (crushHold[ch] - crushLp[ch]) * lpC;
					x[i] = x[i] * (1 - mix) + crushLp[ch] * out * mix;
				}
			}
			break;
		}
		case 14: {  // limiter: louder without going over, and the stereo width
			const float drive = std::pow(10.f, a * 24.f / 20.f), ceiling = 0.89f;  // -1 dB
			const float rel = std::exp(-1.f / ((0.01f + b * 0.49f) * fr));
			const float out = std::pow(10.f, (d - 0.5f) * 24.f / 20.f);
			for (int i = 0; i < n; i++) {
				const float m = (L[i] + R[i]) * 0.5f, s = (L[i] - R[i]) * 0.5f * c * 2;
				const float l = (m + s) * drive, r = (m - s) * drive;
				const float peak = std::max(std::fabs(l), std::fabs(r));
				const float want = peak > ceiling ? ceiling / peak : 1.f;
				limGain = want < limGain ? want : want + (limGain - want) * rel;
				L[i] = L[i] * (1 - mix) + std::clamp(l * limGain, -ceiling, ceiling) * out * mix;
				R[i] = R[i] * (1 - mix) + std::clamp(r * limGain, -ceiling, ceiling) * out * mix;
			}
			break;
		}
		default: break;
		}
	}
};

// A plucked string (Karplus-Strong): a burst of noise going round a delay line as long as one
// period, losing a little brightness and level each time.
struct PluckedString {
	static constexpr int kSize = 4096;  // down to 12 Hz at 48 kHz
	std::array<float, kSize> b{};
	int pos = 0;
	float last = 0;

	// The read distance for a period of [period] samples with the loop filter [damp] (it delays
	// low notes by about [damp] samples).
	static float distance(float period, float damp) { return std::clamp(period - damp, 2.f, static_cast<float>(kSize - 3)); }

	void pluck(float period, float bright, std::minstd_rand& rng)
	{
		const int n = std::clamp(static_cast<int>(period) + 3, 4, kSize);
		std::uniform_real_distribution<float> dist(-1.f, 1.f);
		float lp = 0, mean = 0, peak = 0.001f;
		for (int i = 1; i <= n; i++) {
			lp += (dist(rng) - lp) * bright;
			b[(pos - i + kSize) % kSize] = lp;
			mean += lp;
		}
		mean /= n;
		for (int i = 1; i <= n; i++) {
			float& x = b[(pos - i + kSize) % kSize];
			x -= mean;
			peak = std::max(peak, std::fabs(x));
		}
		for (int i = 1; i <= n; i++) b[(pos - i + kSize) % kSize] *= 0.9f / peak;
		last = 0;
	}

	float tick(float dist, float damp, float keep)
	{
		float rp = pos - dist;
		if (rp < 0) rp += kSize;
		const int i = static_cast<int>(rp);
		const float f = rp - i;
		const float x = b[i % kSize] + (b[(i + 1) % kSize] - b[i % kSize]) * f;
		const float y = (x * (1 - damp) + last * damp) * keep;
		last = x;
		b[pos] = y;
		pos = (pos + 1) % kSize;
		return y;
	}
};

// ---------------------------------------------------------------- the synth

struct Mod {
	int src = 0, dst = 0;
	float amount = 0;
};

struct Event {
	uint8_t status, d1, d2;
};

struct Voice {
	bool active = false;
	int note = 0, channel = 0;
	float velocity = 0;
	uint64_t age = 0;
	bool held = false;     // key down (or sustained by the pedal)
	bool sustained = false;
	float pitch = 0;       // current note number, with glide
	float target = 0;
	float random = 0;
	Env amp, mod;
	float phase[kOscs][kMaxUnison] = {};
	float subPhase = 0;
	float bright[kOscs][kMaxUnison] = {};  // the saw's brightness filter; S&H noise's held value
	float fmPhase[kOscs][kMaxUnison] = {};
	bool wrapped[kMaxUnison] = {};         // osc 1's unison voices that started a cycle (for sync)
	float lfoPhase[kLfos] = {}, lfoPrev[kLfos] = {}, lfoHold[kLfos] = {};
	float msegTime = 0;  // seconds since the note started
	FilterState filter[2];
	float noiseLp = 0;
	float lastAmp = 0;
	PluckedString string[kOscs][2];
	bool pluck[kOscs] = {};  // a string to be plucked when the voice next sounds
};

struct Synth {
	double rate = 48000;
	std::array<std::atomic<float>, QS_PARAM_COUNT> p;
	std::array<Mod, QS_MOD_SLOTS> mods{};
	std::mutex modLock;
	std::array<float, 128> tuning{};
	std::atomic<bool> tuningDirty{false};
	std::array<float, 128> pendingTuning{};
	std::mutex tuningLock;

	// The drawn envelope: points (x 0..1, y -1..1), handed over like the tuning.
	struct Point { float x, y; };
	std::vector<Point> mseg{{0, 0}, {0.25f, 1}, {1, 0}}, pendingMseg;
	std::atomic<bool> msegDirty{false};
	std::mutex msegLock;

	std::mutex queueLock;
	std::vector<Event> queue, work;

	std::array<Voice, kMaxVoices> voices;
	uint64_t clock = 0;
	bool sustain = false;
	float modWheel = 0;
	float bend = 0;  // semitones, non-MPE
	std::array<float, 16> chBend{}, chPressure{}, chSlide{};
	std::vector<int> heldStack;  // mono: keys down, in order
	float monoGlideFrom = -1;
	std::minstd_rand rng{12345};

	// Global LFOs (when not retriggered per note).
	float lfoPhase[kLfos] = {}, lfoPrev[kLfos] = {}, lfoHold[kLfos] = {};

	// The LFOs' step sequences, handed over like the tuning.
	std::array<Steps, kLfos> steps{}, pendingSteps{};
	std::atomic<bool> stepsDirty{false};
	std::mutex stepsLock;

	// The newest note's modulation of the effects (they are shared by all notes).
	float fxDelayMod = 0, fxReverbMod = 0;
	uint64_t newestAge = 0;

	// An LFO's rate in Hz: free, or synced to the tempo.
	float lfoRate(int l) const
	{
		const int b = lfoBase(l);
		const float sync = P(b + QS_LFO_SYNC);
		if (sync > 0.001f) return std::clamp(P(QS_TEMPO), 20.f, 400.f) / 60.f / sync;
		return P(b + QS_LFO_RATE);
	}

	// Wavetables from files; swapped only under g_lock, which the audio thread holds to render.
	std::unique_ptr<UserTable> userTable[kOscs];

	std::vector<float> delayL, delayR;
	int delayPos = 0;
	Reverb reverb;
	std::array<FxSlot, QS_FX_SLOTS> fx;
	bool live = false;

	explicit Synth(double sampleRate) : rate(sampleRate > 0 ? sampleRate : 48000)
	{
		for (auto& x : p) x.store(0);
		setDefaults();
		for (int n = 0; n < 128; n++) tuning[n] = 440.f * std::pow(2.f, (n - 69) / 12.f);
		delayL.assign(static_cast<size_t>(rate * 2.1), 0.f);
		delayR.assign(static_cast<size_t>(rate * 2.1), 0.f);
		reverb.init(rate);
		for (auto& f : fx) f.init(rate);
		for (auto& v : voices)
			for (auto& f : v.filter)
				for (auto& c : f.comb) c.assign(static_cast<size_t>(rate / 16.0) + 8, 0.f);
		tables();
	}

	void setDefaults()
	{
		auto s = [&](int id, float v) { p[id].store(v); };
		s(QS_VOLUME, 0.8f);
		s(QS_POLY, 16);
		s(QS_GLIDE, 0);
		s(QS_BEND_RANGE, 2);
		s(QS_MPE_RANGE, 48);
		for (int i = 0; i < kOscs; i++) {
			const int b = oscBase(i);
			s(b + QS_OSC_ON, i == 0 ? 1 : 0);
			s(b + QS_OSC_WAVE, 2);
			s(b + QS_OSC_LEVEL, 0.8f);
			s(b + QS_OSC_SHAPE, 0.5f);
			s(b + QS_OSC_RATIO, 2);
			s(b + QS_OSC_UNISON, 1);
			s(b + QS_OSC_SPREAD, 12);
		}
		s(QS_CUTOFF, 4000);
		s(QS_F2_TYPE, 2);
		s(QS_F2_CUTOFF, 120);
		s(QS_F2_RESONANCE, 0.1f);
		s(QS_RESONANCE, 0.2f);
		s(QS_KEYTRACK, 0.5f);
		s(QS_AMP_A, 0.003f);
		s(QS_AMP_D, 0.5f);
		s(QS_AMP_S, 0.8f);
		s(QS_AMP_R, 0.3f);
		s(QS_MOD_A, 0.003f);
		s(QS_MOD_D, 0.5f);
		s(QS_MOD_S, 0.f);
		s(QS_MOD_R, 0.3f);
		s(QS_MSEG_LENGTH, 1);
		s(QS_LFO + QS_LFO_RATE, 2);
		s(QS_LFO + 4 + QS_LFO_RATE, 0.5f);
		for (int l = 2; l < kLfos; l++) s(lfoBase(l) + QS_LFO_RATE, 1);
		s(QS_TEMPO, 120);
		for (int k = 0; k < QS_FX_SLOTS; k++) {
			const int b = QS_FX + k * QS_FX_STRIDE;
			s(b + QS_FX_MIX, 0.5f);
			for (int id = QS_FX_A; id <= QS_FX_D; id++) s(b + id, 0.5f);
		}
		s(QS_DELAY_TIME, 0.375f);
		s(QS_DELAY_FEEDBACK, 0.35f);
		s(QS_REVERB_SIZE, 0.6f);
		s(QS_REVERB_DAMP, 0.5f);
	}

	float P(int id) const { return p[id].load(std::memory_order_relaxed); }

	static int oscBase(int o) { return o < 2 ? QS_OSC + o * QS_OSC_STRIDE : QS_OSC3; }

	// ------------------------------------------------------------ MIDI

	void push(uint8_t st, uint8_t d1, uint8_t d2)
	{
		std::lock_guard<std::mutex> l(queueLock);
		if (queue.size() < 4096) queue.push_back({st, d1, d2});
	}

	Voice* freeVoice()
	{
		const int poly = std::clamp(static_cast<int>(P(QS_POLY)), 1, kMaxVoices);
		Voice* best = nullptr;
		int used = 0;
		for (int i = 0; i < kMaxVoices; i++) {
			auto& v = voices[i];
			if (!v.active) {
				if (i < poly && !best) best = &voices[i];
				continue;
			}
			used++;
		}
		if (best && used < poly) return best;
		// Steal: the oldest released note, else the oldest.
		Voice* steal = nullptr;
		for (auto& v : voices) {
			if (!v.active || v.held) continue;
			if (!steal || v.age < steal->age) steal = &v;
		}
		if (!steal)
			for (auto& v : voices)
				if (v.active && (!steal || v.age < steal->age)) steal = &v;
		return steal ? steal : &voices[0];
	}

	void startVoice(Voice& v, int note, int ch, float vel, bool glide)
	{
		const float from = v.active ? v.pitch : (monoGlideFrom >= 0 ? monoGlideFrom : static_cast<float>(note));
		const bool keepPhase = v.active;
		v.active = true;
		v.note = note;
		v.channel = ch;
		v.velocity = vel;
		v.age = ++clock;
		v.held = true;
		v.sustained = false;
		v.target = static_cast<float>(note);
		v.pitch = (glide && P(QS_GLIDE) > 0.0005f) ? from : v.target;
		v.random = std::uniform_real_distribution<float>(-1.f, 1.f)(rng);
		v.msegTime = 0;
		for (auto& x : v.pluck) x = true;
		if (!keepPhase) {
			for (int o = 0; o < kOscs; o++)
				for (int u = 0; u < kMaxUnison; u++) {
					v.phase[o][u] = std::uniform_real_distribution<float>(0.f, 1.f)(rng);
					v.fmPhase[o][u] = 0;
					v.bright[o][u] = 0;
				}
			v.subPhase = 0;
			v.filter[0].reset();
			v.filter[1].reset();
			for (auto& w : v.wrapped) w = false;
			v.amp.level = 0;
			v.mod.level = 0;
		}
		for (int l = 0; l < kLfos; l++) {
			v.lfoPhase[l] = 0;
			v.lfoPrev[l] = 0;
		}
		v.amp.gate(true);
		v.mod.gate(true);
	}

	void noteOn(int ch, int note, int velocity)
	{
		const float vel = velocity / 127.f;
		if (P(QS_MONO) > 0.5f) {
			heldStack.erase(std::remove(heldStack.begin(), heldStack.end(), note), heldStack.end());
			heldStack.push_back(note);
			Voice& v = voices[0];
			const bool legato = v.active && v.held;
			for (int i = 1; i < kMaxVoices; i++) voices[i].active = false;
			if (legato) {
				// Glide to the new note without starting the envelopes again.
				v.note = note;
				v.target = static_cast<float>(note);
				v.channel = ch;
				if (P(QS_GLIDE) <= 0.0005f) v.pitch = v.target;
			} else {
				startVoice(v, note, ch, vel, v.active);
			}
			monoGlideFrom = static_cast<float>(note);
			return;
		}
		// The same key again on the same channel: let the old one go.
		for (auto& v : voices)
			if (v.active && v.note == note && v.channel == ch && v.held) {
				v.held = false;
				v.amp.gate(false);
				v.mod.gate(false);
			}
		Voice* v = freeVoice();
		const bool glide = P(QS_GLIDE) > 0.0005f && monoGlideFrom >= 0;
		v->active = false;  // a fresh start (no phase carried over from a stolen note)
		startVoice(*v, note, ch, vel, glide);
		monoGlideFrom = static_cast<float>(note);
	}

	void release(Voice& v)
	{
		v.held = false;
		v.amp.gate(false);
		v.mod.gate(false);
	}

	void noteOff(int ch, int note)
	{
		if (P(QS_MONO) > 0.5f) {
			heldStack.erase(std::remove(heldStack.begin(), heldStack.end(), note), heldStack.end());
			Voice& v = voices[0];
			if (!v.active) return;
			if (!heldStack.empty()) {
				if (v.note == note) {
					// Back to the last key still held.
					v.note = heldStack.back();
					v.target = static_cast<float>(v.note);
					if (P(QS_GLIDE) <= 0.0005f) v.pitch = v.target;
				}
				return;
			}
			if (sustain) v.sustained = true;
			else release(v);
			return;
		}
		const bool mpe = P(QS_MPE) > 0.5f;
		for (auto& v : voices) {
			if (!v.active || !v.held || v.note != note || (mpe && v.channel != ch)) continue;
			if (sustain) {
				v.sustained = true;
				v.held = true;
			} else {
				release(v);
			}
		}
	}

	void allOff()
	{
		heldStack.clear();
		sustain = false;
		for (auto& v : voices)
			if (v.active) release(v);
	}

	void handle(const Event& e)
	{
		const int type = e.status & 0xF0, ch = e.status & 0x0F;
		switch (type) {
		case 0x90:
			if (e.d2 > 0) {
				// MPE: a new note starts with its channel's expression at rest.
				if (P(QS_MPE) > 0.5f) chPressure[ch] = 0;
				noteOn(ch, e.d1, e.d2);
			} else {
				noteOff(ch, e.d1);
			}
			break;
		case 0x80: noteOff(ch, e.d1); break;
		case 0xB0:
			if (e.d1 == 1) modWheel = e.d2 / 127.f;
			else if (e.d1 == 74) chSlide[ch] = e.d2 / 127.f;
			else if (e.d1 == 64) {
				const bool down = e.d2 >= 64;
				if (sustain && !down)
					for (auto& v : voices)
						if (v.active && v.sustained) {
							v.sustained = false;
							release(v);
						}
				sustain = down;
			} else if (e.d1 == 120 || e.d1 == 123) allOff();
			break;
		case 0xE0: {
			const float b = ((e.d1 | (e.d2 << 7)) - 8192) / 8192.f;
			if (P(QS_MPE) > 0.5f && ch != 0) chBend[ch] = b * P(QS_MPE_RANGE);
			else bend = b * P(QS_BEND_RANGE);
			break;
		}
		case 0xD0: chPressure[ch] = e.d1 / 127.f; break;
		case 0xA0:
			for (auto& v : voices)
				if (v.active && v.note == e.d1) chPressure[v.channel] = e.d2 / 127.f;
			break;
		}
	}

	// ------------------------------------------------------------ audio

	void render(float* outL, float* outR, int frames)
	{
		{
			std::lock_guard<std::mutex> l(queueLock);
			work.swap(queue);
		}
		for (const auto& e : work) handle(e);
		work.clear();
		if (tuningDirty.exchange(false)) {
			std::lock_guard<std::mutex> l(tuningLock);
			tuning = pendingTuning;
		}
		if (stepsDirty.exchange(false)) {
			std::lock_guard<std::mutex> l(stepsLock);
			steps = pendingSteps;
		}
		if (msegDirty.exchange(false)) {
			std::lock_guard<std::mutex> l(msegLock);
			mseg.swap(pendingMseg);
		}
		std::array<Mod, QS_MOD_SLOTS> m;
		{
			std::lock_guard<std::mutex> l(modLock);
			m = mods;
		}
		std::fill(outL, outL + frames, 0.f);
		std::fill(outR, outR + frames, 0.f);

		const float fr = static_cast<float>(rate);
		const bool mpe = P(QS_MPE) > 0.5f;
		newestAge = 0;
		for (auto& v : voices)
			if (v.active) newestAge = std::max(newestAge, v.age);
		// Global LFOs advance whether or not notes play.
		for (int done = 0; done < frames; done += kControl) {
			const int n = std::min(kControl, frames - done);
			float glfo[kLfos];
			for (int l = 0; l < kLfos; l++) {
				const int base = lfoBase(l);
				glfo[l] = lfoWave(static_cast<int>(P(base + QS_LFO_SHAPE)), lfoPhase[l], lfoHold[l], lfoPrev[l], rng, &steps[l]);
				lfoPrev[l] = lfoPhase[l];
				lfoPhase[l] += lfoRate(l) * n / fr;
				lfoPhase[l] -= std::floor(lfoPhase[l]);
			}
			for (auto& v : voices)
				if (v.active) renderVoice(v, m, glfo, mpe, outL + done, outR + done, n);
		}

		// The effects rack, then the delay and reverb.
		for (int k = 0; k < QS_FX_SLOTS; k++) {
			const int b = QS_FX + k * QS_FX_STRIDE;
			auto& f = fx[k];
			const int type = std::clamp(static_cast<int>(P(b + QS_FX_TYPE)), 0, kFxTypes);
			if (type != f.type) {
				f.type = type;
				f.reset();
			}
			if (type == 0) continue;
			auto c01 = [&](int id) { return std::clamp(P(b + id), 0.f, 1.f); };
			f.process(outL, outR, frames, c01(QS_FX_MIX), c01(QS_FX_A), c01(QS_FX_B), c01(QS_FX_C), c01(QS_FX_D), fr);
		}

		// Delay, then reverb.
		const float dMix = std::clamp(P(QS_DELAY_MIX) + fxDelayMod, 0.f, 1.f), rMix = std::clamp(P(QS_REVERB_MIX) + fxReverbMod, 0.f, 1.f);
		const float vol = std::clamp(P(QS_VOLUME), 0.f, 1.5f);
		const int dLen = std::clamp(static_cast<int>(P(QS_DELAY_TIME) * rate), 1, static_cast<int>(delayL.size()) - 1);
		const float fb = std::clamp(P(QS_DELAY_FEEDBACK), 0.f, 0.92f);
		const float size = std::clamp(P(QS_REVERB_SIZE), 0.f, 1.f), damp = std::clamp(P(QS_REVERB_DAMP), 0.f, 1.f);
		const int dsz = static_cast<int>(delayL.size());
		for (int i = 0; i < frames; i++) {
			float l = outL[i], r = outR[i];
			if (dMix > 0.001f) {
				const int rp = (delayPos - dLen + dsz) % dsz;
				const float dl = delayL[rp], dr = delayR[rp];
				// Ping-pong: each side feeds the other.
				delayL[delayPos] = l + dr * fb;
				delayR[delayPos] = r + dl * fb;
				l += dl * dMix;
				r += dr * dMix;
			} else {
				delayL[delayPos] = delayR[delayPos] = 0;
			}
			delayPos = (delayPos + 1) % dsz;
			if (rMix > 0.001f) {
				float wl, wr;
				reverb.tick(l, r, size, damp, wl, wr);
				l += wl * rMix;
				r += wr * rMix;
			}
			outL[i] = l * vol;
			outR[i] = r * vol;
		}
	}

	// The drawn envelope's value [t] seconds into a note.
	float msegAt(float t) const
	{
		const float len = std::clamp(P(QS_MSEG_LENGTH), 0.02f, 30.f);
		float x = t / len;
		if (P(QS_MSEG_LOOP) > 0.5f) x -= std::floor(x);
		if (mseg.empty()) return 0;
		if (x <= mseg.front().x) return mseg.front().y;
		for (size_t i = 1; i < mseg.size(); i++) {
			const Point a = mseg[i - 1], b = mseg[i];
			if (x <= b.x) return b.x - a.x < 1e-6f ? b.y : a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x);
		}
		return mseg.back().y;
	}

	void renderVoice(Voice& v, const std::array<Mod, QS_MOD_SLOTS>& m, const float glfo[kLfos], bool mpe, float* outL, float* outR, int n)
	{
		const float fr = static_cast<float>(rate);
		// Per-note LFOs.
		float lfo[kLfos];
		for (int l = 0; l < kLfos; l++) {
			const int base = lfoBase(l);
			if (P(base + QS_LFO_RETRIG) > 0.5f) {
				lfo[l] = lfoWave(static_cast<int>(P(base + QS_LFO_SHAPE)), v.lfoPhase[l], v.lfoHold[l], v.lfoPrev[l], rng, &steps[l]);
			} else {
				lfo[l] = glfo[l];
			}
			// Delay and fade-in, from the start of the note.
			const float wait = P(QS_LFO_DELAY + l), fade = P(QS_LFO_FADE + l);
			if (wait > 0.0005f || fade > 0.0005f) lfo[l] *= std::clamp((v.msegTime - wait) / std::max(fade, 0.0005f), 0.f, 1.f);
		}
		// Modulation sources.
		float src[QS_SRC_COUNT] = {};
		src[QS_SRC_LFO1] = lfo[0];
		src[QS_SRC_LFO2] = lfo[1];
		src[QS_SRC_MODENV] = v.mod.level;
		src[QS_SRC_VELOCITY] = v.velocity;
		src[QS_SRC_KEY] = (v.note - 60) / 60.f;
		src[QS_SRC_MODWHEEL] = modWheel;
		src[QS_SRC_PRESSURE] = chPressure[v.channel & 15];
		src[QS_SRC_SLIDE] = chSlide[v.channel & 15];
		src[QS_SRC_RANDOM] = v.random;
		src[QS_SRC_MSEG] = msegAt(v.msegTime);
		for (int l = 2; l < kLfos; l++) src[QS_SRC_LFO3 + l - 2] = lfo[l];
		for (int k = 0; k < 8; k++) src[QS_SRC_MACRO1 + k] = P(QS_MACRO + k);
		v.msegTime += n / fr;
		float dst[QS_DST_COUNT] = {};
		for (const auto& mod : m)
			if (mod.src > 0 && mod.src < QS_SRC_COUNT && mod.dst > 0 && mod.dst < QS_DST_COUNT) dst[mod.dst] += src[mod.src] * mod.amount;

		// LFO rates (modulated) for the per-note LFOs.
		if (v.age == newestAge) {
			fxDelayMod = dst[QS_DST_DELAY_MIX];
			fxReverbMod = dst[QS_DST_REVERB_MIX];
		}
		const int rateDst[kLfos] = {QS_DST_LFO1_RATE, QS_DST_LFO2_RATE, QS_DST_LFO3_RATE, QS_DST_LFO4_RATE, QS_DST_LFO5_RATE, QS_DST_LFO6_RATE};
		for (int l = 0; l < kLfos; l++) {
			const int base = lfoBase(l);
			if (P(base + QS_LFO_RETRIG) > 0.5f) {
				const float rate = lfoRate(l) * std::pow(2.f, dst[rateDst[l]] * 4);
				v.lfoPrev[l] = v.lfoPhase[l];
				v.lfoPhase[l] += rate * n / fr;
				v.lfoPhase[l] -= std::floor(v.lfoPhase[l]);
			}
		}

		// Glide.
		const float glide = P(QS_GLIDE);
		if (glide > 0.0005f) {
			const float c = std::exp(-n / (glide * fr / 3.f));
			v.pitch = v.target + (v.pitch - v.target) * c;
		} else {
			v.pitch = v.target;
		}
		const float bendNow = mpe ? chBend[v.channel & 15] + (v.channel == 0 ? bend : 0) : bend;
		const float notePitch = v.pitch + bendNow + dst[QS_DST_PITCH] * 24;
		auto hzOf = [&](float note) {
			// Microtuning: between the table's neighbours, in cents.
			const float c = std::clamp(note, 0.f, 127.f);
			const int i = std::min(126, static_cast<int>(c));
			const float f = c - i;
			return tuning[i] * std::pow(tuning[i + 1] / tuning[i], f);
		};
		const float baseHz = hzOf(notePitch);

		// Oscillator settings.
		struct OscNow {
			bool on;
			int wave, unison;
			float inc[kMaxUnison], panL[kMaxUnison], panR[kMaxUnison], gain, shape, ratio, brightC, syncRatio;
			const float* table0;
			const float* table1;
			float morph;
			float strDist[2], strKeep[2], strDamp;
		} osc[kOscs];
		const int dPitch[kOscs] = {QS_DST_OSC1_PITCH, QS_DST_OSC2_PITCH, QS_DST_OSC3_PITCH};
		const int dLevel[kOscs] = {QS_DST_OSC1_LEVEL, QS_DST_OSC2_LEVEL, QS_DST_OSC3_LEVEL};
		const int dShape[kOscs] = {QS_DST_OSC1_SHAPE, QS_DST_OSC2_SHAPE, QS_DST_OSC3_SHAPE};
		for (int o = 0; o < kOscs; o++) {
			const int b = oscBase(o);
			auto& s = osc[o];
			s.on = P(b + QS_OSC_ON) > 0.5f;
			if (!s.on) continue;
			s.wave = std::clamp(static_cast<int>(P(b + QS_OSC_WAVE)), 0, 9);
			s.unison = std::clamp(static_cast<int>(P(b + QS_OSC_UNISON)), 1, s.wave == 9 ? 2 : kMaxUnison);
			const float semis = P(b + QS_OSC_OCT) * 12 + P(b + QS_OSC_SEMI) + P(b + QS_OSC_FINE) / 100 + dst[dPitch[o]] * 24;
			const float hz = baseHz * std::pow(2.f, semis / 12.f);
			const float spread = P(b + QS_OSC_SPREAD);
			for (int u = 0; u < s.unison; u++) {
				const float cents = s.unison == 1 ? 0 : spread * (2.f * u / (s.unison - 1) - 1);
				s.inc[u] = std::min(0.45f, hz * std::pow(2.f, cents / 1200.f) / fr);
				const float pn = s.unison == 1 ? 0 : (2.f * u / (s.unison - 1) - 1) * 0.8f;
				s.panL[u] = std::sqrt(0.5f * (1 - pn));
				s.panR[u] = std::sqrt(0.5f * (1 + pn));
			}
			s.gain = std::clamp(P(b + QS_OSC_LEVEL) + dst[dLevel[o]], 0.f, 1.f) / std::sqrt(static_cast<float>(s.unison));
			s.shape = std::clamp(P(b + QS_OSC_SHAPE) + dst[dShape[o]], 0.f, 1.f);
			s.ratio = P(b + QS_OSC_RATIO);
			s.syncRatio = 1.f + s.shape * 7.f;
			const float cut = s.wave == 6 ? 9000.f : 300.f * std::pow(2.f, s.shape * 6.5f);
			s.brightC = 1.f - std::exp(-2 * kPi * std::min(cut, fr * 0.45f) / fr);
			if (s.wave == 4) {
				const int level = std::clamp(static_cast<int>(std::log2(std::max(1.f, hz * std::pow(2.f, spread / 1200.f) * 1.25f / 20.f))), 0, kLevels - 1);
				const UserTable* ut = userTable[o].get();
				const int frames = ut ? ut->frames : kFrames;
				const float pos = s.shape * (frames - 1);
				const int f0 = std::min(frames - 2, static_cast<int>(pos));
				s.morph = pos - f0;
				s.table0 = ut ? ut->at(f0, level) : tables().at(f0, level);
				s.table1 = ut ? ut->at(f0 + 1, level) : tables().at(f0 + 1, level);
			}
			if (s.wave == 9) {
				s.strDamp = 0.5f - 0.45f * s.shape;
				const float ring = 0.25f * std::pow(48.f, s.shape);  // seconds to fade by 60 dB: 0.25 .. 12
				for (int u = 0; u < s.unison; u++) {
					const float period = 1.f / std::max(s.inc[u], 1e-5f);
					s.strDist[u] = PluckedString::distance(period, s.strDamp);
					s.strKeep[u] = std::pow(0.001f, period / (ring * fr));
					// A harder key plucks a brighter string.
					if (v.pluck[o]) v.string[o][u].pluck(period, 0.25f + 0.7f * v.velocity, rng);
				}
				v.pluck[o] = false;
			}
		}
		const float sub = P(QS_SUB), noise = std::clamp(P(QS_NOISE) + dst[QS_DST_NOISE], 0.f, 1.f);
		const float subInc = baseHz * 0.5f / fr;

		// Between the oscillators.
		const int fmRoute = std::clamp(static_cast<int>(P(QS_FM_ROUTE)), 0, 3);
		const float fmDepth = std::clamp(P(QS_FM_DEPTH) + dst[QS_DST_FM_DEPTH], 0.f, 1.f) * 2.5f;
		const float ring12 = std::clamp(P(QS_RING12) + dst[QS_DST_RING], 0.f, 1.f);
		const float ring23 = std::clamp(P(QS_RING23) + dst[QS_DST_RING], 0.f, 1.f);
		const bool sync[kOscs] = {false, P(QS_SYNC2) > 0.5f, P(QS_SYNC3) > 0.5f};

		// Filters and the waveshaper.
		FilterCoefs fc[2];
		{
			const float env = v.mod.level;
			const float key = (v.pitch - 60) / 12.f;
			fc[0].on = P(QS_FILTER_ON) > 0.5f;
			if (fc[0].on) {
				const float octs = key * P(QS_KEYTRACK) + env * P(QS_FILTER_ENV) + dst[QS_DST_CUTOFF] * 5;
				fc[0].set(static_cast<int>(P(QS_FILTER_TYPE)), P(QS_CUTOFF) * std::pow(2.f, octs), P(QS_RESONANCE) + dst[QS_DST_RESONANCE], fr,
					static_cast<int>(v.filter[0].comb[0].size()));
			}
			fc[1].on = P(QS_F2_ON) > 0.5f;
			if (fc[1].on) {
				const float octs = key * P(QS_F2_KEYTRACK) + env * P(QS_F2_ENV) + dst[QS_DST_CUTOFF2] * 5;
				fc[1].set(static_cast<int>(P(QS_F2_TYPE)), P(QS_F2_CUTOFF) * std::pow(2.f, octs), P(QS_F2_RESONANCE) + dst[QS_DST_RESONANCE2], fr,
					static_cast<int>(v.filter[1].comb[0].size()));
			}
		}
		const int route = std::clamp(static_cast<int>(P(QS_FILTER_ROUTE)), 0, 2);
		const int shaperType = std::clamp(static_cast<int>(P(QS_SHAPER_TYPE)), 0, 5);
		const float shaperDrive = std::clamp(P(QS_SHAPER_DRIVE) + dst[QS_DST_SHAPER_DRIVE], 0.f, 1.f);
		// The shaper's output, brought back down so turning it on doesn't jump in volume.
		const float shaperTrim = shaperType == 0 ? 1.f : 1.f / (1.f + shaperDrive * 1.5f);

		const float drive = P(QS_DRIVE);
		const float aA = P(QS_AMP_A), aD = P(QS_AMP_D), aS = P(QS_AMP_S), aR = P(QS_AMP_R);
		const float mA = P(QS_MOD_A), mD = P(QS_MOD_D), mS = P(QS_MOD_S), mR = P(QS_MOD_R);
		const float ampMod = std::max(0.f, 1.f + dst[QS_DST_AMP]);
		const float pan = std::clamp(dst[QS_DST_PAN], -1.f, 1.f);
		const float panL = std::sqrt(0.5f * (1 - pan)), panR = std::sqrt(0.5f * (1 + pan));
		const float velGain = 0.35f + 0.65f * v.velocity;

		for (int i = 0; i < n; i++) {
			float l = 0, r = 0;
			// Each oscillator's sound before its level (the unison voices averaged): what it
			// sends to FM and ring modulation. Osc 3 first, then 2, then 1, so FM flows down.
			float mono[kOscs] = {};
			bool wrapNow[kMaxUnison] = {};
			for (int o = kOscs - 1; o >= 0; o--) {
				auto& s = osc[o];
				if (!s.on) continue;
				float fm = 0;
				if (fmRoute == 1 && o == 0) fm = mono[1];
				else if (fmRoute == 2 && o < 2) fm = mono[o + 1];
				else if (fmRoute == 3 && o == 0) fm = (mono[1] + mono[2]) * 0.5f;
				fm *= fmDepth;
				float sum = 0;
				for (int u = 0; u < s.unison; u++) {
					float& ph = v.phase[o][u];
					const float dt = s.inc[u];
					if (sync[o] && osc[0].on && v.wrapped[u % osc[0].unison]) ph = 0;
					// Phase modulation from the oscillators above.
					float at = ph;
					if (fm != 0) {
						at += fm;
						at -= std::floor(at);
					}
					float x;
					switch (s.wave) {
					case 0: x = std::sin(2 * kPi * at); break;
					case 1: x = 1.f - 4.f * std::fabs(at - 0.5f); break;
					case 2: {
						x = 2 * at - 1 - polyBlep(at, dt);
						// Brightness: a gentle low-pass on the saw.
						float& b = v.bright[o][u];
						b += (x - b) * s.brightC;
						x = b;
						break;
					}
					case 3: {
						const float w = 0.05f + s.shape * 0.45f;
						x = (at < w ? 1.f : -1.f) + polyBlep(at, dt);
						float t2 = at - w;
						if (t2 < 0) t2 += 1;
						x -= polyBlep(t2, dt);
						break;
					}
					case 4: x = readTable(s.table0, at) * (1 - s.morph) + readTable(s.table1, at) * s.morph; break;
					case 5: {
						float& mp = v.fmPhase[o][u];
						const float index = s.shape * 8 * std::min(1.f, 2500.f / (dt * fr * s.ratio));
						x = std::sin(2 * kPi * at + index * std::sin(2 * kPi * mp));
						mp += dt * s.ratio;
						mp -= std::floor(mp);
						break;
					}
					case 6: {
						// A saw at syncRatio times the pitch, restarted at every cycle of the note.
						const float sp = at * s.syncRatio;
						const float f = sp - std::floor(sp);
						x = 2 * f - 1 - polyBlep(f, std::min(0.5f, dt * s.syncRatio));
						float& b = v.bright[o][u];
						b += (x - b) * s.brightC;
						x = b;
						break;
					}
					case 7: {
						// A new random level every half cycle; smoothness keeps part of the last one.
						float& hold = v.bright[o][u];
						const float half = ph < 0.5f ? 0.f : 1.f;
						if (half != v.fmPhase[o][u]) {
							v.fmPhase[o][u] = half;
							const float rnd = std::uniform_real_distribution<float>(-1.f, 1.f)(rng);
							hold = hold * s.shape * 0.95f + rnd * (1 - s.shape * 0.95f);
						}
						x = hold;
						break;
					}
					case 9: x = v.string[o][u].tick(s.strDist[u], s.strDamp, s.strKeep[u]); break;
					default: {
						// Alias: a saw cut into a few steps (fewer as the shape rises), harsh on purpose.
						const float steps = 2.f + (1.f - s.shape) * 30.f;
						x = std::floor(at * steps) / (steps - 1) * 2 - 1;
						break;
					}
					}
					ph += dt;
					if (ph >= 1) {
						ph -= 1;
						if (o == 0) wrapNow[u] = true;
					}
					sum += x;
					const float g = s.gain * x;
					l += g * s.panL[u];
					r += g * s.panR[u];
				}
				mono[o] = sum / s.unison;
			}
			for (int u = 0; u < kMaxUnison; u++) v.wrapped[u] = wrapNow[u];
			if (ring12 > 0 && osc[0].on && osc[1].on) {
				const float x = mono[0] * mono[1] * ring12 * 0.8f;
				l += x;
				r += x;
			}
			if (ring23 > 0 && osc[1].on && osc[2].on) {
				const float x = mono[1] * mono[2] * ring23 * 0.8f;
				l += x;
				r += x;
			}
			if (sub > 0) {
				float& sp = v.subPhase;
				const float x = std::sin(2 * kPi * sp) * sub * 0.7f;
				sp += subInc;
				if (sp >= 1) sp -= 1;
				l += x;
				r += x;
			}
			if (noise > 0) {
				const float w = std::uniform_real_distribution<float>(-1.f, 1.f)(rng);
				v.noiseLp += (w - v.noiseLp) * 0.6f;
				l += v.noiseLp * noise * 0.5f;
				r += v.noiseLp * noise * 0.5f;
			}
			if (drive > 0.001f) {
				const float d = 1 + drive * 6;
				l = std::tanh(l * d) / std::tanh(d) * 1.2f;
				r = std::tanh(r * d) / std::tanh(d) * 1.2f;
			}
			// Filters: serial (F1 > shaper > F2), parallel (F1 + F2 > shaper) or stereo (F1 left,
			// F2 right > shaper). A filter that is off passes the sound through.
			auto f = [&](int which, int c, float x) { return fc[which].on ? fc[which].tick(v.filter[which], c, x) : x; };
			auto sh = [&](float x) { return shaperType ? shape(shaperType, x, shaperDrive) * shaperTrim : x; };
			switch (route) {
			case 1:
				if (fc[0].on && fc[1].on) {
					l = sh(f(0, 0, l) + f(1, 0, l));
					r = sh(f(0, 1, r) + f(1, 1, r));
				} else {
					l = sh(f(0, 0, f(1, 0, l)));
					r = sh(f(0, 1, f(1, 1, r)));
				}
				break;
			case 2:
				l = sh(f(0, 0, l));
				r = sh(f(1, 1, r));
				break;
			default:
				l = f(1, 0, sh(f(0, 0, l)));
				r = f(1, 1, sh(f(0, 1, r)));
			}
			const float env = v.amp.next(aA, aD, aS, aR, fr);
			v.mod.next(mA, mD, mS, mR, fr);
			const float gain = env * ampMod * velGain * 0.35f;
			outL[i] += l * gain * panL * 1.414f;
			outR[i] += r * gain * panR * 1.414f;
		}
		if (v.amp.stage == Env::Idle) v.active = false;
	}
};

std::mutex g_lock;
std::map<int, std::unique_ptr<Synth>> g_synths;
int g_next = 1;
ma_device g_device;
bool g_deviceOpen = false;
double g_rate = 48000;
std::vector<float> g_l, g_r;

Synth* find(int id)
{
	auto it = g_synths.find(id);
	return it == g_synths.end() ? nullptr : it->second.get();
}

void audioCallback(ma_device*, void* out, const void*, ma_uint32 frameCount)
{
	auto* o = static_cast<float*>(out);
	std::memset(o, 0, sizeof(float) * frameCount * 2);
	std::unique_lock<std::mutex> l(g_lock, std::try_to_lock);
	if (!l.owns_lock()) return;
	if (g_l.size() < frameCount) return;  // (sized at start for the largest period)
	for (auto& [id, s] : g_synths) {
		if (!s->live) continue;
		s->render(g_l.data(), g_r.data(), static_cast<int>(frameCount));
		for (ma_uint32 i = 0; i < frameCount; i++) {
			o[i * 2] += g_l[i];
			o[i * 2 + 1] += g_r[i];
		}
	}
	for (ma_uint32 i = 0; i < frameCount * 2; i++) o[i] = std::clamp(o[i], -1.f, 1.f);
}

} // namespace

extern "C" {

int qs_synth_start(double sampleRate, int blockSize)
{
	std::lock_guard<std::mutex> l(g_lock);
	if (g_deviceOpen) return 1;
	g_rate = sampleRate > 0 ? sampleRate : 48000;
	g_l.assign(16384, 0.f);
	g_r.assign(16384, 0.f);
	ma_device_config cfg = ma_device_config_init(ma_device_type_playback);
	cfg.playback.format = ma_format_f32;
	cfg.playback.channels = 2;
	cfg.sampleRate = static_cast<ma_uint32>(g_rate);
	cfg.periodSizeInFrames = static_cast<ma_uint32>(blockSize > 16 ? blockSize : 256);
	cfg.performanceProfile = ma_performance_profile_low_latency;
	cfg.dataCallback = audioCallback;
	if (ma_device_init(nullptr, &cfg, &g_device) != MA_SUCCESS) {
		setError("The sound card could not be opened.");
		return 0;
	}
	g_rate = g_device.sampleRate;
	if (ma_device_start(&g_device) != MA_SUCCESS) {
		ma_device_uninit(&g_device);
		setError("The sound card could not be started.");
		return 0;
	}
	g_deviceOpen = true;
	return 1;
}

void qs_synth_stop(void)
{
	if (!g_deviceOpen) return;
	ma_device_uninit(&g_device);
	std::lock_guard<std::mutex> l(g_lock);
	g_deviceOpen = false;
	for (auto& [id, s] : g_synths) s->live = false;
}

int qs_synth_create(double sampleRate)
{
	std::lock_guard<std::mutex> l(g_lock);
	auto s = std::make_unique<Synth>(g_deviceOpen ? g_rate : sampleRate);
	s->live = g_deviceOpen;
	const int id = g_next++;
	g_synths[id] = std::move(s);
	return id;
}

void qs_synth_destroy(int id)
{
	std::lock_guard<std::mutex> l(g_lock);
	g_synths.erase(id);
}

void qs_synth_param(int id, int param, float value)
{
	std::lock_guard<std::mutex> l(g_lock);
	if (auto* s = find(id); s && param >= 0 && param < QS_PARAM_COUNT && std::isfinite(value)) s->p[param].store(value);
}

void qs_synth_mod(int id, int slot, int source, int destination, float amount)
{
	std::lock_guard<std::mutex> l(g_lock);
	auto* s = find(id);
	if (!s || slot < 0 || slot >= QS_MOD_SLOTS) return;
	std::lock_guard<std::mutex> m(s->modLock);
	s->mods[slot] = {std::clamp(source, 0, QS_SRC_COUNT - 1), std::clamp(destination, 0, QS_DST_COUNT - 1), std::isfinite(amount) ? std::clamp(amount, -1.f, 1.f) : 0.f};
}

void qs_synth_mseg(int id, const float* xy, int count)
{
	std::lock_guard<std::mutex> l(g_lock);
	auto* s = find(id);
	if (!s || !xy || count < 2) return;
	std::vector<Synth::Point> pts;
	float lastX = 0;
	for (int i = 0; i < std::min(count, QS_MSEG_POINTS); i++) {
		const float x = std::isfinite(xy[i * 2]) ? std::clamp(xy[i * 2], lastX, 1.f) : lastX;
		const float y = std::isfinite(xy[i * 2 + 1]) ? std::clamp(xy[i * 2 + 1], -1.f, 1.f) : 0.f;
		pts.push_back({x, y});
		lastX = x;
	}
	std::lock_guard<std::mutex> m(s->msegLock);
	s->pendingMseg = std::move(pts);
	s->msegDirty.store(true);
}

void qs_synth_lfo_steps(int id, int lfo, const float* steps, int count)
{
	std::lock_guard<std::mutex> l(g_lock);
	auto* s = find(id);
	if (!s || !steps || lfo < 0 || lfo >= kLfos || count < 1) return;
	std::lock_guard<std::mutex> m(s->stepsLock);
	auto& st = s->pendingSteps[lfo];
	st.count = std::min(count, QS_LFO_STEPS);
	for (int i = 0; i < st.count; i++) st.v[i] = std::isfinite(steps[i]) ? std::clamp(steps[i], -1.f, 1.f) : 0.f;
	s->stepsDirty.store(true);
}

void qs_synth_wavetable(int id, int osc, const float* frames, int count)
{
	if (osc < 0 || osc >= kOscs) return;
	// Made before taking the lock, so the sound goes on meanwhile; the old one is freed after it.
	std::unique_ptr<UserTable> t;
	if (frames && count > 0) t = std::make_unique<UserTable>(frames, std::min(count, QS_WT_FRAMES));
	std::lock_guard<std::mutex> l(g_lock);
	if (auto* s = find(id)) std::swap(s->userTable[osc], t);
}

void qs_synth_tuning(int id, const float* hz)
{
	std::lock_guard<std::mutex> l(g_lock);
	auto* s = find(id);
	if (!s) return;
	std::lock_guard<std::mutex> t(s->tuningLock);
	for (int n = 0; n < 128; n++) {
		const float equal = 440.f * std::pow(2.f, (n - 69) / 12.f);
		s->pendingTuning[n] = hz && std::isfinite(hz[n]) && hz[n] > 1 && hz[n] < 30000 ? hz[n] : equal;
	}
	s->tuningDirty.store(true);
}

void qs_synth_midi(int id, int status, int d1, int d2)
{
	std::lock_guard<std::mutex> l(g_lock);
	if (auto* s = find(id)) s->push(static_cast<uint8_t>(status), static_cast<uint8_t>(d1 & 127), static_cast<uint8_t>(d2 & 127));
}

void qs_synth_all_notes_off(int id) { qs_synth_midi(id, 0xB0, 123, 0); }

void qs_synth_render(int id, float* out, int frames)
{
	std::lock_guard<std::mutex> l(g_lock);
	auto* s = find(id);
	if (!s || !out || frames <= 0) return;
	std::vector<float> L(frames), R(frames);
	s->render(L.data(), R.data(), frames);
	for (int i = 0; i < frames; i++) {
		out[i * 2] = L[i];
		out[i * 2 + 1] = R[i];
	}
}

int qs_synth_voices(int id)
{
	std::lock_guard<std::mutex> l(g_lock);
	auto* s = find(id);
	if (!s) return 0;
	int n = 0;
	for (auto& v : s->voices) n += v.active ? 1 : 0;
	return n;
}

const char* qs_synth_error(void) { return g_error.c_str(); }

}
