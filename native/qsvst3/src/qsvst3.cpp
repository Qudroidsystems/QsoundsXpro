// qsvst3 — the VST3 instrument host of QsoundsXpro. See qsvst3.h.
//
// Threads: the app calls in from its UI thread; the sound card calls render() from its own
// thread. Loaded instances live in a list guarded by a mutex that the audio thread only try-locks
// (it plays silence for one block rather than wait). MIDI goes through a small per-instance queue.

#include "qsvst3.h"
#include "editor.h"

#include "public.sdk/source/common/memorystream.h"
#include "public.sdk/source/vst/hosting/eventlist.h"
#include "public.sdk/source/vst/hosting/hostclasses.h"
#include "public.sdk/source/vst/hosting/module.h"
#include "public.sdk/source/vst/hosting/parameterchanges.h"
#include "public.sdk/source/vst/hosting/plugprovider.h"
#include "public.sdk/source/vst/hosting/processdata.h"
#include "pluginterfaces/base/funknown.h"
#include "pluginterfaces/gui/iplugview.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivsteditcontroller.h"
#include "pluginterfaces/vst/ivstevents.h"
#include "pluginterfaces/vst/ivstmidicontrollers.h"
#include "pluginterfaces/vst/ivstprocesscontext.h"

#include "miniaudio.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <map>
#include <memory>
#include <mutex>
#include <sstream>
#include <string>
#include <vector>

using namespace Steinberg;
using namespace Steinberg::Vst;

namespace {

struct Midi {
	uint8_t status, d1, d2;
};

/// What a plug-in's own window tells us: the knobs turned there. They reach the sound with the
/// next block processed.
class Edits : public IComponentHandler {
public:
	tresult PLUGIN_API beginEdit(ParamID) SMTG_OVERRIDE { return kResultOk; }
	tresult PLUGIN_API performEdit(ParamID id, ParamValue value) SMTG_OVERRIDE
	{
		std::lock_guard<std::mutex> l(lock);
		pending[id] = value;
		count++;
		return kResultOk;
	}
	tresult PLUGIN_API endEdit(ParamID) SMTG_OVERRIDE { return kResultOk; }
	tresult PLUGIN_API restartComponent(int32 flags) SMTG_OVERRIDE
	{
		if (flags & kParamValuesChanged) count++; // a preset was chosen, for example
		return kResultOk;
	}
	tresult PLUGIN_API queryInterface(const TUID iid, void** obj) SMTG_OVERRIDE
	{
		if (FUnknownPrivate::iidEqual(iid, IComponentHandler::iid) || FUnknownPrivate::iidEqual(iid, FUnknown::iid)) {
			*obj = static_cast<IComponentHandler*>(this);
			return kResultOk;
		}
		*obj = nullptr;
		return kNoInterface;
	}
	uint32 PLUGIN_API addRef() SMTG_OVERRIDE { return 1; } // lives in its Instance
	uint32 PLUGIN_API release() SMTG_OVERRIDE { return 1; }

	/// Moves the changes into [to]. From the sound card's thread it never waits.
	void drain(ParameterChanges& to, bool wait)
	{
		std::unique_lock<std::mutex> l(lock, std::defer_lock);
		if (wait)
			l.lock();
		else if (!l.try_lock())
			return;
		for (auto& [id, value] : pending) {
			int32 idx = 0, point = 0;
			if (auto* q = to.addParameterData(id, idx)) q->addPoint(0, value, point);
		}
		pending.clear();
	}
	bool waiting()
	{
		std::lock_guard<std::mutex> l(lock);
		return !pending.empty();
	}
	void forget()
	{
		std::lock_guard<std::mutex> l(lock);
		pending.clear();
	}

