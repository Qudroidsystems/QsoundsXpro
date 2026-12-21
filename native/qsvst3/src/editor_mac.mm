// Plug-in editor windows on macOS: an NSWindow per editor, on the main thread (Cocoa's rule).
#include "editor.h"

#import <Cocoa/Cocoa.h>

using namespace Steinberg;

@interface QsEditorDelegate : NSObject <NSWindowDelegate>
@property(nonatomic, assign) IPlugView* view;
@property(nonatomic, copy) void (^onClose)(void);
@end

@implementation QsEditorDelegate
- (void)windowWillClose:(NSNotification*)note
{
	if (self.view) {
		self.view->removed();
		self.view->release();
		self.view = nullptr;
	}
	if (self.onClose) self.onClose();
}
- (void)windowDidResize:(NSNotification*)note
{
	NSWindow* w = note.object;
	if (self.view) {
		NSRect r = w.contentView.bounds;
		ViewRect vr(0, 0, (int32)r.size.width, (int32)r.size.height);
		self.view->onSize(&vr);
	}
}
@end

namespace qs {
namespace {

class MacEditor : public EditorWindow {
public:
	MacEditor(IPlugView* view, const std::string& title, std::function<void()> onClosed)
	{
		NSString* t = [NSString stringWithUTF8String:title.c_str()];
		auto done = std::move(onClosed);
		void (^open)(void) = ^{
			ViewRect size {0, 0, 800, 500};
			view->getSize(&size);
			NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable;
			if (view->canResize() == kResultTrue) style |= NSWindowStyleMaskResizable;
			NSWindow* w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.getWidth(), size.getHeight())
			                                          styleMask:style
			                                            backing:NSBackingStoreBuffered
			                                              defer:NO];
			w.title = t;
			w.releasedWhenClosed = NO;
			QsEditorDelegate* d = [QsEditorDelegate new];
			d.view = view;
			auto cb = done;
			d.onClose = ^{
				if (cb) cb();
			};
			w.delegate = d;
			delegate = d; // keep it alive
			window = w;
			view->attached((__bridge void*)w.contentView, kPlatformTypeNSView);
			[w center];
			[w makeKeyAndOrderFront:nil];
		};
		if ([NSThread isMainThread])
			open();
		else
			dispatch_async(dispatch_get_main_queue(), open);
	}

	void close() override
	{
		// At once where possible: the plug-in may be unloaded right after.
		if ([NSThread isMainThread])
			[window close];
		else
			dispatch_async(dispatch_get_main_queue(), ^{
				[window close];
			});
	}

private:
	NSWindow* window = nil;
	QsEditorDelegate* delegate = nil;
};

} // namespace

EditorWindow* openEditorWindow(IPlugView* view, const std::string& title, std::function<void()> onClosed)
{
	if (!view || view->isPlatformTypeSupported(kPlatformTypeNSView) != kResultTrue) return nullptr;
	return new MacEditor(view, title, std::move(onClosed));
}

} // namespace qs
