import Foundation
import ImporterBase

/// Apple's Metal compiler isn't available on iPhones, but an app can compile Metal code itself when it runs.
/// So the code goes in the app as text, and calls that would load the compiled version are pointed at it.
public enum Shaders {
    package static let fileName = "PocketBuildShaders.metal"
    private static let call = ".makeDefaultLibrary("

    package static func areUsed(in source: String) -> Bool { SourceScanner.strip(source).contains(call) }

    /// The source with its calls changed, or nil if there are none.
    public static func redirected(_ source: String) -> String? {
        areUsed(in: source) ? source.replacingOccurrences(of: call, with: ".pocketBuildLibrary(") : nil
    }

    /// Goes with code that was changed by `redirected`.
    public static let swiftSource = """
    import Foundation
    import Metal

    extension Metal.MTLDevice {
        func pocketBuildLibrary() -> (any Metal.MTLLibrary)? { try? pocketBuildLibrary(bundle: .main) }

        func pocketBuildLibrary(bundle: Foundation.Bundle) throws -> any Metal.MTLLibrary {
            guard let file = bundle.url(forResource: "PocketBuildShaders", withExtension: "metal") else { throw Foundation.CocoaError(.fileNoSuchFile) }
            do {
                return try makeLibrary(source: Swift.String(contentsOf: file, encoding: .utf8), options: nil)
            } catch {
                Swift.print("PocketBuild: the Metal code didn't compile: \\(error)")
                throw error
            }
        }
    }

    """

    package static func combined(_ files: [URL]) throws -> Data {
        var result = Data()
        for file in files { result += try Data(contentsOf: file) + Data("\n".utf8) }
        return result
    }
}
