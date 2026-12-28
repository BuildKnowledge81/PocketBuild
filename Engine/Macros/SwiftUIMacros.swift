// Stands in for SwiftUI's own macros, which Apple doesn't publish. Written from their public description.
// SwiftUI looks for them by these exact names: a library called SwiftUIMacros with a type called EntryMacro.
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

struct MacroProblem: Error, CustomStringConvertible {
    let description: String
}

/// `@Entry var name = value` in an extension of EnvironmentValues, Transaction, ContainerValues or FocusedValues.
public struct EntryMacro: AccessorMacro, PeerMacro {
    private struct Entry {
        let name: String, key: String
        let type: TypeSyntax?, value: ExprSyntax?

        init(_ declaration: some DeclSyntaxProtocol) throws {
            guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindings.count == 1, let binding = variable.bindings.first,
                  variable.bindingSpecifier.tokenKind == .keyword(.var), let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else {
                throw MacroProblem(description: "'@Entry' can only be used on a single 'var'")
            }
            guard binding.accessorBlock == nil else { throw MacroProblem(description: "'@Entry' can't be used on a computed property") }
            name = pattern.identifier.text
            key = "__Key_" + name.filter { $0 != "`" }
            type = binding.typeAnnotation?.type.trimmed
            value = binding.initializer?.value.trimmed
        }

        var isOptional: Bool {
            guard let type else { return false }
            return type.is(OptionalTypeSyntax.self) || type.is(ImplicitlyUnwrappedOptionalTypeSyntax.self)
                || type.as(IdentifierTypeSyntax.self)?.name.text == "Optional"
        }
    }

    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        let entry = try Entry(declaration)
        return ["get { self[\(raw: entry.key).self] }", "set { self[\(raw: entry.key).self] = newValue }"]
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        // The accessors already report the problem.
        guard let entry = try? Entry(declaration) else { return [] }
        let owner = context.lexicalContext.lazy.compactMap { $0.as(ExtensionDeclSyntax.self)?.extendedType.trimmedDescription }.first ?? ""
        let kind: String
        switch owner.split(separator: ".").last.map(String.init) ?? "" {
        case "EnvironmentValues": kind = "EnvironmentKey"
        case "Transaction": kind = "TransactionKey"
        case "ContainerValues": kind = "ContainerValueKey"
        case "FocusedValues":
            guard let type = entry.type, entry.isOptional else {
                throw MacroProblem(description: "'@Entry' in FocusedValues needs an optional type, such as 'String?'")
            }
            let wrapped = type.as(OptionalTypeSyntax.self)?.wrappedType.trimmedDescription ?? "\(type.trimmedDescription).Wrapped"
            return ["private struct \(raw: entry.key): SwiftUI.FocusedValueKey { typealias Value = \(raw: wrapped) }"]
        default:
            throw MacroProblem(description: "'@Entry' only works in an extension of EnvironmentValues, Transaction, ContainerValues or FocusedValues")
        }
        let body: String
        switch (entry.type?.trimmedDescription, entry.value?.description) {
        case (let type?, let value?): body = "typealias Value = \(type)\n    static var defaultValue: Value { \(value) }"
        case (let type?, nil) where entry.isOptional: body = "typealias Value = \(type)\n    static var defaultValue: Value { nil }"
        case (nil, let value?): body = "static let defaultValue = \(value)"
        default: throw MacroProblem(description: "'@Entry' needs a starting value")
        }
        return ["private struct \(raw: entry.key): SwiftUI.\(raw: kind) {\n    \(raw: body)\n}"]
    }
}
