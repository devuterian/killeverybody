import Darwin
import Foundation

/// Headless CLI: same app-centered enumeration as the GUI app, for terminals and CI on macOS.
@main
enum KillEverybodyCLI {
    static func main() {
        var aggressive = false
        var dryRun = true
        var jsonOut = false
        var policyPath: String?
        var confirmed = false
        var showHelp = false

        var argv = CommandLine.arguments.dropFirst()
        let flags = Set(argv)
        if flags.contains("--dry-run") && flags.contains("--execute") {
            fputs("killeverybody-cli: --dry-run and --execute cannot be combined\n", stderr)
            exit(2)
        }
        if !flags.isDisjoint(with: ["-m", "--moderate"]) && !flags.isDisjoint(with: ["-a", "--aggressive"]) {
            fputs("killeverybody-cli: --moderate and --aggressive cannot be combined\n", stderr)
            exit(2)
        }
        let checkPolicy = flags.contains("--check-policy")
        while let a = argv.popFirst() {
            if checkPolicy && !["--check-policy", "--json", "--help", "-h"].contains(a) {
                fputs("killeverybody-cli: use --check-policy PATH with only the optional --json flag\n", stderr)
                exit(2)
            }
            switch a {
            case "--help", "-h":
                showHelp = true
            case "--aggressive", "-a":
                aggressive = true
            case "--moderate", "-m":
                aggressive = false
            case "--execute":
                dryRun = false
            case "--dry-run":
                dryRun = true
            case "--json":
                jsonOut = true
            case "--policy", "--check-policy":
                guard let p = argv.popFirst(), !p.isEmpty, !p.hasPrefix("-"), policyPath == nil else {
                    fputs("killeverybody-cli: \(a) needs a path\n", stderr)
                    exit(2)
                }
                policyPath = p
            case "--yes":
                confirmed = true
            default:
                fputs("killeverybody-cli: unknown argument \(a)\n", stderr)
                exit(2)
            }
        }

        if showHelp {
            printHelp()
            exit(0)
        }

        if !dryRun, !confirmed {
            fputs(
                "killeverybody-cli: refusing --execute without --yes (this sends SIGKILL). Use --dry-run to list only.\n",
                stderr
            )
            exit(2)
        }

        var protected = MenubarProtectionPresets.bundleIDs
        if let policyPath {
            let policy = loadPolicy(policyPath)
            protected.formUnion(policy.exemptBundleIDs)
            protected.formUnion(policy.menubarStyleBundleIDs)
            if checkPolicy {
                printPolicyCheck(policy, protected: protected, json: jsonOut)
                return
            }
        }
        let list: [KillCandidate]
        do {
            list = try ProcessEnumerator.collectUserKillCandidates(aggressive: aggressive, protectedBundleIDs: protected)
        } catch {
            fputs("killeverybody-cli: cannot enumerate processes: \(error)\n", stderr)
            exit(1)
        }

        if jsonOut {
            printJSON(candidates: list, aggressive: aggressive, dryRun: dryRun)
        } else {
            printText(candidates: list, aggressive: aggressive, dryRun: dryRun)
        }

        if dryRun {
            exit(0)
        }

        let processes = list.map(\.identity)
        let bundleIDs = Set(list.compactMap(\.bundleID))
        let agentFailures = LaunchAgentSuppressor.bootout(
            bundleIDs: bundleIDs, protectedBundleIDs: aggressive ? nil : protected
        )
        let failures = KillExecutor.killLocally(processes: processes)
        if failures.isEmpty, agentFailures.isEmpty {
            fputs("killeverybody-cli: Processed \(processes.count) candidate(s).\n", stderr)
            exit(0)
        }
        for failure in agentFailures {
            fputs("killeverybody-cli: launchctl bootout \(failure.label): \(failure.reason)\n", stderr)
        }
        for (pid, err) in failures {
            fputs("killeverybody-cli: kill \(pid): \(err)\n", stderr)
        }
        exit(1)
    }

