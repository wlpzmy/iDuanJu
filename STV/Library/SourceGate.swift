import Foundation
import LocalAuthentication
import Combine

struct HomeFolder: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var icon: String = "folder"
    var sourceKeys: [String]
    var lastActiveKey: String? = nil
    var locked: Bool = false
}

/// Which extra sources are visible. Adult long-video sites are OFF by default and only appear after
/// the user enables them in 我的 → 片源管理; an optional Face ID lock hides them again on every cold start.
@MainActor
final class SourceGate: ObservableObject {
    static let shared = SourceGate()

    @Published private(set) var enabled: Set<DramaSource>
    @Published private(set) var lockEnabled: Bool
    /// Session flag: Face ID passed since launch (always true when the lock is off).
    @Published private(set) var unlocked: Bool
    /// Adult Telegram channels (presets bhg1232 / NudefilmsTV, or channels the user marks adult).
    @Published private(set) var adultChannels: Bool
    /// Adult manga sources (none shipped yet; the switch gates any added later).
    @Published private(set) var adultManga: Bool
    /// 黄果 (视频站 / App 源 / AI 站) is 18+: hidden until switched on here, like the long-video sites.
    @Published private(set) var huangguo: Bool
    /// Persisted custom ordering of Home top-bar sources (keys from `HomeSource.key`). Empty = default order.
    @Published private(set) var homeOrder: [String]
    /// Sources folded off the Home top tab bar (still enabled for Search & 1-tap accessible in the Channel sheet).
    @Published private(set) var homeHidden: Set<String>
    /// Telegram-style custom folders on the Home top tab bar.
    @Published private(set) var homeFolders: [HomeFolder] = []
    /// User-defined short aliases for Home / Search source labels (`HomeSource.key -> alias`).
    @Published private(set) var homeAliases: [String: String] = [:]
    /// Persisted custom ordering of bottom navigation tabs (`home`, `discover`, `music`, `novel`, `profile`, plus foreign desktop keys). Empty = default order.
    @Published private(set) var bottomTabOrder: [String] = []
    /// Persisted custom display labels for bottom navigation tabs (`key -> label`, trimmed, max 12 chars).
    @Published private(set) var bottomTabLabels: [String: String] = [:]
    /// Starred source keys (`DramaSource.rawValue`) pinned to the front of Search source strip.
    @Published private(set) var pinnedSearchSources: [String] = []
    /// Session-unlocked folder IDs for folders with `locked == true`.
    @Published private(set) var unlockedFolderIDs: Set<String> = []
    /// User-configurable visibility for Home feature tabs (频道 / 漫画 / 小说 / 音乐 / TVBox) & MacCMS adapter.
    @Published private(set) var showChannelsTab: Bool
    @Published private(set) var showMangaTab: Bool
    @Published private(set) var showNovelTab: Bool
    @Published private(set) var showMusicTab: Bool
    /// Bottom tab / iPad rail TVBox entry. Default OFF (opt-in via 片源管理 or 频道开关).
    @Published private(set) var showTVBoxTab: Bool
    /// Built-in MacCMS (苹果 CMS 采集站) adapter visibility. Default OFF (opt-in via 片源管理).
    @Published private(set) var enableCMS: Bool
    /// Bumped after every state mutation so views observing `$revision` always read post-mutation values.
    @Published private(set) var revision = 0
    private let d = UserDefaults.standard
    private static let homeOrderKey = "stv.home.sourceOrder"
    private static let homeHiddenKey = "stv.home.hiddenSources"
    private static let homeFoldersKey = "stv.home.folders"
    private static let homeAliasesKey = "stv.home.sourceAliases"
    static let bottomTabOrderKey = "stv.home.bottomTabOrder"
    static let bottomTabLabelsKey = "stv.home.bottomTabLabels"
    private static let pinnedSearchKey = "stv.search.pinnedSources"
    nonisolated private static let aliasLock = NSLock()
    nonisolated(unsafe) private static var aliasSnap: [String: String] = [:]
    private static let showChannelsKey = "stv.home.showChannels"
    private static let showMangaKey = "stv.home.showManga"
    private static let showNovelKey = "stv.home.showNovel"
    private static let showMusicKey = "stv.home.showMusic"
    private static let showTVBoxKey = "stv.home.showTVBox"
    private static let enableCMSKey = "stv.sources.enableCMS"

