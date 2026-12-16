import SwiftUI
import UIKit

enum Fmt {
    static func count(_ n: Int) -> String {
        if n >= 100_000_000 { return String(format: "%.1f亿", Double(n) / 100_000_000) }
        if n >= 10_000 { return String(format: "%.1f万", Double(n) / 10_000) }
        return "\(n)"
    }
    static func duration(_ sec: Int) -> String { String(format: "%d:%02d", sec / 60, sec % 60) }
    /// h:mm:ss for long videos (mm:ss under an hour).
    static func clock(_ sec: Int) -> String { sec >= 3600 ? String(format: "%d:%02d:%02d", sec / 3600, sec / 60 % 60, sec % 60) : duration(sec) }
    static func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
    /// Short meta line, e.g. "剧 / 80集" or "1.2万播放".
    static func meta(_ s: HGSeries) -> String {
        if s.source.isLongVideo {
            let parts = [s.duration > 0 ? clock(s.duration) : s.episodeCount > 1 ? "\(s.episodeCount)集" : nil, s.playCount > 0 ? count(s.playCount) + "观看" : nil]
                .compactMap { $0 }
            // TVBox / 采集站 cards have neither: their remark ("更新至12集", "HD") is the only meta there is.
            return parts.isEmpty ? (s.source.isDynamic ? s.subtitle ?? "" : "") : parts.joined(separator: " · ")
        }
        if s.episodeCount > 0 && s.playCount > 0 { return "\(s.episodeCount)集 · \(count(s.playCount))热度" }
        if s.episodeCount > 0 { return "\(s.episodeCount)集" }
        if s.playCount > 0 { return count(s.playCount) + "热度" }
        return s.subtitle ?? ""
    }
    /// Resume line. Single long videos resume by time, anything with episodes by episode (also multi-episode TVBox titles).
    static func resume(_ p: WatchProgress) -> String {
        p.series.source.isLongVideo && p.episodeIndex == 0 && p.series.episodeCount <= 1 ? "看到 " + clock(Int(p.seconds)) : "看到第\(p.episodeNumber)集"
    }
}

// MARK: Navigation

/// A rank board: a titled, pageable list (hongguo rank sub or huangguo channel).
struct BoardSpec: Hashable, Identifiable {
    enum Kind: Hashable { case hongguo(HGRankGenre, HGRankSub), huangguo(HuangguoChannel), site(DramaSource, SiteCategory) }
    let kind: Kind
    var id: String {
        switch kind {
        case .hongguo(let g, let s): "hg-\(g.rawValue)-\(s.rawValue)"
        case .huangguo(let c): "hu-" + c.id
        case .site(let src, let c): "site-\(src.rawValue)-\(c.id)"
        }
    }
    var title: String {
        switch kind {
        case .hongguo(let g, let s): (g == .all ? "" : g.label) + s.label + "榜"
        case .huangguo(let c): c.title.hasSuffix("榜") ? c.title : c.title + "榜"
        case .site(_, let c): c.title
        }
    }
    var isRank: Bool {
        switch kind {
        case .hongguo: true
        case .huangguo: false
        case .site(_, let c): c.isRank
        }
    }
    func fetch(_ prev: HGPage, _ seen: [HGSeries]) async throws -> HGPage {
        switch kind {
        case .hongguo(let g, let s):
            return try await HongguoClient.shared.rank(sub: s, genre: g, offset: prev.nextOffset ?? 0, seenIds: seen.map(\.seriesId))
        case .huangguo(let c):
            return try await HuangguoClient.shared.list(c, page: max(1, prev.nextOffset ?? 1))
        case .site(let src, let c):
            #if DEBUG
            if let fx = HeroFixtures.page(src, c) { return fx }
            #endif
            if src.pluginID != nil {
                return try await JSVideoProvider(source: src).listBoard(c, prev: prev, seenIds: seen.map(\.seriesId))
            }
            guard let p = Sites.provider(src) else { throw ProviderError.unsupported(src.label) }
            return try await p.list(c, page: max(1, prev.nextOffset ?? 1))
        }
    }
}

enum Route: Hashable {
    case series(HGSeries)
    case board(BoardSpec)
    case play(HGSeries, Int?)
    case actor(HGCelebrity)
    case search
    case searchFromSource(DramaSource)
    case searchInFolder(String)
    case searchFor(String, source: DramaSource? = nil)
    case actorRank
    case favorites
    case history
    case sources
    case licenses
    case channels
    case tgManage
    case tgRules
    case tgSearch(String?)
    case tgChannel(String, Int?)
    case downloads
    case tdlib
    case mangaHome
    case musicHome
    case musicSettings
    case musicArtist(MusicArtistRef)
    case musicAlbum(MusicAlbumRef)
    case musicChart(MusicChart)
    case musicPlaylist(MusicPlaylist)
    case musicDailyRec([MusicTrack])
    case manga(MangaItem)
    case mangaLibrary
    case tdChat(Int64, String)
    case plugins
    case contentFilter
    case tvboxConfig
    case webdav
}

