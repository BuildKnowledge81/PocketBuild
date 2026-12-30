import Foundation
import ProjectImporter

/// Why an app closed by itself, in plain words. It's worked out from the report that iOS or tvOS saves, a file that ends in ".ips".
/// Apps can't read those by themselves, so someone has to share it with PocketBuild.
public struct CrashReport: Sendable {
    /// One step of what the app was doing, the last one first.
    public struct Frame: Sendable, Equatable {
        public fileprivate(set) var name: String?
        /// The program or library that it's in.
        public let image: String
        /// Whether it's in the app, and not in iOS.
        public let isOwn: Bool
        let uuid: String, offset: Int
    }

    public private(set) var app = "", bundleID = "", version = "", system = "", date = ""
    /// What happened, in a few words.
    public private(set) var title = "The app closed, but the report doesn't say why"
    /// What that means, and what can be done about it.
    public private(set) var text = "", advice = ""
    /// What iOS or the app said about it, if anything.
    public private(set) var message = ""
    public private(set) var frames: [Frame] = []

    /// The last thing that the app itself did.
    public var place: String? { frames.first { $0.isOwn && $0.name != nil }?.name }
    /// The app's own programs whose functions have no names in the report.
    var unnamed: Set<String> { Set(frames.filter { $0.isOwn && $0.name == nil && !$0.uuid.isEmpty }.map(\.uuid)) }

    public static func isReport(_ data: Data) -> Bool { (try? parts(of: data)) != nil }

    /// A report is two pieces of JSON: a line about the app, and everything else.
    private static func parts(of data: Data) throws -> (head: [String: Any], body: [String: Any]) {
        let data = data.drop { [0x20, 0x0a, 0x0d, 0x09, 0xef, 0xbb, 0xbf].contains($0) }
        guard data.count < 100 << 20, let end = data.firstIndex(of: 0x0a), let head = try? JSONSerialization.jsonObject(with: Data(data[..<end])) as? [String: Any],
              head["bug_type"] != nil || head["incident_id"] != nil else {
            throw ImportError("This isn't a crash report. Its name ends in .ips, and it starts with the name of the app")
        }
        guard let body = try? JSONSerialization.jsonObject(with: Data(data[data.index(after: end)...])) as? [String: Any] else {
            throw ImportError("This report is incomplete, or it's a kind that PocketBuild can't read. Share the whole file, not only a part of its text")
        }
        return (head, body)
    }

    public init(_ data: Data) throws {
        let (head, body) = try Self.parts(of: data)
        func text(_ value: Any?) -> String { (value as? String) ?? (value as? NSNumber)?.stringValue ?? "" }
        let bundle = body["bundleInfo"] as? [String: Any] ?? [:]
        app = [text(head["app_name"]), text(body["procName"]), text(head["name"])].first { !$0.isEmpty } ?? "The app"
        bundleID = [text(head["bundleID"]), text(bundle["CFBundleIdentifier"])].first { !$0.isEmpty } ?? ""
        version = [text(head["app_version"]), text(bundle["CFBundleShortVersionString"])].first { !$0.isEmpty } ?? ""
        system = text(head["os_version"]).replacingOccurrences(of: "iPhone OS", with: "iOS").components(separatedBy: " (")[0]
        date = String([text(body["captureTime"]), text(head["timestamp"]), text(body["date"])].first { !$0.isEmpty }?.prefix(16) ?? "")
        if let processes = body["processes"] as? [[String: Any]] {
            explainMemory(processes, largest: text(body["largestProcess"]), pageSize: ((body["memoryStatus"] as? [String: Any])?["pageSize"] as? NSNumber)?.intValue ?? 16384)
            return
        }

        let images = (body["usedImages"] as? [[String: Any]] ?? []).map { image in
            (name: text(image["name"]), uuid: Self.plain(text(image["uuid"])), isOwn: text(image["path"]).contains(".app/"))
        }
        func read(_ list: Any?) -> [Frame] {
            (list as? [[String: Any]] ?? []).prefix(2000).map { frame in
                let index = (frame["imageIndex"] as? NSNumber)?.intValue ?? -1, image = images.indices.contains(index) ? images[index] : (name: "?", uuid: "", isOwn: false)
                return Frame(name: (frame["symbol"] as? String).map(Self.readable), image: image.name, isOwn: image.isOwn, uuid: image.uuid, offset: (frame["imageOffset"] as? NSNumber)?.intValue ?? 0)
            }
        }
        let threads = body["threads"] as? [[String: Any]] ?? [], number = (body["faultingThread"] as? NSNumber)?.intValue ?? -1
        let thread = threads.first { $0["triggered"] as? Bool == true } ?? (threads.indices.contains(number) ? threads[number] : [:])
        let exceptionFrames = read(body["lastExceptionBacktrace"])
        let all = exceptionFrames.isEmpty ? read(thread["frames"]) : exceptionFrames
        frames = Array(all.prefix(40))
        explain(body, thread: thread, frames: all, isMain: text(thread["queue"]) == "com.apple.main-thread" || threads.first.map { $0["triggered"] as? Bool == true } == true)
    }

