// The iPhone screen: edit code, build it on this phone, share the IPA.
// System classes are looked up while running, so compiling this needs no Apple SDK.
#include "Engine.h"

#include <cstdlib>
#include <cstring>
#include <dispatch/dispatch.h>
#include <fstream>
#include <pthread.h>
#include <sstream>
#include <sys/stat.h>

typedef struct objc_object *id;
typedef struct objc_selector *SEL;
typedef struct objc_class *Class;
typedef signed char BOOL8;
struct Four { double a, b, c, d; }; // CGRect (x, y, width, height) or UIEdgeInsets (top, left, bottom, right).

extern "C" {
void objc_msgSend(void);
Class objc_getClass(const char *);
Class objc_allocateClassPair(Class, const char *, size_t);
void objc_registerClassPair(Class);
BOOL8 class_addMethod(Class, SEL, void (*)(void), const char *);
SEL sel_registerName(const char *);
int UIApplicationMain(int, char **, id, id);
id NSHomeDirectory(void);
id NSTemporaryDirectory(void);
}

template <typename Result = id, typename... Args>
static Result send(id target, const char *name, Args... args) {
    return reinterpret_cast<Result (*)(id, SEL, Args...)>(objc_msgSend)(target, sel_registerName(name), args...);
}
static id cls(const char *name) { return reinterpret_cast<id>(objc_getClass(name)); }
static id make(const char *name) { return send(send(cls(name), "alloc"), "init"); }
static id text(const std::string &s) { return send(cls("NSString"), "stringWithUTF8String:", s.c_str()); }
static std::string string(id s) {
    const char *c = s ? send<const char *>(s, "UTF8String") : nullptr;
    return c ? c : "";
}
static id color(const char *name) { return send(cls("UIColor"), name); }
static id mono(double size) { return send(cls("UIFont"), "monospacedSystemFontOfSize:weight:", size, 0.0); }

static id window, controller, editor, console, buildButton, shareButton;
static std::string ipa;

/// Runs on the main thread, because only it may touch the screen.
static void onMain(std::function<void()> work) {
    dispatch_async_f(dispatch_get_main_queue(), new std::function<void()>(std::move(work)), [](void *context) {
        auto *work = static_cast<std::function<void()> *>(context);
        (*work)();
        delete work;
    });
}

static void print(const std::string &message) {
    onMain([message] { send<void>(console, "setText:", text(string(send(console, "text")) + message)); });
}

static void *buildThread(void *context) {
    auto *request = static_cast<BuildRequest *>(context);
    bool worked = buildApp(*request, print);
    if (worked) print("\nBuilt on this iPhone. Tap Share IPA, then sign it.\n");
    onMain([worked] {
        send<void>(buildButton, "setEnabled:", BOOL8(1));
        send<void>(shareButton, "setEnabled:", BOOL8(worked));
    });
    delete request;
    return nullptr;
}

static void buildTapped(id, SEL, id) {
    send<BOOL8>(window, "endEditing:", BOOL8(1));
    send<void>(console, "setText:", text(""));
    send<void>(buildButton, "setEnabled:", BOOL8(0));
    send<void>(shareButton, "setEnabled:", BOOL8(0));

    std::string work = string(NSTemporaryDirectory());
    while (work.size() > 1 && work.back() == '/') work.pop_back();
    work += "/build";
    mkdir(work.c_str(), 0700);
    std::string documents = string(NSHomeDirectory()) + "/Documents";
    mkdir(documents.c_str(), 0700);
    ipa = documents + "/MadeOnPhone.ipa";
    std::string bundle = string(send(send(cls("NSBundle"), "mainBundle"), "bundlePath"));

    // The compiler needs more stack than iOS gives background threads.
    pthread_attr_t attributes;
    pthread_attr_init(&attributes);
    pthread_attr_setstacksize(&attributes, 16 << 20);
    pthread_attr_setdetachstate(&attributes, PTHREAD_CREATE_DETACHED);
    pthread_t thread;
    auto *request = new BuildRequest{string(send(editor, "text")), bundle, work, ipa};
    if (pthread_create(&thread, &attributes, buildThread, request) != 0) {
        delete request;
        print("Couldn't start building. Close and reopen the app.\n");
        send<void>(buildButton, "setEnabled:", BOOL8(1));
    }
    pthread_attr_destroy(&attributes);
}

static void shareTapped(id, SEL, id) {
    id url = send(cls("NSURL"), "fileURLWithPath:", text(ipa));
    id items = send(cls("NSArray"), "arrayWithObject:", url);
    id sheet = send(send(cls("UIActivityViewController"), "alloc"), "initWithActivityItems:applicationActivities:", items, id(nullptr));
    send<void>(controller, "presentViewController:animated:completion:", sheet, BOOL8(1), static_cast<void *>(nullptr));
}

