// Change this file, then build again.
struct Planet { let name: String; let moons: Int }

@_cdecl("swift_message")
public func swiftMessage(_ buffer: UnsafeMutablePointer<CChar>, _ size: Int) {
    let planets = [Planet(name: "Mars", moons: 2), Planet(name: "Earth", moons: 1), Planet(name: "Venus", moons: 0)]
    let list = planets.sorted { $0.moons < $1.moons }.map { "\($0.name): \($0.moons)" }.joined(separator: "\n")
    var i = 0
    for byte in ("Swift works!\n\n" + list).utf8 where i < size - 1 { buffer[i] = CChar(bitPattern: byte); i += 1 }
    buffer[i] = 0
}
