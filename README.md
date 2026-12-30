# PocketBuild

Build Xcode projects into IPAs on an iPhone, without a Mac.

- `App`: the iPhone app. Import a project from a zip, a folder or GitHub, edit files, build, and share the IPA.
- `Sources/ProjectImporter`: reads Xcode projects, converts asset catalogs and packages IPAs.
- `Sources/ProjectBuilder`: compiles and links an imported project.
- `Engine`: the Swift compiler, Clang and LLD as an iPhone library (`build.sh`), and the files describing Swift's standard library (`build-stdlib.sh`). `MiniSDK` describes the few system functions the examples use.
- `Engine/MacroServer`, `MacroLinker` and `MacroKit`: how the phone makes the macros of packages and runs them as WebAssembly. The finished libraries are in `App/Compiler`, so a PocketBuild that builds PocketBuild adds them.
- `SwiftCompiler`: builds the Swift compiler for iPhone. Takes hours, so its result is reused.

It builds iPhone apps written in Swift, Objective-C, C and C++, with storyboards, asset catalogs, Core Data and Core ML
models, widgets and other extensions, Swift packages and CocoaPods. It can also build itself. Not supported: watch apps,
App Clips, React Native, Expo, Flutter, and packages with their own macros that PocketBuild doesn't include.

Most projects need Apple's iPhone SDK, which you import from your own copy of Xcode. It isn't in this repository. The IPA has
to be signed before it can be installed.

Try the importer:

    swift run pocketbuild MyProject.zip
    swift run pocketbuild --json MyProject.zip

Package a compiled program into an unsigned IPA:

    swift run pocketbuild package MyProject.zip CompiledProgram MyApp.ipa

`Examples/HelloPhone/build.sh` makes a small test app without a Mac or Apple's SDK.

The importer reads projects but never runs anything inside them. "Might build" means it found no known
blocker. It hasn't compiled the code.
