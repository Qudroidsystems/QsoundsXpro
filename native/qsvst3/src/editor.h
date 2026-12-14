#pragma once
// Opening a plug-in's editor (IPlugView) in a window of its own, per platform.
#include "pluginterfaces/gui/iplugview.h"
#include <functional>
#include <string>

namespace qs {

class EditorWindow {
public:
	virtual ~EditorWindow() = default;
	virtual void close() = 0;
};

/// Creates a window for [view] and attaches it. [onClosed] runs when the user closes it.
/// Returns nullptr when the platform cannot show this view.
EditorWindow* openEditorWindow(Steinberg::IPlugView* view, const std::string& title, std::function<void()> onClosed);

} // namespace qs
