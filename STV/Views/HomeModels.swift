import Combine
import SwiftUI

enum HomeTab: Hashable {
    case hongguo(HGRankGenre)
    case actorRank
    case huangguo(HuangguoSub)
    /// Opt-in long-video site (片源管理), listed after the built-in tabs.
    case site(DramaSource)
    var label: String {
        switch self {
        case .actorRank: "剧星榜"
        case .hongguo(let g): g == .all ? "红果榜单" : g.label
        case .huangguo(let s): "黄果" + s.label
        case .site(let s): s.label
        }
    }
    /// Label inside a source page's secondary chips.
    var subLabel: String {
        switch self {
        case .hongguo(.all): "全部榜单"
        case .hongguo(.ai): "红果 AI剧"
        case .huangguo(.ai): "黄果 AI 站"
        case .huangguo(let s): s.label
        default: label
        }
    }
}

/// Top-level home pages (横滑翻页 + 顶部分类条): one page per source; each source's own boards
/// (红果榜单 / 真人剧 / …) are secondary chips inside its page. Adult sites only appear once enabled in
/// 片源管理 (and unlocked with Face ID when the lock is on) — `SourceGate.visibleSites`.
enum HomeSource: Hashable, Identifiable {
    case hongguo, huangguo, ai
    case site(DramaSource)
    /// Shown when no video/shortdrama plugins or CMS sites are installed yet.
    case discoverEmpty
    /// Telegram 频道 feed (not a drama source; its page is `ChannelFeedView`).
    case channels
    /// 漫画 (MangaHomeView).
    case manga
    /// 小说 (NovelHomeView: local TXT / EPUB bookshelf).
    case novel
    /// Stable unique identity (never collides even when a plugin shares a display name with a built-in source).
    var key: String {
        switch self {
        case .hongguo: "builtin:hongguo"
        case .huangguo: "builtin:huangguo"
        case .ai: "builtin:ai"
        case .site(let s): "site:" + s.rawValue
        case .discoverEmpty: "builtin:discover-empty"
        case .channels: "builtin:channels"
        case .manga: "builtin:manga"
        case .novel: "builtin:novel"
        }
    }
    var id: String { key }
    var rawLabel: String {
        switch self {
        case .hongguo: "红果"
        case .huangguo: "黄果"
        case .ai: "AI剧"
        case .site(let s): s.label
        case .discoverEmpty: "发现"
        case .channels: "频道"
        case .manga: "漫画"
        case .novel: "小说"
        }
    }
    var label: String {
        SourceGate.displayLabelSnapshot(for: key, fallback: rawLabel)
    }
    @MainActor var subs: [HomeTab] {
        switch self {
        case .hongguo: [.hongguo(.all), .hongguo(.human), .hongguo(.comic), .actorRank]
        case .huangguo: [.huangguo(.video), .huangguo(.legacy)]
        case .ai: SourceGate.shared.showHuangguo ? [.hongguo(.ai), .huangguo(.ai)] : [.hongguo(.ai)]
        case .site(let s): [.site(s)]
        case .discoverEmpty, .channels, .manga, .novel: []
        }
    }
    var isImported: Bool {
        if case .site(let s) = self { return s.isDynamic }
        return false
    }
    var categoryTag: String {
        switch self {
        case .hongguo, .huangguo, .ai: return "内置"
        case .discoverEmpty, .channels, .manga, .novel: return "功能"
        case .site(let s):
            if s.isLivePlugin { return "直播" }
            if s.pluginID != nil { return "插件" }
            if s.cmsKey != nil { return "采集站" }
            return "内置"
        }
    }
    var canHideFromHome: Bool { self != .discoverEmpty }
    @MainActor static var defaultAll: [HomeSource] {
        let g = SourceGate.shared
        let sites = g.visibleSites.filter { s in
            // CMS sites imported from a TVBox config live on the TVBox page, not Home.
            if let k = s.cmsKey, let site = CMSStore.site(k), site.origin == "TVBox" || site.origin.hasPrefix("TVBox") { return false }
            guard let pid = s.pluginID, s.isLivePlugin else { return true }
            return PluginRuntime.supportsCapability(pid, "home") || PluginRuntime.supportsCapability(pid, "category")
        }
        var list: [HomeSource] = sites.isEmpty ? [.discoverEmpty] : sites.map { .site($0) }
        if g.showChannelsTab { list.append(.channels) }
        if g.showMangaTab { list.append(.manga) }
        return list
    }
    /// Every enabled source/feature tab eligible for Home, including ones folded off the top strip.
    @MainActor static var allManageable: [HomeSource] {
        let raw = defaultAll
        let byKey = Dictionary(uniqueKeysWithValues: raw.map { ($0.key, $0) })
        return SourceGate.shared.orderedKeys(raw.map(\.key)).compactMap { byKey[$0] }
    }
    /// Active tabs actually pinned on the Home top bar & horizontal pager (flattening unlocked folders in top-bar order).
    @MainActor static var all: [HomeSource] {
        let entries = topBarEntries
        var flat: [HomeSource] = []
        for entry in entries {
            switch entry {
            case .source(let s):
                flat.append(s)
            case .folder(let f, let members):
                if SourceGate.shared.isFolderUnlocked(f) {
                    flat.append(contentsOf: members)
                }
            }
        }
        if !flat.isEmpty { return flat }
        let manageable = allManageable
        return manageable.first.map { [$0] } ?? [.discoverEmpty]
    }

