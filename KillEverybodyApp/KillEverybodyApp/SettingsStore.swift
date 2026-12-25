import Combine
import Foundation

final class SettingsStore: ObservableObject {
    private let exemptKey = "exemptBundleIDs"
    private let menubarKey = "menubarStyleBundleIDs"
    private let didSeedLoginItemsKey = "didSeedLoginItems"
    private let languageKey = "appLanguage"
    private let sortOrderKey = "appListSortOrder"

    @Published var appLanguage: AppLanguage {
        didSet { UserDefaults.standard.set(appLanguage.rawValue, forKey: languageKey) }
    }

    @Published var appListSortOrder: AppListSortOrder {
        didSet { UserDefaults.standard.set(appListSortOrder.rawValue, forKey: sortOrderKey) }
    }

    private var exemptIDs = Set<String>()
    private var menuIDs = Set<String>()

    @Published private(set) var exemptBundleIDs: [String] {
        didSet { exemptIDs = Set(exemptBundleIDs); save() }
    }

    @Published private(set) var menubarStyleBundleIDs: [String] {
        didSet { menuIDs = Set(menubarStyleBundleIDs); save() }
    }

    @Published private(set) var loginItemBundleIDs: Set<String>

    init() {
        let d = UserDefaults.standard
        appLanguage = AppLanguage(rawValue: d.string(forKey: languageKey) ?? "") ?? .korean
        appListSortOrder = AppListSortOrder(rawValue: d.string(forKey: sortOrderKey) ?? "") ?? .protectedFirst
        exemptBundleIDs = PolicyDocument.normalized(d.stringArray(forKey: exemptKey) ?? [])
        menubarStyleBundleIDs = PolicyDocument.normalized(d.stringArray(forKey: menubarKey) ?? [])
        loginItemBundleIDs = []
        exemptIDs = Set(exemptBundleIDs)
        menuIDs = Set(menubarStyleBundleIDs)
        loginTask = Task { @MainActor [weak self] in
            let ids = await Task.detached(priority: .userInitiated) {
                LoginItemProvider.applicationURLs().map(LoginItemProvider.bundleIDs)
            }.value
            guard let self else { return }
            defer { self.isLoadingLoginItems = false }
            guard let ids else { return }
            self.loginItemBundleIDs = ids
            let defaults = UserDefaults.standard
            guard !defaults.bool(forKey: self.didSeedLoginItemsKey) else { return }
            self.exemptBundleIDs = PolicyDocument.normalized(self.exemptBundleIDs + ids.sorted())
            defaults.set(true, forKey: self.didSeedLoginItemsKey)
        }
    }

    @Published private(set) var isLoadingLoginItems = true
    private(set) var loginTask: Task<Void, Never>?
    @Published var catalogRevision = 0

    func automaticProtection(_ app: ApplicationInfo) -> AppText? {
        if menuIDs.contains(app.bundleID) { return .menuProtection }
        if app.automaticallyProtected || MenubarProtectionPresets.bundleIDs.contains(app.bundleID) { return .autoProtection }
        return nil
    }

    func isProtected(_ app: ApplicationInfo) -> Bool {
        isExempt(app.bundleID) || automaticProtection(app) != nil
    }

    func text(_ key: AppText) -> String {
        appLanguage.text(key)
    }

    func format(_ key: AppText, _ arguments: CVarArg...) -> String {
        appLanguage.format(key, arguments: arguments)
    }

    /// 종료에서 제외할 번들 ID (예외 + 사용자 지정 메뉴바 취급 + 내장 프리셋).
    func protectedBundleIDs() -> Set<String> {
        exemptIDs.union(menuIDs)
            .union(MenubarProtectionPresets.bundleIDs)
    }

    func addExempt(_ id: String) {
        let t = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !exemptBundleIDs.contains(t) else { return }
        exemptBundleIDs.append(t)
    }

    func removeExempt(at offsets: IndexSet) {
        exemptBundleIDs.remove(atOffsets: offsets)
    }

    func isExempt(_ id: String) -> Bool {
        exemptIDs.contains(id)
    }

    func setExempt(_ id: String, enabled: Bool) {
        if enabled {
            addExempt(id)
        } else {
            exemptBundleIDs.removeAll { $0 == id }
        }
    }

    func addMenubarStyle(_ id: String) {
        let t = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !menubarStyleBundleIDs.contains(t) else { return }
        menubarStyleBundleIDs.append(t)
    }

    func removeMenubarStyle(at offsets: IndexSet) {
        menubarStyleBundleIDs.remove(atOffsets: offsets)
    }

    func applyImportedPolicy(_ doc: PolicyDocument) {
        UserDefaults.standard.set(true, forKey: didSeedLoginItemsKey)
        exemptBundleIDs = doc.exemptBundleIDs
        menubarStyleBundleIDs = doc.menubarStyleBundleIDs
    }

    func exportPolicyData() throws -> Data {
        try PolicyDocument.encodeDocument(exempt: exemptBundleIDs, menubarStyle: menubarStyleBundleIDs)
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(exemptBundleIDs, forKey: exemptKey)
        d.set(menubarStyleBundleIDs, forKey: menubarKey)
    }
}