    private static func loadPolicy(_ path: String) -> PolicyDocument {
        do {
            return try PolicyDocument.read(from: URL(fileURLWithPath: path))
        } catch {
            fputs("killeverybody-cli: invalid policy: \(error.localizedDescription)\n", stderr)
            exit(2)
        }
    }

    private static func printPolicyCheck(_ policy: PolicyDocument, protected: Set<String>, json: Bool) {
        struct Rule: Encodable {
            let bundleID: String
            let sources: [String]
        }
        struct Preview: Encodable {
            let formatVersion: Int
            let mode = "moderate"
            let rules: [Rule]
        }
        let exemptions = Set(policy.exemptBundleIDs)
        let menu = Set(policy.menubarStyleBundleIDs)
        let rules = protected.sorted().map { id in
            var sources: [String] = []
            if exemptions.contains(id) { sources.append("exempt") }
            if menu.contains(id) { sources.append("menubar") }
            if MenubarProtectionPresets.bundleIDs.contains(id) { sources.append("preset") }
            return Rule(bundleID: id, sources: sources)
        }
        if json {
            printJSON(Preview(formatVersion: policy.formatVersion, rules: rules))
        } else {
            print("Valid policy (version \(policy.formatVersion)). Moderate mode only.")
            print("Bundle ID rules: \(rules.count) (including presets)")
            for rule in rules {
                print("\(rule.bundleID.debugDescription)\t\(rule.sources.joined(separator: ", "))")
            }
        }
    }

    private static func printText(candidates: [KillCandidate], aggressive: Bool, dryRun: Bool) {
        let mode = aggressive ? "aggressive (denylist only)" : "moderate (exempt · LSUIElement · menubar presets)"
        print("mode: \(mode)")
        print("action: \(dryRun ? "dry-run (no signals sent)" : "execute (SIGKILL)")")
        print("count: \(candidates.count)")
        for c in candidates {
            var line = "\(c.pid)\t\(c.name)"
            if let b = c.bundleID { line += "\t\(b)" }
            if let p = c.path { line += "\t\(p)" }
            print(line)
        }
    }

    private static func printJSON(candidates: [KillCandidate], aggressive: Bool, dryRun: Bool) {
        struct Row: Encodable {
            let pid: Int32
            let name: String
            let bundleID: String?
            let path: String?
            let reason: String
        }
        struct Payload: Encodable {
            let mode: String
            let dryRun: Bool
            let count: Int
            let candidates: [Row]
        }
        let rows = candidates.map {
            Row(pid: $0.pid, name: $0.name, bundleID: $0.bundleID, path: $0.path, reason: $0.reason)
        }
        let payload = Payload(
            mode: aggressive ? "aggressive" : "moderate",
            dryRun: dryRun,
            count: candidates.count,
            candidates: rows
        )
        printJSON(payload)
    }

    private static func printJSON(_ payload: some Encodable) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        if let data = try? enc.encode(payload), let s = String(data: data, encoding: .utf8) {
            print(s)
        }
    }

    private static func printHelp() {
        print(
            """
            killeverybody-cli — list or kill running apps and their child processes.

            Usage:
              killeverybody-cli [options]
              killeverybody-cli --check-policy PATH [--json]

            Options:
              -m, --moderate     Moderate mode: exempt bundles + LSUIElement + menubar presets (default)
              -a, --aggressive   Aggressive mode: every running app except fixed denylist
                  --dry-run      Print candidates only (default)
                  --execute      Boot out matching session agents, then send SIGKILL (requires --yes)
                  --yes          Confirm execute
                  --policy PATH  Merge exempt + menubar bundle IDs from policy JSON (app export format)
                  --check-policy PATH
                                 Validate policy and list moderate bundle ID rules without scanning processes
                  --json         JSON output (still obeys dry-run / execute)
              -h, --help         This message

            Does not read GUI UserDefaults; use --policy to match saved exemptions.

            Exit: 0 on success, 1 if any kill failed, 2 on usage or policy errors.
            """
        )
    }
}