struct ZoomNamespaceKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }
extension EnvironmentValues {
    var zoomNS: Namespace.ID? { get { self[ZoomNamespaceKey.self] } set { self[ZoomNamespaceKey.self] = newValue } }
}

extension View {
    /// iOS 18+ zoom transition source; no-op on 17.
    @ViewBuilder func zoomSource(_ id: String, _ ns: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let ns { self.matchedTransitionSource(id: id, in: ns) } else { self }
    }
    @ViewBuilder func zoomDestination(_ id: String, _ ns: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let ns { self.navigationTransition(.zoom(sourceID: id, in: ns)) } else { self }
    }
    func routes() -> some View {
        navigationDestination(for: Route.self) { r in
            ZStack {
                switch r {
                case .series(let s):
                    if s.source.prefersDirectLivePlay {
                        VerticalPlayerView(series: s, startIndex: 0)
                    } else {
                        DramaDetailView(series: s)
                    }
                case .board(let b): BoardListView(board: b)
                case .play(let s, let i): VerticalPlayerView(series: s, startIndex: i)
                case .actor(let a): ActorView(actor: a)
                case .search: SearchView(pushed: true)
                case .searchFromSource(let source): SearchView(pushed: true, initialSource: source)
                case .searchInFolder(let fid): SearchView(pushed: true, initialFolderID: fid)
                case .searchFor(let q, let src): SearchView(pushed: true, initialQuery: q, initialSource: src)
                case .actorRank: ActorRankView()
                case .favorites: LibraryListView(kind: .favorites)
                case .history: LibraryListView(kind: .history)
                case .sources: SourcesView()
                case .licenses: LicensesView()
                case .channels: ChannelFeedView()
                case .tgManage: TGManageView()
                case .tgRules: TGRulesView()
                case .tgSearch(let c): TGSearchView(channel: c)
                case .tgChannel(let u, let mid): TGChannelPreviewView(username: u, focusMsgId: mid)
                case .downloads: DownloadsView()
                case .tdlib: TDLibSettingsView()
                case .mangaHome: MangaHomeView()
                case .musicHome: MusicHomeView(isRootTab: false)
                case .musicSettings: MusicSettingsView()
                case .musicArtist(let ref): MusicArtistDetailView(ref: ref)
                case .musicAlbum(let ref): MusicAlbumDetailView(ref: ref)
                case .musicChart(let c):
                    MusicTrackListView(title: c.name, subtitle: c.updatedLabel, sourceLabel: c.displaySourceLabel, tracks: c.tracks, canClone: true)
                case .musicPlaylist(let p):
                    MusicTrackListView(
                        title: p.name,
                        subtitle: p.subtitle,
                        sourceLabel: p.pluginId.flatMap { PluginStore.snapshot($0)?.manifest.name } ?? p.source?.label ?? "本地歌单",
                        tracks: p.tracks,
                        canClone: p.isCloud,
                        remoteSource: p.source,
                        remotePlaylistId: p.remoteId,
                        remotePluginId: p.pluginId,
                        playlistId: p.id,
                        isLocalPlaylist: !p.isCloud
                    )
                case .musicDailyRec(let list):
                    MusicDailyRecView(initialTracks: list)
                case .manga(let m): MangaDetailView(item: m)
                case .mangaLibrary: MangaLibraryView()
                case .tdChat(let id, let t): TDChatView(chatId: id, title: t)
                case .plugins: PluginsView()
                case .contentFilter: ContentFilterSettingsView()
                case .tvboxConfig: TVBoxConfigView()
                case .webdav: WebDAVSyncView()
                }
            }
            .toolbar(.hidden, for: .tabBar)
        }
    }
}

