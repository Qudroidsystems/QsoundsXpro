// The Record Studio's recording engine. See qsrec.h.
//
// Two devices run side by side: the input writes what it hears to a ring that a thread saves to
// disk, and (with effects) to a small ring that the output plays back at once. Each device's
// callbacks are timed against one clock, which tells exactly which recorded sample was heard
// together with which sample of the song, whatever the two devices' buffers do when they start.
#include "qsrec.h"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "miniaudio.h"

#if defined(__APPLE__)
#include <CoreAudio/CoreAudio.h>
#endif
#if defined(_WIN32)
#include <windows.h>
#endif

namespace {

constexpr double kPi = 3.14159265358979323846;

// ---------------------------------------------------------------------------- effects
// The same sound as MsDsp.applyFx in lib/audio/multitrack/ms_dsp.dart, one sample at a time.

// The values of qs_rec_slot_fx, in this order (switches are 0 or 1).
enum FxParam {
	kEqOn, kEqLow, kEqMid, kEqHigh,
	kFilterOn, kFilterType, kCutoff, kResonance,
	kLfoOn, kLfoCutoff, kLfoRate, kLfoDepth,
	kDriveOn, kDrive,
	kCrushOn, kCrushRate, kCrushBits,
	kChorusOn, kChorusRate, kChorusMix,
	kDelayOn, kDelayTime, kDelayFeedback, kDelayMix,
	kReverbOn, kReverbSize, kReverbDamp, kReverbMix,
};

struct Biquad {
	double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, x1 = 0, x2 = 0, y1 = 0, y2 = 0;

