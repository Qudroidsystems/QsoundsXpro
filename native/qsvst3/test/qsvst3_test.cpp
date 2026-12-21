// The effect side of the VST3 host, with the SDK's ADelay (one second at most, set by one knob).
#include "../src/qsvst3.cpp"

#include <cstdio>
#include <cstdlib>

#define CHECK(x) \
	do { \
		if (!(x)) { \
			printf("FAILED line %d: %s (%s)\n", __LINE__, #x, qs_vst3_error()); \
			exit(1); \
		} \
	} while (0)

static const int kRate = 44100;

/// Where a click at 1000 comes out, or -1.
static int clickAt(int fx)
{
	std::vector<float> l(kRate * 2), r(kRate * 2);
	l[1000] = 0.5f;
	r[1000] = 0.25f;
	CHECK(qs_vst3_fx_begin(fx, 100, 4) >= 0);
	CHECK(qs_vst3_fx_process(fx, l.data(), r.data(), kRate * 2));
	int at = -1;
	for (int i = 0; i < kRate * 2; i++) {
		if (std::fabs(l[i]) < 0.01f) continue;
		CHECK(at < 0); // once only: nothing left of the render before
		CHECK(std::fabs(l[i] - 0.5f) < 0.001f && std::fabs(r[i] - 0.25f) < 0.001f);
		at = i;
	}
	return at;
}

int main(int argc, char** argv)
{
	CHECK(argc > 1);
	std::string err, id;
	{
		ensureHost();
		auto m = VST3::Hosting::Module::create(argv[1], err);
		CHECK(m);
		for (auto& c : m->getFactory().classInfos())
			if (c.category() == kVstAudioEffectClass) id = c.ID().toString();
	}
	CHECK(qs_vst3_fx_load(argv[1], "nonsense", kRate, 512) == 0);
	const int fx = qs_vst3_fx_load(argv[1], id.c_str(), kRate, 512);
	CHECK(fx > 0);
	CHECK(std::abs(clickAt(fx) - (1000 + kRate)) <= 1);

	// A knob turned in the plug-in's window.
	const uint8_t* bytes = nullptr;
	int64_t n = qs_vst3_fx_state(fx, &bytes);
	CHECK(n > 4);
	const std::vector<uint8_t> before(bytes, bytes + n);
	const int changes = qs_vst3_fx_changes(fx);
	auto in = find(fx);
	const ParamID knob = [&] {
		for (int i = 0; i < in->controller->getParameterCount(); i++) {
			ParameterInfo p {};
			in->controller->getParameterInfo(i, p);
			if (!(p.flags & ParameterInfo::kIsBypass)) return p.id;
		}
		return ParamID(0);
	}();
	in->edits.performEdit(knob, 0.1);
	CHECK(qs_vst3_fx_changes(fx) > changes);
	n = qs_vst3_fx_state(fx, &bytes); // before anything was rendered
	const std::vector<uint8_t> after(bytes, bytes + n);
	CHECK(after != before);
	CHECK(std::abs(clickAt(fx) - (1000 + kRate / 10)) <= 1);

	// The settings on another one, as when the song is opened again.
	const int again = qs_vst3_fx_load(argv[1], id.c_str(), kRate, 512);
	CHECK(again > 0 && again != fx);
	CHECK(qs_vst3_fx_set_state(again, after.data(), after.size()));
	CHECK(std::abs(clickAt(again) - (1000 + kRate / 10)) <= 1);
	CHECK(std::fabs(find(again)->controller->getParamNormalized(knob) - 0.1) < 0.001);
	CHECK(qs_vst3_fx_set_state(again, before.data(), before.size()));
	CHECK(std::abs(clickAt(again) - (1000 + kRate)) <= 1);
	CHECK(!qs_vst3_fx_set_state(again, after.data(), 3));
	const uint8_t wrong[8] = {255, 255, 0, 0, 1, 2, 3, 4};
	CHECK(!qs_vst3_fx_set_state(again, wrong, 8));

	in.reset();
	qs_vst3_unload(fx);
	qs_vst3_unload(again);
	CHECK(qs_vst3_fx_process(fx, nullptr, nullptr, 1) == 0);
	printf("qsvst3: all good (%s)\n", id.c_str());
	return 0;
}