/// Keep the interactive edge-swipe pop working when the nav bar is hidden.
/// Full-screen player gestures must not disable UINavigationController.interactivePopGestureRecognizer.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.isEnabled = true
        interactivePopGestureRecognizer?.delegate = self
    }

    private var topUsesCustomTransition: Bool {
        if #available(iOS 18.0, *) {
            return topViewController?.preferredTransition != nil
        }
        return false
    }

    public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard viewControllers.count > 1, transitionCoordinator == nil else { return false }
        guard g == interactivePopGestureRecognizer,
              let pan = g as? UIPanGestureRecognizer else {
            return viewControllers.count > 1
        }
        // Let iOS 18+ `.navigationTransition(.zoom(...))` own its native interactive dismiss gesture
        // so dual pop gestures never desync SwiftUI's NavigationStack path.
        if topUsesCustomTransition { return false }
        // Prefer horizontal rightward edge pans; ignore leftward or mostly-vertical flicks (episode paging).
        let v = pan.velocity(in: view)
        if v.x <= 0 || abs(v.y) > abs(v.x) * 1.35 { return false }
        return true
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Exclusive: an edge swipe that pops must not also scroll the page underneath (detail / lists).
        false
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Other pans wait for edge-pop to fail first (edge-back wins over page swipe / speed),
        // except when iOS 18+ zoom transition owns interactive dismissal.
        guard !topUsesCustomTransition else { return false }
        return gestureRecognizer == interactivePopGestureRecognizer
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }
}

/// Re-enable interactive pop on appear (SwiftUI may leave it disabled when the bar is hidden).
struct InteractivePopEnabler: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { PopEnablerView() }
    func updateUIView(_ uiView: UIView, context: Context) {
        (uiView as? PopEnablerView)?.enablePop()
    }

    final class PopEnablerView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            enablePop()
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            enablePop()
        }
        func enablePop() {
            guard let nav = nearestNavigationController() else { return }
            nav.interactivePopGestureRecognizer?.isEnabled = true
            nav.interactivePopGestureRecognizer?.delegate = nav
        }
        private func nearestNavigationController() -> UINavigationController? {
            var r: UIResponder? = self
            while let cur = r {
                if let nav = cur as? UINavigationController { return nav }
                if let vc = cur as? UIViewController, let nav = vc.navigationController { return nav }
                r = cur.next
            }
            return nil
        }
    }
}

// MARK: Common views

struct ErrorStateView: View {
    let error: Error
    let retry: () -> Void
    @State private var verify: VerifyTarget?
    private var title: String {
        guard let t = error.verifyTarget else { return "加载失败" }
        // 黄果 and plugins verify in the visible sheet (never hidden auto-solve).
        return (t.source == .huangguo || t.source.pluginID != nil) ? "需要验证" : "需要站点验证（自动验证未通过）"
    }
    var body: some View {
        VStack(spacing: 0) {
            DSEmptyState(title, systemImage: error.verifyTarget == nil ? "wifi.exclamationmark" : "shield.lefthalf.filled", message: error.localizedDescription)
                .padding(.bottom, -22)
            HStack(spacing: 10) {
                if let t = error.verifyTarget {
                    Button { verify = t } label: { PillButtonLabel(title: "去验证", small: true) }
                }
                Button {
                    CFSolver.shared.resetCooldown()
                    PluginVerifyHost.shared.clearCooldown(for: error.verifyTarget?.source.pluginID)
                    retry()
                } label: {
                    if error.verifyTarget == nil { PillButtonLabel(title: "重试", small: true) } else { MiniButtonLabel(title: "重试") }
                }
            }
            .buttonStyle(PressScale())
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 36)
        .sheet(item: $verify) { t in
            SiteVerifySheet(target: t) {
                if let pid = t.source.pluginID { PluginVerifyHost.shared.clearCooldown(for: pid) }
                retry()
            }
        }
        .task {
            #if DEBUG
            // Screenshot hook: STV_AUTO_VERIFY=1 opens the verify sheet straight away.
            if ProcessInfo.processInfo.environment["STV_AUTO_VERIFY"] == "1", let t = error.verifyTarget { verify = t }
            #endif
        }
    }
}

enum Catalog {
    @MainActor private static var details: [String: HGSeriesDetail] = [:]

    /// Legacy watch-history / cloud-sync items may carry `.hongguo` even after the user installed and updated
    /// the external `com.iduanju.hongguo` plugin. Route them transparently to the active plugin so plugin updates
    /// immediately apply to existing history records too (instead of hitting the stale built-in HongguoClient).
    nonisolated static func effectiveSource(for source: DramaSource) -> DramaSource {
        guard source == .hongguo else { return source }
        if let rec = PluginStore.snapshot("com.iduanju.hongguo"), rec.enabled {
            return .plugin(rec.id)
        }
        return source
    }

    /// Invalidates cached series details for a plugin (called on install / update / uninstall / toggle / clearData).
    @MainActor static func invalidate(pluginID: String) {
        let prefix = "p.\(pluginID):"
        details = details.filter { key, _ in
            if key.hasPrefix(prefix) { return false }
            if pluginID == "com.iduanju.hongguo", key.hasPrefix("hongguo:") { return false }
            return true
        }
        if pluginID == "com.iduanju.hongguo" {
            Task { await HongguoClient.shared.clearResolveCache() }
        }
    }