    @MainActor static var topBarEntries: [HomeTopEntry] {
        let g = SourceGate.shared
        let manageable = allManageable
        let byKey = Dictionary(uniqueKeysWithValues: manageable.map { ($0.key, $0) })

        var claimed = Set<String>()
        var validFolders: [String: (HomeFolder, [HomeSource])] = [:]
        for f in g.homeFolders {
            let members = f.sourceKeys.compactMap { k -> HomeSource? in
                guard !claimed.contains(k), let item = byKey[k] else { return nil }
                claimed.insert(k)
                return item
            }
            if !members.isEmpty {
                validFolders[f.id] = (f, members)
            }
        }

        var rawTokens: [String] = []
        var seen = Set<String>()
        for f in g.homeFolders where validFolders[f.id] != nil {
            let tok = "folder:" + f.id
            if seen.insert(tok).inserted { rawTokens.append(tok) }
        }
        for item in manageable where !claimed.contains(item.key) && !g.isHiddenOnHome(item.key) {
            if seen.insert(item.key).inserted { rawTokens.append(item.key) }
        }

        let orderedTokens = g.orderedKeys(rawTokens)
        var out: [HomeTopEntry] = []
        for tok in orderedTokens {
            if tok.hasPrefix("folder:") {
                let fid = String(tok.dropFirst("folder:".count))
                if let pair = validFolders[fid] {
                    out.append(.folder(pair.0, members: pair.1))
                }
            } else if let item = byKey[tok] {
                out.append(.source(item))
            }
        }
        if out.isEmpty, let first = manageable.first {
            out.append(.source(first))
        }
        return out
    }
}

enum HomeTopEntry: Hashable, Identifiable {
    case source(HomeSource)
    case folder(HomeFolder, members: [HomeSource])

    var token: String {
        switch self {
        case .source(let s): return s.key
        case .folder(let f, _): return "folder:" + f.id
        }
    }
    var id: String { token }

    var title: String {
        switch self {
        case .source(let s): return s.label
        case .folder(let f, _): return f.name
        }
    }

    static func sfSymbol(for icon: String, locked: Bool) -> String {
        if locked { return "lock.fill" }
        switch icon {
        case "bolt": return "bolt.fill"
        case "film": return "film.fill"
        case "server": return "server.rack"
        case "sparkles": return "sparkles"
        case "tv": return "tv.fill"
        case "flame": return "flame.fill"
        default: return "folder.fill"
        }
    }
}

/// First page of one rank board. Each shelf observes only its own board, so a board arriving re-renders one shelf instead of
/// every section of every home page.
@MainActor
final class BoardFeed: ObservableObject {
    enum State {
        case idle, loaded([HGSeries]), failed(Error)
    }
    let board: BoardSpec
    @Published private(set) var state: State = .idle
    private var loading = false

