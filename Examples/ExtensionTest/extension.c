// The small app inside the app: it shows up in the share sheet as "Extension Test".
#include "shared.h"

static void loaded(id self, SEL cmd) {
    id shared = sharedFolder();
    id note = shared ? SEND(id, id, unsigned long, void *)(CLASS("NSString"), S("stringWithContentsOfFile:encoding:error:"),
        SEND(id, id)(shared, S("stringByAppendingPathComponent:"), text("hello.txt")), 4, 0) : 0;
    id view = SEND(id)(self, S("view"));
    SEND(void, id)(view, S("setBackgroundColor:"), SEND(id)(CLASS("UIColor"), S("systemGreenColor")));
    id message = FORMAT(text("✅  The extension runs!\n\n%@"), text(note ? "✅  It can read what the app wrote." : "❌  It can't read what the app wrote."));
    SEND(void, id)(view, S("addSubview:"), label(message, "blackColor", (Rect){24, 60, 330, 200}, 24));
    SEND(void, id)(view, S("addSubview:"), button("Done", self, "finish:", (Rect){24, 290, 330, 60}));
}

static void finish(id self, SEL cmd, id sender) {
    SEND(void, id, id)(SEND(id)(self, S("extensionContext")), S("completeRequestReturningItems:completionHandler:"), SEND(id)(CLASS("NSArray"), S("array")), 0);
}

// iOS looks for this class by name (in Info.plist) as soon as the extension starts.
__attribute__((constructor)) static void prepare(void) {
    Class screen = objc_allocateClassPair(objc_getClass("UIViewController"), "ShareScreen", 0);
    class_addMethod(screen, S("viewDidLoad"), (Method)loaded, "v@:");
    class_addMethod(screen, S("finish:"), (Method)finish, "v@:@");
    objc_registerClassPair(screen);
}