    private init() {
        let raw = d.stringArray(forKey: "stv.sources.enabled") ?? []
        enabled = Set(raw.compactMap(DramaSource.init(rawValue:)).filter { $0.isDynamic || $0.isAdult })
        lockEnabled = d.bool(forKey: "stv.sources.lock")
        unlocked = !d.bool(forKey: "stv.sources.lock")
        adultChannels = d.bool(forKey: "stv.sources.adultChannels")
        adultManga = d.bool(forKey: "stv.sources.adultManga")
        huangguo = d.bool(forKey: "stv.sources.huangguo")
        homeOrder = d.stringArray(forKey: Self.homeOrderKey) ?? []
        homeHidden = Set(d.stringArray(forKey: Self.homeHiddenKey) ?? [])
        homeFolders = Self.decodeFolders(from: d.data(forKey: Self.homeFoldersKey))
        let loadedAliases = (d.dictionary(forKey: Self.homeAliasesKey) as? [String: String]) ?? [:]
        homeAliases = loadedAliases
        Self.updateAliasSnap(loadedAliases)
        bottomTabOrder = Self.sanitizeBottomTabOrder(d.stringArray(forKey: Self.bottomTabOrderKey) ?? [])
        bottomTabLabels = Self.sanitizeBottomTabLabels((d.dictionary(forKey: Self.bottomTabLabelsKey) as? [String: String]) ?? [:])
        pinnedSearchSources = d.stringArray(forKey: Self.pinnedSearchKey) ?? []
        showChannelsTab = (d.object(forKey: Self.showChannelsKey) as? Bool) ?? true
        showMangaTab = (d.object(forKey: Self.showMangaKey) as? Bool) ?? true
        showNovelTab = (d.object(forKey: Self.showNovelKey) as? Bool) ?? true
        showMusicTab = (d.object(forKey: Self.showMusicKey) as? Bool) ?? true
        showTVBoxTab = (d.object(forKey: Self.showTVBoxKey) as? Bool) ?? false
        enableCMS = (d.object(forKey: Self.enableCMSKey) as? Bool) ?? false
        #if DEBUG
        if ProcessInfo.processInfo.environment["STV_TAB"] == "1" { showTVBoxTab = true }
        if ProcessInfo.processInfo.environment["STV_CMS_FIXTURE"] == "1" { enableCMS = true }
        // Simulator screenshot hook: STV_SOURCES=jable,missav enables those sites for this run.
        if let e = ProcessInfo.processInfo.environment["STV_SOURCES"], !e.isEmpty {
            enabled = Set(e.split(separator: ",").compactMap { DramaSource(rawValue: String($0)) })
            huangguo = e.split(separator: ",").contains("huangguo")
            unlocked = true
        }
        if ProcessInfo.processInfo.environment["STV_ADULT_CHANNELS"] == "1" { adultChannels = true; unlocked = true }
        #endif
    }

    /// Sites currently shown in 首页 / 搜索 / 继续观看.
    /// Dynamic plugins & CMS sites already carry their own per-entry `enabled` switch in `PluginStore` / `CMSStore`
    /// (`Sites.all` includes only enabled entries); adult entries additionally require the 18+ lock to be open.
    var visibleSites: [DramaSource] {
        Sites.all.filter { s in
            if s.cmsKey != nil && !enableCMS { return false }
            if s.isDynamic { return !s.isAdult || unlocked }
            return unlocked && enabled.contains(s)
        }
    }
    var enabledCount: Int {
        enabled.filter { !$0.isDynamic }.count + Sites.all.filter { $0.isDynamic && ($0.cmsKey == nil || enableCMS) }.count
    }
    func isVisible(_ s: DramaSource) -> Bool {
        // TVBox sites follow the TVBox switch (default off) + adult lock.
        if s.isTVBox { return showTVBoxTab && (!s.isAdult || unlocked) }
        if s.cmsKey != nil && !enableCMS { return false }
        if s.isDynamic { return (!s.isAdult || unlocked) && Sites.all.contains(s) }
        return s == .huangguo ? showHuangguo : s.isBuiltin || (unlocked && enabled.contains(s))
    }
    /// Series-level check: Telegram videos from adult channels follow the adult-channel switch.
    func isVisible(_ s: HGSeries) -> Bool {
        guard s.source == .telegram else { return isVisible(s.source) }
        return !(s.tags.contains(TGVideoProvider.adultTag)) || showAdultChannels
    }
    /// Sources offered in the search tab strip (installed video/shortdrama plugins + CMS sites, plus live plugins that support `search`).
    var searchSources: [DramaSource] {
        visibleSites.filter { s in
            guard let pid = s.pluginID, s.isLivePlugin else { return true }
            return PluginRuntime.supportsCapability(pid, "search")
        }
    }
    /// VOD-only sources eligible for cross-source drama switching (`换源`), excluding `type: "live"` plugins.
    var vodSwitchSources: [DramaSource] {
        let vodIDs = Set(PluginStore.vodPlugins().map(\.id))
        return searchSources.filter { s in
            guard let pid = s.pluginID else { return true }
            return vodIDs.contains(pid)
        }
    }