    init(_ b: BoardSpec) { board = b }

    var items: [HGSeries] { if case .loaded(let i) = state { return i }; return [] }
    var error: Error? { if case .failed(let e) = state { return e }; return nil }

    func seed(_ items: [HGSeries]) {
        guard !items.isEmpty else { return }
        if case .idle = state { state = .loaded(items) }
    }

    func load(force: Bool = false) {
        guard !loading else { return }
        if case .loaded = state, !force { return }
        loading = true
        Task {
            defer { loading = false }
            do { state = .loaded(try await board.fetch(HGPage(items: [], hasMore: true, nextOffset: nil), []).items) }
            catch {
                // A failed refresh keeps what is on screen.
                if items.isEmpty { state = .failed(error) }
            }
        }
    }
}

/// Keeps the board feeds alive across page switches and re-entries.
///
/// 榜单页面拿到的是 `BoardFeed` 对象本身，只清字典清不掉视图手里的旧对象（旧内容与旧的失败状态会一直显示），
/// 所以缓存失效时还要推进修订号：首页观察它，据此重建榜单视图并重新加载。
@MainActor
final class BoardCache: ObservableObject {
    static let shared = BoardCache()
    /// 榜单缓存版本：失效一次加一。
    @Published private(set) var revision = 0
    private var feeds: [String: BoardFeed] = [:]

    func feed(_ b: BoardSpec) -> BoardFeed {
        if let f = feeds[b.id] { return f }
        let f = BoardFeed(b)
        feeds[b.id] = f
        return f
    }

    func invalidate(pluginID: String) {
        let prefix = "site-plugin:\(pluginID)-"
        let stale = feeds.keys.filter { $0.hasPrefix(prefix) }
        guard !stale.isEmpty else { return }
        stale.forEach { feeds.removeValue(forKey: $0) }
        bump()
    }

    func clearAll() {
        feeds.removeAll()
        bump()
    }

    /// 同步恢复只在真改动了本机数据时清缓存：没有变化就保持首页现有榜单与加载状态。
    func reloadIfChanged(_ changed: Bool) {
        guard changed else { return }
        feeds.removeAll()
        bump()
    }

    /// 仅测试用：清空缓存并把修订号归零，避免用例之间互相推进刷新信号。
    func resetForTests() {
        feeds.removeAll()
        revision = 0
    }

    private func bump() { revision += 1 }
}

// MARK: - Floating header plumbing

/// Vertical extent of a view in window coordinates, and the bottom safe area under it.
struct VSpan: Equatable {
    var top: CGFloat
    var bottom: CGFloat
    var inset: CGFloat = 0
}

/// Reports where a view really is. Frames scaled by a running navigation transition are skipped.
struct SpanReader: View {
    @Binding var span: VSpan?
    var body: some View {
        GeometryReader { g in
            let f = g.frame(in: .global)
            let now = abs(f.width - g.size.width) < 0.5 ? VSpan(top: f.minY, bottom: f.maxY, inset: g.safeAreaInsets.bottom) : nil
            Color.clear.onAppear { set(now) }.compatOnChange(of: now) { set($0) }
        }
    }
    private func set(_ now: VSpan?) {
        guard let now else { return }
        if let s = span, abs(s.top - now.top) < 0.5, abs(s.bottom - now.bottom) < 0.5, abs(s.inset - now.inset) < 0.5 { return }
        span = now
    }
}

/// Stable reference-type sink so `HomeHeader` conforms to `Equatable` without recreating closures on every body eval.
@MainActor
final class HomeHeaderScrollSink {
    var handler: (String, Bool) -> Void
    init(handler: @escaping (String, Bool) -> Void = { _, _ in }) {
        self.handler = handler
    }
    func report(sourceKey: String, scrolled: Bool) {
        handler(sourceKey, scrolled)
    }
}

