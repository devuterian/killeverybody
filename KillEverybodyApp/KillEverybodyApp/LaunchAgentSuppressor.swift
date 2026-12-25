import Darwin
import Foundation

enum LaunchAgentSuppressor {
    struct Failure {
        let label: String
        let reason: String
    }

    /// 선택된 앱을 KeepAlive하는 서드파티 LaunchAgent를 현재 GUI 세션에서만 내린다.
    /// plist나 로그인 항목 자체는 바꾸지 않으므로 다음 로그인 때 원래대로 다시 올라온다.
    static func bootout(bundleIDs: Set<String>, appURL: URL? = nil) -> [Failure] {
        guard !bundleIDs.isEmpty else { return [] }
        let directories = [
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents"),
            URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true),
        ]
        var failures: [Failure] = []
        for directory in directories {
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in urls where url.pathExtension == "plist" {
                guard let plist = NSDictionary(contentsOf: url) as? [String: Any],
                      let label = plist["Label"] as? String,
                      !label.isEmpty, !label.contains("/"), !label.hasPrefix("com.apple."),
                      let program = programPath(from: plist),
                      program.hasPrefix("/"),
                      let appRoot = PlistHelpers.topLevelApplicationRoot(from: program),
                      appURL == nil || appRoot.resolvingSymlinksInPath().path == appURL?.resolvingSymlinksInPath().path,
                      isRelevant(plist, program: program, root: appRoot),
                      let bundleID = PlistHelpers.bundleIdentifier(bundleURL: appRoot),
                      !bundleID.hasPrefix("com.apple."), bundleIDs.contains(bundleID)
                else { continue }

                if let reason = bootout(label: label) {
                    failures.append(Failure(label: label, reason: reason))
                }
            }
        }
        return failures
    }

    private static func programPath(from plist: [String: Any]) -> String? {
        if let program = plist["Program"] as? String { return program }
        return (plist["ProgramArguments"] as? [String])?.first
    }

    private static func isRelevant(_ plist: [String: Any], program: String, root: URL) -> Bool {
        let executable = URL(fileURLWithPath: program).resolvingSymlinksInPath()
        guard executable.path.hasPrefix(root.resolvingSymlinksInPath().path + "/Contents/") else { return false }
        let keepAlive = plist["KeepAlive"] as? [String: Any]
        return plist["RunAtLoad"] as? Bool == true || plist["KeepAlive"] as? Bool == true
            || keepAlive?.isEmpty == false || FileManager.default.isExecutableFile(atPath: executable.path)
    }

    private static func bootout(label: String) -> String? {
        let service = "gui/\(getuid())/\(label)"
        do {
            let check = try launchctl("print", service)
            // launchctl returns 113 (service not found) for an unloaded GUI service.
            if check.status == 113 { return nil }
            guard check.status == 0 else { return check.message.isEmpty ? "launchctl: \(check.status)" : check.message }
            let result = try launchctl("bootout", service)
            guard result.status != 0, result.status != 113 else { return nil }
            if try launchctl("print", service).status == 113 { return nil }
            return result.message.isEmpty ? "launchctl: \(result.status)" : result.message
        } catch {
            return error.localizedDescription
        }
    }

    private static func launchctl(_ action: String, _ service: String) throws -> (status: Int32, message: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = [action, service]
        let errors = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errors
        try process.run()
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
