import AppKit
import Darwin
import Foundation

enum KillScope: String, CaseIterable, Identifiable {
    case guiOnly
    case userProcesses
    case adminUserProcesses

    var id: String { rawValue }

    var title: String {
        switch self {
        case .guiOnly: return "GUI 앱만"
        case .userProcesses: return "현재 사용자 프로세스 전체"
        case .adminUserProcesses: return "관리자 권한(실험적)"
        }
    }

    var detail: String {
        switch self {
        case .guiOnly:
            return "실행 중인 앱만 대상으로 합니다. 시스템 필수·에이전트·메뉴 막대 쪽(설정·프리셋·LSUIElement)은 제외합니다."
        case .userProcesses:
            return "현재 로그인 사용자 UID와 같은 프로세스를 대상으로 합니다. denylist·에이전트·보호 번들은 제외합니다."
        case .adminUserProcesses:
            return "대상 목록은 「현재 사용자 프로세스 전체」와 동일합니다. kill에 관리자 암호를 사용합니다. 비권장·실험용입니다."
        }
    }

    var usesAdminShell: Bool {
        self == .adminUserProcesses
    }
}

struct KillCandidate: Identifiable, Hashable {
    let identity: ProcessIdentity
    var id: Int32 { identity.pid }
    var pid: pid_t { id }
    let name: String
    let path: String?
    let bundleID: String?
    let reason: String

    var subtitle: String {
        var parts: [String] = []
        if let p = path { parts.append(p) }
        if let b = bundleID { parts.append(b) }
        return parts.joined(separator: " · ")
    }
}

struct SuspendedApplicationSnapshot {
    let applicationCount: Int
    let processes: [ProcessIdentity]

    var isEmpty: Bool { processes.isEmpty }
}

struct ProcessIdentity: Hashable {
    let pid: pid_t
    let uid: uid_t
    let seconds: UInt64
    let microseconds: UInt64

    static func read(_ pid: pid_t, requireStopped: Bool = false) -> Self? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_start_tvsec > 0,
              !requireStopped || info.pbi_status == SSTOP else { return nil }
        return Self(pid: pid, uid: info.pbi_uid, seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec)
    }
}

enum ProcessEnumerator {
    private static var ownBundleID: String? { Bundle.main.bundleIdentifier }

    static func collectCandidates(
        scope: KillScope,
        protectedBundleIDs: Set<String>,
        excludingPID: pid_t = getpid()
    ) throws -> [KillCandidate] {
        switch scope {
        case .guiOnly:
            return try collectGUI(protectedBundleIDs: protectedBundleIDs, excludingPID: excludingPID)
        case .userProcesses, .adminUserProcesses:
            return try collectUserProcesses(
                protectedBundleIDs: protectedBundleIDs,
                respectUserAndAgentProtection: true,
                excludingPID: excludingPID
            )
        }
    }

    /// 메인 창 두 모드: `aggressive`면 denylist만 제외, `moderate`면 예외·LSUIElement·메뉴바 보호 유지.
    static func collectUserKillCandidates(
        aggressive: Bool,
        protectedBundleIDs: Set<String>,
        excludingPID: pid_t = getpid()
    ) throws -> [KillCandidate] {
        try collectApplicationProcesses(
            protectedBundleIDs: protectedBundleIDs,
            respectUserAndAgentProtection: !aggressive,
            excludingPID: excludingPID
        )
    }

    /// 예외 목록의 한 앱만 강제 종료할 때 사용한다. 선택한 앱과 자식 프로세스만 반환한다.
    static func collectApplicationKillCandidates(
        bundleID: String,
        appURL: URL? = nil,
        excludingPID: pid_t = getpid()
    ) throws -> [KillCandidate] {
        try collectApplicationProcesses(
            protectedBundleIDs: [],
            respectUserAndAgentProtection: false,
            targetBundleID: bundleID,
            targetURL: appURL,
            excludingPID: excludingPID
        )
    }

    private static let shells: Set<String> = [
        "zsh", "bash", "sh", "fish", "tcsh", "csh", "dash", "ksh", "nu", "pwsh", "login",
    ]

    private struct Tree {
        let rows: [pid_t: PSRow]
        let children: [pid_t: [PSRow]]
        let apps: [NSRunningApplication]

        init() throws {
            let snapshot = try parsePS()
            rows = Dictionary(snapshot.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
            children = Dictionary(grouping: snapshot, by: \.ppid)
            apps = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && $0.processIdentifier > 0 }
        }

