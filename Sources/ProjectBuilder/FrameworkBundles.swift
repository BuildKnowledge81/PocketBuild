import Foundation

/// Lets code find a project's own frameworks by their names, such as "com.example.kit".
///
/// They're part of the app's program, so iOS doesn't know them. Their files are in the app's own folder, so that's what this answers.
enum FrameworkBundles {
    /// - Returns: nil if there's nothing to look for.
    static func source(for names: [String]) -> String? {
        let usable = Set(names.filter { !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0)) } }).sorted()
        guard !usable.isEmpty else { return nil }
        return """
        typedef struct objc_object *id;
        typedef struct objc_selector *SEL;
        typedef struct objc_class *Class;
        typedef struct objc_method *Method;
        typedef void (*Function)(void);
        extern Class objc_getClass(const char *);
        extern SEL sel_registerName(const char *);
        extern void objc_msgSend(void);
        extern Method class_getClassMethod(Class, SEL);
        extern Function method_setImplementation(Method, Function);
        extern int strcmp(const char *, const char *);

        static const char *const names[] = {\(usable.map { "\"\($0)\"" }.joined(separator: ", "))};
        static id (*find)(id, SEL, id);

        static id bundle(id self, SEL cmd, id name) {
            id found = find(self, cmd, name);
            if (found || !name) return found;
            const char *wanted = ((const char *(*)(id, SEL))objc_msgSend)(name, sel_registerName("UTF8String"));
            for (unsigned long i = 0; wanted && i < sizeof(names) / sizeof(names[0]); i++) {
                if (!strcmp(wanted, names[i])) return ((id (*)(id, SEL))objc_msgSend)((id)objc_getClass("NSBundle"), sel_registerName("mainBundle"));
            }
            return 0;
        }

        __attribute__((constructor)) static void prepare(void) {
            Method method = class_getClassMethod(objc_getClass("NSBundle"), sel_registerName("bundleWithIdentifier:"));
            if (method) find = (id (*)(id, SEL, id))method_setImplementation(method, (Function)bundle);
        }

        """
    }
}