static id addButton(id parent, id target, const char *title, const char *action, Four frame, const char *fill) {
    id button = send(cls("UIButton"), "buttonWithType:", long(1));
    send<void>(button, "setTitle:forState:", text(title), 0ul);
    send<void>(button, "setTitleColor:forState:", color("whiteColor"), 0ul);
    send<void>(button, "setTitleColor:forState:", color("lightGrayColor"), 2ul /* disabled */);
    send<void>(send(button, "titleLabel"), "setFont:", send(cls("UIFont"), "boldSystemFontOfSize:", 17.0));
    send<void>(button, "setBackgroundColor:", color(fill));
    send<void>(send(button, "layer"), "setCornerRadius:", 12.0);
    send<void>(button, "setFrame:", frame);
    send<void>(button, "addTarget:action:forControlEvents:", target, sel_registerName(action), 64ul /* touch up inside */);
    send<void>(parent, "addSubview:", button);
    return button;
}

static id addTextView(id parent, Four frame, double size, const std::string &contents) {
    id view = send(send(cls("UITextView"), "alloc"), "initWithFrame:", frame);
    send<void>(view, "setFont:", mono(size));
    send<void>(view, "setText:", text(contents));
    send<void>(view, "setBackgroundColor:", color("secondarySystemBackgroundColor"));
    send<void>(send(view, "layer"), "setCornerRadius:", 12.0);
    send<void>(parent, "addSubview:", view);
    return view;
}

static BOOL8 didFinishLaunching(id self, SEL, id, id) {
    Four screen = send<Four>(send(cls("UIScreen"), "mainScreen"), "bounds");
    window = send(send(cls("UIWindow"), "alloc"), "initWithFrame:", screen);
    controller = make("UIViewController");
    id view = send(controller, "view");
    send<void>(view, "setBackgroundColor:", color("systemBackgroundColor"));
    send<void>(window, "setRootViewController:", controller);
    send<void>(window, "makeKeyAndVisible");

    Four safe = send<Four>(window, "safeAreaInsets");
    double top = safe.a > 20 ? safe.a : 20, bottom = safe.c > 16 ? safe.c : 16;
    double width = screen.c - 32, height = screen.d - top - bottom;

    id title = send(send(cls("UILabel"), "alloc"), "initWithFrame:", Four{16, top, width, 44});
    send<void>(title, "setText:", text("PocketBuild"));
    send<void>(title, "setFont:", send(cls("UIFont"), "boldSystemFontOfSize:", 28.0));
    send<void>(view, "addSubview:", title);

    std::string bundle = string(send(send(cls("NSBundle"), "mainBundle"), "bundlePath"));
    std::stringstream code;
    code << std::ifstream(bundle + "/Template.txt").rdbuf();
    double half = (height - 44 - 74) / 2, y = top + 48;
    editor = addTextView(view, {16, y, width, half}, 12, code.str());
    // Curly quotes and automatic corrections would break code.
    for (const char *setting : {"setSmartQuotesType:", "setSmartDashesType:", "setSmartInsertDeleteType:",
                                "setAutocorrectionType:", "setSpellCheckingType:"})
        send<void>(editor, setting, long(1));
    send<void>(editor, "setAutocapitalizationType:", long(0));
    send<void>(editor, "setKeyboardDismissMode:", long(1));

    y += half + 10;
    double wide = (width - 10) / 2;
    buildButton = addButton(view, self, "Build", "buildTapped:", {16, y, wide, 48}, "systemBlueColor");
    shareButton = addButton(view, self, "Share IPA", "shareTapped:", {26 + wide, y, wide, 48}, "systemGreenColor");
    send<void>(shareButton, "setEnabled:", BOOL8(0));

    console = addTextView(view, {16, y + 58, width, half - 4}, 12, "Tap Build. It works in airplane mode.\n");
    send<void>(console, "setEditable:", BOOL8(0));
    return 1;
}

// LLVM refers to this variable, which iPhones may not provide.
extern "C" char ***_NSGetEnviron(void);
extern "C" { char **environ; }

int main(int argc, char **argv) {
    environ = *_NSGetEnviron();
    Class delegate = objc_allocateClassPair(objc_getClass("UIResponder"), "AppDelegate", 0);
    auto add = [&](const char *name, auto *function, const char *types) {
        class_addMethod(delegate, sel_registerName(name), reinterpret_cast<void (*)(void)>(function), types);
    };
    add("application:didFinishLaunchingWithOptions:", didFinishLaunching, "B@:@@");
    add("buildTapped:", buildTapped, "v@:@");
    add("shareTapped:", shareTapped, "v@:@");
    objc_registerClassPair(delegate);
    return UIApplicationMain(argc, argv, nullptr, text("AppDelegate"));
}