    var showAdultChannels: Bool { unlocked && adultChannels }
    var showAdultManga: Bool { unlocked && adultManga }
    var showHuangguo: Bool { unlocked && huangguo }
    func setHuangguo(_ on: Bool) { huangguo = on; d.set(on, forKey: "stv.sources.huangguo"); revision += 1 }
    func setAdultChannels(_ on: Bool) { adultChannels = on; d.set(on, forKey: "stv.sources.adultChannels"); revision += 1 }
    func setAdultManga(_ on: Bool) { adultManga = on; d.set(on, forKey: "stv.sources.adultManga"); revision += 1 }
    func setShowChannelsTab(_ on: Bool) { showChannelsTab = on; d.set(on, forKey: Self.showChannelsKey); revision += 1 }
    func setShowMangaTab(_ on: Bool) { showMangaTab = on; d.set(on, forKey: Self.showMangaKey); revision += 1 }
    func setShowNovelTab(_ on: Bool) { showNovelTab = on; d.set(on, forKey: Self.showNovelKey); revision += 1 }
    func setShowMusicTab(_ on: Bool) { showMusicTab = on; d.set(on, forKey: Self.showMusicKey); revision += 1 }
    func setShowTVBoxTab(_ on: Bool) { showTVBoxTab = on; d.set(on, forKey: Self.showTVBoxKey); revision += 1 }
    func setEnableCMS(_ on: Bool) { enableCMS = on; d.set(on, forKey: Self.enableCMSKey); revision += 1 }

    func set(_ s: DramaSource, on: Bool) {
        if let pid = s.pluginID {
            PluginStore.shared.setEnabled(pid, on)
            revision += 1
            return
        }
        if let key = s.cmsKey {
            CMSStore.shared.setEnabled(key, on)
            revision += 1
            return
        }
        guard s.isAdult else { return }
        if on { enabled.insert(s) } else { enabled.remove(s) }
        d.set(enabled.map(\.rawValue).sorted(), forKey: "stv.sources.enabled")
        revision += 1
    }

    func reloadFromDefaults() {
        let raw = d.stringArray(forKey: "stv.sources.enabled") ?? []
        enabled = Set(raw.compactMap(DramaSource.init(rawValue:)).filter { $0.isDynamic || $0.isAdult })
        lockEnabled = d.bool(forKey: "stv.sources.lock")
        if !lockEnabled { unlocked = true }
        adultChannels = d.bool(forKey: "stv.sources.adultChannels")
        adultManga = d.bool(forKey: "stv.sources.adultManga")
        huangguo = d.bool(forKey: "stv.sources.huangguo")
        homeOrder = d.stringArray(forKey: Self.homeOrderKey) ?? []
        homeHidden = Set(d.stringArray(forKey: Self.homeHiddenKey) ?? [])
        homeFolders = Self.decodeFolders(from: d.data(forKey: Self.homeFoldersKey))
        let loadedAliases = (d.dictionary(forKey: Self.homeAliasesKey) as? [String: String]) ?? [:]
        homeAliases = loadedAliases
        Self.updateAliasSnap(loadedAliases)
        bottomTabOrder = Self.sanitizeBottomTabOrder(d.stringArray(forKey: Self.bottomTabOrderKey) ?? [])
        bottomTabLabels = Self.sanitizeBottomTabLabels((d.dictionary(forKey: Self.bottomTabLabelsKey) as? [String: String]) ?? [:])
        pinnedSearchSources = d.stringArray(forKey: Self.pinnedSearchKey) ?? []
        showChannelsTab = (d.object(forKey: Self.showChannelsKey) as? Bool) ?? true
        showMangaTab = (d.object(forKey: Self.showMangaKey) as? Bool) ?? true
        showNovelTab = (d.object(forKey: Self.showNovelKey) as? Bool) ?? true
        showMusicTab = (d.object(forKey: Self.showMusicKey) as? Bool) ?? true
        showTVBoxTab = (d.object(forKey: Self.showTVBoxKey) as? Bool) ?? false
        enableCMS = (d.object(forKey: Self.enableCMSKey) as? Bool) ?? false
        revision += 1
    }

