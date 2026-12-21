// Runs the engine with made-up sound cards: no real device is opened.
#include "../src/qsrec.cpp"

#include <random>

static int g_failed = 0;
#define CHECK(x) do { if (!(x)) { std::printf("FAILED %s:%d: %s\n", __FILE__, __LINE__, #x); g_failed++; } } while (0)

static std::vector<float> readWav(const std::string& path)
{
	FILE* f = std::fopen(path.c_str(), "rb");
	if (!f) return {};
	unsigned char h[44];
	std::vector<float> x;
	if (std::fread(h, 1, 44, f) == 44) {
		x.resize((h[40] | h[41] << 8 | h[42] << 16 | static_cast<uint32_t>(h[43]) << 24) / 4);
		CHECK(std::fread(x.data(), 4, x.size(), f) == x.size());
	}
	std::fclose(f);
	return x;
}

// A player who hears the song and sends it straight back into the input: the recording must line
// up, whatever the blocks, the moment each device starts, and late callbacks.
static void aligned(int inBlock, int outBlock, double inAt, double outAt, double cable)
{
	const double rate = 44100;
	Engine e(rate);
	e.latency = cable;
	e.slots[0].channel = 1;
	const std::string path = std::string(std::getenv("TMPDIR") ? std::getenv("TMPDIR") : "/tmp") + "/qsrec_test.wav";
	e.files.push_back(std::make_unique<WavFile>(path, 44100));
	e.recChannel[0] = 1;
	auto v = std::make_unique<Voice>();
	v->data.assign(44100 * 4, 0.f);
	const int from = 10000, mark = 30000;
	v->data[mark] = 0.9f;
	v->left = v->right = 1.f;
	e.voices.push_back(std::move(v));
	e.countIn = 4410;
	e.click.assign(4410 + 1000, 0.f);
	e.from = from;

	std::mt19937 rnd(7);
	std::uniform_real_distribution<double> late(0, 0.002);
	std::vector<std::pair<double, std::vector<float>>> air; // when each output block is asked for
	std::vector<float> in(static_cast<size_t>(inBlock) * 2), out(static_cast<size_t>(outBlock) * 2);
	int64_t inN = 0, outN = 0;
	bool started = false;
	std::vector<float> heard(44100 * 8, 0.f); // the output, by time since outAt
	while (outN < 44100 * 4) {
		const double tOut = outAt + outN / rate, tIn = inAt + (inN + inBlock) / rate;
		if (!started && e.ready()) {
			CHECK(e.record(true));
			started = true;
		}
		if (started && !e.rolling && e.recStart >= 0) e.rolling = true;
		if (tOut <= tIn) {
			e.playback(out.data(), outBlock, tOut + (outN % 7 ? late(rnd) : 0));
			for (int i = 0; i < outBlock; i++) heard[static_cast<size_t>(outN + i)] = out[static_cast<size_t>(i) * 2];
			outN += outBlock;
		} else {
			for (int i = 0; i < inBlock; i++) {
				const int64_t at = std::llround((inAt + (inN + i) / rate - cable - outAt) * rate);
				in[static_cast<size_t>(i) * 2] = 0.5f;
				in[static_cast<size_t>(i) * 2 + 1] = at >= 0 && at < outN ? heard[static_cast<size_t>(at)] : 0.f;
			}
			e.capture(in.data(), 2, inBlock, tIn + (inN % 5 ? late(rnd) : 0));
			inN += inBlock;
		}
	}
	const int64_t lead = e.lead();
	CHECK(e.record(false));
	CHECK(e.dropped == 0);
	const auto x = readWav(path);
	std::remove(path.c_str());
	CHECK(static_cast<int64_t>(x.size()) == e.written);
	int64_t best = 0;
	for (size_t i = 0; i < x.size(); i++) if (x[i] > x[static_cast<size_t>(best)]) best = static_cast<int64_t>(i);
	CHECK(x.size() > 1000 && x[static_cast<size_t>(best)] > 0.5f);
	const int64_t off = best - lead - (mark - from);
	std::printf("  blocks %d/%d: off by %lld samples\n", inBlock, outBlock, static_cast<long long>(off));
	CHECK(std::llabs(off) <= 2);
}

