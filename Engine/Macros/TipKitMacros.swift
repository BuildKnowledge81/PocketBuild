internal import SwiftDiagnostics
public import SwiftSyntax
internal import SwiftSyntaxBuilder
public import SwiftSyntaxMacros

// The macros of TipKit. Apple's own aren't public, so these follow what Apple's engineers have shown of the result:
// https://developer.apple.com/forums/thread/757291

private struct TipNote: DiagnosticMessage {
    let message: String
    var diagnosticID: MessageID { MessageID(domain: "TipKitMacros", id: "Tip") }
    var severity: DiagnosticSeverity { .error }
    static func error(_ message: String, at node: some SyntaxProtocol) -> DiagnosticsError {
        DiagnosticsError(diagnostics: [Diagnostic(node: Syntax(node), message: TipNote(message: message))])
    }
}

/// `@Parameter static var isLoggedIn: Bool = false`: adds `$isLoggedIn`, which keeps the value.
public struct ParameterMacro: AccessorMacro, PeerMacro {
    private static func property(_ declaration: some DeclSyntaxProtocol) throws -> (VariableDeclSyntax, TokenSyntax, TypeSyntax, ExprSyntax) {
        guard let variable = declaration.as(VariableDeclSyntax.self), variable.bindingSpecifier.tokenKind == .keyword(.var),
              variable.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
              variable.bindings.count == 1, let binding = variable.bindings.first,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.trimmed else {
            throw TipNote.error("@Parameter needs a single static variable", at: declaration)
        }
        guard let type = binding.typeAnnotation?.type.trimmed else {
            throw TipNote.error("@Parameter needs a type, such as: static var \(name.text): Bool = false", at: binding)
        }
        if let value = binding.initializer?.value.trimmed { return (variable, name, type, value) }
        if type.is(OptionalTypeSyntax.self) || type.as(IdentifierTypeSyntax.self)?.name.text == "Optional" { return (variable, name, type, "nil") }
        throw TipNote.error("@Parameter needs a value to start with", at: binding)
    }

    public static func expansion(of node: AttributeSyntax, providingAccessorsOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [AccessorDeclSyntax] {
        // The other half of the macro reports what's wrong, if anything.
        guard let (_, name, _, _) = try? property(declaration) else { return [] }
        let kept = "$" + bare(name)
        return ["get { \(raw: kept).wrappedValue }", "set { \(raw: kept).wrappedValue = newValue }"]
    }

    public static func expansion(of node: AttributeSyntax, providingPeersOf declaration: some DeclSyntaxProtocol,
                                 in context: some MacroExpansionContext) throws -> [DeclSyntax] {
        let (variable, name, type, value) = try property(declaration)
        let access = variable.modifiers.first {
            ["public", "package", "internal", "fileprivate", "private"].contains($0.name.text) && $0.detail == nil
        }.map { $0.name.text + " " } ?? ""
        var options = ""
        if case .argumentList(let list) = node.arguments, !list.isEmpty { options = ", " + list.trimmedDescription }
        return ["""
            \(raw: access)nonisolated(unsafe) static var $\(raw: bare(name)): TipKit.Tips.Parameter<\(type)> = \
            TipKit.Tips.Parameter(Self.self, "+\(raw: bare(name))", \(value)\(raw: options))
            """]
    }

    private static func bare(_ name: TokenSyntax) -> String { name.text.filter { $0 != "`" } }
}

/// `#Rule(Self.$isLoggedIn) { $0 == true }`: the condition is written out in the same way as for `#Predicate`.
public struct RuleMacro: SwiftSyntaxMacros.ExpressionMacro {
    public static var formatMode: FormatMode { .disabled }

    public static func expansion(of node: some FreestandingMacroExpansionSyntax, in context: some MacroExpansionContext) throws -> ExprSyntax {
        var node = node
        // The condition can also be an ordinary argument.
        if node.trailingClosure == nil, let last = node.arguments.last, let closure = last.expression.as(ClosureExprSyntax.self) {
            var arguments = Array(node.arguments.dropLast())
            if let end = arguments.popLast() { arguments.append(end.with(\.trailingComma, nil)) }
            node.arguments = LabeledExprListSyntax(arguments)
            node.trailingClosure = closure
        }
        guard node.trailingClosure != nil else { throw TipNote.error("#Rule needs a condition in braces", at: node) }
        let ranges = TimeRanges()
        node.trailingClosure = node.trailingClosure.flatMap { ranges.visit($0).as(ClosureExprSyntax.self) }
        guard let predicate = try PredicateMacro.expansion(of: node, in: context).as(FunctionCallExprSyntax.self),
              let closure = predicate.arguments.first?.expression.as(ClosureExprSyntax.self),
              let condition = PutBack(ranges.found).visit(closure).as(ClosureExprSyntax.self) else {
            throw TipNote.error("PocketBuild can't read this #Rule", at: node)
        }
        return "TipKit.Tips.Rule(\(node.arguments.trimmed)) \(condition)"
    }
}

/// Conditions of #Predicate can't have a short name such as `.week` or `.days(3)`, but `donatedWithin(.week)` can.
/// This takes them out before the condition is written out, and `PutBack` returns them with their full name.
private final class TimeRanges: SyntaxRewriter {
    private(set) var found: [ExprSyntax] = []

    override func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
        guard let call = super.visit(node).as(FunctionCallExprSyntax.self) else { return ExprSyntax(node) }
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "donatedWithin",
              call.arguments.count == 1, var argument = call.arguments.first else { return ExprSyntax(call) }
        found.append(FullName().visit(argument.expression.trimmed))
        argument.expression = "pocketBuildRange\(raw: found.count - 1)"
        return ExprSyntax(call.with(\.arguments, [argument]))
    }
}

/// `.days(3)` becomes `TipKit.Tips.DonationTimeRange.days(3)`.
private struct FullName {
    func visit(_ node: ExprSyntax) -> ExprSyntax {
        if let call = node.as(FunctionCallExprSyntax.self) { return ExprSyntax(call.with(\.calledExpression, visit(call.calledExpression))) }
        if let member = node.as(MemberAccessExprSyntax.self), member.base == nil {
            return ExprSyntax(member.with(\.base, "TipKit.Tips.DonationTimeRange"))
        }
        return node
    }
}

private final class PutBack: SyntaxRewriter {
    private let ranges: [ExprSyntax]
    init(_ ranges: [ExprSyntax]) { self.ranges = ranges; super.init() }

    /// TipKit wants the range itself, where the arguments of other functions are inside `build_Arg(…)`.
    override func visit(_ node: FunctionCallExprSyntax) -> ExprSyntax {
        let prefix = "pocketBuildRange"
        guard node.arguments.count == 1, let name = node.arguments.first?.expression.as(DeclReferenceExprSyntax.self)?.baseName.text,
              name.hasPrefix(prefix), let index = Int(name.dropFirst(prefix.count)), ranges.indices.contains(index) else { return super.visit(node) }
        return ranges[index]
    }
}
