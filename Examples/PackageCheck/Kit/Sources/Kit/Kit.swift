import Foundation
import KitCpp
import KitObjects
import Metal

public enum Kit {
    public static func greeting(_ name: String) -> String { Greeter().greet(name) }
    public static func joinedLength(_ a: String, _ b: String) -> Int { Int(joined_length(a, b)) }

    public static func file() -> String? {
        Bundle.module.url(forResource: "hello", withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// Doubles numbers on the graphics chip.
    public static func double(_ numbers: [Float]) -> [Float]? {
        guard let device = MTLCreateSystemDefaultDevice(), let library = try? device.makeDefaultLibrary(bundle: .module),
              let function = library.makeFunction(name: "double_it"), let pipeline = try? device.makeComputePipelineState(function: function),
              let buffer = device.makeBuffer(bytes: numbers, length: numbers.count * 4, options: .storageModeShared),
              let commands = device.makeCommandQueue()?.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return nil }
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(buffer, offset: 0, index: 0)
        encoder.dispatchThreads(MTLSize(width: numbers.count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 1, height: 1, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        let result = buffer.contents().bindMemory(to: Float.self, capacity: numbers.count)
        return (0..<numbers.count).map { result[$0] }
    }
}
