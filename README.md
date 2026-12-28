# PocketBuild

Build Xcode projects into IPAs on an iPhone, without a Mac.

1. **Importer (done):** read a project zip, list what the build needs, and flag what can't be built on a phone.
2. **Packager (done):** turn compiled output into an unsigned `.ipa`.
3. **App:** import, build log and export screens, with the Swift compiler inside.
4. **More projects:** asset catalogs, Swift packages and macros.

Try the importer:

    swift run pocketbuild MyProject.zip
    swift run pocketbuild --json MyProject.zip

Package a compiled program into an unsigned IPA:

    swift run pocketbuild package MyProject.zip CompiledProgram MyApp.ipa

`Examples/HelloPhone/build.sh` makes a small test app without a Mac or Apple's SDK.

The importer reads projects but never runs anything inside them. "Might build" means it found no known
blocker. It hasn't compiled the code.
