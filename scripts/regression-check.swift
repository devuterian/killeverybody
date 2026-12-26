// From the repo root (zsh/bash):
// mkdir -p build
// xcrun swiftc scripts/regression-check.swift KillEverybodyApp/KillEverybodyApp/{DenyList,PlistHelpers,ProcessEnumerator,LaunchAgentSuppressor,PolicyDocument}.swift -o build/regression-check
// ./build/regression-check
import Foundation

@main
enum RegressionCheck {
    static func main() throws {
        try checkMenuAgent()
        checkProcessPaths()
        try checkPolicyExport()
        print("regression-check: OK")
    }

    static func checkMenuAgent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".app")
        let contents = root.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cases: [(Any, Bool)] = [(true, true), (false, false), ("1", true), ("0", false),
                                    (" YES ", true), ("True", true), ("false", false), ("invalid", false)]
        for (value, expected) in cases {
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["LSUIElement": value], format: .xml, options: 0
            )
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            precondition(PlistHelpers.isLSUIElement(bundleURL: root) == expected, "LSUIElement \(value)")
        }
    }

    static func checkProcessPaths() {
        let path = "/Applications/Menu Utility.app/Contents/MacOS/Menu Utility"
        let line = "87997     1   501 R    \(path)"
        let column = line.split(separator: " ", maxSplits: 4)[4]
        let fallback = ProcessEnumerator.command(column, executablePath: nil)
        precondition(fallback.path == path && fallback.name == "Menu Utility")
        precondition(ProcessEnumerator.command("   -zsh", executablePath: nil).name == "-zsh")
        precondition(ProcessEnumerator.command(column, executablePath: "/bin/sh").path == "/bin/sh")

        let service = "gui/501/org.example = {\n\tprogram = \(path)\n}\n"
        precondition(LaunchAgentSuppressor.matchesProgram(path, in: service))
        precondition(!LaunchAgentSuppressor.matchesProgram(path + " Helper", in: service))
        precondition(!LaunchAgentSuppressor.matchesProgram(path, in: "\targuments = {\n\t\t\(path)\n\t}"))
        precondition(!LaunchAgentSuppressor.matchesProgram(path, in: service + service))
        precondition(!LaunchAgentSuppressor.matchesProgram(path, in: "\t\tprogram = \(path)"))
    }

    static func checkPolicyExport() throws {
        let ids = (0..<25_000).map { "org.example.\($0)." + String(repeating: "a", count: 60) }
        let input = PolicyDocument(formatVersion: 1, exemptBundleIDs: ids, menubarStyleBundleIDs: [])
        let compact = try JSONEncoder().encode(input)
        let imported = try PolicyDocument.decodeDocument(from: compact)
        let data = try PolicyDocument.encodeDocument(exempt: imported.exemptBundleIDs, menubarStyle: [])
        let decoded = try PolicyDocument.decodeDocument(from: data)
        precondition(decoded == input)
        do {
            _ = try PolicyDocument.encodeDocument(exempt: ids + ["extra." + String(repeating: "a", count: 100_000)], menubarStyle: [])
            preconditionFailure("oversized export")
        } catch PolicyDocument.PolicyError.tooLarge {}
    }
}
