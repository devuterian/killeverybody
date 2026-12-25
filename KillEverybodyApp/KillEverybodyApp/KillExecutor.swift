import AppKit
import Darwin
import Foundation

enum KillExecutor {
    private static let chunkSize = 80

    static func killLocally(processes: [ProcessIdentity]) -> [(pid_t, String)] {
        send(SIGKILL, to: processes)
    }

    static func resumeLocally(processes: [ProcessIdentity]) -> [(pid_t, String)] {
        send(SIGCONT, to: processes)
    }

    private static func send(_ signal: Int32, to processes: [ProcessIdentity]) -> [(pid_t, String)] {
        var failures: [(pid_t, String)] = []
        for process in processes {
            let pid = process.pid
            guard pid > 0, ProcessIdentity.read(pid, requireStopped: signal == SIGCONT) == process else { continue }
            if kill(pid, signal) != 0 {
                if errno == ESRCH { continue }
                let err = String(cString: strerror(errno))
                failures.append((pid, err))
            }
        }
        return failures
    }

    /// osascript 관리자 권한. 긴 인자는 청크로 나눈다.
    static func killWithAdmin(processes: [ProcessIdentity]) throws {
        func current(_ item: ProcessIdentity) -> Bool {
            item.pid > 0 && ProcessIdentity.read(item.pid) == item
        }
        guard processes.contains(where: current) else { return }
        // Do not carry a PID list across the interactive authorization prompt.
        try runAsAdmin("/usr/bin/true")
        for chunk in processes.chunked(into: chunkSize) {
            let live = chunk.filter(current)
            guard !live.isEmpty else { continue }
            let args = live.map { String($0.pid) }.joined(separator: " ")
            do {
                try runAsAdmin("/bin/kill -9 \(args)")
            } catch {
                if live.contains(where: current) { throw error }
            }
        }
    }

    private static func runAsAdmin(_ command: String) throws {
        let source = "do shell script \"\(command)\" with administrator privileges"
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { throw KillError.scriptCreationFailed }
        _ = script.executeAndReturnError(&error)
        if let error, error.count > 0 {
            let msg = (error[NSAppleScript.errorMessage] as? String) ?? String(describing: error)
            throw KillError.appleScriptFailed(msg)
        }
    }
}

enum KillError: LocalizedError {
    case scriptCreationFailed
    case appleScriptFailed(String)

    var errorDescription: String? {
        switch self {
        case .scriptCreationFailed:
            return "AppleScript를 만들 수 없습니다."
        case .appleScriptFailed(let s):
            return s
        }
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var out: [[Element]] = []
        var i = startIndex
        while i < endIndex {
            let j = index(i, offsetBy: size, limitedBy: endIndex) ?? endIndex
            out.append(Array(self[i ..< j]))
            i = j
        }
        return out
    }
}