        func subtree(_ roots: Set<pid_t>) -> Set<pid_t> {
            var pending = Array(roots)
            var seen = Set<pid_t>()
            while let pid = pending.popLast() {
                guard seen.insert(pid).inserted else { continue }
                pending.append(contentsOf: children[pid, default: []].map(\.pid))
            }
            return seen
        }

        func protectedPIDs(_ ids: Set<String>, moderate: Bool, excludingPID: pid_t) -> Set<pid_t> {
            var roots: Set<pid_t> = [excludingPID]
            var cache: [URL: Bool] = [:]
            func protected(_ url: URL) -> Bool {
                if let cached = cache[url] { return cached }
                let result = PlistHelpers.bundleIdentifier(bundleURL: url).map(ids.contains) == true
                    || PlistHelpers.isLSUIElement(bundleURL: url)
                cache[url] = result
                return result
            }
            for app in apps {
                if let id = app.bundleIdentifier, id == ownBundleID || (moderate && ids.contains(id)) {
                    roots.insert(app.processIdentifier)
                }
                if moderate, let url = app.bundleURL, protected(url) { roots.insert(app.processIdentifier) }
            }
            for row in rows.values {
                if DenyList.isDenied(comm: row.name, path: row.path) {
                    roots.insert(row.pid)
                } else if moderate, row.bundles.contains(where: protected) {
                    roots.insert(row.pid)
                }
            }
            return subtree(roots)
        }
    }