static void monitoring()
{
	Engine e(44100);
	auto& s = e.slots[0];
	s.channel = 0;
	s.monitor = true;
	s.left = 1;
	s.right = 0.5;
	std::vector<float> in(128, 0.f), out(256);
	float peakL = 0, peakR = 0;
	int firstAt = -1;
	for (int k = 0; k < 40; k++) {
		std::fill(in.begin(), in.end(), k >= 20 ? 0.8f : 0.f);
		e.capture(in.data(), 1, 128, k * 128 / 44100.0);
		e.playback(out.data(), 128, k * 128 / 44100.0);
		for (int i = 0; i < 128; i++) {
			if (out[static_cast<size_t>(i) * 2] > 0.1f && firstAt < 0) firstAt = k * 128 + i;
			peakL = std::max(peakL, out[static_cast<size_t>(i) * 2]);
			peakR = std::max(peakR, out[static_cast<size_t>(i) * 2 + 1]);
		}
	}
	CHECK(std::fabs(peakL - 0.8f) < 1e-4 && std::fabs(peakR - 0.4f) < 1e-4);
	CHECK(firstAt >= 0 && firstAt - 20 * 128 <= 256); // heard within two blocks
	CHECK(s.peak > 0.79f);
	s.monitor = false;
	for (int k = 0; k < 10; k++) {
		e.capture(in.data(), 1, 128, 1);
		e.playback(out.data(), 128, 1);
	}
	CHECK(*std::max_element(out.begin(), out.end()) == 0.f);
}

static void effects()
{
	float p[QR_FX_PARAMS] = {};
	std::vector<float> x(44100), y;
	for (size_t i = 0; i < x.size(); i++) x[i] = 0.5f * static_cast<float>(std::sin(i * 0.06));
	y = x;
	qs_rec_fx(p, y.data(), static_cast<int64_t>(y.size()), 44100);
	CHECK(x == y); // nothing on: untouched
	const float all[QR_FX_PARAMS] = {1, 1.5, 1, 0.5, 1, 0, 2000, 4, 1, 1, 2, 0.8f, 1, 0.5, 1, 8000, 8, 1, 0.6f, 0.5, 1, 0.1f, 0.9f, 0.5, 1, 1, 0, 0.5};
	qs_rec_fx(all, y.data(), static_cast<int64_t>(y.size()), 44100);
	float peak = 0;
	for (float v : y) { CHECK(std::isfinite(v)); peak = std::max(peak, std::fabs(v)); }
	CHECK(peak > 0.05f && peak < 8);
}

// The whole C interface on miniaudio's silent pretend card, with its real audio threads.
static void throughTheInterface()
{
	const ma_backend none = ma_backend_null;
	CHECK(ma_context_init(&none, 1, nullptr, &g_context) == MA_SUCCESS);
	g_hasContext = true;
	const std::string dir = std::string(std::getenv("TMPDIR") ? std::getenv("TMPDIR") : "/tmp");
	const std::string a = dir + "/qsrec_a.wav", b = dir + "/qsrec_b.wav";
	CHECK(qs_rec_inputs() >= 1);
	for (int round = 0; round < 3; round++) {
		CHECK(qs_rec_open("", 44100, 128) > 0);
		for (int i = 0; i < 400 && !qs_rec_ready(); i++) std::this_thread::sleep_for(std::chrono::milliseconds(10));
		CHECK(qs_rec_ready());
		qs_rec_slot(0, 0, 1, 1, 1);
		qs_rec_slot(1, 1, 0, 1, 1);
		std::vector<float> x(44100, 0.1f);
		CHECK(qs_rec_song_track(x.data(), 44100, 1, 1) == 0);
		qs_rec_song_click(x.data(), 8820, 4410);
		CHECK(qs_rec_file(0, a.c_str()) && qs_rec_file(1, b.c_str()));
		CHECK(qs_rec_record(1));
		for (int i = 0; i < 400 && qs_rec_written() == 0; i++) std::this_thread::sleep_for(std::chrono::milliseconds(10));
		qs_rec_roll(1000);
		float p[QR_FX_PARAMS] = {};
		p[kReverbOn] = 1;
		for (int i = 0; i < 40; i++) { // changes while it runs
			qs_rec_slot_fx(0, i % 2 ? p : nullptr);
			qs_rec_song_gain(0, i / 40.f, 1);
			std::this_thread::sleep_for(std::chrono::milliseconds(10));
		}
		CHECK(qs_rec_position() > 4410);
		CHECK(qs_rec_lead() > 4410 && qs_rec_lead() < 44100);
		CHECK(qs_rec_record(0));
		CHECK(static_cast<int64_t>(readWav(a).size()) == qs_rec_written() && qs_rec_written() > 8820);
		CHECK(readWav(a).size() == readWav(b).size());
		qs_rec_song_clear();
		CHECK(qs_rec_position() == -1);
		CHECK(!qs_rec_lost());
		qs_rec_close();
		CHECK(!qs_rec_is_open());
	}
	CHECK(qs_rec_open("not there", 44100, 128) == 0 && *qs_rec_error());
	std::remove(a.c_str());
	std::remove(b.c_str());
}

int main()
{
	throughTheInterface();
	aligned(128, 128, 0, 0, 0.010);
	aligned(512, 128, 0.3, 0.05, 0.004);
	aligned(137, 441, 0.02, 0.61, 0.025);
	monitoring();
	effects();
	std::printf(g_failed ? "%d checks failed\n" : "qsrec: all good\n", g_failed);
	return g_failed ? 1 : 0;
}