	std::atomic<int> count {0};

private:
	std::mutex lock;
	std::map<ParamID, ParamValue> pending;
};

struct Instance {
	int id = 0;
	Edits edits;
	int block = 0;
	std::mutex work; // effects: rendering, or reading and setting the state
	std::vector<uint8_t> state;
	std::string name;
	VST3::Hosting::Module::Ptr module;
	IPtr<PlugProvider> provider;
	IPtr<IComponent> component;
	IPtr<IEditController> controller;
	FUnknownPtr<IAudioProcessor> processor;
	FUnknownPtr<IMidiMapping> midiMapping;
	HostProcessData data;
	EventList events {512};
	ParameterChanges params {64};
	ProcessContext context {};
	std::mutex queueLock;
	std::vector<Midi> queue;
	std::atomic<float> volume {0.8f};
	qs::EditorWindow* editor = nullptr;
	bool processing = false;

	~Instance()
	{
		if (processor && processing) processor->setProcessing(false);
		if (component && processing) component->setActive(false);
		if (controller) controller->setComponentHandler(nullptr);
		data.unprepare();
		processor = nullptr;
		midiMapping = nullptr;
		controller = nullptr;
		component = nullptr;
		provider = nullptr; // releases the plug-in before the module
		module = nullptr;
	}
};

std::string g_error;
std::string g_scan;
HostApplication* g_host = nullptr;

std::mutex g_lock; // guards g_instances
std::map<int, std::shared_ptr<Instance>> g_instances;
std::map<int, std::shared_ptr<Instance>> g_effects; // never played by the sound card
int g_nextId = 1;

ma_device g_device;
bool g_deviceOpen = false;
double g_rate = 48000;
int g_block = 256;
std::atomic<float> g_master {0.9f};
std::atomic<float> g_peak {0.f};
int64_t g_frames = 0;
std::vector<float> g_mixL, g_mixR;

void setError(const std::string& e) { g_error = e; }

std::shared_ptr<Instance> find(int id)
{
	std::lock_guard<std::mutex> l(g_lock);
	for (auto* m : {&g_instances, &g_effects}) {
		auto it = m->find(id);
		if (it != m->end()) return it->second;
	}
	return nullptr;
}

void ensureHost()
{
	if (!g_host) {
		g_host = new HostApplication();
		PluginContextFactory::instance().setPluginContext(g_host);
	}
}

std::string jsonEscape(const std::string& s)
{
	std::string o;
	for (char c : s) {
		switch (c) {
			case '"': o += "\\\""; break;
			case '\\': o += "\\\\"; break;
			case '\n': o += "\\n"; break;
			case '\r': o += "\\r"; break;
			case '\t': o += "\\t"; break;
			default:
				if (static_cast<unsigned char>(c) < 0x20) {
					char b[8];
					snprintf(b, sizeof b, "\\u%04x", c);
					o += b;
				} else
					o += c;
		}
	}
	return o;
}

/// MIDI into the instance's event list and parameter changes, at the start of the block.
void drainMidi(Instance& in)
{
	std::vector<Midi> q;
	{
		std::lock_guard<std::mutex> l(in.queueLock);
		q.swap(in.queue);
	}
	in.events.clear();
	in.params.clearQueue();
	in.edits.drain(in.params, false);
	for (auto& m : q) {
		const uint8_t type = m.status & 0xF0;
		const int16 ch = m.status & 0x0F;
		if (type == 0x90 && m.d2 > 0) {
			Event e {};
			e.type = Event::kNoteOnEvent;
			e.noteOn.channel = ch;
			e.noteOn.pitch = m.d1;
			e.noteOn.velocity = m.d2 / 127.f;
			e.noteOn.noteId = -1;
			in.events.addEvent(e);
		} else if (type == 0x80 || (type == 0x90 && m.d2 == 0)) {
			Event e {};
			e.type = Event::kNoteOffEvent;
			e.noteOff.channel = ch;
			e.noteOff.pitch = m.d1;
			e.noteOff.velocity = m.d2 / 127.f;
			e.noteOff.noteId = -1;
			in.events.addEvent(e);
		} else if (type == 0xB0 || type == 0xE0 || type == 0xD0) {
			// Controllers, pitch bend and channel pressure go to the parameters the plug-in maps them to.
			if (!in.midiMapping) continue;
			CtrlNumber ctrl;
			ParamValue value;
			if (type == 0xB0) {
				ctrl = m.d1;
				value = m.d2 / 127.0;
			} else if (type == 0xE0) {
				ctrl = kPitchBend;
				value = ((m.d2 << 7) | m.d1) / 16383.0;
			} else {
				ctrl = kAfterTouch;
				value = m.d1 / 127.0;
			}
			ParamID pid = kNoParamId;
			if (in.midiMapping->getMidiControllerAssignment(0, ch, ctrl, pid) == kResultTrue && pid != kNoParamId) {
				int32 idx = 0;
				if (auto* queue = in.params.addParameterData(pid, idx)) {
					int32 point = 0;
					queue->addPoint(0, value, point);
				}
				if (in.controller) in.controller->setParamNormalized(pid, value);
			}
		}
	}
}

/// Renders [frames] (≤ block size) into the mix buffers.
void renderBlock(int frames)
{
	std::fill(g_mixL.begin(), g_mixL.begin() + frames, 0.f);
	std::fill(g_mixR.begin(), g_mixR.begin() + frames, 0.f);
	std::unique_lock<std::mutex> l(g_lock, std::try_to_lock);
	if (!l.owns_lock()) return;
	for (auto& [id, ptr] : g_instances) {
		auto& in = *ptr;
		if (!in.processing || !in.processor) continue;
		drainMidi(in);
		in.context.continousTimeSamples = g_frames;
		in.context.projectTimeSamples = g_frames;
		in.data.numSamples = frames;
		in.data.inputEvents = &in.events;
		in.data.inputParameterChanges = &in.params;
		in.data.processContext = &in.context;
		if (in.processor->process(in.data) != kResultOk) continue;
		if (in.data.numOutputs < 1 || in.data.outputs[0].numChannels < 1) continue;
		const float vol = in.volume.load();
		float** ch = in.data.outputs[0].channelBuffers32;
		const int n = in.data.outputs[0].numChannels;
		for (int i = 0; i < frames; i++) {
			const float a = ch[0][i];
			const float b = n > 1 ? ch[1][i] : a;
			g_mixL[i] += a * vol;
			g_mixR[i] += b * vol;
		}
	}
}

void audioCallback(ma_device*, void* out, const void*, ma_uint32 frameCount)
{
	auto* o = static_cast<float*>(out);
	const float master = g_master.load();
	float peak = g_peak.load();
	ma_uint32 done = 0;
	while (done < frameCount) {
		const int n = static_cast<int>(std::min<ma_uint32>(frameCount - done, static_cast<ma_uint32>(g_block)));
		renderBlock(n);
		for (int i = 0; i < n; i++) {
			// Gentle limit so a stack of notes never clips harshly.
			float l = g_mixL[i] * master, r = g_mixR[i] * master;
			l = l > 1.f ? 1.f : (l < -1.f ? -1.f : l);
			r = r > 1.f ? 1.f : (r < -1.f ? -1.f : r);
			o[(done + i) * 2] = l;
			o[(done + i) * 2 + 1] = r;
			peak = std::max(peak, std::max(std::fabs(l), std::fabs(r)));
		}
		done += n;
		g_frames += n;
	}
	g_peak.store(peak);
}

/// A plug-in window resizing itself.
class Frame : public IPlugFrame {
public:
	tresult PLUGIN_API resizeView(IPlugView* view, ViewRect* r) SMTG_OVERRIDE
	{
		if (!view || !r) return kInvalidArgument;
		return view->onSize(r);
	}
	tresult PLUGIN_API queryInterface(const TUID iid, void** obj) SMTG_OVERRIDE
	{
		if (FUnknownPrivate::iidEqual(iid, IPlugFrame::iid) || FUnknownPrivate::iidEqual(iid, FUnknown::iid)) {
			*obj = this;
			return kResultOk;
		}
		*obj = nullptr;
		return kNoInterface;
	}
	uint32 PLUGIN_API addRef() SMTG_OVERRIDE { return 1; }
	uint32 PLUGIN_API release() SMTG_OVERRIDE { return 1; }
};
Frame g_frame;

/// Loads a plug-in and switches it on; null with the error set when it can't.
std::shared_ptr<Instance> create(const char* path, const char* id, double rate, int block, bool effect)
{
	ensureHost();
	if (!path || !id) {
		setError("No plug-in given.");
		return nullptr;
	}
	std::string err;
	auto module = VST3::Hosting::Module::create(path, err);
	if (!module) {
		setError("The plug-in could not be opened: " + err);
		return nullptr;
	}
	auto uid = VST3::UID::fromString(std::string(id));
	if (!uid) {
		setError("Unknown plug-in id.");
		return nullptr;
	}
	const auto& factory = module->getFactory();
	VST3::Hosting::ClassInfo info;
	bool found = false;
	for (const auto& ci : factory.classInfos()) {
		if (ci.ID() == *uid) {
			info = ci;
			found = true;
			break;
		}
	}
	if (!found) {
		setError("That plug-in is no longer in the plug-in.");
		return nullptr;
	}

	auto in = std::make_shared<Instance>();
	in->name = info.name();
	in->module = module;
	in->provider = owned(new PlugProvider(factory, info, true));
	if (!in->provider->initialize()) {
		setError("The plug-in did not start.");
		return nullptr;
	}
	in->component = in->provider->getComponentPtr();
	in->controller = in->provider->getControllerPtr();
	in->processor = FUnknownPtr<IAudioProcessor>(in->component);
	if (in->controller) in->midiMapping = FUnknownPtr<IMidiMapping>(in->controller);
	if (!in->processor) {
		setError("The plug-in has no audio processor.");
		return nullptr;
	}

	if (in->controller) {
		in->controller->setComponentHandler(&in->edits);
		MemoryStream now; // the controller starts from the sound the component has
		if (in->component->getState(&now) == kResultOk) {
			now.seek(0, IBStream::kIBSeekSet, nullptr);
			in->controller->setComponentState(&now);
		}
	}

	// Stereo (or what it has) on the first output, and the first input of effects; event input on.
	const int32 outBuses = in->component->getBusCount(kAudio, kOutput);
	const int32 inBuses = in->component->getBusCount(kAudio, kInput);
	if (effect && (outBuses < 1 || inBuses < 1)) {
		setError("This plug-in has no audio input to put a track through.");
		return nullptr;
	}
	for (int32 b = 0; b < outBuses; b++) in->component->activateBus(kAudio, kOutput, b, b == 0);
	if (effect)
		for (int32 b = 0; b < inBuses; b++) in->component->activateBus(kAudio, kInput, b, b == 0);
	if (in->component->getBusCount(kEvent, kInput) > 0) in->component->activateBus(kEvent, kInput, 0, true);
	SpeakerArrangement stereo = SpeakerArr::kStereo;
	if (effect) {
		std::vector<SpeakerArrangement> ins(inBuses, stereo), outs(outBuses, stereo);
		for (int32 b = 1; b < inBuses; b++) in->processor->getBusArrangement(kInput, b, ins[b]);
		for (int32 b = 1; b < outBuses; b++) in->processor->getBusArrangement(kOutput, b, outs[b]);
		in->processor->setBusArrangements(ins.data(), inBuses, outs.data(), outBuses);
	} else if (outBuses > 0)
		in->processor->setBusArrangements(nullptr, 0, &stereo, 1);

	ProcessSetup setup {effect ? kOffline : kRealtime, kSample32, block, rate};
	if (in->processor->setupProcessing(setup) != kResultOk) {
		setError("The plug-in refused the sound settings.");
		return nullptr;
	}
	in->data.prepare(*in->component, block, kSample32);
	in->context.sampleRate = rate;
	in->context.tempo = 120;
	in->context.timeSigNumerator = 4;
	in->context.timeSigDenominator = 4;
	in->context.state = ProcessContext::kPlaying | ProcessContext::kTempoValid | ProcessContext::kTimeSigValid | ProcessContext::kContTimeValid;
	if (in->component->setActive(true) != kResultOk) {
		setError("The plug-in could not be switched on.");
		return nullptr;
	}
	in->processor->setProcessing(true);
	in->processing = true;
	in->block = block;
	return in;
}

/// One block of an effect. The input is already in its buffers.
bool runEffect(Instance& in, int frames, int64_t at)
{
	in.events.clear();
	in.params.clearQueue();
	in.edits.drain(in.params, true);
	in.context.continousTimeSamples = at;
	in.context.projectTimeSamples = at;
	in.context.projectTimeMusic = at / in.context.sampleRate * in.context.tempo / 60;
	in.data.numSamples = frames;
	in.data.inputEvents = &in.events;
	in.data.inputParameterChanges = &in.params;
	in.data.processContext = &in.context;
	return in.processor->process(in.data) == kResultOk;
}

void silenceInputs(Instance& in)
{
	for (int32 b = 0; b < in.data.numInputs; b++) {
		in.data.inputs[b].silenceFlags = 0;
		for (int32 c = 0; c < in.data.inputs[b].numChannels; c++)
			if (float* x = in.data.inputs[b].channelBuffers32[c]) std::fill(x, x + in.block, 0.f);
	}
}

} // namespace

