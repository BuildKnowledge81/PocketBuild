# Changelog

## 0.26.0 (2 January 2027)
- Warns about empty API keys, which projects often leave out on purpose. It says which ones and where they belong, never what's in them. You see it before you build, after the build, and in the log

## 0.25.3 (30 December 2026)
- Colors and pictures in a catalog folder with a name of its own work like in Xcode, such as `Image(.Box.lid)`
- Names like `Color(.sky)` and `UIImage(resource: .logo)` also work in apps for iOS 16 and earlier
- Files that a project copies into a folder of the app are really in the app
- Packages use their own main language if they don't have yours
- Warns about missing permission settings for code in a project's own frameworks and packages too
- Uses more of a project's linker settings: -all_load and optional libraries
- Folders that link to themselves can't make PocketBuild get stuck, and links in a zip are kept
- A project can't be deleted while it's being built or updated
- Opening a project named PocketBuild during an update no longer shows that the update failed

## 0.25.2 (30 December 2026)
- Apps and packages with a `Text`, `Image` or `Color` type of their own can build. The code that PocketBuild adds for pictures and colors got them mixed up with Apple's

## 0.25.1 (30 December 2026)
- Swift packages get their translations and screens, also when they don't list them. That fixes "type 'Bundle' has no member 'module'"

## 0.25.0 (30 December 2026)
- Builds projects that only have a project.yml, which other people turn into an Xcode project with XcodeGen
- That also works for parts of a project that only have a project.yml
- Finds the code of Swift packages that keep it right in their Sources folder

## 0.24.1 (30 December 2026)
- The time left during a build is more accurate. It learns from your earlier builds and knows which parts are used again

## 0.24.0 (30 December 2026)
- Notifications for new versions of PocketBuild and for updates to your projects. Turn them on in Settings

## 0.23.5 (30 December 2026)
- Reads Info.plist files with parts for only some of a project's apps, such as KeePassium's
- Extensions can use NFC and other Apple frameworks that were refused before
- An app's own icon stays when the project also lists other icons to choose from
- Safari extensions keep their folders with languages and pictures
- Problems with an app's Info.plist or files with the same name show up right away, not after compiling
- Shorter logs, without a long warning for each unlisted header

## 0.23.4 (30 December 2026)
- Builds apps with frameworks from other Xcode projects, in the same workspace or inside the app's project, such as KeePassium
- Apps can find their frameworks by name, and keep the texts of frameworks that share a file name with the app's
- Build Speed is gone from Settings. PocketBuild always uses what was best in tests

## 0.23.3 (30 December 2026)
- Packages in Objective-C can find their own pictures and files, such as the one in KeePassium
- A project's page fits on the screen during a build, and starts at the top
- Projects are read faster
- No more empty page after downloading packages, and projects show up right away when you open them again
- The welcome guide only scrolls when it has to
- Choose both SDKs at once
- Start Fresh in Settings deletes everything and shows the welcome guide

## 0.23.2 (30 December 2026)
- Update is right under the Build button when a project has a newer version
- Updating a project also builds it

## 0.23.1 (30 December 2026)
- New versions of PocketBuild show up at the top of Projects
- Projects with a newer version only have Update next to their name

## 0.23.0 (30 December 2026)
- When a library is missing, How to Get It shows where to find it and adds it to the project
- Build Speed in Settings: Automatic, Steady or Fast
- Clean Build only clears the project that's open
- The build log says how much memory that build used

## 0.22.2 (30 December 2026)
- Clearer names, such as Clean Build, Saved Build Files and Before You Build

## 0.22.1 (30 December 2026)
- Queue only appears at the bottom of the screen when something is in it

## 0.22.0 (30 December 2026)
- Queue: build several apps one after another. Hold Build on a project to add it, for iPhone, Apple TV or both
- See which projects have a newer version on GitHub, and update all of them at once
- See what changed before you update a project or PocketBuild
- A project says right away that it's checking for an update
- Icons are closer to the page titles, and the text after Version is smaller
- Removed the explanations of why an app closed

## 0.21.11 (30 December 2026)
- Versions and dates show up right away when PocketBuild opens
- IPAs have their own page under Storage
- The text under an IPA lines up with its iPhone or Apple TV icon

## 0.21.10 (30 December 2026)
- Macros have their own page under Storage
- Icons show up right away when PocketBuild opens

## 0.21.9 (30 December 2026)
- Storage shows what takes up space, with ways to clear it
- The welcome guide covers Apple TV too
- Versions start with a v

## 0.21.8 (30 December 2026)
- PocketBuild deletes its own IPA once the update is installed
- Switching between iPhone and Apple TV builds is faster

## 0.21.7 (30 December 2026)
- Compiles Swift with several cores at once
- The progress bar stays round at its ends

## 0.21.6 (30 December 2026)
- Updating PocketBuild compiles less of it again

## 0.21.5 (30 December 2026)
- What was compiled for your projects stays when you update PocketBuild

## 0.21.4 (30 December 2026)
- The update page says when it's ready to share

## 0.21.3 (30 December 2026)
- Smoother scrolling and keyboard, and Select All under a list's name

## 0.21.2 (30 December 2026)
- Accent colors and widget backgrounds look like in Xcode
- IPAs are smaller

## 0.21.1 (30 December 2026)
- Cancel a build, a download or an update

## 0.21.0 (30 December 2026)
- Three pages: Projects, IPAs and Settings
- Update PocketBuild from Settings
