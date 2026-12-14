// Platforms without editor windows (the Linux test build).
#include "editor.h"

namespace qs {
EditorWindow* openEditorWindow(Steinberg::IPlugView*, const std::string&, std::function<void()>) { return nullptr; }
} // namespace qs
