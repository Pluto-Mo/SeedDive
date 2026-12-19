// Run from scripts/design/inventory.py with the compiler's host libraries.
// Parsing actual syntax keeps nested buttons, interpolations and trailing
// closures separate, without counting a name in a comment or a fixture string.
import Foundation
import SwiftParser
import SwiftSyntax

struct Entry: Codable {
    let file: String
    let line: Int
    let column: Int
    let scope: String
    let role: String
    let name: String
    let sample: String
}

func collect(_ path: String) throws -> [Entry] {
    let source = try String(contentsOfFile: path, encoding: .utf8)
    let tree = Parser.parse(source: source)
    let locator = SourceLocationConverter(fileName: path, tree: tree)
    let lines = source.components(separatedBy: "\n")
    var rows: [Entry] = []
    for t in tree.tokens(viewMode: .sourceAccurate) {
        guard let start = t.parent else { continue }
        let name = t.text
        var role = ""
        if let decl = start.as(StructDeclSyntax.self), decl.name == t {
            role = "struct"
        } else if let decl = start.as(ClassDeclSyntax.self), decl.name == t {
            role = "class"
        } else if let decl = start.as(EnumDeclSyntax.self), decl.name == t {
            role = "enum"
        } else if let decl = start.as(FunctionDeclSyntax.self), decl.name == t {
            role = "function"
        } else if let ref = start.as(DeclReferenceExprSyntax.self), ref.baseName == t {
            if let expr = start.parent?.as(MemberAccessExprSyntax.self), expr.declName == ref {
                role = "member"
            } else {
                role = "reference"
            }
        } else if let expr = start.as(IdentifierPatternSyntax.self), expr.identifier == t {
            role = "binding"
        } else if start.is(StringSegmentSyntax.self), name.contains("Freefall") || name.contains("freefall") {
            role = "product"
        } else if name.hasPrefix("0x"), name.count == 8 {
            role = "color"
        }
        if role.isEmpty { continue }
        if role == "reference" && name.first?.isUppercase != true { continue }
        var part: Syntax? = start
        var type = "", method = ""
        while let node = part {
            if type.isEmpty {
                if let d = node.as(StructDeclSyntax.self) { type = d.name.text }
                if let d = node.as(ClassDeclSyntax.self) { type = d.name.text }
                if let d = node.as(EnumDeclSyntax.self) { type = d.name.text }
                if let d = node.as(ExtensionDeclSyntax.self) { type = d.extendedType.trimmedDescription }
            }
            if method.isEmpty {
                if let d = node.as(FunctionDeclSyntax.self) { method = d.name.text }
                if let d = node.as(PatternBindingSyntax.self), d.accessorBlock != nil {
                    method = d.pattern.trimmedDescription
                }
            }
            if !method.isEmpty && !type.isEmpty { break }
            part = node.parent
        }
        let loc = locator.location(for: t.positionAfterSkippingLeadingTrivia)
        let scope = [type,method].filter{ !$0.isEmpty }.joined(separator: ".")
        let sample = lines[loc.line - 1].trimmingCharacters(in: .whitespaces)
        rows.append(Entry(file: path, line: loc.line, column: loc.column, scope: scope,
                          role: role, name: String(name.prefix(128)), sample: String(sample.prefix(165))))
    }
    return rows
}
let paths = CommandLine.arguments.dropFirst()
let encoder = JSONEncoder()
encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
for path in paths {
    for item in try collect(path) {
        FileHandle.standardOutput.write(try encoder.encode(item))
        FileHandle.standardOutput.write(Data([10]))
    }
}