extern "C" {

const char* qs_vst3_scan(void)
{
	ensureHost();
	std::ostringstream js;
	js << "[";
	bool first = true;
	for (const auto& path : VST3::Hosting::Module::getModulePaths()) {
		std::string err;
		auto module = VST3::Hosting::Module::create(path, err);
		if (!module) continue;
		for (const auto& ci : module->getFactory().classInfos()) {
			if (ci.category() != kVstAudioEffectClass) continue;
			const auto sub = ci.subCategoriesString();
			const bool instrument = sub.find("Instrument") != std::string::npos;
			if (!first) js << ",";
			first = false;
			js << "{\"path\":\"" << jsonEscape(path) << "\",\"id\":\"" << ci.ID().toString() << "\",\"name\":\"" << jsonEscape(ci.name())
			   << "\",\"vendor\":\"" << jsonEscape(ci.vendor()) << "\",\"kind\":\"" << (instrument ? "instrument" : "effect")
			   << "\",\"sub\":\"" << jsonEscape(sub) << "\"}";
		}
	}
	js << "]";
	g_scan = js.str();
	return g_scan.c_str();
}

int qs_vst3_start(double sampleRate, int blockSize)
{
	if (g_deviceOpen) return 1;
	g_rate = sampleRate > 0 ? sampleRate : 48000;
	g_block = blockSize > 16 ? blockSize : 256;
	g_mixL.assign(g_block, 0.f);
	g_mixR.assign(g_block, 0.f);
	ma_device_config cfg = ma_device_config_init(ma_device_type_playback);
	cfg.playback.format = ma_format_f32;
	cfg.playback.channels = 2;
	cfg.sampleRate = static_cast<ma_uint32>(g_rate);
	cfg.periodSizeInFrames = static_cast<ma_uint32>(g_block);
	cfg.performanceProfile = ma_performance_profile_low_latency;
	cfg.dataCallback = audioCallback;
	if (ma_device_init(nullptr, &cfg, &g_device) != MA_SUCCESS) {
		setError("The sound card could not be opened.");
		return 0;
	}
	if (ma_device_start(&g_device) != MA_SUCCESS) {
		ma_device_uninit(&g_device);
		setError("The sound card could not be started.");
		return 0;
	}
	g_deviceOpen = true;
	return 1;
}

void qs_vst3_stop(void)
{
	if (g_deviceOpen) {
		ma_device_uninit(&g_device);
		g_deviceOpen = false;
	}
}

int qs_vst3_load(const char* path, const char* id)
{
	auto in = create(path, id, g_rate, g_block, false);
	if (!in) return 0;
	std::lock_guard<std::mutex> l(g_lock);
	in->id = g_nextId++;
	g_instances[in->id] = in;
	return in->id;
}

void qs_vst3_unload(int instance)
{
	std::shared_ptr<Instance> in;
	{
		std::lock_guard<std::mutex> l(g_lock);
		auto& from = g_effects.count(instance) ? g_effects : g_instances;
		auto it = from.find(instance);
		if (it == from.end()) return;
		in = it->second;
		from.erase(it);
	}
	if (in->editor) {
		in->editor->close();
		in->editor = nullptr;
	}
	// `in` is released here, outside the audio lock.
}

void qs_vst3_midi(int instance, int status, int data1, int data2)
{
	std::shared_ptr<Instance> in;
	{
		std::lock_guard<std::mutex> l(g_lock);
		auto it = g_instances.find(instance);
		if (it == g_instances.end()) return;
		in = it->second;
	}
	std::lock_guard<std::mutex> q(in->queueLock);
	if (in->queue.size() < 1024)
		in->queue.push_back({static_cast<uint8_t>(status), static_cast<uint8_t>(data1 & 0x7F), static_cast<uint8_t>(data2 & 0x7F)});
}

void qs_vst3_all_notes_off(int instance)
{
	for (int ch = 0; ch < 16; ch++) {
		qs_vst3_midi(instance, 0xB0 | ch, 64, 0); // sustain up
		for (int n = 0; n < 128; n++) qs_vst3_midi(instance, 0x80 | ch, n, 0);
		if (ch == 0) break; // the keyboard plays on channel 1
	}
}

void qs_vst3_volume(int instance, float volume)
{
	std::lock_guard<std::mutex> l(g_lock);
	auto it = g_instances.find(instance);
	if (it != g_instances.end()) it->second->volume.store(volume);
}

void qs_vst3_master(float volume) { g_master.store(volume); }

float qs_vst3_level(void) { return g_peak.exchange(0.f); }

int qs_vst3_open_editor(int instance, const char* title)
{
	auto in = find(instance);
	if (!in) return 0;
	if (in->editor) return 1;
	if (!in->controller) {
		setError("This plug-in has no editor.");
		return 0;
	}
	IPlugView* view = in->controller->createView(ViewType::kEditor);
	if (!view) {
		setError("This plug-in has no editor.");
		return 0;
	}
	view->setFrame(&g_frame);
	std::weak_ptr<Instance> weak = in;
	in->editor = qs::openEditorWindow(view, title ? title : in->name, [weak]() {
		if (auto i = weak.lock()) i->editor = nullptr;
	});
	if (!in->editor) {
		view->release();
		setError("This plug-in's editor cannot be shown here.");
		return 0;
	}
	return 1;
}

void qs_vst3_close_editor(int instance)
{
	auto in = find(instance);
	if (!in) return;
	if (in->editor) {
		in->editor->close();
		in->editor = nullptr;
	}
}

int qs_vst3_fx_load(const char* path, const char* id, double rate, int block)
{
	auto in = create(path, id, rate, block > 16 ? block : 512, true);
	if (!in) return 0;
	std::lock_guard<std::mutex> l(g_lock);
	in->id = g_nextId++;
	g_effects[in->id] = in;
	return in->id;
}

int64_t qs_vst3_fx_begin(int instance, double tempo, int beats)
{
	auto in = find(instance);
	if (!in) return -1;
	std::lock_guard<std::mutex> w(in->work);
	in->context.tempo = tempo > 0 ? tempo : 120;
	in->context.timeSigNumerator = beats > 0 ? beats : 4;
	in->context.state |= ProcessContext::kProjectTimeMusicValid;
	// Off and on again: nothing of the last render rings on into this one.
	in->processor->setProcessing(false);
	in->component->setActive(false);
	in->processing = false;
	if (in->component->setActive(true) != kResultOk) {
		setError("The plug-in could not be switched on.");
		return -1;
	}
	in->processor->setProcessing(true);
	in->processing = true;
	const uint32 tail = in->processor->getTailSamples();
	return tail == kInfiniteTail ? INT64_MAX : static_cast<int64_t>(tail);
}

int qs_vst3_fx_process(int instance, float* left, float* right, int64_t frames)
{
	auto in = find(instance);
	if (!in || !left || !right || frames <= 0) return 0;
	std::lock_guard<std::mutex> w(in->work);
	if (!in->processing || in->data.numInputs < 1 || in->data.numOutputs < 1) return 0;
	auto& ib = in->data.inputs[0];
	auto& ob = in->data.outputs[0];
	if (ib.numChannels < 1 || ob.numChannels < 1) return 0;
	const int64_t late = in->processor->getLatencySamples(); // taken back out of the result
	for (int64_t at = 0; at < frames + late; at += in->block) {
		const int n = static_cast<int>(std::min<int64_t>(in->block, frames + late - at));
		silenceInputs(*in);
		const int live = static_cast<int>(std::clamp<int64_t>(frames - at, 0, n));
		for (int i = 0; i < live; i++) {
			if (ib.numChannels > 1) {
				ib.channelBuffers32[0][i] = left[at + i];
				ib.channelBuffers32[1][i] = right[at + i];
			} else
				ib.channelBuffers32[0][i] = (left[at + i] + right[at + i]) * 0.5f;
		}
		if (!runEffect(*in, n, at)) {
			setError("The plug-in stopped working.");
			return 0;
		}
		// What comes out belongs [late] samples earlier, where the input was already read.
		for (int i = 0; i < n; i++) {
			const int64_t to = at + i - late;
			if (to < 0) continue;
			const float l = ob.channelBuffers32[0][i];
			const float r = ob.numChannels > 1 ? ob.channelBuffers32[1][i] : l;
			left[to] = std::isfinite(l) ? l : 0.f;
			right[to] = std::isfinite(r) ? r : 0.f;
		}
	}
	return 1;
}

int qs_vst3_fx_changes(int instance)
{
	auto in = find(instance);
	return in ? in->edits.count.load() : 0;
}

int64_t qs_vst3_fx_state(int instance, const uint8_t** bytes)
{
	auto in = find(instance);
	if (!in || !bytes) return -1;
	std::unique_lock<std::mutex> w(in->work, std::try_to_lock);
	if (!w.owns_lock()) return -1; // rendering: ask again later
	if (in->edits.waiting() && in->processing) { // the knobs turned reach the component first
		silenceInputs(*in);
		runEffect(*in, std::min(64, in->block), 0);
	}
	MemoryStream a, b;
	if (in->component->getState(&a) != kResultOk) return -1;
	if (in->controller) in->controller->getState(&b);
	const uint32_t n = static_cast<uint32_t>(a.getSize());
	in->state.clear();
	for (int i = 0; i < 4; i++) in->state.push_back(static_cast<uint8_t>(n >> (8 * i)));
	in->state.insert(in->state.end(), a.getData(), a.getData() + a.getSize());
	in->state.insert(in->state.end(), b.getData(), b.getData() + b.getSize());
	*bytes = in->state.data();
	return static_cast<int64_t>(in->state.size());
}

int qs_vst3_fx_set_state(int instance, const uint8_t* bytes, int64_t size)
{
	auto in = find(instance);
	if (!in || !bytes || size < 4) return 0;
	uint32_t n = 0;
	for (int i = 0; i < 4; i++) n |= static_cast<uint32_t>(bytes[i]) << (8 * i);
	if (n > size - 4) return 0;
	std::lock_guard<std::mutex> w(in->work);
	auto* from = const_cast<uint8_t*>(bytes) + 4;
	MemoryStream a(from, n);
	if (in->component->setState(&a) != kResultOk) return 0;
	in->edits.forget();
	if (in->controller) {
		a.seek(0, IBStream::kIBSeekSet, nullptr);
		in->controller->setComponentState(&a);
		if (size - 4 > n) {
			MemoryStream b(from + n, size - 4 - n);
			in->controller->setState(&b);
		}
	}
	return 1;
}

const char* qs_vst3_error(void) { return g_error.c_str(); }

} // extern "C"
