// The few system functions this test needs, so that it can be compiled without Apple's SDK.
typedef struct objc_object *id;
typedef struct objc_selector *SEL;
typedef struct objc_class *Class;
typedef struct { double x, y, width, height; } Rect;
typedef void (*Method)(void);

extern void objc_msgSend(void);
extern Class objc_getClass(const char *);
extern Class objc_allocateClassPair(Class, const char *, unsigned long);
extern void objc_registerClassPair(Class);
extern signed char class_addMethod(Class, SEL, Method, const char *);
extern SEL sel_registerName(const char *);

#define SEND(result, ...) ((result (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)
#define CLASS(name) ((id)objc_getClass(name))
#define S(name) sel_registerName(name)
#define FORMAT(...) ((id (*)(id, SEL, id, ...))objc_msgSend)(CLASS("NSString"), S("stringWithFormat:"), __VA_ARGS__)

static inline id text(const char *c) { return SEND(id, const char *)(CLASS("NSString"), S("stringWithUTF8String:"), c); }
static inline signed char same(id a, id b) { return a && b && SEND(signed char, id)(a, S("isEqualToString:"), b); }

/// What the signing service allowed the program in this folder to do, or nil if it added no permission file.
static inline id permissions(id folder) {
    id data = SEND(id, id)(CLASS("NSData"), S("dataWithContentsOfFile:"), SEND(id, id)(folder, S("stringByAppendingPathComponent:"), text("embedded.mobileprovision")));
    if (!data) return 0;
    // The file is a readable list inside a signature. Every byte is one letter in this encoding.
    id all = SEND(id, id, unsigned long)(SEND(id)(CLASS("NSString"), S("alloc")), S("initWithData:encoding:"), data, 5 /* Latin 1 */);
    id parts = SEND(id, id)(all, S("componentsSeparatedByString:"), text("<plist"));
    if (SEND(unsigned long)(parts, S("count")) < 2) return 0;
    id list = SEND(id, unsigned long)(SEND(id, id)(SEND(id, unsigned long)(parts, S("objectAtIndex:"), 1), S("componentsSeparatedByString:"), text("</plist>")), S("objectAtIndex:"), 0);
    id bytes = SEND(id, unsigned long)(FORMAT(text("<plist%@</plist>"), list), S("dataUsingEncoding:"), 5);
    id profile = SEND(id, id, unsigned long, void *, void *)(CLASS("NSPropertyListSerialization"), S("propertyListWithData:options:format:error:"), bytes, 0, 0, 0);
    return SEND(id, id)(profile, S("objectForKey:"), text("Entitlements"));
}

/// The folder that this program shares with the other one, or nil if the signature doesn't allow one.
static inline id sharedFolder(void) {
    id allowed = permissions(SEND(id)(SEND(id)(CLASS("NSBundle"), S("mainBundle")), S("bundlePath")));
    id groups = SEND(id, id)(allowed, S("objectForKey:"), text("com.apple.security.application-groups"));
    if (!groups || !SEND(signed char, Class)(groups, S("isKindOfClass:"), objc_getClass("NSArray"))) return 0;
    id group = SEND(id)(groups, S("firstObject"));
    if (!group) return 0;
    id address = SEND(id, id)(SEND(id)(CLASS("NSFileManager"), S("defaultManager")), S("containerURLForSecurityApplicationGroupIdentifier:"), group);
    return SEND(id)(address, S("path"));
}

static inline id label(id message, const char *color, Rect frame, double size) {
    id label = SEND(id, Rect)(SEND(id)(CLASS("UILabel"), S("alloc")), S("initWithFrame:"), frame);
    SEND(void, id)(label, S("setText:"), message);
    SEND(void, long)(label, S("setNumberOfLines:"), 0);
    SEND(void, signed char)(label, S("setAdjustsFontSizeToFitWidth:"), 1);
    SEND(void, id)(label, S("setFont:"), SEND(id, double)(CLASS("UIFont"), S("boldSystemFontOfSize:"), size));
    SEND(void, id)(label, S("setTextColor:"), SEND(id)(CLASS("UIColor"), S(color)));
    return label;
}

static inline id button(const char *title, id target, const char *action, Rect frame) {
    id button = SEND(id, long)(CLASS("UIButton"), S("buttonWithType:"), 1 /* system */);
    SEND(void, Rect)(button, S("setFrame:"), frame);
    SEND(void, id, unsigned long)(button, S("setTitle:forState:"), text(title), 0);
    SEND(void, id)(SEND(id)(button, S("titleLabel")), S("setFont:"), SEND(id, double)(CLASS("UIFont"), S("boldSystemFontOfSize:"), 24.0));
    SEND(void, id, unsigned long)(button, S("setTitleColor:forState:"), SEND(id)(CLASS("UIColor"), S("whiteColor")), 0);
    SEND(void, id)(button, S("setBackgroundColor:"), SEND(id)(CLASS("UIColor"), S("systemBlueColor")));
    SEND(void, id, SEL, unsigned long)(button, S("addTarget:action:forControlEvents:"), target, S(action), 1 << 6 /* tap */);
    return button;
}
