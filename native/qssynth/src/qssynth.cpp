// qssynth — the live synth engine of QsoundsXpro's Keys. See qssynth.h.
//
// Threads: the app calls the C functions from its own thread. Parameters are atomics, read by the
// audio thread at the start of each block. MIDI goes through a small queue per instance. The list
// of instances is guarded by a mutex that the audio thread only try-locks (a block of silence is
// better than a glitch while an instance is being added or removed).
//
// Signal path per note: 2 oscillators (each up to 7 unison voices, spread across the stereo field)
// + sub + noise → drive → filter → amp envelope → pan. Per instance: delay → reverb → volume.
// Modulation is computed every 32 samples (control rate); audio is per sample.

#include "qssynth.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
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

float lfoWave(int shape, float phase, float& hold, float prevPhase, std::minstd_rand& rng)
{
	switch (shape) {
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
	float phase[2][kMaxUnison] = {};
	float subPhase = 0;
	float bright[2][kMaxUnison] = {};
	float fmPhase[2][kMaxUnison] = {};
	float lfoPhase[2] = {}, lfoPrev[2] = {}, lfoHold[2] = {};
	float msegTime = 0;  // seconds since the note started
	Svf f1L, f2L, f1R, f2R;
	float noiseLp = 0;
	float lastAmp = 0;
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
	float lfoPhase[2] = {}, lfoPrev[2] = {}, lfoHold[2] = {};

	std::vector<float> delayL, delayR;
	int delayPos = 0;
	Reverb reverb;
	bool live = false;

	explicit Synth(double sampleRate) : rate(sampleRate > 0 ? sampleRate : 48000)
	{
		for (auto& x : p) x.store(0);
		setDefaults();
		for (int n = 0; n < 128; n++) tuning[n] = 440.f * std::pow(2.f, (n - 69) / 12.f);
		delayL.assign(static_cast<size_t>(rate * 2.1), 0.f);
		delayR.assign(static_cast<size_t>(rate * 2.1), 0.f);
		reverb.init(rate);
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
		for (int i = 0; i < 2; i++) {
			const int b = QS_OSC + i * QS_OSC_STRIDE;
			s(b + QS_OSC_ON, i == 0 ? 1 : 0);
			s(b + QS_OSC_WAVE, 2);
			s(b + QS_OSC_LEVEL, 0.8f);
			s(b + QS_OSC_SHAPE, 0.5f);
			s(b + QS_OSC_RATIO, 2);
			s(b + QS_OSC_UNISON, 1);
			s(b + QS_OSC_SPREAD, 12);
		}
		s(QS_CUTOFF, 4000);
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
		s(QS_DELAY_TIME, 0.375f);
		s(QS_DELAY_FEEDBACK, 0.35f);
		s(QS_REVERB_SIZE, 0.6f);
		s(QS_REVERB_DAMP, 0.5f);
	}

	float P(int id) const { return p[id].load(std::memory_order_relaxed); }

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
		if (!keepPhase) {
			for (int o = 0; o < 2; o++)
				for (int u = 0; u < kMaxUnison; u++) {
					v.phase[o][u] = std::uniform_real_distribution<float>(0.f, 1.f)(rng);
					v.fmPhase[o][u] = 0;
					v.bright[o][u] = 0;
				}
			v.subPhase = 0;
			v.f1L = v.f2L = v.f1R = v.f2R = Svf{};
			v.amp.level = 0;
			v.mod.level = 0;
		}
		for (int l = 0; l < 2; l++) {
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
		// Global LFOs advance whether or not notes play.
		for (int done = 0; done < frames; done += kControl) {
			const int n = std::min(kControl, frames - done);
			float glfo[2];
			for (int l = 0; l < 2; l++) {
				const int base = QS_LFO + l * 4;
				glfo[l] = lfoWave(static_cast<int>(P(base + QS_LFO_SHAPE)), lfoPhase[l], lfoHold[l], lfoPrev[l], rng);
				lfoPrev[l] = lfoPhase[l];
				lfoPhase[l] += P(base + QS_LFO_RATE) * n / fr;
				lfoPhase[l] -= std::floor(lfoPhase[l]);
			}
			for (auto& v : voices)
				if (v.active) renderVoice(v, m, glfo, mpe, outL + done, outR + done, n);
		}

		// Delay, then reverb.
		const float dMix = P(QS_DELAY_MIX), rMix = P(QS_REVERB_MIX);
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

	void renderVoice(Voice& v, const std::array<Mod, QS_MOD_SLOTS>& m, const float glfo[2], bool mpe, float* outL, float* outR, int n)
	{
		const float fr = static_cast<float>(rate);
		// Per-note LFOs.
		float lfo[2];
		for (int l = 0; l < 2; l++) {
			const int base = QS_LFO + l * 4;
			if (P(base + QS_LFO_RETRIG) > 0.5f) {
				lfo[l] = lfoWave(static_cast<int>(P(base + QS_LFO_SHAPE)), v.lfoPhase[l], v.lfoHold[l], v.lfoPrev[l], rng);
			} else {
				lfo[l] = glfo[l];
			}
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
		v.msegTime += n / fr;
		float dst[QS_DST_COUNT] = {};
		for (const auto& mod : m)
			if (mod.src > 0 && mod.src < QS_SRC_COUNT && mod.dst > 0 && mod.dst < QS_DST_COUNT) dst[mod.dst] += src[mod.src] * mod.amount;

		// LFO rates (modulated) for the per-note LFOs.
		for (int l = 0; l < 2; l++) {
			const int base = QS_LFO + l * 4;
			if (P(base + QS_LFO_RETRIG) > 0.5f) {
				const float rate = P(base + QS_LFO_RATE) * std::pow(2.f, dst[l == 0 ? QS_DST_LFO1_RATE : QS_DST_LFO2_RATE] * 4);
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
			float inc[kMaxUnison], pan[kMaxUnison], gain, shape, ratio, brightC;
			const float* table0;
			const float* table1;
			float morph;
		} osc[2];
		for (int o = 0; o < 2; o++) {
			const int b = QS_OSC + o * QS_OSC_STRIDE;
			auto& s = osc[o];
			s.on = P(b + QS_OSC_ON) > 0.5f;
			if (!s.on) continue;
			s.wave = std::clamp(static_cast<int>(P(b + QS_OSC_WAVE)), 0, 5);
			s.unison = std::clamp(static_cast<int>(P(b + QS_OSC_UNISON)), 1, kMaxUnison);
			const float semis = P(b + QS_OSC_OCT) * 12 + P(b + QS_OSC_SEMI) + P(b + QS_OSC_FINE) / 100 + dst[o == 0 ? QS_DST_OSC1_PITCH : QS_DST_OSC2_PITCH] * 24;
			const float hz = baseHz * std::pow(2.f, semis / 12.f);
			const float spread = P(b + QS_OSC_SPREAD);
			for (int u = 0; u < s.unison; u++) {
				const float cents = s.unison == 1 ? 0 : spread * (2.f * u / (s.unison - 1) - 1);
				s.inc[u] = std::min(0.45f, hz * std::pow(2.f, cents / 1200.f) / fr);
				s.pan[u] = s.unison == 1 ? 0 : (2.f * u / (s.unison - 1) - 1) * 0.8f;
			}
			s.gain = std::clamp(P(b + QS_OSC_LEVEL) + dst[o == 0 ? QS_DST_OSC1_LEVEL : QS_DST_OSC2_LEVEL], 0.f, 1.f) / std::sqrt(static_cast<float>(s.unison));
			s.shape = std::clamp(P(b + QS_OSC_SHAPE) + dst[o == 0 ? QS_DST_OSC1_SHAPE : QS_DST_OSC2_SHAPE], 0.f, 1.f);
			s.ratio = P(b + QS_OSC_RATIO);
			const float cut = 300.f * std::pow(2.f, s.shape * 6.5f);
			s.brightC = 1.f - std::exp(-2 * kPi * std::min(cut, fr * 0.45f) / fr);
			if (s.wave == 4) {
				const int level = std::clamp(static_cast<int>(std::log2(std::max(1.f, hz * std::pow(2.f, spread / 1200.f) * 1.25f / 20.f))), 0, kLevels - 1);
				const float pos = s.shape * (kFrames - 1);
				const int f0 = std::min(kFrames - 2, static_cast<int>(pos));
				s.morph = pos - f0;
				s.table0 = tables().at(f0, level);
				s.table1 = tables().at(f0 + 1, level);
			}
		}
		const float sub = P(QS_SUB), noise = std::clamp(P(QS_NOISE) + dst[QS_DST_NOISE], 0.f, 1.f);
		const float subInc = baseHz * 0.5f / fr;

		// Filter.
		const bool filterOn = P(QS_FILTER_ON) > 0.5f;
		const int ftype = static_cast<int>(P(QS_FILTER_TYPE));
		float a1 = 0, a2 = 0, a3 = 0, k = 2;
		float b1 = 0, b2 = 0, b3 = 0;  // the 24 dB filter's second stage: no resonance of its own
		constexpr float k2 = 1.41421356f;
		if (filterOn) {
			const float octs = (v.pitch - 60) / 12.f * P(QS_KEYTRACK) + v.mod.level * P(QS_FILTER_ENV) + dst[QS_DST_CUTOFF] * 5;
			const float cutoff = std::clamp(P(QS_CUTOFF) * std::pow(2.f, octs), 16.f, fr * 0.45f);
			const float res = std::clamp(P(QS_RESONANCE) + dst[QS_DST_RESONANCE], 0.f, 1.f);
			const float g = std::tan(kPi * cutoff / fr);
			k = 2.f - 1.96f * res;
			a1 = 1.f / (1.f + g * (g + k));
			a2 = g * a1;
			a3 = g * a2;
			b1 = 1.f / (1.f + g * (g + k2));
			b2 = g * b1;
			b3 = g * b2;
		}
		const float drive = P(QS_DRIVE);
		const float aA = P(QS_AMP_A), aD = P(QS_AMP_D), aS = P(QS_AMP_S), aR = P(QS_AMP_R);
		const float mA = P(QS_MOD_A), mD = P(QS_MOD_D), mS = P(QS_MOD_S), mR = P(QS_MOD_R);
		const float ampMod = std::max(0.f, 1.f + dst[QS_DST_AMP]);
		const float pan = std::clamp(dst[QS_DST_PAN], -1.f, 1.f);
		const float panL = std::sqrt(0.5f * (1 - pan)), panR = std::sqrt(0.5f * (1 + pan));
		const float velGain = 0.35f + 0.65f * v.velocity;

		for (int i = 0; i < n; i++) {
			float l = 0, r = 0;
			for (int o = 0; o < 2; o++) {
				auto& s = osc[o];
				if (!s.on) continue;
				for (int u = 0; u < s.unison; u++) {
					float& ph = v.phase[o][u];
					const float dt = s.inc[u];
					float x;
					switch (s.wave) {
					case 0: x = std::sin(2 * kPi * ph); break;
					case 1: x = 1.f - 4.f * std::fabs(ph - 0.5f); break;
					case 2: {
						x = 2 * ph - 1 - polyBlep(ph, dt);
						// Brightness: a gentle low-pass on the saw.
						float& b = v.bright[o][u];
						b += (x - b) * s.brightC;
						x = b;
						break;
					}
					case 3: {
						const float w = 0.05f + s.shape * 0.45f;
						x = (ph < w ? 1.f : -1.f) + polyBlep(ph, dt);
						float t2 = ph - w;
						if (t2 < 0) t2 += 1;
						x -= polyBlep(t2, dt);
						break;
					}
					case 4: x = readTable(s.table0, ph) * (1 - s.morph) + readTable(s.table1, ph) * s.morph; break;
					default: {
						float& mp = v.fmPhase[o][u];
						const float index = s.shape * 8 * std::min(1.f, 2500.f / (dt * fr * s.ratio));
						x = std::sin(2 * kPi * ph + index * std::sin(2 * kPi * mp));
						mp += dt * s.ratio;
						mp -= std::floor(mp);
						break;
					}
					}
					ph += dt;
					if (ph >= 1) ph -= 1;
					const float g = s.gain * x;
					l += g * std::sqrt(0.5f * (1 - s.pan[u]));
					r += g * std::sqrt(0.5f * (1 + s.pan[u]));
				}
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
			if (filterOn) {
				float lp, bp, hp;
				auto run = [&](Svf& s1, Svf& s2, float x) {
					s1.tick(x, a1, a2, a3, lp, bp, hp, k);
					switch (ftype) {
					case 1: {
						float lp2, bp2, hp2;
						s2.tick(lp, b1, b2, b3, lp2, bp2, hp2, k2);
						return lp2;
					}
					case 2: return hp;
					case 3: return bp;
					case 4: return x - k * bp;
					default: return lp;
					}
				};
				l = run(v.f1L, v.f2L, l);
				r = run(v.f1R, v.f2R, r);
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
