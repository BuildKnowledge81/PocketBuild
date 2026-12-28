# PocketBuild

Build Xcode projects into IPAs on an iPhone, without a Mac.

- `App`: the iPhone app. Import a project zip, edit files, build, and share the IPA.
- `Sources/ProjectImporter`: reads Xcode projects, converts asset catalogs and packages IPAs.
- `Sources/ProjectBuilder`: compiles and links an imported project.
- `Engine`: the Swift compiler, Clang and LLD as an iPhone library (`build.sh`), and the files describing Swift's standard library (`build-stdlib.sh`). `MiniSDK` describes the few system functions the examples use.
- `SwiftCompiler`: builds the Swift compiler for iPhone. Takes hours, so its result is reused.

So far the app can only build plain C projects. The IPA has to be signed before it can be installed.

Try the importer:

    swift run pocketbuild MyProject.zip
    swift run pocketbuild --json MyProject.zip

Package a compiled program into an unsigned IPA:

    swift run pocketbuild package MyProject.zip CompiledProgram MyApp.ipa

`Examples/HelloPhone/build.sh` makes a small test app without a Mac or Apple's SDK.

The importer reads projects but never runs anything inside them. "Might build" means it found no known
blocker. It hasn't compiled the code.
