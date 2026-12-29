import Foundation

/// A shared text file in which the app and its widgets write what happens, also when one of them crashes.
public enum Diary {
    private static let group = "group.com.pocketbuild.widgetreport"
    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("widget-report.txt")
    }
    private static let started: Void = {
        if let file { freopen(file.path, "a", stderr); setvbuf(stderr, nil, _IONBF, 0) }
        for number in [SIGTRAP, SIGABRT, SIGSEGV, SIGBUS, SIGILL] {
            signal(number) { number in
                Diary.write("CRASH, signal \(number)\n" + Thread.callStackSymbols.prefix(30).joined(separator: "\n"))
                signal(number, SIG_DFL)
                raise(number)
            }
        }
        NSSetUncaughtExceptionHandler { Diary.write("EXCEPTION \($0.name.rawValue): \($0.reason ?? "")") }
    }()

    private static func write(_ text: String) {
        let time = Date.now.formatted(date: .omitted, time: .standard)
        fputs("\(time) \(ProcessInfo.processInfo.processName): \(text)\n", stderr)
    }

    public static func note(_ text: String) { _ = started; write(text) }
    public static var text: String { file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "Nothing yet" }
    public static func clear() { if let file { try? Data().write(to: file) } }
}