    // MARK: Home source ordering & folding

    func isHiddenOnHome(_ key: String) -> Bool {
        homeHidden.contains(key)
    }

    func setHomeHidden(_ key: String, hidden: Bool) {
        if hidden { homeHidden.insert(key) } else { homeHidden.remove(key) }
        d.set(homeHidden.sorted(), forKey: Self.homeHiddenKey)
        revision += 1
    }

    func setHomeHiddenBatch(_ keys: [String], hidden: Bool) {
        guard !keys.isEmpty else { return }
        if hidden {
            homeHidden.formUnion(keys)
        } else {
            homeHidden.subtract(keys)
        }
        d.set(homeHidden.sorted(), forKey: Self.homeHiddenKey)
        revision += 1
    }

    func clearHomeHidden() {
        guard !homeHidden.isEmpty else { return }
        homeHidden.removeAll()
        d.removeObject(forKey: Self.homeHiddenKey)
        revision += 1
    }

    /// Applies persisted custom order while keeping newly enabled sources appended in their natural order
    /// and preserving positions of temporarily hidden sources in `homeOrder`.
    func orderedKeys(_ activeKeys: [String]) -> [String] {
        guard !homeOrder.isEmpty else { return activeKeys }
        var rank: [String: Int] = [:]
        for (i, k) in homeOrder.enumerated() where rank[k] == nil { rank[k] = i }
        let known = activeKeys.filter { rank[$0] != nil }.sorted { rank[$0]! < rank[$1]! }
        let fresh = activeKeys.filter { rank[$0] == nil }
        return known + fresh
    }

    func setHomeOrder(_ orderedVisibleKeys: [String]) {
        // Preserve relative slots of currently hidden sources after the visible list so re-enabling doesn't lose them.
        let visibleSet = Set(orderedVisibleKeys)
        let hiddenSaved = homeOrder.filter { !visibleSet.contains($0) }
        let merged = orderedVisibleKeys + hiddenSaved
        guard merged != homeOrder else { return }
        homeOrder = merged
        d.set(merged, forKey: Self.homeOrderKey)
        revision += 1
    }

    func resetHomeOrder() {
        guard !homeOrder.isEmpty else { return }
        homeOrder = []
        d.removeObject(forKey: Self.homeOrderKey)
        revision += 1
    }

    // MARK: Bottom tab ordering & naming

    nonisolated static let bottomTabLabelMaxLength = 12
    nonisolated static let defaultBottomTabKeys: [String] = ["home", "tvbox", "discover", "music", "novel", "profile"]

    nonisolated static func sanitizeBottomTabOrder(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for entry in raw {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }

    nonisolated static func sanitizeBottomTabLabels(_ raw: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for (rawKey, rawVal) in raw {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            let val = String(rawVal.trimmingCharacters(in: .whitespacesAndNewlines).prefix(bottomTabLabelMaxLength))
            guard !key.isEmpty, !val.isEmpty else { continue }
            out[key] = val
        }
        return out
    }

    nonisolated static func orderedBottomTabKeys(showTVBox: Bool = false, showMusic: Bool, showNovel: Bool, savedOrder: [String]) -> [String] {
        var visible: [String] = ["home"]
        if showTVBox { visible.append("tvbox") }
        visible.append("discover")
        if showMusic { visible.append("music") }
        if showNovel { visible.append("novel") }
        visible.append("profile")
        let cleanOrder = sanitizeBottomTabOrder(savedOrder)
        guard !cleanOrder.isEmpty else { return visible }
        var rank: [String: Int] = [:]
        for (i, k) in cleanOrder.enumerated() where rank[k] == nil { rank[k] = i }
        let known = visible.filter { rank[$0] != nil }.sorted { rank[$0]! < rank[$1]! }
        let fresh = visible.filter { rank[$0] == nil }
        return known + fresh
    }

    func orderedBottomTabKeys(showTVBox: Bool? = nil, showMusic: Bool? = nil, showNovel: Bool? = nil) -> [String] {
        Self.orderedBottomTabKeys(
            showTVBox: showTVBox ?? showTVBoxTab,
            showMusic: showMusic ?? showMusicTab,
            showNovel: showNovel ?? showNovelTab,
            savedOrder: bottomTabOrder
        )
    }

    nonisolated static func bottomTabDisplayTitle(for key: String, defaultTitle: String, labels: [String: String]) -> String {
        if let raw = labels[key] {
            let trimmed = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(bottomTabLabelMaxLength))
            if !trimmed.isEmpty { return trimmed }
        }
        return defaultTitle
    }

