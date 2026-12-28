"""Helps build-stdlib.sh: works out the compiler arguments, and lists what the iPhone's Swift library contains."""
import json, os, re, shlex, subprocess, sys


def arguments(source, output, minimum):
    core = source + "/stdlib/public/core/"
    cmake = open(core + "CMakeLists.txt").read()
    names = re.findall(r'^\s+(?:EMBEDDED|NORMAL) ("[^"]+"|\S+)', cmake, re.M)
    files = []
    os.makedirs(output + "/generated", exist_ok=True)
    for name in dict.fromkeys(names + ["SIMDVector.swift", "ObjectIdentifier+DebugDescription.swift"]):
        if name.startswith('"'):
            continue
        path = core + name
        if name.endswith(".gyb"):
            made = f"{output}/generated/{os.path.basename(name)[:-4]}"
            subprocess.run([sys.executable, source + "/utils/gyb", "-DCMAKE_SIZEOF_VOID_P=8", "--line-directive=", "-o", made, path], check=True)
            path = made
        files.append(path)

    number = lambda text: tuple(map(int, text.split(".")))
    flags = []
    for line in open(source + "/utils/availability-macros.def"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        flags += ["-define-availability", line]
        if line.startswith("SwiftStdlib "):
            # As in AddSwiftStdlib.cmake: the same, but never newer than the oldest iOS being built for.
            name, systems = line.split(":", 1)
            version = re.search(r"(?:iOS|anyAppleOS) ([\d.]+)", systems)[1]
            if version != "9999" and number(version) > number(minimum):
                systems = "iOS " + minimum
            flags += ["-define-availability", name.replace("SwiftStdlib", "StdlibDeploymentTarget") + ":" + systems]
    features = re.findall(r'"-enable-experimental-feature" "(\w+)"', cmake)
    # These come from SwiftSource.cmake.
    features += ["NonescapableTypes", "LifetimeDependence", "InoutLifetimeDependence", "LifetimeDependenceMutableAccessors"]
    for feature in features:
        flags += ["-enable-experimental-feature", feature]
    for name, words in (("files", files), ("flags", flags)):
        open(f"{output}/{name}.rsp", "w").write("\n".join(map(shlex.quote, words)))
    print(len(files), "files")


def stub(source, made, output):
    """The compiler lists what's written in Swift. This adds the parts of the library that are written in C++."""
    data = json.load(open(made))
    names = set()
    runtime = open(source + "/include/swift/Runtime/RuntimeFunctions.def").read()
    # FUNCTION(Id, Module, name, ...
    for module, name in re.findall(r"^FUNCTION\w*\(\s*\w+,\s*(\w+),\s*(\w+)", runtime, re.M):
        if module == "Swift":
            names.add("_" + name)
    shims = source + "/stdlib/public/SwiftShims/swift/shims/"
    for header in os.listdir(shims):
        if header.startswith("_"):
            continue
        text = re.sub(r"//.*|/\*.*?\*/", "", open(shims + header).read())
        names.update("_" + n for n in re.findall(r"\b(_?swift_\w+)\s*\(", text))
        names.update("_" + n for n in re.findall(r"\b(_swift(?:Empty|_)\w+)\s*;", text))
    names.update(["_swift_Builtin_float", "_swift_unownedRelease", "_swift_unownedRetain", "_swift_unownedRetainStrong", "_swift_willThrowTypedImpl"])
    # Metadata for built-in types: integers, pointers, Any, AnyObject, () and simple functions.
    types = ["Bi%d_" % bits for bits in (1, 8, 16, 32, 64, 128, 256, 512)] + ["Bw", "Bo", "BO", "Bb", "Bp", "BB", "yt", "yp", "yXl", "yyc"]
    names.update("_$s" + t + suffix for t in types for suffix in ("N", "WV"))
    known = set()
    for part in data["main_library"]["exported_symbols"]:
        for group in part.values():
            if isinstance(group, dict) and "global" in group:
                # Swift marks some names as having moved between libraries. That only matters for iOS older than 26.
                group["global"] = [n for n in group["global"] if not n.startswith("$ld$")]
                known.update(group["global"])
    data["main_library"]["exported_symbols"].append({"text": {"global": sorted(names - known)}})
    json.dump(data, open(output, "w"), separators=(",", ":"))
    print(len(known), "Swift names,", len(names - known), "others")


globals()[sys.argv[1]](*sys.argv[2:])
