import Darwin
import Foundation

enum LaunchAgentSuppressor {
    struct Failure {
        let label: String
        let reason: String
    }

    /// 선택된 앱을 KeepAlive하는 서드파티 LaunchAgent를 현재 GUI 세션에서만 내린다.
    /// plist나 로그인 항목 자체는 바꾸지 않으므로 다음 로그인 때 원래대로 다시 올라온다.
    /// 단일 앱·강한 모드는 nil, 일반 모드는 비어 있어도 보호 목록을 전달한다.
    static func bootout(
        bundleIDs: Set<String>, appURL: URL? = nil, protectedBundleIDs: Set<String>? = nil
    ) -> [Failure] {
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
                      isRelevant(plist, program: program, root: appRoot, protectedBundleIDs: protectedBundleIDs),
                      let bundleID = PlistHelpers.bundleIdentifier(bundleURL: appRoot),
                      !bundleID.hasPrefix("com.apple."), bundleIDs.contains(bundleID)
                else { continue }

                if let reason = bootout(label: label, program: program) {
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

    static func isRelevant(
        _ plist: [String: Any], program: String, root: URL, protectedBundleIDs: Set<String>?
    ) -> Bool {
        let executable = URL(fileURLWithPath: program).resolvingSymlinksInPath()
        guard executable.path.hasPrefix(root.resolvingSymlinksInPath().path + "/Contents/"),
              !DenyList.isDenied(comm: executable.lastPathComponent, path: program) else { return false }
        // A selected app can host an independently protected login helper.
        if let ids = protectedBundleIDs, PlistHelpers.applicationRoots(from: executable.path).contains(where: {
            PlistHelpers.isProtected(bundleURL: $0, bundleIDs: ids)
        }) { return false }
        let keepAlive = plist["KeepAlive"] as? [String: Any]
        return plist["RunAtLoad"] as? Bool == true || plist["KeepAlive"] as? Bool == true
            || keepAlive?.isEmpty == false || FileManager.default.isExecutableFile(atPath: executable.path)
    }

    static func matchesProgram(_ program: String, in service: String) -> Bool {
        // Only the top-level field identifies the loaded executable. A label
        // may also occur in a stale plist or be shared across directories.
        let prefix = "\tprogram = "
        let fields = service.split(separator: "\n").filter { $0.hasPrefix(prefix) }
        guard fields.count == 1 else { return false }
        let loaded = String(fields[0].dropFirst(prefix.count))
        guard loaded.hasPrefix("/") else { return false }
        return URL(fileURLWithPath: loaded).resolvingSymlinksInPath().path
            == URL(fileURLWithPath: program).resolvingSymlinksInPath().path
    }

    private static func bootout(label: String, program: String) -> String? {
        let service = "gui/\(getuid())/\(label)"
        do {
            let check = try launchctl("print", service)
            // launchctl returns 113 (service not found) for an unloaded GUI service.
            if check.status == 113 { return nil }
            guard check.status == 0 else { return "launchctl: \(check.status)" }
            guard matchesProgram(program, in: check.message) else { return nil }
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
        let output = Pipe()
        if action == "print" {
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = output
        }
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