    func bottomTabDisplayTitle(for key: String, defaultTitle: String) -> String {
        Self.bottomTabDisplayTitle(for: key, defaultTitle: defaultTitle, labels: bottomTabLabels)
    }

    /// Updates bottom tab ordering while preserving any hidden tabs and foreign keys (e.g. desktop `"comic"`, `"telegram"`).
    func setBottomTabOrder(_ orderedVisibleKeys: [String]) {
        let cleanVisible = Self.sanitizeBottomTabOrder(orderedVisibleKeys)
        let visibleSet = Set(cleanVisible)
        let preserved = bottomTabOrder.filter { !visibleSet.contains($0) }
        let merged = cleanVisible + preserved
        guard merged != bottomTabOrder else { return }
        bottomTabOrder = merged
        d.set(merged, forKey: Self.bottomTabOrderKey)
        revision += 1
    }

    /// Sets or clears a custom short label for a bottom tab (trimmed, max 12 chars; empty removes override).
    func setBottomTabLabel(_ label: String?, for key: String) {
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanKey.isEmpty else { return }
        let cleanVal = String((label ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.bottomTabLabelMaxLength))
        var next = bottomTabLabels
        if cleanVal.isEmpty {
            next.removeValue(forKey: cleanKey)
        } else {
            next[cleanKey] = cleanVal
        }
        guard next != bottomTabLabels else { return }
        bottomTabLabels = next
        d.set(next, forKey: Self.bottomTabLabelsKey)
        revision += 1
    }

    /// Explicitly resets bottom tab order to `[]` and custom labels to `{}`.
    func resetBottomTabs() {
        let hadOrder = !bottomTabOrder.isEmpty
        let hadLabels = !bottomTabLabels.isEmpty
        bottomTabOrder = []
        bottomTabLabels = [:]
        d.set([String](), forKey: Self.bottomTabOrderKey)
        d.set([String: String](), forKey: Self.bottomTabLabelsKey)
        if hadOrder || hadLabels {
            revision += 1
        }
    }

    func setLock(_ on: Bool) async {
        if on {
            guard await authenticate(reason: "开启隐藏片源锁") else { return }
            lockEnabled = true; unlocked = true
        } else {
            if lockEnabled && !unlocked {
                guard await authenticate(reason: "关闭隐藏片源锁") else { return }
            }
            lockEnabled = false; unlocked = true
        }
        d.set(lockEnabled, forKey: "stv.sources.lock")
        revision += 1
    }

    @discardableResult func unlock() async -> Bool {
        if unlocked { return true }
        unlocked = await authenticate(reason: "解锁隐藏片源")
        revision += 1
        return unlocked
    }
    func relock() {
        unlockedFolderIDs.removeAll()
        if lockEnabled { unlocked = false }
        revision += 1
    }

    // MARK: - Home Folders, Aliases & Pinned Search Sources

    nonisolated static func normalizeHomeKey(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("folder:") || t.hasPrefix("site:") || t.hasPrefix("builtin:") { return t }
        switch t {
        case "hongguo", "huangguo", "ai", "channels", "manga", "novel": return "builtin:" + t
        default:
            if t.hasPrefix("plugin:") || t.hasPrefix("cms:") { return "site:" + t }
            if t.hasPrefix("cms_") { return "site:cms:" + t }
            return "site:plugin:" + t
        }
    }