    @MainActor static func invalidate(seriesID: String) {
        details.removeValue(forKey: seriesID)
    }

    @MainActor static func detail(_ s: HGSeries) async throws -> HGSeriesDetail {
        if let d = details[s.id] { return d }
        let eff = effectiveSource(for: s.source)
        let d: HGSeriesDetail
        switch eff {
        case .hongguo: d = try await HongguoClient.shared.detail(seriesId: s.seriesId, web: false)
        case .huangguo: d = try await HuangguoClient.shared.detail(s)
        default:
            guard let p = Sites.provider(eff) else { throw ProviderError.unsupported(eff.label) }
            var routed = s
            routed.source = eff
            d = try await p.detail(routed)
        }
        // live lists are cached (and refreshed) by the TVBox engine; their groups depend on what the user unlocked
        if eff.tvboxLiveUID == nil { details[s.id] = d }
        return d
    }

    /// Loads the next page for plugin `detail({ mode: "list" })`, deduplicating and updating the detail cache.
    @MainActor static func detailNextPage(_ s: HGSeries, current: HGSeriesDetail) async throws -> HGSeriesDetail {
        let eff = effectiveSource(for: s.source)
        guard eff.pluginID != nil else {
            var done = current
            done.nestedHasMore = false
            return done
        }
        var routed = s
        routed.source = eff
        let nextPage = max(2, current.nestedNextPage)
        let incoming = try await JSVideoProvider(source: eff).detail(routed, page: nextPage, cursor: current.nestedNextCursor)
        var merged = current
        var seen = Set(merged.nestedItems.map(\.id))
        var added = 0
        for item in incoming.nestedItems where seen.insert(item.id).inserted {
            merged.nestedItems.append(item)
            added += 1
        }
        merged.nestedTotal = max(merged.nestedTotal, incoming.nestedTotal, merged.nestedItems.count)
        merged.nestedHasMore = added > 0 && incoming.nestedHasMore
        merged.nestedNextPage = max(nextPage + 1, incoming.nestedNextPage)
        merged.nestedNextCursor = incoming.nestedNextCursor
        details[s.id] = merged
        return merged
    }

    /// 红果 second pass: cast / tags / rating from the official site, merged into the cached detail.
    @MainActor static func enriched(_ s: HGSeries, _ d: HGSeriesDetail) async -> HGSeriesDetail? {
        guard effectiveSource(for: s.source) == .hongguo, d.cast.isEmpty, d.tags.isEmpty,
              let w = try? await HongguoClient.shared.webDetail(seriesId: s.seriesId) else { return nil }
        let out = HongguoClient.enrich(details[s.id] ?? d, with: w)
        details[s.id] = out
        return out
    }
    static func resolve(_ s: HGSeries, _ ep: HGEpisode) async throws -> HGResolvedVideo {
        let eff = effectiveSource(for: s.source)
        switch eff {
        case .hongguo: return try await HongguoClient.shared.resolve(seriesId: s.seriesId, vid: ep.vid)
        case .huangguo: return try await HuangguoClient.shared.resolve(seriesId: s.seriesId, episode: ep)
        default:
            guard let p = Sites.provider(eff) else { throw ProviderError.unsupported(eff.label) }
            var routed = s
            routed.source = eff
            return try await p.resolve(routed, ep)
        }
    }
}

#if DEBUG
/// DEBUG `STV_FIXTURE_SITES=1`: long-video boards return neutral placeholder items whose covers are
/// solid colours (`fixture://RRGGBB`), so hero/grid layout can be screenshotted without any real site imagery.
enum HeroFixtures {
    static var on: Bool { ProcessInfo.processInfo.environment["STV_FIXTURE_SITES"] == "1" }
    static let colors = ["3D5A80", "98C1D9", "EE6C4D", "293241", "6A994E", "BC4749", "F2CC8F", "81B29A"]
    static func page(_ s: DramaSource, _ c: SiteCategory) -> HGPage? {
        guard on else { return nil }
        let items = (0..<8).map { i in
            HGSeries(source: s, seriesId: "fx-\(c.id)-\(i)", title: "示例影片 \(c.title) 第 \(i + 1) 部（占位数据）",
                     cover: "fixture://" + colors[(i + c.id.count) % colors.count], subtitle: "2026-11-0\(i % 9 + 1)",
                     duration: 1800 + i * 431, playCount: 12_000 * (i + 1), orientation: "landscape",
                     tags: ["标签一", "标签二", "高清"], page: nil)
        }
        return HGPage(items: items, hasMore: false)
    }
}
#endif
