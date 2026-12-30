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
- Projects that only have a `project.yml`, which [XcodeGen](https://github.com/yonaskolb/XcodeGen) makes an Xcode project from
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

### The projects it was tested with

PocketBuild wouldn't have come this far without people who share their apps. Building real projects is how most of its bugs were found.
These were built on a real iPhone:

| Project | What it helped with |
|---|---|
| [Fluid Interfaces](https://github.com/nathangitter/fluid-interfaces) by Nathan Gitter | Projects for old versions of iOS |
| [Food Truck](https://github.com/apple/sample-food-truck) by Apple | Pictures and colors inside packages, widgets and charts |
| [MovieSwiftUI](https://github.com/Dimillian/MovieSwiftUI) by Dimillian | Older SwiftUI apps and their previews |
| [Clean Architecture for SwiftUI](https://github.com/nalexn/clean-architecture-swiftui) by nalexn | SwiftData |
| [SyncUps](https://github.com/pointfreeco/syncups) by Point-Free | Macros, and package versions that fit together |
| [Feeds4U](https://github.com/EvgenyKarkan/Feeds4U) by Evgeny Karkan | Making the macros of packages on the phone |
| [KeePassium](https://github.com/keepassium/KeePassium) by KeePassium Labs | A large app with parts in several Xcode projects |
| [Diffuse](https://github.com/hoangsonww/Diffuse-Native-Apps) by hoangsonww | The first app with only a `project.yml` |
| [Swiftmazing](https://github.com/HelioMesquita/Swiftmazing) by Hélio Mesquita | Packages with translations, and apps with their own `Text` |
| [AppleTVApp](https://github.com/halilozel1903/AppleTVApp) by halilozel1903 | The first Apple TV app by someone else |
| [V2exOS](https://github.com/isaced/V2exOS) by isaced | Packages and layered icons on Apple TV |
| [Cronica](https://github.com/eggerco/cronica) by eggerco | A large Apple TV app, and ready-made libraries |
| [Corner](https://github.com/oguzhankayan/DVDLogoBounce) by oguzhankayan | An Apple TV app with only a `project.yml` |

<details>
<summary>74 more projects that were used to check how PocketBuild reads Xcode projects</summary>

They weren't all built, and being listed doesn't mean that they build.

[Aerial](https://github.com/johncoates/Aerial) ·
[AFNetworking](https://github.com/AFNetworking/AFNetworking) ·
[Alamofire](https://github.com/Alamofire/Alamofire) ·
[AltStore](https://github.com/altstoreio/AltStore) ·
[AppleTVPopularMovies](https://github.com/halilozel1903/AppleTVPopularMovies) ·
[Bark](https://github.com/Finb/Bark) ·
[Blear](https://github.com/sindresorhus/Blear) ·
[Charts](https://github.com/danielgindi/Charts) ·
[ChatGPTSwiftUI](https://github.com/alfianlosari/ChatGPTSwiftUI) ·
[Clipy](https://github.com/Clipy/Clipy) ·
[CodeEdit](https://github.com/CodeEditApp/CodeEdit) ·
[cwa-app-ios](https://github.com/corona-warn-app/cwa-app-ios) ·
[CwlViews](https://github.com/mattgallagher/CwlViews) ·
[DeepLinkTester-tvOS-App](https://github.com/deepanshubajaj/DeepLinkTester-tvOS-App) ·
[Delta](https://github.com/rileytestut/Delta) ·
[EhPanda](https://github.com/EhPanda-Team/EhPanda) ·
[eigen](https://github.com/artsy/eigen) ·
[element-x-ios](https://github.com/element-hq/element-x-ios) ·
[Eureka](https://github.com/xmartlabs/Eureka) ·
[F1AppleTV](https://github.com/NoahFetz/F1AppleTV) ·
[Factory](https://github.com/hmlongco/Factory) ·
[FDWaveformView](https://github.com/fulldecent/FDWaveformView) ·
[focus-ios](https://github.com/mozilla-mobile/focus-ios) ·
[FSCalendar](https://github.com/WenchaoD/FSCalendar) ·
[HackingWithSwift](https://github.com/twostraws/HackingWithSwift) ·
[IceCubesApp](https://github.com/Dimillian/IceCubesApp) ·
[io-tvos](https://github.com/taunoha/io-tvos) ·
[iOS](https://github.com/duckduckgo/iOS) ·
[ios](https://github.com/nextcloud/ios) ·
[IQKeyboardManager](https://github.com/hackiftekhar/IQKeyboardManager) ·
[ish](https://github.com/iSH-app/ish) ·
[isowords](https://github.com/pointfreeco/isowords) ·
[JTAppleCalendar](https://github.com/patchthecode/JTAppleCalendar) ·
[Kimis](https://github.com/Lakr233/Kimis) ·
[Kingfisher](https://github.com/onevcat/Kingfisher) ·
[Loop](https://github.com/loopkit/Loop) ·
[LTMorphingLabel](https://github.com/lexrus/LTMorphingLabel) ·
[maps-sdk-for-ios-samples](https://github.com/googlemaps-samples/maps-sdk-for-ios-samples) ·
[mastodon-ios](https://github.com/mastodon/mastodon-ios) ·
[mattermost-mobile](https://github.com/mattermost/mattermost-mobile) ·
[NetNewsWire](https://github.com/Ranchero-Software/NetNewsWire) ·
[nightguard](https://github.com/nightscout/nightguard) ·
[Nuke](https://github.com/kean/Nuke) ·
[open-iptv](https://github.com/paulocsb/open-iptv) ·
[passforios](https://github.com/mssun/passforios) ·
[pelagica-atv](https://github.com/PelagicaApp/pelagica-atv) ·
[pocket-casts-ios](https://github.com/Automattic/pocket-casts-ios) ·
[Popovers](https://github.com/aheze/Popovers) ·
[PromiseKit](https://github.com/mxcl/PromiseKit) ·
[Pulse](https://github.com/kean/Pulse) ·
[realm-swift](https://github.com/realm/realm-swift) ·
[RedditOS](https://github.com/Dimillian/RedditOS) ·
[replay-app-for-tvos](https://github.com/omnissa-archive/replay-app-for-tvos) ·
[Resolver](https://github.com/hmlongco/Resolver) ·
[RxSwift](https://github.com/ReactiveX/RxSwift) ·
[Samples](https://github.com/CosmicMind/Samples) ·
[SDWebImage](https://github.com/SDWebImage/SDWebImage) ·
[SeedTruck](https://github.com/edualm/SeedTruck) ·
[Signal-iOS](https://github.com/signalapp/Signal-iOS) ·
[SnapKit](https://github.com/SnapKit/SnapKit) ·
[stats](https://github.com/exelban/stats) ·
[swift-composable-architecture](https://github.com/pointfreeco/swift-composable-architecture) ·
[SwiftDate](https://github.com/malcommac/SwiftDate) ·
[SwiftLanguageWeather](https://github.com/JakeLin/SwiftLanguageWeather) ·
[SwiftTheme](https://github.com/wxxsw/SwiftTheme) ·
[SwiftUI](https://github.com/ivanvorobei/SwiftUI) ·
[trySwiftAppFinal](https://github.com/tryswift/trySwiftAppFinal) ·
[Unwrap](https://github.com/twostraws/Unwrap) ·
[UTM](https://github.com/utmapp/UTM) ·
[V2ex-Swift](https://github.com/Finb/V2ex-Swift) ·
[wikipedia-ios](https://github.com/wikimedia/wikipedia-ios) ·
[woocommerce-ios](https://github.com/woocommerce/woocommerce-ios) ·
[WWDC](https://github.com/insidegui/WWDC) ·
[yattee](https://github.com/yattee/yattee)

</details>

None of these projects are part of PocketBuild, and their makers have nothing to do with it.

### The code it's built on

PocketBuild is built on [Swift](https://github.com/swiftlang/swift), [LLVM](https://github.com/swiftlang/llvm-project) and
[swift-syntax](https://github.com/swiftlang/swift-syntax), which use the Apache 2.0 license, and [wasm3](https://github.com/wasm3/wasm3).
How it reads a `project.yml` follows [XcodeGen](https://github.com/yonaskolb/XcodeGen) by Yonas Kolb, which uses the MIT license.
[Licenses.txt](Engine/Macros/Licenses.txt) has the licenses of the other code it includes. PocketBuild isn't made or approved by Apple.
