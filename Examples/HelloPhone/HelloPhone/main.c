// A tiny iPhone app that needs no Apple SDK to compile: the few system functions it uses are declared here.
// It shows a message read from message.txt, which proves the program, resources and signing all work.

typedef struct objc_object *id;
typedef struct objc_selector *SEL;
typedef struct objc_class *Class;
typedef struct { double x, y, width, height; } Rect;

extern void objc_msgSend(void);
extern Class objc_getClass(const char *);
extern Class objc_allocateClassPair(Class, const char *, unsigned long);
extern void objc_registerClassPair(Class);
extern signed char class_addMethod(Class, SEL, void (*)(void), const char *);
extern SEL sel_registerName(const char *);
extern int UIApplicationMain(int, char **, id, id);

#define SEND(result, ...) ((result (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)
#define CLASS(name) ((id)objc_getClass(name))
#define S(name) sel_registerName(name)

static id window; // Kept for as long as the app runs.

static id text(const char *c) {
    return SEND(id, const char *)(CLASS("NSString"), S("stringWithUTF8String:"), c);
}

static signed char didFinishLaunching(id self, SEL cmd, id app, id options) {
    id screen = SEND(id)(CLASS("UIScreen"), S("mainScreen"));
    Rect bounds = SEND(Rect)(screen, S("bounds"));
    window = SEND(id, Rect)(SEND(id)(CLASS("UIWindow"), S("alloc")), S("initWithFrame:"), bounds);

    id bundle = SEND(id)(CLASS("NSBundle"), S("mainBundle"));
    id path = SEND(id, id, id)(bundle, S("pathForResource:ofType:"), text("message"), text("txt"));
    id message = path ? SEND(id, id, unsigned long, id *)(CLASS("NSString"),
        S("stringWithContentsOfFile:encoding:error:"), path, 4 /* UTF-8 */, 0) : 0;
    if (!message) message = text("The app runs, but message.txt is missing.");

    id label = SEND(id, Rect)(SEND(id)(CLASS("UILabel"), S("alloc")), S("initWithFrame:"), bounds);
    SEND(void, id)(label, S("setText:"), message);
    SEND(void, long)(label, S("setNumberOfLines:"), 0);
    SEND(void, long)(label, S("setTextAlignment:"), 1 /* center */);
    SEND(void, id)(label, S("setFont:"), SEND(id, double)(CLASS("UIFont"), S("boldSystemFontOfSize:"), 28.0));
    SEND(void, id)(label, S("setTextColor:"), SEND(id)(CLASS("UIColor"), S("whiteColor")));
    SEND(void, id)(label, S("setBackgroundColor:"), SEND(id)(CLASS("UIColor"), S("systemIndigoColor")));

    id controller = SEND(id)(SEND(id)(CLASS("UIViewController"), S("alloc")), S("init"));
    SEND(void, id)(controller, S("setView:"), label);
    SEND(void, id)(window, S("setRootViewController:"), controller);
    SEND(void)(window, S("makeKeyAndVisible"));
    return 1;
}

int main(int argc, char **argv) {
    Class delegate = objc_allocateClassPair(objc_getClass("UIResponder"), "AppDelegate", 0);
    class_addMethod(delegate, S("application:didFinishLaunchingWithOptions:"), (void (*)(void))didFinishLaunching, "B@:@@");
    objc_registerClassPair(delegate);
    return UIApplicationMain(argc, argv, 0, text("AppDelegate"));
}