    static func plain(_ uuid: String) -> String { uuid.lowercased().filter(\.isHexDigit) }

    // MARK: What happened

    private mutating func set(_ title: String, _ text: String, _ advice: String) { (self.title, self.text, self.advice) = (title, text, advice) }

    private static let askDeveloper = "This has to be fixed in the app's code. Share this explanation with whoever writes it, or with an AI."
    private static let signAgain = "Sign the IPA again and install it. If it still happens, check that the certificate hasn't expired or been revoked, and ask your signing service."

    /// When iOS runs out of memory, it closes apps and saves one report about all of them.
    private mutating func explainMemory(_ processes: [[String: Any]], largest: String, pageSize: Int) {
        let closed = processes.filter { $0["reason"] != nil }
        let found = closed.first { ($0["states"] as? [String] ?? []).contains("frontmost") } ?? closed.first { $0["name"] as? String == largest } ?? closed.first
        app = found?["name"] as? String ?? (largest.isEmpty ? app : largest)
        let pages = ((found?["rpages"] as? NSNumber)?.intValue ?? 0), size = (pages * pageSize) >> 20, reason = found?["reason"] as? String ?? ""
        message = [reason, size > 0 ? "\(size) MB in use" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
        if reason == "per-process-limit" {
            set("It used too much memory", "\(app) used \(size) MB, which is more than iOS allows one app to have. iOS closed it without warning.",
                "Large pictures, videos and long lists are the usual reasons. If the app really needs this much, sign it with Increased Memory Limit turned on. Otherwise it has to be fixed in the app's code.")
        } else {
            set("The device ran out of memory", "All apps together needed more memory than there is, so iOS closed some of them. \(app) was one of those.",
                "Close other apps and try again. If it keeps happening, the app probably uses too much memory.")
        }
    }

    private mutating func explain(_ body: [String: Any], thread: [String: Any], frames all: [Frame], isMain: Bool) {
        func strings(_ value: Any?) -> [String] { (value as? [Any])?.compactMap { $0 as? String } ?? (value as? String).map { [$0] } ?? [] }
        let end = body["termination"] as? [String: Any] ?? [:], exception = body["exception"] as? [String: Any] ?? [:], reason = body["exceptionReason"] as? [String: Any] ?? [:]
        let space = end["namespace"] as? String ?? "", code = (end["code"] as? NSNumber)?.uint64Value ?? 0, type = exception["type"] as? String ?? "", signal = exception["signal"] as? String ?? ""
        let indicator = end["indicator"] as? String ?? "", details = strings(end["reasons"]) + strings(end["details"])
        // Libraries can leave a last message, such as Swift's own "Fatal error".
        let left = (body["asi"] as? [String: Any] ?? [:]).sorted { $0.key < $1.key }.flatMap { strings($0.value) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && $0 != "abort() called" }
        let said = strings(reason["composed_message"]) + left, words = (details + [indicator] + said).joined(separator: "\n")
        message = (said.isEmpty ? details : said).joined(separator: "\n")
        if message.isEmpty { message = [indicator, exception["subtype"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: "\n") }
        func has(_ parts: String...) -> Bool { parts.contains { words.localizedCaseInsensitiveContains($0) } }
        let names = all.prefix(12).compactMap(\.name)
        func calls(_ parts: String...) -> Bool { names.contains { name in parts.contains { name.contains($0) } } }

        if space == "TCC" || has("without a usage description") {
            let key = words.firstMatch(of: #/NS\w+UsageDescription/#).map { String($0.output) }
            let subject = key.flatMap { Self.permissions[$0] } ?? "something private"
            return set("It didn't say why it needs \(subject)", "Apps have to explain why they want to use \(subject). This one has no such text, so iOS closed it.",
                       "Add \(key ?? "the usage description") with a short text to the app's Info.plist, then build it again.")
        }
        if space == "CODESIGNING" || has("code signature", "not valid for use in process", "invalid signature", "no cdhash", "different team") {
            return set("There's a problem with its signature", "iOS refused to run a part of the app because it isn't signed correctly.", Self.signAgain)
        }
        if space == "DYLD" || has("library not loaded", "symbol not found") {
            let library = words.firstMatch(of: #/(?i)library not loaded:\s*(\S+)/#).map { String($0.1).components(separatedBy: "/").last ?? "" }
            if let library {
                let isApples = words.contains("/System/Library/") || words.contains("/usr/lib/")
                return set("\(library) is missing", "The app needs \(library) to start, but it \(isApples ? "isn't in this version of the system" : "isn't inside the app").",
                           isApples ? "The app needs a newer version of iOS or tvOS. Update your device, or ask the developer about older versions."
                               : "Your signing service may have removed it, so sign the IPA from PocketBuild again. If that doesn't help, use Build Everything Again.")
            }
            let symbol = words.firstMatch(of: #/(?i)symbol not found:\s*'?([^\s']+)/#).map { Self.readable(String($0.1)) }
            return set("Something it needs isn't there", "The app looks for \(symbol ?? "a function") when it starts, but this version of the system or one of its libraries doesn't have it.",
                       "Update your device if you can. If it's already up to date, use Build Everything Again.")
        }
        switch code & 0xffff_ffff {
        case 0x8bad_f00d:
            let isLaunch = has("scene-create", "launch", "process-launch")
            return set(isLaunch ? "It took too long to start" : "It was stuck for too long",
                       "The app didn't react for several seconds, so iOS closed it. That happens when it waits for something, such as the internet, before doing anything else.", Self.askDeveloper)
        case 0xdead_10cc:
            return set("It kept a file locked in the background", "The app was still using a shared file or database when you left it, and iOS doesn't allow that.", Self.askDeveloper)
        case 0xc000_10ff: return set("The device got too hot", "iOS closed the app to cool the device down.", "Let it cool down and try again.")
        case 0xbaad_ca11: return set("It didn't show a call", "The app was woken up for a phone call but didn't show one, so iOS closed it.", Self.askDeveloper)
        case 0xbad2_2222: return set("It was started too often", "Calls or messages woke the app up too many times in a short while, so iOS closed it.", Self.askDeveloper)
        default: break
        }
        if type == "EXC_RESOURCE" {
            let isMemory = (exception["subtype"] as? String ?? "").contains("MEMORY") || has("memory")
            return isMemory ? set("It used too much memory", "The app used more memory than iOS allows.", "Sign it with Increased Memory Limit turned on, if your service has that. Otherwise it has to be fixed in the app's code.")
                : set("It used too much power", "The app kept the chip busy for too long, so iOS stopped it.", Self.askDeveloper)
        }
        if has("entitlement") || has("CKContainer", "containerIdentifier can not be nil") {
            let isCloud = has("icloud", "CloudKit", "CKContainer", "containerIdentifier")
            return set("Its signature doesn't allow \(isCloud ? "iCloud" : "something it uses")", "The app uses \(isCloud ? "iCloud" : "a feature") that has to be allowed by the certificate it's signed with, and that isn't the case.",
                       "Ask your signing service whether it supports this. Many don't. Without it, the app has to be changed so that it works without \(isCloud ? "iCloud" : "this feature").")
        }
        if let found = words.firstMatch(of: #/No Observable(?:Object| object) of type (\S+) found/#) {
            return set("A screen is missing its data", "A screen needs \(found.1), but nothing gave it one.", "The screen that opens it needs .environmentObject or .environment with a \(found.1). " + Self.askDeveloper)
        }
        if has("BUG IN CLIENT OF LIBDISPATCH", "main thread only", "from the main thread", "Incorrect actor executor") || calls("dispatch_assert_queue_fail", "checkIsolated", "swift_task_isCurrentExecutor") {
            return set("It did two things at once that don't go together", "Some code has to run one after another, usually on the main thread. The app ran it somewhere else, so iOS or Swift stopped it.",
                       "The code needs to run on the main actor, or the closure that calls it has to be marked @Sendable. " + Self.askDeveloper)
        }
        if has("found nil") || calls("unwrapping an Optional") {
            return set("It used a value that wasn't there", "The code was sure that there's a value, but it was empty. In Swift that's usually an exclamation mark after a name.", Self.askDeveloper)
        }
        if has("out of range", "out of bounds", "beyond bounds") {
            return set("It asked for an item that doesn't exist", "The code wanted an item from a list that's shorter than it expected.", Self.askDeveloper)
        }
        if has("unrecognized selector") { return set("It asked something for a thing it can't do", "The code called a function that this kind of object doesn't have.", Self.askDeveloper) }
        if has("could not cast", "cast from") { return set("It mixed up two kinds of values", "The code expected one kind of value and got another.", Self.askDeveloper) }
        if has("overflow", "Not enough bits", "Division by zero", "converted to Int") { return set("A calculation went wrong", "A number was too large, too small or not a number for what the code did with it.", Self.askDeveloper) }
        if has("Duplicate values for key", "Duplicate keys") { return set("Something was in a list twice", "The code expected every item to be there only once.", Self.askDeveloper) }
        if has("ModelContainer", "NSManagedObjectModel", "persistent store", "SwiftData") {
            return set("It couldn't open its saved data", "The app's saved data doesn't fit this version of the app, or it can't be read.",
                       "Deleting the app and installing it again removes the saved data, which often helps. Everything in it is lost. A lasting fix has to be made in the app's code.")
        }
        let repeated = all.count > 400 && Set(all.prefix(400).map(\.offset)).count < 100
        if repeated || (body["vmRegionInfo"] as? String ?? "").localizedCaseInsensitiveContains("stack guard") {
            return set("It went round in circles", "A function kept calling itself until there was no room left.", Self.askDeveloper)
        }
        if !reason.isEmpty || body["lastExceptionBacktrace"] != nil {
            let name = reason["name"] as? String
            return set("Apple's code refused what it did", "The app asked iOS for something that isn't possible\(name.map { ", and iOS answered with \($0)" } ?? "").", Self.askDeveloper)
        }
        if has("Fatal error") || type == "EXC_BREAKPOINT" || signal == "SIGTRAP" {
            return set("The app stopped itself", "The code noticed that something was wrong and stopped on purpose, so that it wouldn't do any damage.",
                       "Reasons for this are a value that wasn't there, an item that doesn't exist, or a number that's too large. " + Self.askDeveloper)
        }
        if type == "EXC_BAD_ACCESS" || ["SIGSEGV", "SIGBUS"].contains(signal) {
            return set("It used memory that isn't its own", "The code used something that was already gone, or that was never there.", Self.askDeveloper)
        }
        if type == "EXC_BAD_INSTRUCTION" || signal == "SIGILL" { return set("The app stopped itself", "The code reached a point that should never be reached.", Self.askDeveloper) }
        if signal == "SIGABRT" { return set("The app gave up", "The app, or a library in it, noticed a problem that it couldn't solve.", Self.askDeveloper) }
        if signal == "SIGKILL" || type == "EXC_CRASH" {
            return set("iOS closed the app", "iOS stopped it from outside\(indicator.isEmpty ? "" : " (\(indicator))").", "Open it again. If it closes right at the start every time, sign it again. " + Self.signAgain)
        }
        set(title, "PocketBuild doesn't know this kind of report yet.", "Share the report with whoever writes the app, or with an AI.")
    }

    private static let permissions = [
        "NSCameraUsageDescription": "the camera", "NSMicrophoneUsageDescription": "the microphone", "NSPhotoLibraryUsageDescription": "your photos",
        "NSPhotoLibraryAddUsageDescription": "your photos", "NSLocationWhenInUseUsageDescription": "your location", "NSLocationAlwaysAndWhenInUseUsageDescription": "your location",
        "NSLocationAlwaysUsageDescription": "your location", "NSContactsUsageDescription": "your contacts", "NSCalendarsUsageDescription": "your calendar",
        "NSCalendarsFullAccessUsageDescription": "your calendar", "NSRemindersUsageDescription": "your reminders", "NSRemindersFullAccessUsageDescription": "your reminders",
        "NSBluetoothAlwaysUsageDescription": "Bluetooth", "NSBluetoothPeripheralUsageDescription": "Bluetooth", "NSFaceIDUsageDescription": "Face ID", "NSMotionUsageDescription": "motion data",
        "NSSpeechRecognitionUsageDescription": "speech recognition", "NSAppleMusicUsageDescription": "your music", "NSHealthShareUsageDescription": "your health data",
        "NSHealthUpdateUsageDescription": "your health data", "NSHomeKitUsageDescription": "your home", "NSSiriUsageDescription": "Siri", "NSLocalNetworkUsageDescription": "your local network",
        "NSUserTrackingUsageDescription": "tracking", "NFCReaderUsageDescription": "NFC", "NSVideoSubscriberAccountUsageDescription": "your TV provider",
    ]

    // MARK: Names

    /// Swift gives functions names such as "$s5Hello4ViewV4bodyQrvg".
    static func readable(_ symbol: String) -> String {
        typealias Demangle = @convention(c) (UnsafePointer<CChar>?, Int, UnsafeMutablePointer<CChar>?, UnsafeMutablePointer<Int>?, UInt32) -> UnsafeMutablePointer<CChar>?
        let name = symbol.hasPrefix("_$") || symbol.hasPrefix("__") ? String(symbol.dropFirst()) : symbol
        guard name.hasPrefix("$s") || name.hasPrefix("$S"), let place = dlsym(dlopen(nil, RTLD_NOW), "swift_demangle") else { return symbol }
        guard let made = unsafeBitCast(place, to: Demangle.self)(name, name.utf8.count, nil, nil, 0) else { return symbol }
        defer { free(made) }
        // What it returns and how it's called don't help here.
        return String(cString: made).components(separatedBy: " : ")[0].components(separatedBy: " -> ")[0].replacingOccurrences(of: "(extension in ", with: "(in ")
    }

    /// Fills in the names of the app's functions from the IPA that it was installed from.
    /// - Returns: whether this is the right IPA.
    @discardableResult
    public mutating func addNames(from ipa: URL) -> Bool {
        let wanted = unnamed, files = FileManager.default, folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: folder) }
        guard !wanted.isEmpty, let data = try? Data(contentsOf: ipa, options: .mappedIfSafe) else { return false }
        // Programs have the name of their folder: Hello.app/Hello, Kit.framework/Kit or Widget.appex/Widget.
        func isProgram(_ path: String) -> Bool {
            let parts = path.split(separator: "/")
            guard parts.count > 2, let name = parts.last else { return false }
            let folder = parts[parts.count - 2]
            return !name.contains(".") && [".app", ".framework", ".appex"].contains { folder.hasSuffix($0) }
        }
        guard (try? ZipArchive.extract(data, to: folder, include: isProgram)) != nil else { return false }
        var isRight = false
        for path in (try? files.subpathsOfDirectory(atPath: folder.path)) ?? [] {
            let file = folder.appendingPathComponent(path)
            guard isProgram(path), wanted.contains(Toolchain.id(of: file)), let program = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
            isRight = true
            let uuid = Toolchain.id(of: file), found = Self.names(in: program, at: Set(frames.filter { $0.uuid == uuid && $0.name == nil }.map(\.offset)))
            for index in frames.indices where frames[index].uuid == uuid && frames[index].name == nil { frames[index].name = found[frames[index].offset] }
        }
        return isRight
    }

    /// The functions at these places in a program, from its list of names.
    static func names(in program: Data, at offsets: Set<Int>) -> [Int: String] {
        func number(_ offset: Int, _ size: Int) -> Int {
            guard offset >= 0, offset + size <= program.count else { return 0 }
            return (0..<size).reduce(0) { $0 | Int(truncatingIfNeeded: UInt64(program[program.startIndex + offset + $1]) << (8 * UInt64($1))) }
        }
        guard number(0, 4) == 0xfeed_facf else { return [:] }
        var offset = 32, start = 0, table = (at: 0, count: 0, text: 0, size: 0)
        for _ in 0..<min(number(16, 4), 1000) {
            let kind = number(offset, 4), size = number(offset + 4, 4)
            guard size >= 8 else { break }
            if kind == 0x19, offset + 24 <= program.count, String(decoding: program[(program.startIndex + offset + 8)..<(program.startIndex + offset + 14)], as: UTF8.self) == "__TEXT" { start = number(offset + 24, 8) }
            if kind == 2 { table = (number(offset + 8, 4), number(offset + 12, 4), number(offset + 16, 4), number(offset + 20, 4)) }
            offset += size
        }
        guard table.count > 0, table.at + table.count * 16 <= program.count, table.text + table.size <= program.count else { return [:] }
        // The function at a place is the last one that starts before it.
        var best: [Int: (address: Int, name: Int)] = [:]
        for index in 0..<table.count {
            let entry = table.at + index * 16, type = number(entry + 4, 1)
            // Only names for places in the program, and none that are for debuggers.
            guard type & 0xe0 == 0, type & 0x0e == 0x0e else { continue }
            let address = number(entry + 8, 8) - start
            for place in offsets where address <= place && address > best[place]?.address ?? -1 { best[place] = (address, number(entry, 4)) }
        }
        return best.compactMapValues { found in
            guard found.name < table.size else { return nil }
            let text = program[(program.startIndex + table.text + found.name)..<(program.startIndex + table.text + table.size)].prefix { $0 != 0 }
            let name = String(decoding: text, as: UTF8.self)
            // C puts an underscore in front of every name.
            return name.isEmpty ? nil : readable(name.hasPrefix("_") ? String(name.dropFirst()) : name)
        }
    }

    /// Everything in one text, to share.
    public var summary: String {
        var lines = ["\(app)\(version.isEmpty ? "" : " \(version)") closed by itself" + (system.isEmpty ? "" : " on \(system)") + (date.isEmpty ? "" : " (\(date))"), "", title, text]
        if !message.isEmpty { lines += ["", "What the report says:", message] }
        if let place { lines += ["", "The last thing the app did: \(place)"] }
        lines += ["", "What to do: \(advice)"]
        if !frames.isEmpty { lines += ["", "Steps, the last one first:"] + frames.prefix(20).enumerated().map { "\($0 + 1). \($1.name ?? "Unknown (0x\(String($1.offset, radix: 16)))") - \($1.image)" } }
        return lines.joined(separator: "\n")
    }
}
