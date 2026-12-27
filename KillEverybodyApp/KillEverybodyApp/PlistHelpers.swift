import Foundation

enum PlistHelpers {
    /// 번들 경로(…/Foo.app)에서 LSUIElement 여부.
    static func isLSUIElement(bundleURL: URL) -> Bool {
        let plist = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plist) as? [String: Any] else { return false }
        if let v = dict["LSUIElement"] as? Bool { return v }
        if let n = dict["LSUIElement"] as? NSNumber { return n.boolValue }
        // Some older apps store this flag as a string in Info.plist.
        if let text = dict["LSUIElement"] as? String {
            return ["1", "true", "yes"].contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        return false
    }

    static func isProtected(bundleURL: URL, bundleIDs: Set<String>) -> Bool {
        bundleIdentifier(bundleURL: bundleURL).map(bundleIDs.contains) == true
            || isLSUIElement(bundleURL: bundleURL)
    }

    /// 실행 파일에서 바깥 앱까지 중간에 있는 앱도 모두 보호 판정에 포함한다.
    static func applicationRoots(from path: String) -> [URL] {
        var url = URL(fileURLWithPath: path).standardizedFileURL
        var roots: [URL] = []
        while url.path != "/" {
            if url.pathExtension.lowercased() == "app" {
                roots.append(url)
            }
            let parent = url.deletingLastPathComponent()
            guard parent.path != url.path else { break }
            url = parent
        }
        return roots
    }

    /// 실행 파일이 Helper.app 안에 있어도 가장 바깥쪽 앱 번들을 반환한다.
    static func topLevelApplicationRoot(from path: String) -> URL? {
        applicationRoots(from: path).last
    }

    static func bundleIdentifier(bundleURL: URL) -> String? {
        if let id = Bundle(url: bundleURL)?.bundleIdentifier, !id.isEmpty {
            return id
        }
        let plist = bundleURL.appendingPathComponent("Contents/Info.plist")
        return (NSDictionary(contentsOf: plist) as? [String: Any])?["CFBundleIdentifier"] as? String
    }
}