	void norm(double n0, double n1, double n2, double d0, double d1, double d2)
	{
		b0 = n0 / d0; b1 = n1 / d0; b2 = n2 / d0; a1 = d1 / d0; a2 = d2 / d0;
	}
	void filter(int type, double fc, double q, double rate)
	{
		const double w = 2 * kPi * fc / rate, c = std::cos(w), al = std::sin(w) / (2 * q);
		if (type == 1) norm((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + al, -2 * c, 1 - al);
		else if (type == 2) norm(al, 0, -al, 1 + al, -2 * c, 1 - al);
		else norm((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + al, -2 * c, 1 - al);
	}
	void shelf(bool low, double fc, double gain, double rate)
	{
		const double a = std::sqrt(std::max(0.063, gain)), w = 2 * kPi * fc / rate, c = std::cos(w);
		const double sa = 2 * std::sqrt(a) * (std::sin(w) / 2 * std::sqrt(2.0));
		const double s = low ? 1 : -1;
		norm(a * ((a + 1) - s * (a - 1) * c + sa), s * 2 * a * ((a - 1) - s * (a + 1) * c), a * ((a + 1) - s * (a - 1) * c - sa),
			(a + 1) + s * (a - 1) * c + sa, -s * 2 * ((a - 1) + s * (a + 1) * c), (a + 1) + s * (a - 1) * c - sa);
	}
	void peak(double fc, double gain, double q, double rate)
	{
		const double a = std::sqrt(std::max(0.063, gain)), w = 2 * kPi * fc / rate, c = std::cos(w), al = std::sin(w) / (2 * q);
		norm(1 + al * a, -2 * c, 1 - al * a, 1 + al / a, -2 * c, 1 - al / a);
	}
	double run(double x)
	{
		const double y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
		x2 = x1; x1 = x; y2 = y1; y1 = y;
		return y;
	}
};

class Fx {
public:
	Fx(const float* p, double rate) : r_(rate)
	{
		std::copy(p, p + QR_FX_PARAMS, p_);
		sweep_ = on(kLfoOn) && on(kLfoCutoff);
		trem_ = on(kLfoOn) && !on(kLfoCutoff);
		lo_.shelf(true, 350, p_[kEqLow], rate);
		mid_.peak(1000, p_[kEqMid], 0.7, rate);
		hi_.shelf(false, 3000, p_[kEqHigh], rate);
		k_ = 1 + p_[kDrive] * 12;
		norm_ = 1 / std::tanh(k_);
		hold_ = std::max<int64_t>(1, std::llround(rate / std::max(1.f, p_[kCrushRate])));
		steps_ = std::pow(2.0, p_[kCrushBits] - 1);
		if (on(kChorusOn)) chorus_.assign(static_cast<size_t>(std::llround(0.04 * rate)), 0.f);
		if (on(kDelayOn)) delay_.assign(static_cast<size_t>(std::max<long long>(1, std::llround(p_[kDelayTime] * rate))), 0.f);
		if (on(kReverbOn)) {
			const int combs[8] = {1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617}, alls[4] = {556, 441, 341, 225};
			for (int i = 0; i < 8; i++) comb_[i].assign(combs[i], 0.f);
			for (int i = 0; i < 4; i++) all_[i].assign(alls[i], 0.f);
			fb_ = 0.7 + std::clamp<double>(p_[kReverbSize], 0, 1) * 0.28;
			damp_ = std::clamp<double>(p_[kReverbDamp], 0, 1) * 0.4;
		}
	}

	float run(float in)
	{
		double x = in;
		const double t = static_cast<double>(n_) / r_;
		if (on(kFilterOn) || sweep_) {
			if (n_ % 32 == 0) {
				double fc = on(kFilterOn) ? std::clamp<double>(p_[kCutoff], 20, 16000) : 6000;
				if (sweep_) fc *= std::pow(2.0, std::sin(2 * kPi * p_[kLfoRate] * t) * p_[kLfoDepth] * 2);
				flt_.filter(on(kFilterOn) ? static_cast<int>(p_[kFilterType]) : 0, std::clamp(fc, 20.0, 18000.0),
					on(kFilterOn) ? std::clamp<double>(p_[kResonance], 0.5, 12) : 0.7, r_);
			}
			x = flt_.run(x);
		}
		if (trem_) x *= 1 - p_[kLfoDepth] * 0.5 * (1 + std::sin(2 * kPi * p_[kLfoRate] * t));
		if (on(kDriveOn)) x = std::tanh(x * k_) * norm_;
		if (on(kCrushOn)) {
			if (n_ % hold_ == 0) held_ = std::round(x * steps_) / steps_;
			x = held_;
		}
		if (on(kEqOn)) x = hi_.run(mid_.run(lo_.run(x)));
		if (on(kChorusOn)) {
			const int64_t n = static_cast<int64_t>(chorus_.size());
			chorus_[static_cast<size_t>(n_ % n)] = static_cast<float>(x);
			const double at = static_cast<double>(n_) - (0.015 + 0.005 * std::sin(2 * kPi * p_[kChorusRate] * t)) * r_;
			if (at >= 0) {
				const int64_t a = static_cast<int64_t>(at);
				const double f = at - static_cast<double>(a);
				const double wet = chorus_[static_cast<size_t>(a % n)] * (1 - f) + chorus_[static_cast<size_t>((a + 1) % n)] * f;
				x = x * (1 - p_[kChorusMix] * 0.5) + wet * p_[kChorusMix] * 0.5;
			}
		}
		if (on(kDelayOn)) {
			float& cell = delay_[static_cast<size_t>(n_ % static_cast<int64_t>(delay_.size()))];
			const double echo = cell;
			cell = static_cast<float>(x + echo * std::clamp<double>(p_[kDelayFeedback], 0, 0.9));
			x += echo * p_[kDelayMix];
		}
		if (on(kReverbOn)) x = x * (1 - p_[kReverbMix] * 0.5) + reverb(x) * p_[kReverbMix];
		n_++;
		return static_cast<float>(x);
	}

private:
	bool on(FxParam k) const { return p_[k] > 0.5f; }

	double reverb(double x)
	{
		double out = 0;
		for (int k = 0; k < 8; k++) {
			float& cell = comb_[k][ci_[k]];
			const double y = cell;
			cs_[k] = y * (1 - damp_) + cs_[k] * damp_;
			cell = static_cast<float>(x * 0.015 + cs_[k] * fb_);
			ci_[k] = (ci_[k] + 1) % comb_[k].size();
			out += y;
		}
		for (int k = 0; k < 4; k++) {
			float& cell = all_[k][ai_[k]];
			const double b = cell;
			cell = static_cast<float>(out + b * 0.5);
			out = b - out;
			ai_[k] = (ai_[k] + 1) % all_[k].size();
		}
		return out * 3;
	}

	float p_[QR_FX_PARAMS];
	double r_;
	int64_t n_ = 0, hold_ = 1;
	bool sweep_ = false, trem_ = false;
	Biquad flt_, lo_, mid_, hi_;
	double k_ = 1, norm_ = 1, steps_ = 1, held_ = 0, fb_ = 0, damp_ = 0;
	std::vector<float> chorus_, delay_, comb_[8], all_[4];
	double cs_[8] = {};
	size_t ci_[8] = {}, ai_[4] = {};
};

// ---------------------------------------------------------------------------- small parts

// One writer thread, one reader thread.
class Ring {
public:
	explicit Ring(size_t powerOfTwo) : b_(powerOfTwo), mask_(powerOfTwo - 1) {}
	size_t used() const { return static_cast<size_t>(w_.load(std::memory_order_acquire) - r_.load(std::memory_order_acquire)); }
	size_t room() const { return b_.size() - used(); }
	void push(const float* x, size_t n)
	{
		const uint64_t w = w_.load(std::memory_order_relaxed);
		for (size_t i = 0; i < n; i++) b_[(w + i) & mask_] = x[i];
		w_.store(w + n, std::memory_order_release);
	}
	void pop(float* x, size_t n)
	{
		const uint64_t r = r_.load(std::memory_order_relaxed);
		for (size_t i = 0; i < n; i++) x[i] = b_[(r + i) & mask_];
		r_.store(r + n, std::memory_order_release);
	}
	void skip(size_t n) { r_.fetch_add(n, std::memory_order_release); }

private:
	std::vector<float> b_;
	size_t mask_;
	std::atomic<uint64_t> w_{0}, r_{0};
};

// When a device's sample 0 went by, in seconds. A callback can come late but never early, so the
// earliest estimate of the last few seconds is the right one.
class StreamClock {
public:
	void tick(double now, int64_t frames, double rate)
	{
		const double v = now - static_cast<double>(frames) / rate;
		if (n_ == 0 || now - since_ > 2) {
			prev_ = n_ == 0 ? v : cur_;
			cur_ = v;
			since_ = now;
		}
		cur_ = std::min(cur_, v);
		zero_.store(std::min(cur_, prev_), std::memory_order_release);
		n_.fetch_add(1, std::memory_order_release);
	}
	double zero() const { return zero_.load(std::memory_order_acquire); }
	int ticks() const { return n_.load(std::memory_order_acquire); }

private:
	double cur_ = 0, prev_ = 0, since_ = 0;
	std::atomic<double> zero_{0};
	std::atomic<int> n_{0};
};

FILE* openFile(const std::string& path)
{
#if defined(_WIN32)
	const int n = MultiByteToWideChar(CP_UTF8, 0, path.c_str(), -1, nullptr, 0);
	std::wstring w(static_cast<size_t>(std::max(1, n)), 0);
	MultiByteToWideChar(CP_UTF8, 0, path.c_str(), -1, &w[0], n);
	return _wfopen(w.c_str(), L"wb");
#else
	return std::fopen(path.c_str(), "wb");
#endif
}

// A mono 32-bit float WAV being written; its header is kept up to date, so a crash loses little.
class WavFile {
public:
	WavFile(const std::string& path, int rate) : f_(openFile(path)), rate_(rate)
	{
		if (f_) header();
	}
	~WavFile()
	{
		if (!f_) return;
		header();
		std::fclose(f_);
	}
	bool ok() const { return f_ && ok_; }
	void write(const float* x, size_t n)
	{
		if (!ok()) return;
		if (std::fwrite(x, 4, n, f_) != n) ok_ = false;
		frames_ += n;
	}
	void header()
	{
		unsigned char h[44];
		const uint32_t data = static_cast<uint32_t>(frames_ * 4);
		auto u32 = [&](int at, uint32_t v) { for (int i = 0; i < 4; i++) h[at + i] = static_cast<unsigned char>(v >> (8 * i)); };
		auto u16 = [&](int at, uint32_t v) { h[at] = static_cast<unsigned char>(v); h[at + 1] = static_cast<unsigned char>(v >> 8); };
		std::memcpy(h, "RIFF", 4); u32(4, 36 + data); std::memcpy(h + 8, "WAVEfmt ", 8);
		u32(16, 16); u16(20, 3); u16(22, 1); u32(24, static_cast<uint32_t>(rate_)); u32(28, static_cast<uint32_t>(rate_) * 4);
		u16(32, 4); u16(34, 32); std::memcpy(h + 36, "data", 4); u32(40, data);
		std::fseek(f_, 0, SEEK_SET);
		if (std::fwrite(h, 1, 44, f_) != 44) ok_ = false;
		std::fseek(f_, 0, SEEK_END);
		if (std::fflush(f_) != 0) ok_ = false;
	}

private:
	FILE* f_;
	int rate_;
	bool ok_ = true;
	uint64_t frames_ = 0;
};

// ---------------------------------------------------------------------------- engine

struct Slot {
	std::atomic<int> channel{-1};
	std::atomic<bool> monitor{false};
	std::atomic<float> left{0}, right{0}, peak{0};
	std::mutex lock; // around fx; the audio thread only tries it
	std::unique_ptr<Fx> fx;
};

struct Voice {
	std::vector<float> data;
	std::atomic<float> left{0}, right{0};
	float l = 0, r = 0; // gliding towards left and right, so fader moves don't crackle
};

class Engine {
public:
	explicit Engine(double rate) : rate(rate), recRing(1u << 21), monRing(1u << 15) {}
	~Engine() { record(false); }

	// The input's callback: n frames of ch channels, at time now (seconds).
	void capture(const float* in, int ch, int n, double now)
	{
		capFrames += n;
		capClock.tick(now, capFrames, rate);
		capBlock.store(n, std::memory_order_relaxed);
		bool heard = false;
		float mix[2 * kChunk], row[QR_SLOTS * kChunk];
		for (int at = 0; at < n; at += kChunk) {
			const int m = std::min(kChunk, n - at);
			const float* x = in + static_cast<size_t>(at) * ch;
			std::fill(mix, mix + 2 * m, 0.f);
			for (auto& s : slots) {
				const int c = s.channel.load(std::memory_order_relaxed);
				if (c < 0 || c >= ch) continue;
				float pk = 0;
				for (int i = 0; i < m; i++) pk = std::max(pk, std::fabs(x[i * ch + c]));
				if (pk > s.peak.load(std::memory_order_relaxed)) s.peak.store(pk, std::memory_order_relaxed);
				if (!s.monitor.load(std::memory_order_relaxed)) continue;
				heard = true;
				const float l = s.left.load(std::memory_order_relaxed), r = s.right.load(std::memory_order_relaxed);
				std::unique_lock<std::mutex> g(s.lock, std::try_to_lock);
				Fx* fx = g.owns_lock() ? s.fx.get() : nullptr;
				for (int i = 0; i < m; i++) {
					const float y = fx ? fx->run(x[i * ch + c]) : x[i * ch + c];
					mix[i * 2] += y * l;
					mix[i * 2 + 1] += y * r;
				}
			}
			if (heard && monRing.room() >= static_cast<size_t>(2 * m)) monRing.push(mix, static_cast<size_t>(2 * m));

			if (recOn.load(std::memory_order_acquire)) {
				if (recStart.load(std::memory_order_relaxed) < 0) recStart.store(capFrames - n + at, std::memory_order_release);
				const size_t need = static_cast<size_t>(m * recCount);
				if (recRing.room() < need) {
					dropped.fetch_add(m, std::memory_order_relaxed);
				} else {
					for (int i = 0; i < m; i++)
						for (int k = 0; k < recCount; k++) {
							const int c = recChannel[k];
							row[i * recCount + k] = c >= 0 && c < ch ? x[i * ch + c] : 0.f;
						}
					recRing.push(row, need);
				}
			}
		}
	}

	// The output's callback: fills n stereo frames.
	void playback(float* out, int n, double now)
	{
		playClock.tick(now, playFrames, rate);
		std::fill(out, out + 2 * n, 0.f);
		{
			std::unique_lock<std::mutex> g(song, std::try_to_lock);
			if (g.owns_lock() && rolling) roll(out, n);
		}
		monitor(out, n);
		for (int i = 0; i < 2 * n; i++) out[i] = std::clamp(out[i], -1.f, 1.f);
		playFrames += n;
	}

	bool record(bool on)
	{
		if (on) {
			if (recOn || files.empty()) return false;
			for (auto& f : files) if (!f->ok()) return false;
			recCount = static_cast<int>(files.size());
			recStart = -1;
			dropped = 0;
			written = 0;
			latched = false;
			writing = true;
			writer = std::thread([this] { write(); });
			recOn.store(true, std::memory_order_release);
			return true;
		}
		const bool was = recOn.exchange(false);
		if (was) std::this_thread::sleep_for(std::chrono::milliseconds(20)); // let a running callback finish
		writing = false;
		if (writer.joinable()) writer.join();
		bool ok = true;
		for (auto& f : files) ok = ok && f->ok();
		files.clear();
		return ok;
	}

	int64_t lead() const
	{
		const int64_t s = recStart.load(std::memory_order_acquire);
		if (s < 0 || rollStart < 0) return 0;
		const double gap = latched ? offset.load() : playClock.zero() - capClock.zero();
		return std::llround((gap + latency) * rate) + rollStart + countIn - s;
	}

	bool ready() const { return capClock.ticks() >= 8 && playClock.ticks() >= 8; }

	const double rate;
	double latency = 0; // seconds the sound cards add, as far as they say
	Slot slots[QR_SLOTS];

	// The song. Changed only with the lock held.
	std::mutex song;
	std::vector<std::unique_ptr<Voice>> voices;
	std::vector<float> click;
	int64_t countIn = 0, from = 0;
	bool rolling = false;
	std::atomic<int64_t> rollStart{-1}, rolled{-1};

	// Recording
	std::vector<std::unique_ptr<WavFile>> files;
	int recChannel[QR_SLOTS] = {};
	std::atomic<int64_t> recStart{-1}, written{0}, dropped{0};
	std::atomic<bool> recOn{false};

private:
	static constexpr int kChunk = 256;

	void roll(float* out, int n)
	{
		if (rolled < 0) {
			rolled = 0;
			rollStart = playFrames;
			for (auto& v : voices) { v->l = v->left; v->r = v->right; }
		}
		const int64_t p0 = rolled;
		const int64_t loop = static_cast<int64_t>(click.size()) - countIn;
		for (int i = 0; i < n; i++) {
			const int64_t p = p0 + i, q = p - countIn;
			float c = 0;
			if (q < 0) c = p < static_cast<int64_t>(click.size()) ? click[static_cast<size_t>(p)] : 0.f;
			else if (loop > 0) c = click[static_cast<size_t>(countIn + q % loop)];
			out[i * 2] += c * 0.7071f;
			out[i * 2 + 1] += c * 0.7071f;
		}
		for (auto& v : voices) {
			const float tl = v->left, tr = v->right;
			for (int i = 0; i < n; i++) {
				v->l += (tl - v->l) * 0.003f;
				v->r += (tr - v->r) * 0.003f;
				const int64_t at = from + p0 + i - countIn;
				if (at < from || at >= static_cast<int64_t>(v->data.size())) continue;
				const float x = v->data[static_cast<size_t>(at)];
				out[i * 2] += x * v->l;
				out[i * 2 + 1] += x * v->r;
			}
		}
		rolled = p0 + n;
		// Once both clocks have settled around the start, keep their difference: two sound cards
		// drift apart over a long take, and the start is what has to be right.
		if (!latched && p0 > rate * 1.5) {
			offset = playClock.zero() - capClock.zero();
			latched = true;
		}
	}

	// Plays the input back, keeping as little as possible waiting in the ring.
	void monitor(float* out, int n)
	{
		const size_t want = static_cast<size_t>(std::max(n, capBlock.load(std::memory_order_relaxed)));
		size_t have = monRing.used() / 2;
		if (!primed) {
			if (have < want) return;
			primed = true;
		}
		if (have > want * 3 + static_cast<size_t>(n)) { // the cards drifted, or the output stalled
			monRing.skip((have - want) * 2);
			have = want;
		}
		float b[512];
		int at = 0;
		const int m = static_cast<int>(std::min(have, static_cast<size_t>(n)));
		while (at < m) {
			const int k = std::min(256, m - at);
			monRing.pop(b, static_cast<size_t>(k * 2));
			for (int i = 0; i < k * 2; i++) out[at * 2 + i] += b[i];
			at += k;
		}
		if (m < n) primed = false;
	}

	void write()
	{
		std::vector<float> in(static_cast<size_t>(recCount) * 4096), one(4096);
		auto last = std::chrono::steady_clock::now();
		for (;;) {
			const bool more = writing.load();
			size_t n;
			while ((n = std::min<size_t>(4096, recRing.used() / static_cast<size_t>(recCount))) > 0) {
				recRing.pop(in.data(), n * static_cast<size_t>(recCount));
				for (int k = 0; k < recCount; k++) {
					for (size_t i = 0; i < n; i++) one[i] = in[i * static_cast<size_t>(recCount) + static_cast<size_t>(k)];
					files[static_cast<size_t>(k)]->write(one.data(), n);
				}
				written += static_cast<int64_t>(n);
			}
			if (!more) return;
			const auto now = std::chrono::steady_clock::now();
			if (now - last > std::chrono::seconds(2)) {
				for (auto& f : files) if (f->ok()) f->header();
				last = now;
			}
			std::this_thread::sleep_for(std::chrono::milliseconds(20));
		}
	}

	int64_t capFrames = 0, playFrames = 0;
	StreamClock capClock, playClock;
	std::atomic<int> capBlock{0};
	Ring recRing, monRing;
	bool primed = false;
	int recCount = 0;
	std::atomic<bool> writing{false}, latched{false};
	std::atomic<double> offset{0};
	std::thread writer;
};

// ---------------------------------------------------------------------------- devices

std::string g_error;
std::unique_ptr<Engine> g_engine;
ma_context g_context;
bool g_hasContext = false;
ma_device g_in, g_out;
std::atomic<bool> g_closing{false}, g_lost{false};

struct Input {
	std::string id, name;
	ma_device_id raw;
	int channels;
	bool isDefault;
};
std::vector<Input> g_inputs;

double nowSeconds()
{
	return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count();
}

bool context()
{
	if (g_hasContext) return true;
	if (ma_context_init(nullptr, 0, nullptr, &g_context) != MA_SUCCESS) {
		g_error = "The sound system could not be reached.";
		return false;
	}
	return g_hasContext = true;
}

std::string idText(const ma_device_id& id)
{
	switch (g_context.backend) {
	case ma_backend_coreaudio: return id.coreaudio;
	case ma_backend_wasapi: { // the id is plain ASCII in wide characters
		std::string s;
		for (auto c : id.wasapi) {
			if (!c) break;
			s += static_cast<char>(c);
		}
		return s;
	}
	case ma_backend_alsa: return id.alsa;
	case ma_backend_pulseaudio: return id.pulse;
	default: { // anything else: its bytes
		std::string s;
		char hex[3];
		const auto* b = reinterpret_cast<const unsigned char*>(&id);
		for (int i = 0; i < 16; i++) {
			std::snprintf(hex, sizeof hex, "%02x", b[i]);
			s += hex;
		}
		return s;
	}
	}
}

#if defined(__APPLE__)
double property(AudioObjectID dev, AudioObjectPropertySelector sel, AudioObjectPropertyScope scope)
{
	AudioObjectPropertyAddress a{sel, scope, kAudioObjectPropertyElementMain};
	UInt32 v = 0, size = sizeof v;
	return AudioObjectGetPropertyData(dev, &a, 0, nullptr, &size, &v) == noErr ? v : 0;
}

// What Core Audio says the card itself adds, in seconds.
double cardLatency(const std::string& uid, bool input)
{
	AudioObjectID dev = kAudioObjectUnknown;
	UInt32 size = sizeof dev;
	if (uid.empty()) {
		AudioObjectPropertyAddress a{input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
		AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, nullptr, &size, &dev);
	} else {
		CFStringRef s = CFStringCreateWithCString(nullptr, uid.c_str(), kCFStringEncodingUTF8);
		AudioObjectPropertyAddress a{kAudioHardwarePropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
		if (s) {
			AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof s, &s, &size, &dev);
			CFRelease(s);
		}
	}
	if (dev == kAudioObjectUnknown) return 0;
	const auto scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput;
	double frames = property(dev, kAudioDevicePropertyLatency, scope) + property(dev, kAudioDevicePropertySafetyOffset, scope);
	if (!input) frames += property(dev, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal);
	AudioObjectPropertyAddress sa{kAudioDevicePropertyStreams, scope, kAudioObjectPropertyElementMain};
	AudioStreamID stream = 0;
	size = sizeof stream;
	if (AudioObjectGetPropertyData(dev, &sa, 0, nullptr, &size, &stream) == noErr && stream) frames += property(stream, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal);
	Float64 rate = 0;
	size = sizeof rate;
	AudioObjectPropertyAddress ra{kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
	if (AudioObjectGetPropertyData(dev, &ra, 0, nullptr, &size, &rate) != noErr || rate <= 0) return 0;
	return frames / rate;
}
#endif

void onCapture(ma_device* d, void*, const void* in, ma_uint32 n)
{
	if (g_engine && in) g_engine->capture(static_cast<const float*>(in), static_cast<int>(d->capture.channels), static_cast<int>(n), nowSeconds());
}

void onPlayback(ma_device*, void* out, const void*, ma_uint32 n)
{
	if (g_engine) g_engine->playback(static_cast<float*>(out), static_cast<int>(n), nowSeconds());
}

void onNotice(const ma_device_notification* n)
{
	if (n->type == ma_device_notification_type_stopped && !g_closing) g_lost = true;
}

void copyText(const std::string& s, char* to, int size)
{
	if (!to || size <= 0) return;
	size_t n = std::min(s.size(), static_cast<size_t>(size - 1));
	while (n > 0 && n < s.size() && (static_cast<unsigned char>(s[n]) & 0xC0) == 0x80) n--; // not inside a character
	std::memcpy(to, s.data(), n);
	to[n] = 0;
}

void halt(Engine& e)
{
	std::lock_guard<std::mutex> g(e.song);
	e.rolling = false;
	e.rolled = -1;
}

bool slotOk(int s) { return g_engine && s >= 0 && s < QR_SLOTS; }

} // namespace

// ---------------------------------------------------------------------------- C interface

extern "C" {

int qs_rec_version(void) { return 1; }

int qs_rec_inputs(void)
{
	g_inputs.clear();
	if (!context()) return 0;
	ma_device_info* list = nullptr;
	ma_uint32 count = 0;
	if (ma_context_get_devices(&g_context, nullptr, nullptr, &list, &count) != MA_SUCCESS) return 0;
	for (ma_uint32 i = 0; i < count; i++) g_inputs.push_back({idText(list[i].id), list[i].name, list[i].id, 0, list[i].isDefault != 0});
	for (auto& d : g_inputs) {
		ma_device_info info;
		if (ma_context_get_device_info(&g_context, ma_device_type_capture, &d.raw, &info) != MA_SUCCESS) continue;
		for (ma_uint32 k = 0; k < info.nativeDataFormatCount; k++) d.channels = std::max(d.channels, static_cast<int>(info.nativeDataFormats[k].channels));
	}
	return static_cast<int>(g_inputs.size());
}

int qs_rec_input(int i, char* id, int idSize, char* name, int nameSize, int* isDefault)
{
	if (i < 0 || i >= static_cast<int>(g_inputs.size())) return -1;
	const auto& d = g_inputs[static_cast<size_t>(i)];
	copyText(d.id, id, idSize);
	copyText(d.name, name, nameSize);
	if (isDefault) *isDefault = d.isDefault ? 1 : 0;
	return d.channels;
}

int qs_rec_open(const char* inputId, double rate, int block)
{
	qs_rec_close();
	if (!context()) return 0;
	const std::string want = inputId ? inputId : "";
	ma_device_id* id = nullptr;
	if (!want.empty()) {
		qs_rec_inputs();
		for (auto& d : g_inputs) if (d.id == want) id = &d.raw;
		if (!id) {
			g_error = "That input is not connected any more. Choose another one.";
			return 0;
		}
	}
	g_lost = false;
	g_closing = false;

	ma_device_config ic = ma_device_config_init(ma_device_type_capture);
	ic.capture.pDeviceID = id;
	ic.capture.format = ma_format_f32;
	ic.capture.channels = 0; // as many as it has
	ic.sampleRate = static_cast<ma_uint32>(rate);
	ic.periodSizeInFrames = static_cast<ma_uint32>(block > 16 ? block : 128);
	ic.performanceProfile = ma_performance_profile_low_latency;
	ic.dataCallback = onCapture;
	ic.notificationCallback = onNotice;
	if (ma_device_init(&g_context, &ic, &g_in) != MA_SUCCESS) {
		g_error = "The input could not be opened.";
		return 0;
	}
	ma_device_config oc = ma_device_config_init(ma_device_type_playback);
	oc.playback.format = ma_format_f32;
	oc.playback.channels = 2;
	oc.sampleRate = ic.sampleRate;
	oc.periodSizeInFrames = ic.periodSizeInFrames;
	oc.performanceProfile = ma_performance_profile_low_latency;
	oc.dataCallback = onPlayback;
	oc.notificationCallback = onNotice;
	if (ma_device_init(&g_context, &oc, &g_out) != MA_SUCCESS) {
		ma_device_uninit(&g_in);
		g_error = "The output could not be opened.";
		return 0;
	}
	g_engine = std::make_unique<Engine>(rate);
#if defined(__APPLE__)
	g_engine->latency = cardLatency(want, true) + cardLatency("", false);
#else
	g_engine->latency = static_cast<double>(g_out.playback.internalPeriodSizeInFrames) * g_out.playback.internalPeriods / std::max<ma_uint32>(1, g_out.playback.internalSampleRate);
#endif
	if (ma_device_start(&g_in) != MA_SUCCESS || ma_device_start(&g_out) != MA_SUCCESS) {
		g_error = "The sound card did not start.";
		g_closing = true;
		ma_device_uninit(&g_out);
		ma_device_uninit(&g_in);
		g_engine.reset();
		return 0;
	}
	return static_cast<int>(g_in.capture.channels);
}

void qs_rec_close(void)
{
	if (!g_engine) return;
	g_closing = true;
	g_engine->record(false);
	ma_device_uninit(&g_out);
	ma_device_uninit(&g_in);
	g_engine.reset();
}

int qs_rec_is_open(void) { return g_engine ? 1 : 0; }
int qs_rec_ready(void) { return g_engine && g_engine->ready() ? 1 : 0; }
int qs_rec_lost(void) { return g_lost ? 1 : 0; }
const char* qs_rec_error(void) { return g_error.c_str(); }

void qs_rec_slot(int slot, int channel, int monitor, float l, float r)
{
	if (!slotOk(slot)) return;
	auto& s = g_engine->slots[slot];
	s.left = l;
	s.right = r;
	s.monitor = monitor != 0;
	s.channel = channel;
}

void qs_rec_slot_fx(int slot, const float* params)
{
	if (!slotOk(slot)) return;
	std::unique_ptr<Fx> fx = params ? std::make_unique<Fx>(params, g_engine->rate) : nullptr;
	auto& s = g_engine->slots[slot];
	std::lock_guard<std::mutex> g(s.lock);
	s.fx.swap(fx);
}

float qs_rec_level(int slot) { return slotOk(slot) ? g_engine->slots[slot].peak.exchange(0.f) : 0.f; }

void qs_rec_song_clear(void)
{
	if (!g_engine) return;
	halt(*g_engine);
	std::vector<std::unique_ptr<Voice>> old;
	std::lock_guard<std::mutex> g(g_engine->song);
	old.swap(g_engine->voices);
	g_engine->click.clear();
	g_engine->countIn = 0;
}

int qs_rec_song_track(const float* samples, int64_t frames, float l, float r)
{
	if (!g_engine || !samples || frames <= 0) return -1;
	auto v = std::make_unique<Voice>();
	v->data.assign(samples, samples + frames);
	v->left = l;
	v->right = r;
	std::lock_guard<std::mutex> g(g_engine->song);
	g_engine->voices.push_back(std::move(v));
	return static_cast<int>(g_engine->voices.size()) - 1;
}

void qs_rec_song_gain(int track, float l, float r)
{
	if (!g_engine || track < 0 || track >= static_cast<int>(g_engine->voices.size())) return;
	g_engine->voices[static_cast<size_t>(track)]->left = l;
	g_engine->voices[static_cast<size_t>(track)]->right = r;
}

void qs_rec_song_click(const float* samples, int64_t frames, int64_t countIn)
{
	if (!g_engine || !samples || frames < 0) return;
	std::vector<float> c(samples, samples + frames);
	std::lock_guard<std::mutex> g(g_engine->song);
	g_engine->click.swap(c);
	g_engine->countIn = std::clamp<int64_t>(countIn, 0, frames);
}

int qs_rec_file(int slot, const char* path)
{
	if (!slotOk(slot) || !path || g_engine->recOn || g_engine->files.size() >= QR_SLOTS) return 0;
	auto f = std::make_unique<WavFile>(path, static_cast<int>(g_engine->rate));
	if (!f->ok()) {
		g_error = "The recording could not be saved. Is the disk full?";
		return 0;
	}
	g_engine->recChannel[g_engine->files.size()] = g_engine->slots[slot].channel;
	g_engine->files.push_back(std::move(f));
	return 1;
}

int qs_rec_record(int on) { return g_engine && g_engine->record(on != 0) ? 1 : 0; }

void qs_rec_roll(int64_t from)
{
	if (!g_engine) return;
	std::lock_guard<std::mutex> g(g_engine->song);
	g_engine->from = std::max<int64_t>(0, from);
	g_engine->rolled = -1;
	g_engine->rollStart = -1;
	g_engine->rolling = true;
}

void qs_rec_halt(void)
{
	if (g_engine) halt(*g_engine);
}

int64_t qs_rec_position(void) { return g_engine ? g_engine->rolled.load() : -1; }
int64_t qs_rec_lead(void) { return g_engine ? g_engine->lead() : 0; }
int64_t qs_rec_written(void) { return g_engine ? g_engine->written.load() : 0; }
int64_t qs_rec_dropped(void) { return g_engine ? g_engine->dropped.load() : 0; }

void qs_rec_fx(const float* params, float* samples, int64_t frames, double rate)
{
	if (!params || !samples) return;
	Fx fx(params, rate);
	for (int64_t i = 0; i < frames; i++) samples[i] = fx.run(samples[i]);
}

} // extern "C"