/// What the pages under the floating home header need: where their content rests and where to report "scrolled".
struct HomeHeader: Equatable {
    /// False outside 发现, where the same pages have a bar of their own.
    var active = false
    /// True only when this pager cell is the active source AND the home tab is visible.
    var pageVisible = true
    /// From the header's lower edge to the floating tab bar, in window coordinates; nil until the first layout.
    var rest: VSpan?
    /// Where the pager starts, and how far it reaches under the tab bar.
    var pagerTop: CGFloat = 0
    var tabBar: CGFloat = 0
    var sourceKey: String = ""
    var scrollSink: HomeHeaderScrollSink? = nil

    @MainActor func onScrolled(_ scrolled: Bool) {
        scrollSink?.report(sourceKey: sourceKey, scrolled: scrolled)
    }

    static func == (lhs: HomeHeader, rhs: HomeHeader) -> Bool {
        lhs.active == rhs.active
            && lhs.pageVisible == rhs.pageVisible
            && lhs.rest == rhs.rest
            && lhs.pagerTop == rhs.pagerTop
            && lhs.tabBar == rhs.tabBar
            && lhs.sourceKey == rhs.sourceKey
            && lhs.scrollSink === rhs.scrollSink
    }
}

private struct HomeHeaderKey: EnvironmentKey { static let defaultValue = HomeHeader() }
private struct UsesNativeLiquidTabBarKey: EnvironmentKey { static let defaultValue = false }
private struct NativeTabBottomAccessoryActiveKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var homeHeader: HomeHeader {
        get { self[HomeHeaderKey.self] }
        set { self[HomeHeaderKey.self] = newValue }
    }
    var usesNativeLiquidTabBar: Bool {
        get { self[UsesNativeLiquidTabBarKey.self] }
        set { self[UsesNativeLiquidTabBarKey.self] = newValue }
    }
    var nativeTabBottomAccessoryActive: Bool {
        get { self[NativeTabBottomAccessoryActiveKey.self] }
        set { self[NativeTabBottomAccessoryActiveKey.self] = newValue }
    }
}

/// Insets from geometry, not from assumptions: a pager cell's position and safe area differ between systems, so a page
/// compares where its content would start and end with where the header and the tab bar really are.
private struct HomePageInset: ViewModifier {
    @Environment(\.homeHeader) private var header
    @Environment(\.usesNativeLiquidTabBar) private var usesNativeLiquidTabBar
    @Environment(\.nativeTabBottomAccessoryActive) private var hasBottomAccessory
    @State private var own: VSpan?
    /// A cell that is not on screen yet can report a frame of its own coordinate space: only believe plausible ones.
    private var placed: VSpan? { own.flatMap { abs($0.top - header.pagerTop) < 90 || $0.top < 90 ? $0 : nil } }
    private var top: CGFloat {
        guard let rest = header.rest else { return usesNativeLiquidTabBar ? 168 : 114 }
        return max(0, rest.top - (placed?.top ?? header.pagerTop))
    }
    private var bottom: CGFloat {
        if usesNativeLiquidTabBar { return hasBottomAccessory ? 152 : 92 }
        guard let rest = header.rest, let placed else { return header.tabBar }
        return max(0, placed.bottom - rest.bottom)
    }
    @ViewBuilder
    func body(content: Content) -> some View {
        if header.active {
            let insetContent = content
                .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: top) }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if bottom > 0 { Color.clear.frame(height: bottom) }
                }
                .compatOnScrolled(threshold: 6) { header.onScrolled($0) }
                .background { SpanReader(span: $own) }
            #if compiler(>=6.2)
            if #available(iOS 26.0, *), usesNativeLiquidTabBar {
                // Hide synthetic UIScrollEdgeEffect blur bands triggered by the invisible Color.clear safe-area spacers
                // so no milky horizontal cutoff band appears between the Music accessory and TabBar, and no foggy ghost
                // smudges scrolled headers behind the status bar.
                insetContent.scrollEdgeEffectHidden(true, for: .all)
            } else {
                insetContent
            }
            #else
            insetContent
            #endif
        } else {
            content
        }
    }
}

extension View {
    /// For the scroll view of a home page: rest below the floating header, scroll under it. No-op outside 发现.
    func homePageInset() -> some View { modifier(HomePageInset()) }
}

