// Plug-in editor windows on Windows: each editor gets a window and a message loop on a thread of
// its own, so it never waits on the app and the app never waits on it.
#include "editor.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <atomic>
#include <string>
#include <thread>

using namespace Steinberg;

namespace qs {
namespace {

const wchar_t* kClass = L"QsoundsPluginEditor";

std::wstring widen(const std::string& s)
{
	if (s.empty()) return {};
	int n = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
	std::wstring w(n, L'\0');
	MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), w.data(), n);
	return w;
}

class WinEditor : public EditorWindow {
public:
	WinEditor(IPlugView* v, std::string t, std::function<void()> done) : view(v), title(std::move(t)), onClosed(std::move(done))
	{
		thread = std::thread([this] { run(); });
	}

	~WinEditor() override
	{
		if (thread.joinable()) thread.join();
	}

	void close() override
	{
		HWND h = hwnd.load();
		if (h) PostMessageW(h, WM_CLOSE, 0, 0);
		if (thread.joinable() && thread.get_id() != std::this_thread::get_id()) thread.detach(); // the thread cleans up itself
	}

private:
	static LRESULT CALLBACK proc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
	{
		auto* self = reinterpret_cast<WinEditor*>(GetWindowLongPtrW(h, GWLP_USERDATA));
		switch (msg) {
			case WM_CLOSE:
				DestroyWindow(h);
				return 0;
			case WM_DESTROY:
				PostQuitMessage(0);
				return 0;
			case WM_SIZE:
				if (self && self->view) {
					ViewRect r(0, 0, LOWORD(lp), HIWORD(lp));
					self->view->onSize(&r);
				}
				return 0;
		}
		return DefWindowProcW(h, msg, wp, lp);
	}

	void run()
	{
		static std::atomic<bool> registered {false};
		HINSTANCE inst = GetModuleHandleW(nullptr);
		if (!registered.exchange(true)) {
			WNDCLASSEXW wc {sizeof(wc)};
			wc.lpfnWndProc = proc;
			wc.hInstance = inst;
			wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
			wc.hbrBackground = reinterpret_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
			wc.lpszClassName = kClass;
			RegisterClassExW(&wc);
		}
		ViewRect size {0, 0, 800, 500};
		view->getSize(&size);
		RECT rc {0, 0, size.getWidth(), size.getHeight()};
		const DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | (view->canResize() == kResultTrue ? (WS_THICKFRAME | WS_MAXIMIZEBOX) : 0);
		AdjustWindowRectEx(&rc, style, FALSE, 0);
		HWND h = CreateWindowExW(0, kClass, widen(title).c_str(), style, CW_USEDEFAULT, CW_USEDEFAULT, rc.right - rc.left, rc.bottom - rc.top, nullptr, nullptr, inst, nullptr);
		if (!h) {
			finish();
			return;
		}
		SetWindowLongPtrW(h, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
		hwnd.store(h);
		view->attached(h, kPlatformTypeHWND);
		ShowWindow(h, SW_SHOW);
		MSG msg;
		while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
			TranslateMessage(&msg);
			DispatchMessageW(&msg);
		}
		hwnd.store(nullptr);
		finish();
	}

	void finish()
	{
		if (view) {
			view->removed();
			view->release();
			view = nullptr;
		}
		if (onClosed) onClosed();
	}

	IPlugView* view;
	std::string title;
	std::function<void()> onClosed;
	std::atomic<HWND> hwnd {nullptr};
	std::thread thread;
};

} // namespace

EditorWindow* openEditorWindow(IPlugView* view, const std::string& title, std::function<void()> onClosed)
{
	if (!view || view->isPlatformTypeSupported(kPlatformTypeHWND) != kResultTrue) return nullptr;
	return new WinEditor(view, title, std::move(onClosed));
}

} // namespace qs
