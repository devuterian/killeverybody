import AppKit
import SwiftUI

/// 앱 전역 설정 저장소(한 인스턴스).
enum KillEverybodySession {
    static let settings = SettingsStore()
}

/// 메인 창 없이 투명 윈도우에 `NSAlert`를 띄워 킬 플로를 돌립니다.
final class KillModalFlow: NSObject, NSWindowDelegate {
    static let shared = KillModalFlow()

    private var settings: SettingsStore!
    private var settingsWindow: NSWindow?

    private struct KillResultSummary {
        let attemptedCount: Int
        let failureDetails: [(pid: Int32, reason: String)]
        let agentFailureDetails: [LaunchAgentSuppressor.Failure]

        var successCount: Int { attemptedCount - failureDetails.count }
        let failedProcesses: [ProcessIdentity]
        var needsAdminRetry: Bool { !failureDetails.isEmpty }
        var hasFailures: Bool { !failureDetails.isEmpty || !agentFailureDetails.isEmpty }
    }

    func attachAndStart(settings: SettingsStore) {
        self.settings = settings
        Task { @MainActor in
            await settings.loginTask?.value
            self.showMainPrompt()
        }
    }

    private func showMainPrompt() {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let suspended = try ProcessEnumerator.collectSuspendedApplications()
                DispatchQueue.main.async { self.presentMainPrompt(suspended: suspended) }
            } catch { self.reportSnapshotFailure() }
        }
    }

    private func reportSnapshotFailure() {
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = self.settings.text(.snapshotFailed)
            alert.alertStyle = .warning
            alert.addButton(withTitle: self.settings.text(.ok))
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    private func presentMainPrompt(suspended: SuspendedApplicationSnapshot) {
        NSApp.activate(ignoringOtherApps: true)

        if !suspended.isEmpty {
            presentRecoveryPrompt(suspended: suspended)
            return
        }

        let alert = NSAlert()
        alert.messageText = settings.text(.mainPrompt)
        alert.informativeText = ""
        alert.alertStyle = .warning
        alert.icon = NSApp.applicationIconImage
        
        let killAllBtn = alert.addButton(withTitle: settings.text(.killEverybody))
        killAllBtn.hasDestructiveAction = true
        alert.addButton(withTitle: settings.text(.spareSome))
        alert.addButton(withTitle: settings.text(.settings))
        let cancelButton = alert.addButton(withTitle: settings.text(.cancel))
        cancelButton.keyEquivalent = "\u{1b}"

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            startKill(aggressive: true)
        case .alertSecondButtonReturn:
            startKill(aggressive: false)
        case .alertThirdButtonReturn:
            showSettingsWindow()
        case NSApplication.ModalResponse(
            rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3
        ):
            NSApp.terminate(nil)
        default:
            showMainPrompt()
        }
    }

    private func presentRecoveryPrompt(suspended: SuspendedApplicationSnapshot) {
        let alert = NSAlert()
        alert.messageText = suspended.applicationCount == 1
            ? settings.text(.suspendedAppFound)
            : settings.format(.suspendedAppsFound, suspended.applicationCount)
        alert.informativeText = settings.text(.killOrRevivePrompt)
        alert.alertStyle = .warning
        alert.icon = NSApp.applicationIconImage

        let reviveButton = alert.addButton(withTitle: settings.text(.reviveEverybody))
        reviveButton.keyEquivalent = "\r"
        reviveButton.isBordered = false
        reviveButton.wantsLayer = true
        reviveButton.layer?.backgroundColor = NSColor.systemBlue.cgColor
        reviveButton.layer?.cornerRadius = 14
        reviveButton.contentTintColor = .white
        reviveButton.heightAnchor.constraint(equalToConstant: 28).isActive = true
        let killAllButton = alert.addButton(withTitle: settings.text(.killEverybody))
        killAllButton.hasDestructiveAction = true
        alert.addButton(withTitle: settings.text(.settings))
        let cancelButton = alert.addButton(withTitle: settings.text(.cancel))
        cancelButton.keyEquivalent = "\u{1b}"

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            resumeSuspendedApplications(suspended)
        case .alertSecondButtonReturn:
            startKill(aggressive: true)
        case .alertThirdButtonReturn:
            showSettingsWindow()
        case NSApplication.ModalResponse(
            rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3
        ):
            NSApp.terminate(nil)
        default:
            showMainPrompt()
        }
    }

    private func resumeSuspendedApplications(_ suspended: SuspendedApplicationSnapshot) {
        DispatchQueue.global(qos: .userInitiated).async {
            let failures = KillExecutor.resumeLocally(processes: suspended.processes)
            Thread.sleep(forTimeInterval: 0.35)
            guard let snapshot = try? ProcessEnumerator.collectSuspendedApplications() else {
                self.reportSnapshotFailure()
                return
            }
            let stillSuspended = Set(snapshot.processes).intersection(suspended.processes).map(\.pid)
            let failedPIDs = Set(failures.map(\.0)).union(stillSuspended)
            DispatchQueue.main.async {
                guard !failedPIDs.isEmpty else {
                    NSApp.terminate(nil)
                    return
                }
                self.showResumeFailure(count: failedPIDs.count)
            }
        }
    }

    private func showResumeFailure(count: Int) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = settings.text(.reviveFailed)
        alert.informativeText = settings.format(.reviveFailureDetail, count)
        alert.alertStyle = .warning
        alert.addButton(withTitle: settings.text(.ok))
        _ = alert.runModal()
        NSApp.terminate(nil)
    }

    private func startKill(aggressive: Bool) {
        let protected = settings.protectedBundleIDs()
        DispatchQueue.global(qos: .userInitiated).async {
            guard let list = try? ProcessEnumerator.collectUserKillCandidates(
                aggressive: aggressive,
                protectedBundleIDs: protected
            ) else { self.reportSnapshotFailure(); return }
            DispatchQueue.main.async {
                self.presentAfterEnumerate(list: list, protectedBundleIDs: aggressive ? nil : protected)
            }
        }
    }

    private func presentAfterEnumerate(list: [KillCandidate], protectedBundleIDs: Set<String>?) {
        NSApp.activate(ignoringOtherApps: true)

        if list.isEmpty {
            NSApp.terminate(nil)
            return
        }

        let processes = list.map(\.identity)
        let bundleIDs = Set(list.compactMap(\.bundleID))
        DispatchQueue.global(qos: .userInitiated).async {
            let agentFailures = LaunchAgentSuppressor.bootout(
                bundleIDs: bundleIDs, protectedBundleIDs: protectedBundleIDs
            )
            let failures = KillExecutor.killLocally(processes: processes)
            let failedIDs = Set(failures.map(\.0))
            let summary = KillResultSummary(
                attemptedCount: processes.count,
                failureDetails: failures,
                agentFailureDetails: agentFailures,
                failedProcesses: processes.filter { failedIDs.contains($0.pid) }
            )
            DispatchQueue.main.async {
                self.showKillResult(summary: summary)
            }
        }
    }

    private func showKillResult(summary: KillResultSummary) {
        NSApp.activate(ignoringOtherApps: true)

        guard summary.hasFailures else {
            NSApp.terminate(nil)
            return
        }

        let processMessage = summary.failureDetails.prefix(5)
            .map { "\($0.0): \($0.1)" }
            .joined(separator: "; ")
        let agentMessage = summary.agentFailureDetails.prefix(3)
            .map { "\($0.label): \($0.reason)" }
            .joined(separator: "; ")
        let details = [processMessage, agentMessage].filter { !$0.isEmpty }.joined(separator: "\n")

        let alert = NSAlert()
        alert.messageText = settings.text(.someAppsRemain)
        alert.informativeText = settings.format(
            .killResult,
            summary.successCount,
            summary.failureDetails.count,
            summary.agentFailureDetails.count,
            details
        )
        alert.alertStyle = .warning
        alert.addButton(withTitle: settings.text(.ok))
        if summary.needsAdminRetry {
            let retry = alert.addButton(withTitle: settings.text(.retryAsAdmin))
            retry.hasDestructiveAction = true
        }

        let response = alert.runModal()
        if summary.needsAdminRetry, response == .alertSecondButtonReturn {
            retryFailedKillsWithAdmin(summary: summary)
            return
        }
        NSApp.terminate(nil)
    }

    private func retryFailedKillsWithAdmin(summary: KillResultSummary) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try KillExecutor.killWithAdmin(processes: summary.failedProcesses)
                DispatchQueue.main.async {
                    self.showAdminRetryResult(error: nil, retriedCount: summary.failedProcesses.count)
                }
            } catch {
                DispatchQueue.main.async {
                    self.showAdminRetryResult(error: error, retriedCount: summary.failedProcesses.count)
                }
            }
        }
    }

    private func showAdminRetryResult(error: Error?, retriedCount: Int) {
        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        if let error {
            alert.messageText = settings.text(.adminRetryFailed)
            if let killError = error as? KillError, case .scriptCreationFailed = killError {
                alert.informativeText = settings.text(.appleScriptCreationFailed)
            } else {
                alert.informativeText = error.localizedDescription
            }
            alert.alertStyle = .warning
        } else {
            alert.messageText = settings.text(.adminRetrySent)
            alert.informativeText = settings.format(.adminRetryDetail, retriedCount)
            alert.alertStyle = .informational
        }
        alert.addButton(withTitle: settings.text(.ok))
        _ = alert.runModal()
        NSApp.terminate(nil)
    }

    private func showSettingsWindow() {
        settings.catalogRevision &+= 1
        if let settingsWindow {
            settingsWindow.title = "killeverybody"
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "killeverybody"
        window.minSize = NSSize(width: 560, height: 460)
        window.contentView = NSHostingView(
            rootView: SettingsRootView().environmentObject(settings)
        )
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        settingsWindow = window
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        Task { @MainActor in
            await settings.loginTask?.value
            self.showMainPrompt()
        }
        return false
    }
}