    static func collectSuspendedApplications(excludingPID: pid_t = getpid()) throws -> SuspendedApplicationSnapshot {
        let tree = try Tree()
        // A job can itself be registered with NSWorkspace; prune it even as a separate seed.
        let shellRoots = tree.rows.values.filter { row in
            shells.contains(row.name.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "-")))
        }
        let blocked = tree.subtree(Set(shellRoots.map(\.pid)).union([excludingPID]))
        var applications = Set<String>()
        var stopped = Set<ProcessIdentity>()
        for app in tree.apps where app.activationPolicy != .prohibited {
            let seed = app.processIdentifier
            guard let root = tree.rows[seed]?.root, root.pathExtension.lowercased() == "app" else { continue }
            if let ownBundleID, app.bundleIdentifier == ownBundleID { continue }
            var pending = [seed]
            var seen = Set<pid_t>()
            while let pid = pending.popLast() {
                guard seen.insert(pid).inserted, !blocked.contains(pid), let row = tree.rows[pid],
                      row.root?.path == root.path, let identity = row.identity else { continue }
                pending.append(contentsOf: tree.children[pid, default: []].map(\.pid))
                if row.state.first == "T" {
                    applications.insert(root.path)
                    stopped.insert(identity)
                }
            }
        }
        return SuspendedApplicationSnapshot(applicationCount: applications.count, processes: stopped.sorted { $0.pid < $1.pid })
    }

    private static func collectApplicationProcesses(
        protectedBundleIDs: Set<String>,
        respectUserAndAgentProtection: Bool,
        targetBundleID: String? = nil,
        targetURL: URL? = nil,
        excludingPID: pid_t
    ) throws -> [KillCandidate] {
        let tree = try Tree()
        let blocked = tree.protectedPIDs(protectedBundleIDs, moderate: respectUserAndAgentProtection, excludingPID: excludingPID)
        let targetPath = targetURL?.resolvingSymlinksInPath().path
        var candidates: [pid_t: KillCandidate] = [:]
        for app in tree.apps where app.activationPolicy != .prohibited {
            let seed = app.processIdentifier
            guard !blocked.contains(seed), let row = tree.rows[seed], row.identity != nil else { continue }
            let root = row.root ?? app.bundleURL
            let owner = root.flatMap(PlistHelpers.bundleIdentifier) ?? app.bundleIdentifier
            if let targetPath {
                guard root?.resolvingSymlinksInPath().path == targetPath else { continue }
            } else if let targetBundleID, owner != targetBundleID && app.bundleIdentifier != targetBundleID { continue }
            let name = root.map { FileManager.default.displayName(atPath: $0.path) } ?? app.localizedName ?? row.name
            var pending = [seed]
            var seen = Set<pid_t>()
            while let pid = pending.popLast() {
                guard seen.insert(pid).inserted, !blocked.contains(pid), let item = tree.rows[pid],
                      let identity = item.identity else { continue }
                if let targetPath, let other = item.root, other.resolvingSymlinksInPath().path != targetPath { continue }
                pending.append(contentsOf: tree.children[pid, default: []].map(\.pid))
                candidates[pid] = KillCandidate(identity: identity, name: pid == seed ? name : item.name,
                    path: item.path, bundleID: owner, reason: "앱 \(name)")
            }
        }
        return candidates.values.sorted { $0.pid < $1.pid }
    }

    private static func collectGUI(protectedBundleIDs: Set<String>, excludingPID: pid_t) throws -> [KillCandidate] {
        let tree = try Tree()
        let blocked = tree.protectedPIDs(protectedBundleIDs, moderate: true, excludingPID: excludingPID)
        return tree.apps.compactMap { app -> KillCandidate? in
            let pid = app.processIdentifier
            guard !blocked.contains(pid), let row = tree.rows[pid], let identity = row.identity else { return nil }
            return KillCandidate(identity: identity, name: app.localizedName ?? row.name, path: row.path,
                                 bundleID: app.bundleIdentifier, reason: "GUI 앱")
        }.sorted { $0.pid < $1.pid }
    }

    private static func collectUserProcesses(
        protectedBundleIDs: Set<String>, respectUserAndAgentProtection: Bool, excludingPID: pid_t
    ) throws -> [KillCandidate] {
        let tree = try Tree()
        let blocked = tree.protectedPIDs(protectedBundleIDs, moderate: respectUserAndAgentProtection, excludingPID: excludingPID)
        return tree.rows.values.compactMap { row -> KillCandidate? in
            guard !blocked.contains(row.pid), let identity = row.identity else { return nil }
            return KillCandidate(identity: identity, name: row.name, path: row.path,
                                 bundleID: row.root.flatMap(PlistHelpers.bundleIdentifier), reason: "UID \(row.uid)")
        }.sorted { $0.pid < $1.pid }
    }

    private struct PSRow {
        let pid: pid_t
        let ppid: pid_t
        let uid: uid_t
        let state: String
        let name: String
        let path: String?
        let identity: ProcessIdentity?
        var root: URL? { path.flatMap(PlistHelpers.topLevelApplicationRoot) }
        var bundles: [URL] {
            guard let path else { return [] }
            let roots = PlistHelpers.applicationRoots(from: path)
            return [roots.outermost, roots.innermost].compactMap { $0 }
        }
    }

    enum SnapshotError: Error { case invalidOutput, failed(Int32) }

    static func command(_ column: Substring, executablePath: String?) -> (name: String, path: String?) {
        // maxSplits leaves the state column's padding before comm.
        let comm = column.drop(while: \.isWhitespace)
        let path = executablePath ?? (comm.hasPrefix("/") ? String(comm) : nil)
        return (((path ?? String(comm)) as NSString).lastPathComponent, path)
    }

    private static func parsePS() throws -> [PSRow] {
        var cutoff = timeval()
        gettimeofday(&cutoff, nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-axo", "pid=,ppid=,uid=,state=,comm="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        // Avoid waitUntilExit's run-loop delay on the CLI main thread. Drain stdout before waiting.
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        exited.wait()
        guard p.terminationReason == .exit, p.terminationStatus == 0 else { throw SnapshotError.failed(p.terminationStatus) }
        guard let s = String(data: data, encoding: .utf8) else { throw SnapshotError.invalidOutput }

        let uid = getuid()
        var rows: [PSRow] = []
        for line in s.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let parts = trimmed.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard parts.count >= 5,
                  let pid = Int32(parts[0]),
                  let ppid = Int32(parts[1]),
                  let u = UInt32(parts[2])
            else { continue }
            guard pid > 0, u == uid else { continue }
            // Keep edges even when identity cannot be verified, but never signal such rows.
            let identity = ProcessIdentity.read(pid).flatMap { value -> ProcessIdentity? in
                guard value.uid == u, (value.seconds, value.microseconds) < (UInt64(cutoff.tv_sec), UInt64(cutoff.tv_usec)) else { return nil }
                return value
            }
            let (name, path) = command(parts[4], executablePath: ProcPath.path(for: pid))
            rows.append(PSRow(pid: pid, ppid: ppid, uid: u, state: String(parts[3]), name: name, path: path, identity: identity))
        }
        guard rows.contains(where: { $0.pid == getpid() }) else { throw SnapshotError.invalidOutput }
        return rows
    }
}

enum ProcPath {
    static func path(for pid: pid_t) -> String? {
        let max = 4096 // PROC_PIDPATHINFO_MAXSIZE
        var buf = [CChar](repeating: 0, count: max)
        let n = buf.withUnsafeMutableBufferPointer { ptr in
            proc_pidpath(pid, ptr.baseAddress!, UInt32(max))
        }
        guard n > 0 else { return nil }
        return String(cString: buf)
    }
}
