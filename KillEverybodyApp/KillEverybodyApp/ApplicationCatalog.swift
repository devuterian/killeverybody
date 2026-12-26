import AppKit
import CoreServices
import Foundation

struct ApplicationInfo: Identifiable, Hashable {
    var id: String { url.path }
    let automaticallyProtected: Bool
    let bundleID: String
    let name: String
    let url: URL
    let isRunning: Bool
    let isLoginItem: Bool
}

enum LoginItemProvider {
    static func applicationURLs() -> [URL]? {
        // `sfltool dumpbtm` requires an administrator password on current macOS.
        // This read-only compatibility API exposes the visible login-app list
        // without requesting authorization.
        let listKind = kLSSharedFileListSessionLoginItems.takeUnretainedValue()
        guard let managedList = LSSharedFileListCreate(nil, listKind, nil) else { return nil }
        let list = managedList.takeRetainedValue()
        var seed: UInt32 = 0
        guard let managedSnapshot = LSSharedFileListCopySnapshot(list, &seed) else { return nil }
        let snapshot = managedSnapshot.takeRetainedValue()
        var urls: Set<URL> = []
        for index in 0..<CFArrayGetCount(snapshot) {
            let item = unsafeBitCast(
                CFArrayGetValueAtIndex(snapshot, index),
                to: LSSharedFileListItem.self
            )
            if let managedURL = LSSharedFileListItemCopyResolvedURL(item, 0, nil) {
                let url = managedURL.takeRetainedValue() as URL
                if url.pathExtension.lowercased() == "app" {
                    urls.insert(url.standardizedFileURL)
                }
            }
        }
        return Array(urls)
    }

    static func bundleIDs(from urls: [URL]) -> Set<String> {
        Set(urls.compactMap { url in
            let root = PlistHelpers.topLevelApplicationRoot(from: url.path) ?? url
            return PlistHelpers.bundleIdentifier(bundleURL: root)
        })
    }
}

enum ApplicationCatalog {
    static func runningPaths() -> Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard !app.isTerminated, let path = app.executableURL?.path ?? app.bundleURL?.path else { return nil }
            return (PlistHelpers.topLevelApplicationRoot(from: path) ?? app.bundleURL)?.resolvingSymlinksInPath().path
        })
    }

    static func load(loginItemBundleIDs: Set<String>) -> [ApplicationInfo] {
        let running = runningPaths()
        var urls = Set(running.map { URL(fileURLWithPath: $0, isDirectory: true) })
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true),
        ]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isApplicationKey]
        for root in roots where FileManager.default.fileExists(atPath: root.path) {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator where url.pathExtension.lowercased() == "app" {
                urls.insert(url.resolvingSymlinksInPath())
            }
        }

        var byPath: [String: ApplicationInfo] = [:]
        for url in urls {
            guard let bundleID = PlistHelpers.bundleIdentifier(bundleURL: url), !bundleID.isEmpty else { continue }
            let bundle = Bundle(url: url)
            let displayName = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            // Some system apps supply only a direction mark as their display name.
            let name = displayName.flatMap {
                $0.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters)).isEmpty ? nil : $0
            } ?? url.deletingPathExtension().lastPathComponent
            byPath[url.path] = ApplicationInfo(
                automaticallyProtected: PlistHelpers.isLSUIElement(bundleURL: url)
                    || bundleID == Bundle.main.bundleIdentifier
                    || DenyList.isDenied(comm: bundle?.executableURL?.lastPathComponent ?? name, path: nil),
                bundleID: bundleID,
                name: name,
                url: url,
                isRunning: running.contains(url.path),
                isLoginItem: loginItemBundleIDs.contains(bundleID)
            )
        }

        return byPath.values.sorted {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}
