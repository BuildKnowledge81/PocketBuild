<p align="center"><img src="Docs/icon.png" width="128" alt="PocketBuild's icon: a hammer on a blueprint"></p>
<h1 align="center">PocketBuild</h1>
<p align="center">Build iPhone and Apple TV apps from Xcode projects, right on your iPhone. No Mac or cloud service does the building.</p>

You give PocketBuild an Xcode project, and it gives you an IPA. The compiler runs inside the app, so your code never leaves
your phone. It can even build its own updates.

## How it works

1. **Import** a project from a GitHub link, a zip or a folder.
2. **Download packages**, if the project uses any. PocketBuild finds and fetches them for you.
3. **Tap Build.** It reads the Xcode project, compiles the code with Swift and Clang, and puts the app together.
4. **Share the IPA** with the signing service you use, and install it.

After a project is imported and its packages are downloaded, building works offline. The next build only compiles what changed.

## What it can do

- Apps for **iPhone and Apple TV** in Swift, Objective-C, C and C++, with SwiftUI or UIKit
- Swift packages, CocoaPods and ready-made libraries
- Swift macros, including ones that come with packages
- Widgets and other extensions
- Storyboards, asset catalogs, app icons (also Apple TV's layered ones), translations, Core Data, SwiftData and Core ML models
- Public and private projects from GitHub, with updates
- A queue that builds several apps one after another
- Build in the background, and keep your latest IPAs and logs

## What it can't do

- Apps for Apple Watch or Mac, and App Clips
- React Native, Expo and Flutter projects
- **Run build scripts.** iOS doesn't allow it, so PocketBuild skips them and tells you
- **Sign or install apps.** You need your own signing service or certificate for that
- Run apps in a simulator, show live previews or upload to the App Store

Not every project builds. Before you start, PocketBuild lists what it found that could get in the way.

## What you need

- An iPhone with iOS 17 or later. Large projects need a lot of memory; it's tested on an iPhone 16 Pro
- **Apple's SDK**, from your own copy of Xcode. You need a Mac for this once, and the FAQ in Settings explains how. Apple doesn't allow
  sharing it, so it isn't in this repository
- A way to sign and install IPAs

There's no ready-made download here yet.

## Try the examples

The [Examples](Examples) folder has small projects that each test something. To try one, download this repository as a zip,
then zip that example's folder and import it.

| Example | What it tests |
|---|---|
| HelloSwift, HelloPhone | The smallest apps, in Swift and C. They work without Apple's SDK |
| HelloTV, TVCheck, TVIcon | Apple TV apps, the remote, video and layered icons |
| PackageCheck, PodsApp, FrameworkApp | Swift packages, CocoaPods and an app's own frameworks |
| MacroMaker, MacroPackages | Macros |
| StoryboardApp, ImageApp, LanguagesApp | Storyboards, pictures and colors, translations |
| DataApp, SwiftDataApp, ModelApp | Core Data, SwiftData and Core ML |
| WidgetApp, IntentsApp, TipsApp | Widgets, Shortcuts and TipKit |

## What's in this repository

| Folder | What it is |
|---|---|
| `App` | The iPhone app |
| `Sources/ProjectImporter` | Reads Xcode projects and packages, and makes the IPA |
| `Sources/Importer…` | The parts of the importer that rarely change, so PocketBuild doesn't have to compile them again: storyboards, data models, pictures, and scripts |
| `Sources/ProjectBuilder` | Compiles and links a project |
| `Sources/pocketbuild` | A command-line tool that checks a project: `swift run pocketbuild MyProject.zip` |
| `Engine` | Turns Swift, Clang and LLD into libraries that run inside an iPhone app, and makes macros work there |
| `SwiftCompiler` | Builds the Swift compiler for iPhone, which takes hours |
| `Tests` | The automatic tests: `swift test` |

## Made with AI

PocketBuild was created by AI. [Claude](https://claude.com/claude-code) wrote the code, the tests and this page. A person came up with
the idea, decides what goes in, and tests it on a real iPhone and Apple TV.

## Thanks

PocketBuild is built on [Swift](https://github.com/swiftlang/swift), [LLVM](https://github.com/swiftlang/llvm-project) and
[swift-syntax](https://github.com/swiftlang/swift-syntax), which use the Apache 2.0 license, and [wasm3](https://github.com/wasm3/wasm3).
[Licenses.txt](Engine/Macros/Licenses.txt) has the licenses of the other code it includes. PocketBuild isn't made or approved by Apple.