    private static func decodeFolders(from data: Data?) -> [HomeFolder] {
        guard let data, let list = try? JSONDecoder().decode([HomeFolder].self, from: data) else { return [] }
        return list.map { f in
            var copy = f
            copy.sourceKeys = Array(NSOrderedSet(array: f.sourceKeys.map(Self.normalizeHomeKey))) as? [String] ?? f.sourceKeys.map(Self.normalizeHomeKey)
            if let last = copy.lastActiveKey { copy.lastActiveKey = Self.normalizeHomeKey(last) }
            return copy
        }.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.sourceKeys.isEmpty }
    }

    private func saveFolders() {
        if let data = try? JSONEncoder().encode(homeFolders) {
            d.set(data, forKey: Self.homeFoldersKey)
        }
    }

    private static func updateAliasSnap(_ map: [String: String]) {
        aliasLock.lock(); aliasSnap = map; aliasLock.unlock()
    }

    nonisolated static func displayLabelSnapshot(for key: String, fallback: String) -> String {
        aliasLock.lock(); let a = aliasSnap[key]; aliasLock.unlock()
        if let a = a?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty { return a }
        return fallback
    }

    func displayLabel(for key: String, fallback: String) -> String {
        if let a = homeAliases[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty { return a }
        return fallback
    }

    func setAlias(for key: String, alias: String?) {
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { homeAliases.removeValue(forKey: key) }
        else { homeAliases[key] = String(trimmed.prefix(24)) }
        Self.updateAliasSnap(homeAliases)
        d.set(homeAliases, forKey: Self.homeAliasesKey)
        revision += 1
    }

    func folderContaining(_ sourceKey: String) -> HomeFolder? {
        homeFolders.first { $0.sourceKeys.contains(sourceKey) }
    }

    @discardableResult
    func createFolder(name: String, icon: String = "folder", sourceKeys: [String], locked: Bool = false, insertNearKey: String? = nil) -> HomeFolder {
        let cleanName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        let finalName = cleanName.isEmpty ? "新建文件夹" : cleanName
        let normKeys = Array(NSOrderedSet(array: sourceKeys.map(Self.normalizeHomeKey))) as? [String] ?? []
        for i in homeFolders.indices {
            homeFolders[i].sourceKeys.removeAll { normKeys.contains($0) }
        }
        homeFolders.removeAll { $0.sourceKeys.isEmpty }
        homeHidden.subtract(normKeys)
        d.set(homeHidden.sorted(), forKey: Self.homeHiddenKey)

        let fid = "f_" + UUID().uuidString.prefix(8).lowercased()
        let folder = HomeFolder(id: fid, name: finalName, icon: icon, sourceKeys: normKeys, lastActiveKey: normKeys.first, locked: locked)
        homeFolders.append(folder)
        if locked { unlockedFolderIDs.remove(fid) }
        saveFolders()

        let token = "folder:" + fid
        var order = homeOrder
        if let near = insertNearKey, let idx = order.firstIndex(of: near) {
            order.insert(token, at: idx)
        } else {
            order.insert(token, at: 0)
        }
        homeOrder = order
        d.set(order, forKey: Self.homeOrderKey)
        revision += 1
        return folder
    }

    func updateFolder(_ updated: HomeFolder) {
        guard let idx = homeFolders.firstIndex(where: { $0.id == updated.id }) else { return }
        let normKeys = Array(NSOrderedSet(array: updated.sourceKeys.map(Self.normalizeHomeKey))) as? [String] ?? []
        if normKeys.isEmpty {
            dissolveFolder(updated.id, foldMembers: false)
            return
        }
        for i in homeFolders.indices where i != idx {
            homeFolders[i].sourceKeys.removeAll { normKeys.contains($0) }
        }
        var copy = updated
        copy.name = String(updated.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20))
        if copy.name.isEmpty { copy.name = "文件夹" }
        copy.sourceKeys = normKeys
        if let last = copy.lastActiveKey, normKeys.contains(last) {
            copy.lastActiveKey = last
        } else {
            copy.lastActiveKey = normKeys.first
        }
        homeFolders[idx] = copy
        homeFolders.removeAll { $0.sourceKeys.isEmpty }
        if copy.locked {
            unlockedFolderIDs.remove(copy.id)
        } else {
            unlockedFolderIDs.remove(copy.id)
        }
        homeHidden.subtract(normKeys)
        d.set(homeHidden.sorted(), forKey: Self.homeHiddenKey)
        saveFolders()
        revision += 1
    }

    func moveSource(_ sourceKey: String, toFolder folderID: String) {
        let norm = Self.normalizeHomeKey(sourceKey)
        guard let targetIdx = homeFolders.firstIndex(where: { $0.id == folderID }) else { return }
        for i in homeFolders.indices {
            homeFolders[i].sourceKeys.removeAll { $0 == norm }
        }
        homeFolders[targetIdx].sourceKeys.append(norm)
        homeFolders[targetIdx].lastActiveKey = norm
        homeFolders.removeAll { $0.sourceKeys.isEmpty }
        homeHidden.remove(norm)
        d.set(homeHidden.sorted(), forKey: Self.homeHiddenKey)
        saveFolders()
        revision += 1
    }

    func removeSourceFromFolder(_ sourceKey: String) {
        let norm = Self.normalizeHomeKey(sourceKey)
        var changed = false
        for i in homeFolders.indices where homeFolders[i].sourceKeys.contains(norm) {
            homeFolders[i].sourceKeys.removeAll { $0 == norm }
            if homeFolders[i].lastActiveKey == norm {
                homeFolders[i].lastActiveKey = homeFolders[i].sourceKeys.first
            }
            changed = true
        }
        guard changed else { return }
        let emptyIDs = homeFolders.filter(\.sourceKeys.isEmpty).map(\.id)
        homeFolders.removeAll { $0.sourceKeys.isEmpty }
        if !emptyIDs.isEmpty {
            homeOrder.removeAll { emptyIDs.contains(String($0.dropFirst("folder:".count))) && $0.hasPrefix("folder:") }
            d.set(homeOrder, forKey: Self.homeOrderKey)
        }
        saveFolders()
        revision += 1
    }

    func setFolderLastActive(_ folderID: String, sourceKey: String) {
        guard let idx = homeFolders.firstIndex(where: { $0.id == folderID }),
              homeFolders[idx].lastActiveKey != sourceKey else { return }
        homeFolders[idx].lastActiveKey = sourceKey
        saveFolders()
        revision += 1
    }

    func dissolveFolder(_ folderID: String, foldMembers: Bool = false) {
        guard let idx = homeFolders.firstIndex(where: { $0.id == folderID }) else { return }
        let members = homeFolders[idx].sourceKeys
        homeFolders.remove(at: idx)
        unlockedFolderIDs.remove(folderID)
        saveFolders()

        let token = "folder:" + folderID
        if let pos = homeOrder.firstIndex(of: token) {
            homeOrder.remove(at: pos)
            let existing = Set(homeOrder)
            let toInsert = members.filter { !existing.contains($0) }
            homeOrder.insert(contentsOf: toInsert, at: min(pos, homeOrder.count))
        }
        d.set(homeOrder, forKey: Self.homeOrderKey)
        if foldMembers {
            homeHidden.formUnion(members)
            d.set(homeHidden.sorted(), forKey: Self.homeHiddenKey)
        }
        revision += 1
    }

    func isFolderUnlocked(_ folder: HomeFolder) -> Bool {
        !folder.locked || unlockedFolderIDs.contains(folder.id)
    }

    func unlockFolder(_ folderID: String) async -> Bool {
        if unlockedFolderIDs.contains(folderID) { return true }
        let ok = await authenticate(reason: "解锁私密文件夹")
        if ok {
            unlockedFolderIDs.insert(folderID)
            revision += 1
        }
        return ok
    }

    func pinTopBarToken(_ token: String, allVisibleTokens: [String]) {
        var next = allVisibleTokens.filter { $0 != token }
        next.insert(token, at: 0)
        if !token.hasPrefix("folder:") {
            homeHidden.remove(token)
            d.set(homeHidden.sorted(), forKey: Self.homeHiddenKey)
        }
        setHomeOrder(next)
    }

    func isPinnedSearch(_ source: DramaSource) -> Bool {
        pinnedSearchSources.contains(source.rawValue)
    }

    func togglePinnedSearch(_ source: DramaSource) {
        let raw = source.rawValue
        if let i = pinnedSearchSources.firstIndex(of: raw) {
            pinnedSearchSources.remove(at: i)
        } else {
            pinnedSearchSources.insert(raw, at: 0)
        }
        d.set(pinnedSearchSources, forKey: Self.pinnedSearchKey)
        revision += 1
    }

    private func authenticate(reason: String) async -> Bool {
        let ctx = LAContext()
        var err: NSError?
        // Device passcode fallback keeps it usable without biometrics; only skip auth when no device passcode exists (e.g. Simulator).
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            return err?.code == LAError.passcodeNotSet.rawValue
        }
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}
