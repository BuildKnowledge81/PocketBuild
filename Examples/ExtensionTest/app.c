// Shows how the signing service treated the extension inside this app, and has a button to try it.
#include "shared.h"
extern int UIApplicationMain(int, char **, id, id);

static id window; // Kept for as long as the app runs.

static id mark(signed char good, const char *what) { return FORMAT(text("%@  %@\n\n"), text(good ? "✅" : "❌"), text(what)); }

static id report(void) {
    id bundle = SEND(id)(CLASS("NSBundle"), S("mainBundle"));
    id folder = SEND(id, id)(SEND(id)(bundle, S("builtInPlugInsPath")), S("stringByAppendingPathComponent:"), text("ShareTest.appex"));
    id extension = SEND(id, id)(CLASS("NSBundle"), S("bundleWithPath:"), folder);
    id name = SEND(id)(bundle, S("bundleIdentifier")), inner = SEND(id)(extension, S("bundleIdentifier"));
    id mine = permissions(SEND(id)(bundle, S("bundlePath"))), its = permissions(folder);
    id key = text("application-identifier"), mineName = SEND(id, id)(mine, S("objectForKey:"), key), itsName = SEND(id, id)(its, S("objectForKey:"), key);
    signed char named = inner && SEND(signed char, id)(inner, S("hasPrefix:"), FORMAT(text("%@."), name));
    // A name like "TEAM.*" fits every app of that team.
    signed char fits = inner && itsName && (SEND(signed char, id)(itsName, S("hasSuffix:"), text("*")) || SEND(signed char, id)(itsName, S("hasSuffix:"), FORMAT(text(".%@"), inner)));

    id shared = sharedFolder();
    signed char wrote = shared && SEND(signed char, id, signed char, unsigned long, void *)(text("Hello from the app"), S("writeToFile:atomically:encoding:error:"),
        SEND(id, id)(shared, S("stringByAppendingPathComponent:"), text("hello.txt")), 1, 4, 0);

    id result = SEND(id)(CLASS("NSMutableString"), S("string"));
    SEND(void, id)(result, S("appendString:"), text("Extension test\n\n"));
    SEND(void, id)(result, S("appendString:"), mark(extension != 0, "Extension is still in the app"));
    SEND(void, id)(result, S("appendString:"), mark(named, "Its name belongs to this app"));
    SEND(void, id)(result, S("appendString:"), mark(mine != 0, "App has a permission file"));
    SEND(void, id)(result, S("appendString:"), mark(its != 0, "Extension has one too"));
    SEND(void, id)(result, S("appendString:"), mark(fits, "It's the right one"));
    SEND(void, id)(result, S("appendString:"), mark(wrote, "Shared storage"));
    SEND(void, id)(result, S("appendString:"), text(same(mineName, itsName) ? "Both use the same permission file." : "They use different permission files."));
    return result;
}

static void share(id self, SEL cmd, id sender) {
    id items = SEND(id, id)(CLASS("NSArray"), S("arrayWithObject:"), text("Hello from the extension test"));
    id sheet = SEND(id, id, id)(SEND(id)(CLASS("UIActivityViewController"), S("alloc")), S("initWithActivityItems:applicationActivities:"), items, 0);
    SEND(void, id, signed char, id)(SEND(id)(window, S("rootViewController")), S("presentViewController:animated:completion:"), sheet, 1, 0);
}

static signed char didFinishLaunching(id self, SEL cmd, id app, id options) {
    Rect bounds = SEND(Rect)(SEND(id)(CLASS("UIScreen"), S("mainScreen")), S("bounds"));
    window = SEND(id, Rect)(SEND(id)(CLASS("UIWindow"), S("alloc")), S("initWithFrame:"), bounds);
    id controller = SEND(id)(SEND(id)(CLASS("UIViewController"), S("alloc")), S("init")), view = SEND(id)(controller, S("view"));
    SEND(void, id)(view, S("setBackgroundColor:"), SEND(id)(CLASS("UIColor"), S("systemIndigoColor")));
    double width = bounds.width - 48;
    SEND(void, id)(view, S("addSubview:"), label(report(), "whiteColor", (Rect){24, 70, width, bounds.height - 230}, 20));
    SEND(void, id)(view, S("addSubview:"), button("Try the extension", self, "share:", (Rect){24, bounds.height - 130, width, 60}));
    SEND(void, id)(window, S("setRootViewController:"), controller);
    SEND(void)(window, S("makeKeyAndVisible"));
    return 1;
}

int main(int argc, char **argv) {
    Class delegate = objc_allocateClassPair(objc_getClass("UIResponder"), "AppDelegate", 0);
    class_addMethod(delegate, S("application:didFinishLaunchingWithOptions:"), (Method)didFinishLaunching, "B@:@@");
    class_addMethod(delegate, S("share:"), (Method)share, "v@:@");
    objc_registerClassPair(delegate);
    return UIApplicationMain(argc, argv, 0, text("AppDelegate"));
}
