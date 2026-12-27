// From the repo root (zsh/bash):
// mkdir -p build
// xcrun swiftc scripts/regression-check.swift KillEverybodyApp/KillEverybodyApp/{DenyList,PlistHelpers,ProcessEnumerator,LaunchAgentSuppressor,PolicyDocument}.swift -o build/regression-check
// ./build/regression-check
import Darwin
import Foundation

@main
enum RegressionCheck {
    static func main() throws {
        try checkMenuAgent()
        try checkApplicationRoots()
        try checkAgentProtection()
        try checkTargetIdentity()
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

    static func checkApplicationRoots() throws {
        // Bound the check if deleting a trailing ".." stops making progress again.
        alarm(5)
        defer { alarm(0) }
        let normalized = PlistHelpers.applicationRoots(from: "/a.app/../c.app/foo")
        precondition(normalized.map(\.path) == ["/c.app"])
        precondition(PlistHelpers.topLevelApplicationRoot(from: "/a.app/../../bin/sh") == nil)

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let outer = root.appendingPathComponent("Outer.app")
        let helper = outer.appendingPathComponent("Contents/Helper.APP")
        try fm.createDirectory(at: helper, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let link = root.appendingPathComponent("Alias.app")
        try fm.createSymbolicLink(at: link, withDestinationURL: outer)
        for app in [outer, link] {
            let roots = PlistHelpers.applicationRoots(from: app.path + "/Contents/Helper.APP/Contents/MacOS/tool")
            precondition(roots.last?.resolvingSymlinksInPath().path == outer.resolvingSymlinksInPath().path)
            precondition(roots.first?.resolvingSymlinksInPath().path == helper.resolvingSymlinksInPath().path)
        }
    }

    static func checkAgentProtection() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".app")
        let middle = root.appendingPathComponent("Contents/Menu.app")
        let inner = middle.appendingPathComponent("Contents/Helper.app")
        let executable = inner.appendingPathComponent("Contents/MacOS/tool")
        try fm.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try Data().write(to: executable)
        let menuID = "org.example.Menu"
        let plist = middle.appendingPathComponent("Contents/Info.plist")
        func writeMenu(_ agent: Bool) throws {
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": menuID, "LSUIElement": agent], format: .xml, options: 0
            )
            try data.write(to: plist)
        }
        try writeMenu(false)
        let roots = PlistHelpers.applicationRoots(from: executable.path)
        precondition(roots.map(\.path) == [inner.path, middle.path, root.path])
        precondition(roots.contains { PlistHelpers.isProtected(bundleURL: $0, bundleIDs: [menuID]) })

        func relevant(_ url: URL, _ ids: Set<String>?) -> Bool {
            LaunchAgentSuppressor.isRelevant(["RunAtLoad": true], program: url.path, root: root, protectedBundleIDs: ids)
        }
        precondition(relevant(executable, []))
        precondition(!relevant(executable, [menuID]))
        try writeMenu(true)
        precondition(!relevant(executable, []))
        precondition(relevant(executable, nil))
        let alias = root.appendingPathComponent("Contents/alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: executable)
        precondition(!relevant(alias, []))
        precondition(!relevant(root.appendingPathComponent("Contents/MacOS/Dock"), nil))
        precondition(!relevant(root.appendingPathComponent("Contents/../outside"), nil))
    }

    static func checkTargetIdentity() throws {
        // Read only. A headless session may have no eligible application.
        let rows = try ProcessEnumerator.collectUserKillCandidates(aggressive: true, protectedBundleIDs: [])
        guard let app = rows.compactMap({ $0.path.flatMap(PlistHelpers.topLevelApplicationRoot) })
            .first(where: { PlistHelpers.bundleIdentifier(bundleURL: $0) != nil }) else { return }
        let staleSelection = try ProcessEnumerator.collectApplicationKillCandidates(
            bundleID: "org.example." + UUID().uuidString, appURL: app
        )
        precondition(staleSelection.isEmpty)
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
