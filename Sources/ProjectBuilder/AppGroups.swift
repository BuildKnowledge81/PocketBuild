import Foundation

/// Lets an app and its extensions share files and settings when someone else signs them.
///
/// A project names the shared folder it wants, such as "group.com.example.app". iOS only allows names that are in the signature,
/// and only the person who wrote the app can sign with that one. So if iOS refuses, this uses a name that the signature does have.
enum AppGroups {
    static func areUsed(in source: String) -> Bool {
        ["forSecurityApplicationGroupIdentifier", "suiteName", "initWithSuiteName", "groupContainer", "ForSecurityApplicationGroupIdentifier"].contains(where: source.contains)
    }

    /// Declares everything it needs, like the code for colors.
    static let source = """
    typedef struct objc_object *id;
    typedef struct objc_selector *SEL;
    typedef struct objc_class *Class;
    typedef struct objc_method *Method;
    typedef void (*Function)(void);
    extern void objc_msgSend(void);
    extern Class objc_getClass(const char *);
    extern SEL sel_registerName(const char *);
    extern Method class_getInstanceMethod(Class, SEL);
    extern Function method_setImplementation(Method, Function);

    #define SEND(result, ...) ((result (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)
    #define CLASS(name) ((id)objc_getClass(name))
    #define S(name) sel_registerName(name)

    static id (*folderFor)(id, SEL, id);
    static id (*settingsFor)(id, SEL, id);

    static id text(const char *c) { return SEND(id, const char *)(CLASS("NSString"), S("stringWithUTF8String:"), c); }

    // The names that the signature allows, from the permission file next to a program.
    static id allowedNames(id folder) {
        id data = SEND(id, id)(CLASS("NSData"), S("dataWithContentsOfFile:"), SEND(id, id)(folder, S("stringByAppendingPathComponent:"), text("embedded.mobileprovision")));
        if (!data) return 0;
        // It's a readable list inside a signature. In this encoding, every byte is a letter.
        id all = SEND(id)(SEND(id, id, unsigned long)(SEND(id)(CLASS("NSString"), S("alloc")), S("initWithData:encoding:"), data, 5), S("autorelease"));
        id parts = SEND(id, id)(all, S("componentsSeparatedByString:"), text("<plist"));
        if (SEND(unsigned long)(parts, S("count")) < 2) return 0;
        id list = SEND(id, id)(SEND(id, unsigned long)(parts, S("objectAtIndex:"), 1), S("componentsSeparatedByString:"), text("</plist>"));
        id whole = SEND(id, id)(SEND(id, id)(text("<plist"), S("stringByAppendingString:"), SEND(id)(list, S("firstObject"))), S("stringByAppendingString:"), text("</plist>"));
        id profile = SEND(id, id, unsigned long, void *, void *)(CLASS("NSPropertyListSerialization"), S("propertyListWithData:options:format:error:"),
            SEND(id, unsigned long)(whole, S("dataUsingEncoding:"), 5), 0, 0, 0);
        if (!profile || !SEND(signed char, id)(profile, S("isKindOfClass:"), CLASS("NSDictionary"))) return 0;
        id names = SEND(id, id)(SEND(id, id)(profile, S("objectForKey:"), text("Entitlements")), S("objectForKey:"), text("com.apple.security.application-groups"));
        return names && SEND(signed char, id)(names, S("isKindOfClass:"), CLASS("NSArray")) ? names : 0;
    }

    // The name to use for one that the project asks for.
    static id usable(id wanted) {
        static id found;
        static int searched;
        id manager = SEND(id)(CLASS("NSFileManager"), S("defaultManager"));
        SEL find = S("containerURLForSecurityApplicationGroupIdentifier:");
        if (!wanted || !SEND(signed char, id)(wanted, S("hasPrefix:"), text("group.")) || folderFor(manager, find, wanted)) return wanted;
        if (!searched) {
            id place = SEND(id)(SEND(id)(CLASS("NSBundle"), S("mainBundle")), S("bundlePath"));
            // Some signing tools only give the app this file, and not the extensions inside it.
            for (int level = 0; level < 3 && !found; level++) {
                id names = allowedNames(place);
                unsigned long count = names ? SEND(unsigned long)(names, S("count")) : 0;
                for (unsigned long i = 0; i < count && !found; i++) {
                    id name = SEND(id, unsigned long)(names, S("objectAtIndex:"), i);
                    if (folderFor(manager, find, name)) found = SEND(id)(name, S("retain"));
                }
                place = SEND(id)(place, S("stringByDeletingLastPathComponent"));
            }
            searched = 1;
        }
        return found ? found : wanted;
    }

    static id folder(id self, SEL cmd, id name) { return folderFor(self, cmd, usable(name)); }
    static id settings(id self, SEL cmd, id name) { return settingsFor(self, cmd, usable(name)); }

    __attribute__((constructor)) static void prepare(void) {
        Method one = class_getInstanceMethod(objc_getClass("NSFileManager"), S("containerURLForSecurityApplicationGroupIdentifier:"));
        Method two = class_getInstanceMethod(objc_getClass("NSUserDefaults"), S("initWithSuiteName:"));
        if (!one || !two) return;
        folderFor = (id (*)(id, SEL, id))method_setImplementation(one, (Function)folder);
        settingsFor = (id (*)(id, SEL, id))method_setImplementation(two, (Function)settings);
    }

    """
}
