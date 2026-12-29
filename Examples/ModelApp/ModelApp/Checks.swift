import CoreML
import UIKit
import Vision

struct Check: Identifiable {
    let name: String, passed: Bool, problem: String?
    var id: String { name }
}

@MainActor
enum Checks {
    static let count = 5

    static func run() async -> [Check] {
        var result: [Check] = []
        func check(_ name: String, _ test: () async throws -> Bool) async {
            do { result.append(Check(name: name, passed: try await test(), problem: nil)) } catch {
                result.append(Check(name: name, passed: false, problem: error.localizedDescription))
            }
        }
        await check("A .mlmodel is in the app") { Bundle.main.url(forResource: "Prices", withExtension: "mlmodelc") != nil }
        await check("It works out numbers") {
            let model = try Prices(configuration: MLModelConfiguration())
            let features = try MLMultiArray(shape: [2], dataType: .double)
            features[0] = 3
            features[1] = 80
            let price = try model.prediction(features: features).price
            return abs(price[0].doubleValue - 510) < 0.5
        }
        await check("A .mlpackage recognizes pictures") {
            let model = try await MainColor.load()
            guard let image = picture(.systemBlue).cgImage else { return false }
            let output = try await model.prediction(input: MainColorInput(imageWith: image))
            return output.classLabel == "blue"
        }
        await check("It says how sure it is") {
            let model = try MainColor(configuration: MLModelConfiguration())
            guard let image = picture(.red).cgImage else { return false }
            let chances = try await model.prediction(input: MainColorInput(imageWith: image)).classLabel_probs
            return (chances["red"] ?? 0) > 0.9 && chances.count == 3
        }
        await check("Vision can use it") { mainColor(of: .green) == "green" }
        return result
    }

    static func price(rooms: Int, size: Double) -> Double? {
        guard let model = try? Prices(configuration: MLModelConfiguration()) else { return nil }
        let features = MLShapedArray<Double>(scalars: [Double(rooms), size], shape: [2])
        return try? model.prediction(input: PricesInput(features: features)).price[0].doubleValue
    }

    static func mainColor(of color: UIColor) -> String? {
        guard let core = try? MainColor(configuration: MLModelConfiguration()).model, let model = try? VNCoreMLModel(for: core),
              let image = picture(color).cgImage else { return nil }
        let request = VNCoreMLRequest(model: model)
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results as? [VNClassificationObservation])?.first?.identifier
    }

    private static func picture(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image {
            color.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
    }
}
