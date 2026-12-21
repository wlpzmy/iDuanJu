import Combine
import SwiftUI

/// 发现页：玻璃搜索栏/筛选 + 来源分类条浮在内容上，下方按来源横滑翻页（红果 / 黄果 / AI剧 / 已开启的长视频站 / 频道 / 漫画 / 小说），
/// 分类条联动（选中项自动滚到居中、指示条跟随）。每页：二级榜单选择 → 竖海报 hero → 真实榜单分段。
/// 横滑冲突：hero 轮播区域内的横滑归轮播；其它区域横滑翻来源页；首页是根页面，没有系统侧滑返回。
struct HomeView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var gate = SourceGate.shared
    @ObservedObject private var pluginStore = PluginStore.shared
    @ObservedObject private var cmsStore = CMSStore.shared
    @State private var source: HomeSource
    @State private var scrollSourceKey: String?
    @State private var subs: [HomeSource: HomeTab]
    /// Cached: building it walks every site, plugin and 采集站, and it used to run several times per body.
    @State private var sources: [HomeSource] = HomeSource.all
    @State private var manageableSources: [HomeSource] = HomeSource.allManageable
    @State private var topEntries: [HomeTopEntry] = HomeSource.topBarEntries
    @State private var editingFolder: HomeFolder? = nil
    @State private var creatingFolderSeedKey: String? = nil
    @State private var showNewFolderSheet = false
    @State private var renamingSource: HomeSource? = nil
    @State private var aliasDraft = ""
    @State private var homeToast: String? = nil
    /// Lazy page mounting: only build the active page, its immediate ±1 swipe neighbors, and previously visited pages
    /// so jumping across tabs or installing a new plugin never instantiates all intermediate pages on the main thread.
    @State private var visited: Set<HomeSource>
    @State private var scrolled: [String: Bool] = [:]
    @State private var headerScrollSink = HomeHeaderScrollSink()
    @StateObject private var collapseState = TopBarCollapseState()
    @State private var headerSpan: VSpan?
    @State private var safeSpan: VSpan?
    @State private var showChannels = false
    @State private var novelSearching = false
    @State private var reorderingSources = false
    @State private var draggingSourceRow = false
    @State private var channelQuery = ""
    @State private var channelFilter = "全部"
    @State private var expandedChannelBuckets: Set<String> = []
    @State private var didInitChannelBuckets = false
    @State private var featuresBucketExpanded = false
    @AppStorage("stv.onboarding.done") private var onboardingDone = false
    @State private var showOnboarding = false
    @Environment(\.layoutMetrics) private var layout
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.railLeadingInset) private var railInset
    @Environment(\.rootTabActive) private var rootTabActive
    @Environment(\.usesNativeLiquidTabBar) private var usesNativeLiquidTabBar
    private var rest: VSpan? {
        guard let h = headerSpan, let s = safeSpan else { return nil }
        return VSpan(top: h.bottom, bottom: s.bottom)
    }
    private var bottomInset: CGFloat { safeSpan?.inset ?? GlassTabBar.clearance + 34 }
    /// Home-indicator part of the bottom safe area; the rest is the floating tab bar (none next to the iPad rail).
    private var indicator: CGFloat { bottomInset >= GlassTabBar.clearance ? bottomInset - GlassTabBar.clearance : bottomInset }
    private var pinned: Bool { scrolled[source.key] ?? false }
    private var sourceRevisionToken: String {
        "\(gate.revision)-\(pluginStore.revision)-\(cmsStore.revision)"
    }

    init() {
        let e = ProcessInfo.processInfo.environment["STV_HOME_TAB"] ?? ""
        var src = HomeSource.all.first ?? .discoverEmpty, sub: [HomeSource: HomeTab] = [:]
        if e == "actorRank" { src = .hongguo; sub[.hongguo] = .actorRank }
        #if DEBUG
        if let s = DramaSource(rawValue: e), s.isLongVideo { src = .site(s) }
        if e == "huangguo" { src = .huangguo }
        if e == "ai" { src = .ai }
        if e == "channels" { src = .channels }
        if e == "manga" { src = .manga }
        if e == "novel" { src = .novel }
        #endif
        _source = State(initialValue: src)
        _scrollSourceKey = State(initialValue: src.key)
        _subs = State(initialValue: sub)
        _visited = State(initialValue: [src])
    }

    private func shouldMount(_ s: HomeSource) -> Bool {
        if s == source || visited.contains(s) { return true }
        guard let cur = sources.firstIndex(of: source), let idx = sources.firstIndex(of: s) else { return false }
        return abs(cur - idx) <= 1
    }

    private func pageCell(_ s: HomeSource) -> some View {
        let firstMediaSource = sources.first {
            switch $0 { case .hongguo, .huangguo, .ai, .site: return true; default: return false }
        }
        let subTab = subs[s] ?? s.subs.first ?? .hongguo(.all)
        let isActivePage = rootTabActive && s == source
        return HomePageSlot(
            source: s,
            mounted: shouldMount(s),
            isPrimary: s == firstMediaSource,
            tab: Binding(get: { subs[s] ?? s.subs.first ?? .hongguo(.all) }, set: { subs[s] = $0 })
        )
        .background {
            if isActivePage {
                HomeTabBarScrollBinder(
                    bindToken: "\(s.key)|\(subTab.hashValue)|\(sourceRevisionToken)",
                    headerTravel: max(headerSpan?.bottom ?? 168, 108),
                    collapseState: collapseState
                )
                .allowsHitTesting(false)
            }
        }
        .environment(\.homeHeader, HomeHeader(
            active: true,
            pageVisible: isActivePage,
            rest: rest,
            pagerTop: safeSpan?.top ?? 0,
            tabBar: bottomInset - indicator,
            sourceKey: s.key,
            scrollSink: headerScrollSink
        ))
    }

    @ViewBuilder
    private var pagerContent: some View {
        if #available(iOS 17.0, *) {
            // Native ScrollView paging avoids UIPageViewController selection desyncs on iOS 17/18/26
            // when sources are added, removed, reordered, or mounted lazily.
            // GeometryReader keeps each page full-bleed (matching TabView(.page) without double safe-area insets),
            // and scrollPosition(id:) binds directly to ForEach's Identifiable ID type (String = HomeSource.key).
            GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(sources, id: \.key) { s in
                                pageCell(s)
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .clipped()
                                    .id(s.key)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: $scrollSourceKey)
                    .scrollIndicators(.hidden)
                    .clipped()
                    .task(id: Int(geo.size.width)) {
                        guard geo.size.width > 0 else { return }
                        if source != sources.first {
                            proxy.scrollTo(source.key, anchor: .leading)
                        }
                        scrollSourceKey = source.key
                    }
                    .compatOnChange(of: source) { next in
                        if !visited.contains(next) { visited.insert(next) }
                        if scrollSourceKey != next.key {
                            let prevIdx = scrollSourceKey.flatMap { k in sources.firstIndex(where: { $0.key == k }) }
                            let nextIdx = sources.firstIndex(of: next)
                            if let prevIdx, let nextIdx, abs(prevIdx - nextIdx) == 1 {
                                withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                    scrollSourceKey = next.key
                                    proxy.scrollTo(next.key, anchor: .leading)
                                }
                            } else {
                                scrollSourceKey = next.key
                                proxy.scrollTo(next.key, anchor: .leading)
                            }
                        }
                    }
                }
            }
        } else {
            TabView(selection: $source) {
                ForEach(sources, id: \.key) { s in
                    pageCell(s)
                        .tag(s)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
    }

    @ViewBuilder
    private var adaptedPagerContainer: some View {
        if usesNativeLiquidTabBar {
            // Full-bleed edge-to-edge under iOS 26+ native Liquid Glass TabView: cards scroll all the way
            // past the Dynamic Island at the top and behind the minimized/expanded glass Dock at the bottom.
            pagerContent
                .ignoresSafeArea(.container, edges: .vertical)
        } else {
            pagerContent
                .padding(.bottom, indicator)
                .ignoresSafeArea(.container, edges: .vertical)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            adaptedPagerContainer

            CollapsibleHomeHeaderOverlay(
                collapseState: collapseState,
                headerTravel: max(headerSpan?.bottom ?? 168, 108),
                headerSpan: $headerSpan
            ) {
                header
            }
        }
        .background { SpanReader(span: $safeSpan).ignoresSafeArea(.keyboard) }
        .dsAmbient(visible: !pinned)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showChannels, onDismiss: { reorderingSources = false; draggingSourceRow = false }) { channelPanel }
        .sheet(item: $editingFolder) { f in
            HomeFolderEditorSheet(initialFolder: f, allSources: manageableSources) { saved in
                gate.updateFolder(saved)
                refreshSources()
            } onDissolve: {
                gate.dissolveFolder(f.id)
                refreshSources()
            }
        }
        .sheet(isPresented: $showNewFolderSheet) {
            HomeFolderEditorSheet(
                initialFolder: nil,
                seedSourceKey: creatingFolderSeedKey,
                allSources: manageableSources
            ) { created in
                let f = gate.createFolder(
                    name: created.name,
                    icon: created.icon,
                    sourceKeys: created.sourceKeys,
                    locked: created.locked,
                    insertNearKey: creatingFolderSeedKey
                )
                refreshSources()
                if !f.locked, let firstKey = f.sourceKeys.first, let target = sources.first(where: { $0.key == firstKey }) {
                    source = target
                }
            }
        }
        .alert("修改顶栏短别名", isPresented: Binding(get: { renamingSource != nil }, set: { if !$0 { renamingSource = nil } })) {
            TextField("留空恢复原名", text: $aliasDraft)
            Button("取消", role: .cancel) { renamingSource = nil }
            if let s = renamingSource, gate.homeAliases[s.key] != nil {
                Button("恢复原名") {
                    gate.setAlias(for: s.key, alias: nil)
                    renamingSource = nil
                    refreshSources()
                }
            }
            Button("保存") {
                if let s = renamingSource {
                    gate.setAlias(for: s.key, alias: aliasDraft)
                    renamingSource = nil
                    refreshSources()
                }
            }
        } message: {
            if let s = renamingSource {
                Text("原名：\(s.rawLabel)。仅修改首页与搜索栏显示名称，不影响插件底层配置。")
            }
        }
        .dsToast($homeToast, icon: "checkmark.circle.fill")
        .fullScreenCover(isPresented: $novelSearching) { NovelSearchView() }
        .sheet(isPresented: $showOnboarding, onDismiss: { onboardingDone = true }) { onboardingSheet }
        .compatOnChange(of: sourceRevisionToken) { _ in refreshSources() }
        .compatOnChange(of: source) { next in
            if !visited.contains(next) { visited.insert(next) }
            collapseState.resetExternal(animated: true, duration: 0.2)
        }
        .onReceive(NotificationCenter.default.publisher(for: .stvDockDidExpand)) { _ in
            if rootTabActive {
                collapseState.resetExternal(animated: true, duration: 0.22)
            }
        }
        .compatOnChange(of: scrollSourceKey) { nextKey in
            guard let nextKey, nextKey != source.key, let next = sources.first(where: { $0.key == nextKey }) else { return }
            if !visited.contains(next) { visited.insert(next) }
            source = next
            if let f = gate.folderContaining(next.key) {
                gate.setFolderLastActive(f.id, sourceKey: next.key)
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await NovelStore.prewarm()
            await LegadoSourceStore.prewarm()
        }
        .onAppear {
            configureScrollSink()
            refreshSources()
            if !onboardingDone {
                if pluginStore.plugins.isEmpty && cmsStore.sites.isEmpty {
                    showOnboarding = true
                } else {
                    onboardingDone = true
                }
            }
        }
    }

    private func configureScrollSink() {
        let sourceBinding = $source
        let scrolledBinding = $scrolled
        headerScrollSink.handler = { key, v in
            guard sourceBinding.wrappedValue.key == key else { return }
            if scrolledBinding.wrappedValue[key] != v {
                scrolledBinding.wrappedValue[key] = v
            }
        }
    }

    private func refreshSources() {
        let nextManageable = HomeSource.allManageable
        if nextManageable != manageableSources { manageableSources = nextManageable }
        let nextTop = HomeSource.topBarEntries
        if nextTop != topEntries { topEntries = nextTop }
        let now = HomeSource.all
        if now != sources { sources = now }
        if !now.contains(source), let first = now.first { source = first }
        if !visited.contains(source) { visited.insert(source) }
        if scrollSourceKey != source.key { scrollSourceKey = source.key }
    }

    private var activeFolderEntry: (folder: HomeFolder, members: [HomeSource])? {
        for entry in topEntries {
            if case .folder(let f, let members) = entry, members.contains(source), gate.isFolderUnlocked(f) {
                return (f, members)
            }
        }
        return nil
    }

    /// Use the currently visible home source as the initial search provider (when searchable).
    private var activeSearchSource: DramaSource {
        switch source {
        case .site(let site) where SourceGate.shared.searchSources.contains(site): return site
        default: return SourceGate.shared.searchSources.first ?? .hongguo
        }
    }

    // MARK: Header (search + filter, source bar)

    private var channelButtonLabel: String {
        let total = manageableSources.count
        let hidden = total - sources.count
        if total > 7 || hidden > 0 { return "频道 · \(total)" }
        return "频道"
    }

    private var hasCustomChannels: Bool {
        manageableSources.count > sources.count || manageableSources.count > 7
    }

    private var header: some View {
        VStack(spacing: 0) {
            if layout.useRail {
                HStack(spacing: 12) {
                    topChannelBar
                    Button { showChannels = true } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "line.3.horizontal.decrease").font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(hasCustomChannels || !gate.homeFolders.isEmpty ? STVTheme.accent : STVTheme.secondary)
                            Text(channelButtonLabel).font(.system(size: 13.5, weight: .semibold))
                        }
                        .foregroundStyle(STVTheme.text)
                        .padding(.horizontal, 14).frame(height: 38).contentShape(Capsule())
                        .ymControlSurface(Capsule(style: .continuous), floating: true)
                    }
                    .buttonStyle(GlassPress()).accessibilityLabel("筛选与全部频道").accessibilityIdentifier("home.filter")
                    .padding(.trailing, layout.pagePadding)
                }
                .padding(.top, 6)
                if let activeFolderEntry {
                    folderMemberBar(folder: activeFolderEntry.folder, members: activeFolderEntry.members)
                        .padding(.top, 6)
                }
            } else {
                HStack(spacing: 10) {
                    if source == .novel {
                        Button { novelSearching = true } label: {
                            DSSearchBarLabel(placeholder: "搜索书名或作者")
                                .padding(.horizontal, 14).frame(height: 42).contentShape(Capsule())
                                .ymControlSurface(Capsule(style: .continuous), floating: true)
                        }
                        .buttonStyle(GlassPress()).accessibilityLabel("搜书").accessibilityIdentifier("home.search")
                    } else if let activeFolderEntry {
                        NavigationLink(value: Route.searchInFolder(activeFolderEntry.folder.id)) {
                            DSSearchBarLabel(placeholder: "在「\(activeFolderEntry.folder.name)」\(activeFolderEntry.members.count) 个片源中搜索")
                                .padding(.horizontal, 14).frame(height: 42).contentShape(Capsule())
                                .ymControlSurface(Capsule(style: .continuous), floating: true)
                        }
                        .buttonStyle(GlassPress()).accessibilityLabel("搜索当前文件夹").accessibilityIdentifier("home.search")
                    } else {
                        NavigationLink(value: Route.searchFromSource(activeSearchSource)) {
                            DSSearchBarLabel()
                                .padding(.horizontal, 14).frame(height: 42).contentShape(Capsule())
                                .ymControlSurface(Capsule(style: .continuous), floating: true)
                        }
                        .buttonStyle(GlassPress()).accessibilityLabel("搜索").accessibilityIdentifier("home.search")
                    }
                    Button { showChannels = true } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "line.3.horizontal.decrease").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(hasCustomChannels || !gate.homeFolders.isEmpty ? STVTheme.accent : STVTheme.secondary)
                            Text(channelButtonLabel).font(.system(size: 13.5, weight: .semibold))
                        }
                        .foregroundStyle(STVTheme.text)
                        .padding(.horizontal, 14).frame(height: 42).contentShape(Capsule())
                        .ymControlSurface(Capsule(style: .continuous), floating: true)
                    }
                    .buttonStyle(GlassPress()).accessibilityLabel("筛选与全部频道").accessibilityIdentifier("home.filter")
                    .contextMenu {
                        Button {
                            creatingFolderSeedKey = nil
                            showNewFolderSheet = true
                        } label: { Label("新建文件夹", systemImage: "folder.badge.plus") }
                        Button {
                            autoCreateTypeFolders()
                        } label: { Label("按类型一键归组", systemImage: "sparkles.rectangle.stack") }
                        Button {
                            reorderingSources = true
                            showChannels = true
                        } label: { Label("调整顶栏顺序", systemImage: "arrow.up.arrow.down") }
                    }
                }
                .padding(.horizontal, layout.pagePadding)
                topChannelBar
                    .padding(.top, 10)
                if let activeFolderEntry {
                    folderMemberBar(folder: activeFolderEntry.folder, members: activeFolderEntry.members)
                        .padding(.top, 6)
                }
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background { LiquidEdgeFade(visible: pinned, alwaysSolid: true) }
    }

    private var topChannelBar: some View {
        HomeTopChannelBar(
            entries: topEntries,
            activeSource: source,
            horizontalPadding: layout.pagePadding,
            isUnlocked: { gate.isFolderUnlocked($0) },
            onSelectSource: { s in
                if !visited.contains(s) { visited.insert(s) }
                if source != s {
                    DS.tick()
                    if #available(iOS 17.0, *) {
                        source = s
                    } else {
                        withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                            source = s
                        }
                    }
                }
            },
            onSelectFolder: { f, members in
                DS.tick()
                if !gate.isFolderUnlocked(f) {
                    Task {
                        if await gate.unlockFolder(f.id) {
                            refreshSources()
                            let targetKey = f.lastActiveKey
                            if let m = members.first(where: { $0.key == targetKey }) ?? members.first {
                                if !visited.contains(m) { visited.insert(m) }
                                source = m
                            }
                        }
                    }
                    return
                }
                if members.contains(source) {
                    editingFolder = f
                } else {
                    let targetKey = f.lastActiveKey
                    if let m = members.first(where: { $0.key == targetKey }) ?? members.first {
                        gate.setFolderLastActive(f.id, sourceKey: m.key)
                        if !visited.contains(m) { visited.insert(m) }
                        if #available(iOS 17.0, *) {
                            source = m
                        } else {
                            withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                source = m
                            }
                        }
                    }
                }
            },
            sourceMenu: { s in sourceContextMenu(s, inFolder: nil) },
            folderMenu: { f, members in folderContextMenu(f, members: members) }
        )
    }

    private func folderMemberBar(folder: HomeFolder, members: [HomeSource]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(members, id: \.key) { m in
                        let on = m == source
                        Button {
                            if !on {
                                DS.tick()
                                gate.setFolderLastActive(folder.id, sourceKey: m.key)
                                source = m
                            }
                        } label: {
                            Text(m.label)
                                .font(.system(size: 12.5, weight: on ? .bold : .medium))
                                .foregroundStyle(on ? STVTheme.accent : STVTheme.secondary)
                                .padding(.horizontal, 12).frame(height: 29)
                                .background {
                                    if on {
                                        Capsule().fill(STVTheme.accentSoft)
                                            .overlay(Capsule().strokeBorder(STVTheme.accentLine, lineWidth: 1))
                                    } else {
                                        Capsule().fill(STVTheme.glass)
                                            .overlay(Capsule().strokeBorder(STVTheme.cardBorder, lineWidth: 0.8))
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .id(m.key)
                        .contextMenu { sourceContextMenu(m, inFolder: folder) }
                    }
                    Button {
                        DS.tick()
                        editingFolder = folder
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "plus").font(.system(size: 10.5, weight: .bold))
                            Text("管理").font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(STVTheme.secondary)
                        .padding(.horizontal, 10).frame(height: 29)
                        .ymControlSurface(Capsule(style: .continuous), floating: false)
                    }
                    .buttonStyle(PressScale())
                }
                .padding(.horizontal, layout.pagePadding)
            }
            .compatOnChange(of: source) { cur in
                if members.contains(cur) {
                    withAnimation(DS.motion(DS.select, reduce: reduceMotion)) { proxy.scrollTo(cur.key, anchor: .center) }
                }
            }
            .onAppear { proxy.scrollTo(source.key, anchor: .center) }
        }
        .frame(height: 31)
    }

    @ViewBuilder
    private func folderContextMenu(_ folder: HomeFolder, members: [HomeSource]) -> some View {
        Button {
            editingFolder = folder
        } label: { Label("编辑文件夹", systemImage: "square.and.pencil") }

        Button {
            editingFolder = folder
        } label: { Label("添加 / 移出片源", systemImage: "plus.circle") }

        Button {
            Router.push(.searchInFolder(folder.id))
        } label: { Label("仅搜此文件夹", systemImage: "magnifyingglass") }

        let siteMembers = members.compactMap { item -> DramaSource? in
            if case .site(let ds) = item { return ds }
            return nil
        }
        if !siteMembers.isEmpty {
            Button {
                for ds in siteMembers { gate.set(ds, on: false) }
                refreshSources()
                homeToast = "已整组停用「\(folder.name)」内 \(siteMembers.count) 个片源"
            } label: { Label("整组停用片源（暂停搜剧）", systemImage: "pause.circle") }
        }

        Button {
            Task {
                if folder.locked && !gate.isFolderUnlocked(folder) {
                    guard await gate.unlockFolder(folder.id) else {
                        homeToast = "身份验证未通过，无法关闭隐私锁"
                        return
                    }
                }
                var copy = folder
                copy.locked.toggle()
                gate.updateFolder(copy)
                refreshSources()
                homeToast = copy.locked ? "已为「\(folder.name)」开启隐私锁" : "已关闭「\(folder.name)」隐私锁"
            }
        } label: {
            Label(folder.locked ? "关闭隐私锁" : "开启 Face ID 隐私锁", systemImage: folder.locked ? "lock.open" : "lock")
        }

        Button {
            gate.pinTopBarToken("folder:" + folder.id, allVisibleTokens: topEntries.map(\.token))
            refreshSources()
            homeToast = "已置顶「\(folder.name)」文件夹"
        } label: { Label("置顶此文件夹", systemImage: "pin") }

        Divider()

        Button(role: .destructive) {
            gate.dissolveFolder(folder.id, foldMembers: false)
            refreshSources()
            homeToast = "已解散「\(folder.name)」，片源已放回顶栏"
        } label: { Label("解散文件夹", systemImage: "trash") }
    }

    @ViewBuilder
    private func sourceContextMenu(_ item: HomeSource, inFolder: HomeFolder?) -> some View {
        if let folder = inFolder {
            Button {
                gate.removeSourceFromFolder(item.key)
                refreshSources()
                homeToast = "已将「\(item.label)」移出「\(folder.name)」"
            } label: { Label("移出文件夹到顶栏", systemImage: "tray.and.arrow.up") }
        } else {
            Button {
                gate.pinTopBarToken(item.key, allVisibleTokens: topEntries.map(\.token))
                refreshSources()
                homeToast = "已将「\(item.label)」置顶"
            } label: { Label("置顶到最前", systemImage: "pin") }
        }

        if item != .discoverEmpty {
            Menu {
                ForEach(gate.homeFolders) { f in
                    if f.id != inFolder?.id {
                        Button {
                            gate.moveSource(item.key, toFolder: f.id)
                            refreshSources()
                            homeToast = "已将「\(item.label)」加入「\(f.name)」"
                        } label: {
                            Label("\(f.name)（\(f.sourceKeys.count)）", systemImage: HomeTopEntry.sfSymbol(for: f.icon, locked: f.locked))
                        }
                    }
                }
                Button {
                    creatingFolderSeedKey = item.key
                    showNewFolderSheet = true
                } label: { Label("新建文件夹并移入…", systemImage: "folder.badge.plus") }
            } label: {
                Label("加入文件夹", systemImage: "folder.badge.plus")
            }

            Button {
                aliasDraft = gate.homeAliases[item.key] ?? item.rawLabel
                renamingSource = item
            } label: { Label("修改顶栏短别名", systemImage: "pencil") }
        }

        Button {
            BoardCache.shared.clearAll()
            homeToast = "已刷新「\(item.label)」缓存"
        } label: { Label("刷新片源缓存", systemImage: "arrow.clockwise") }

        if inFolder == nil, item.canHideFromHome, topEntries.count > 1 {
            Button {
                gate.setHomeHidden(item.key, hidden: true)
                refreshSources()
                homeToast = "已从顶栏收起「\(item.label)」（全局搜剧仍可用）"
            } label: { Label("仅从顶栏收起", systemImage: "eye.slash") }
        }

        Divider()

        switch item {
        case .channels:
            Button(role: .destructive) {
                gate.setShowChannelsTab(false)
                refreshSources()
                homeToast = "已关闭「频道」入口（可在频道管理重开）"
            } label: { Label("关闭「频道」模块入口", systemImage: "pause.circle") }
        case .manga:
            Button(role: .destructive) {
                gate.setShowMangaTab(false)
                refreshSources()
                homeToast = "已关闭「漫画」入口（收藏与插件保留）"
            } label: { Label("关闭「漫画」模块入口", systemImage: "pause.circle") }
        case .novel:
            Button(role: .destructive) {
                gate.setShowNovelTab(false)
                refreshSources()
                homeToast = "已关闭「小说」入口（书架与书源保留）"
            } label: { Label("关闭「小说」模块入口", systemImage: "pause.circle") }
        case .site(let ds):
            Button(role: .destructive) {
                gate.set(ds, on: false)
                refreshSources()
                homeToast = "已停用「\(item.label)」（不再参与搜剧）"
            } label: { Label("停用该片源", systemImage: "pause.circle") }

            if let pid = ds.pluginID {
                Button(role: .destructive) {
                    pluginStore.uninstall(pid)
                    refreshSources()
                    homeToast = "已彻底卸载「\(item.rawLabel)」"
                } label: { Label("彻底卸载插件", systemImage: "trash") }
            } else if let ck = ds.cmsKey {
                Button(role: .destructive) {
                    cmsStore.remove(ck)
                    refreshSources()
                    homeToast = "已删除采集站「\(item.rawLabel)」"
                } label: { Label("删除采集站", systemImage: "trash") }
            }
        default:
            EmptyView()
        }
    }

    private func autoCreateTypeFolders() {
        let all = manageableSources
        let shorts = all.filter { channelBucket(for: $0) == .shortdrama }.map(\.key)
        let videos = all.filter { channelBucket(for: $0) == .video }.map(\.key)
        let lives = all.filter { channelBucket(for: $0) == .live }.map(\.key)
        let cms = all.filter { channelBucket(for: $0) == .cms }.map(\.key)
        var created = 0
        if shorts.count >= 2 { _ = gate.createFolder(name: "短剧", icon: "bolt", sourceKeys: shorts); created += 1 }
        if videos.count >= 2 { _ = gate.createFolder(name: "影视", icon: "film", sourceKeys: videos); created += 1 }
        if lives.count >= 2 { _ = gate.createFolder(name: "直播", icon: "tv", sourceKeys: lives); created += 1 }
        if cms.count >= 2 { _ = gate.createFolder(name: "采集站", icon: "server", sourceKeys: cms); created += 1 }
        refreshSources()
        homeToast = created > 0 ? "已按类型自动生成 \(created) 个顶栏文件夹" : "同类型片源不足 2 个，可长按任意标签手动建组"
    }

    private enum HomeChannelBucket: String, CaseIterable {
        case shortdrama, video, live, cms, builtin, other

        var label: String {
            switch self {
            case .shortdrama: "短剧插件"
            case .video: "长视频插件"
            case .live: "直播插件"
            case .cms: "采集站"
            case .builtin: "内置与功能"
            case .other: "其他片源"
            }
        }

        var icon: String {
            switch self {
            case .shortdrama: "film.stack"
            case .video: "play.rectangle.fill"
            case .live: "dot.radiowaves.left.and.right"
            case .cms: "server.rack"
            case .builtin: "square.grid.2x2.fill"
            case .other: "puzzlepiece.extension"
            }
        }

        var tint: Color {
            switch self {
            case .shortdrama: STVTheme.accent
            case .video: Color(red: 0.35, green: 0.56, blue: 0.96)
            case .live: Color(red: 0.62, green: 0.48, blue: 0.95)
            case .cms: STVTheme.accentWarm
            case .builtin: STVTheme.ok
            case .other: Color(red: 0.62, green: 0.48, blue: 0.95)
            }
        }

        var soft: Color {
            switch self {
            case .shortdrama: STVTheme.accentSoft
            case .video: Color(red: 0.35, green: 0.56, blue: 0.96).opacity(0.14)
            case .live: Color(red: 0.62, green: 0.48, blue: 0.95).opacity(0.14)
            case .cms: STVTheme.warmSoft
            case .builtin: STVTheme.okSoft
            case .other: Color(red: 0.62, green: 0.48, blue: 0.95).opacity(0.14)
            }
        }
    }

    private func channelBucket(for item: HomeSource) -> HomeChannelBucket {
        switch item {
        case .hongguo, .huangguo, .ai, .discoverEmpty, .channels, .manga, .novel:
            return .builtin
        case .site(let s):
            if let pid = s.pluginID, let p = pluginStore.plugin(pid) {
                switch p.manifest.type {
                case .shortdrama: return .shortdrama
                case .video: return .video
                case .live: return .live
                default: return .other
                }
            }
            if s.cmsKey != nil { return .cms }
            return .builtin
        }
    }

    private func channelOverviewCard(
        title: String,
        value: String,
        suffix: String = "",
        dot: Color,
        valueColor: Color = STVTheme.text,
        active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            DS.tick()
            withAnimation(DS.motion(DS.select, reduce: reduceMotion)) { action() }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Circle().fill(dot).frame(width: 6, height: 6)
                    Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(STVTheme.secondary).lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(value).font(.system(size: 18, weight: .bold, design: .monospaced)).foregroundStyle(valueColor)
                    if !suffix.isEmpty {
                        Text(suffix).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(STVTheme.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 11).padding(.vertical, 9)
            .background(active ? STVTheme.accentSoft : STVTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(active ? STVTheme.accent.opacity(0.55) : STVTheme.cardBorder, lineWidth: 0.8)
            )
        }
        .buttonStyle(PressScale(scale: 0.98))
    }

    private var channelPanel: some View {
        let allItems = manageableSources
        let visibleItems = sources
        let hiddenItems = allItems.filter { gate.isHiddenOnHome($0.key) }
        let importedItems = allItems.filter(\.isImported)
        let importedVisibleCount = importedItems.filter { !gate.isHiddenOnHome($0.key) }.count
        let q = channelQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        func matches(_ item: HomeSource) -> Bool {
            let bk = channelBucket(for: item)
            if !q.isEmpty
                && !item.label.localizedCaseInsensitiveContains(q)
                && !item.categoryTag.localizedCaseInsensitiveContains(q)
                && !bk.label.localizedCaseInsensitiveContains(q) {
                return false
            }
            switch channelFilter {
            case "首页显示": return !gate.isHiddenOnHome(item.key)
            case "已收起": return gate.isHiddenOnHome(item.key)
            default: return true
            }
        }

        let filteredAll = allItems.filter(matches)
        let filteredVisible = visibleItems.filter(matches)
        let grouped = Dictionary(grouping: filteredAll, by: channelBucket(for:))
        let activeBuckets = HomeChannelBucket.allCases.filter { !(grouped[$0] ?? []).isEmpty }
        let autoExpand = !q.isEmpty || channelFilter != "全部"
        let anyCollapsed = activeBuckets.contains { !expandedChannelBuckets.contains($0.rawValue) }
        let enabledFeatureCount = [
            gate.showChannelsTab, gate.showMangaTab, gate.showNovelTab,
            gate.showMusicTab, gate.showTVBoxTab, gate.enableCMS,
        ].filter { $0 }.count
        let multiSubBuiltins = visibleItems.filter { $0.subs.count > 1 && matches($0) }

        return DSSheet("频道管理", subtitle: "首页显示 \(visibleItems.count) 个 · 已收起 \(hiddenItems.count) 个（搜索均可用）") {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    // 1. 3-Card Health Overview Strip
                    HStack(spacing: 8) {
                        channelOverviewCard(
                            title: "首页显示",
                            value: "\(visibleItems.count)",
                            suffix: "/\(allItems.count)",
                            dot: STVTheme.ok,
                            active: !reorderingSources && channelFilter == "首页显示"
                        ) {
                            reorderingSources = false
                            channelFilter = channelFilter == "首页显示" ? "全部" : "首页显示"
                        }
                        channelOverviewCard(
                            title: "已收起",
                            value: "\(hiddenItems.count)",
                            dot: hiddenItems.isEmpty ? STVTheme.tertiary : STVTheme.accentWarm,
                            valueColor: hiddenItems.isEmpty ? STVTheme.text : STVTheme.accentWarm,
                            active: !reorderingSources && channelFilter == "已收起"
                        ) {
                            reorderingSources = false
                            channelFilter = channelFilter == "已收起" ? "全部" : "已收起"
                        }
                        channelOverviewCard(
                            title: "导入片源",
                            value: "\(importedVisibleCount)",
                            suffix: "/\(importedItems.count)",
                            dot: importedItems.isEmpty ? STVTheme.tertiary : STVTheme.accent,
                            active: reorderingSources
                        ) {
                            reorderingSources.toggle()
                        }
                    }

                    // 2. Mode switcher: 频道工作台 | 顶栏排序
                    SegmentedTabs(
                        items: [false, true],
                        selection: $reorderingSources,
                        label: { $0 ? "顶栏排序 (\(visibleItems.count))" : "频道工作台 (\(allItems.count))" }
                    )
                    .accessibilityIdentifier("home.order.toggle")

                    // 3. Search field
                    DSTextField("搜索频道、片源或分组…", text: $channelQuery, icon: "magnifyingglass")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    if !reorderingSources {
                        // Status filter chips + expand/collapse all
                        HStack(spacing: 8) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 7) {
                                    let chips: [(String, Int)] = [
                                        ("全部", allItems.count),
                                        ("首页显示", visibleItems.count),
                                        ("已收起", hiddenItems.count),
                                    ]
                                    ForEach(chips, id: \.0) { tab, count in
                                        if tab != "已收起" || count > 0 || channelFilter == "已收起" {
                                            let on = channelFilter == tab
                                            Button {
                                                DS.tick()
                                                withAnimation(DS.motion(DS.select, reduce: reduceMotion)) { channelFilter = tab }
                                            } label: {
                                                Text("\(tab) \(count)")
                                                    .font(.system(size: 12.5, weight: on ? .bold : .medium))
                                                    .foregroundStyle(on ? STVTheme.onAccent : STVTheme.secondary)
                                                    .padding(.horizontal, 11).frame(height: 29)
                                                    .background(on ? STVTheme.accent : STVTheme.glass, in: Capsule())
                                            }
                                            .buttonStyle(PressScale())
                                        }
                                    }
                                }
                            }
                            if !activeBuckets.isEmpty && !autoExpand {
                                Button {
                                    DS.tick()
                                    withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                        if anyCollapsed {
                                            expandedChannelBuckets = Set(activeBuckets.map(\.rawValue))
                                        } else {
                                            expandedChannelBuckets.removeAll()
                                        }
                                    }
                                } label: {
                                    Text(anyCollapsed ? "全展开" : "全收起")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(STVTheme.secondary)
                                        .padding(.horizontal, 10).frame(height: 29)
                                        .background(STVTheme.glass, in: Capsule())
                                }
                                .buttonStyle(PressScale())
                            }
                        }

                        // Folder Quick Actions & Active Folders Bar inside Workbench
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Label("顶栏文件夹分组", systemImage: "folder.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(STVTheme.text)
                                Spacer()
                                Button {
                                    DS.tick()
                                    autoCreateTypeFolders()
                                } label: {
                                    Text("一键按类型建组")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(STVTheme.secondary)
                                        .padding(.horizontal, 10).frame(height: 27)
                                        .background(STVTheme.glass, in: Capsule())
                                }
                                .buttonStyle(PressScale())
                                Button {
                                    DS.tick()
                                    creatingFolderSeedKey = nil
                                    showChannels = false
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                        showNewFolderSheet = true
                                    }
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "plus").font(.system(size: 10.5, weight: .bold))
                                        Text("新建文件夹").font(.system(size: 11.5, weight: .bold))
                                    }
                                    .foregroundStyle(STVTheme.onAccent)
                                    .padding(.horizontal, 11).frame(height: 27)
                                    .background(STVTheme.accent, in: Capsule())
                                }
                                .buttonStyle(PressScale())
                            }

                            if gate.homeFolders.isEmpty {
                                Text("在首页长按任意片源标签，或点击右上角「新建文件夹」，即可像 Telegram 一样把片源归入顶栏分组。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(STVTheme.tertiary)
                            } else {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(gate.homeFolders) { f in
                                            Button {
                                                DS.tick()
                                                showChannels = false
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                                    editingFolder = f
                                                }
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Image(systemName: HomeTopEntry.sfSymbol(for: f.icon, locked: f.locked))
                                                        .font(.system(size: 12, weight: .semibold))
                                                        .foregroundStyle(STVTheme.accent)
                                                    Text(f.name)
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(STVTheme.text)
                                                    Text("\(f.sourceKeys.count)")
                                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                                        .foregroundStyle(STVTheme.secondary)
                                                        .padding(.horizontal, 6).padding(.vertical, 1.5)
                                                        .background(STVTheme.glass, in: Capsule())
                                                }
                                                .padding(.horizontal, 11).frame(height: 32)
                                                .background(STVTheme.glass, in: Capsule())
                                            }
                                            .buttonStyle(PressScale())
                                        }
                                    }
                                }
                            }
                        }
                        .padding(13)
                        .dsCard(16)

                        // Collapsible channel buckets
                        if activeBuckets.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                    .font(.system(size: 26))
                                    .foregroundStyle(STVTheme.tertiary)
                                Text("没有匹配的频道或片源")
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(STVTheme.secondary)
                                Button {
                                    DS.tick()
                                    channelQuery = ""
                                    channelFilter = "全部"
                                } label: {
                                    MiniButtonLabel(title: "重置筛选")
                                }
                                .buttonStyle(PressScale())
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                            .dsCard(16)
                        } else {
                            ForEach(activeBuckets, id: \.rawValue) { bucket in
                                let items = grouped[bucket] ?? []
                                let isOpen = autoExpand || expandedChannelBuckets.contains(bucket.rawValue)
                                let shownCount = items.filter { !gate.isHiddenOnHome($0.key) }.count
                                let hideableKeys = items.filter(\.canHideFromHome).map(\.key)

                                VStack(spacing: 0) {
                                    // Bucket Header
                                    HStack(spacing: 10) {
                                        Button {
                                            guard !autoExpand else { return }
                                            DS.tick()
                                            withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                                if isOpen { expandedChannelBuckets.remove(bucket.rawValue) }
                                                else { expandedChannelBuckets.insert(bucket.rawValue) }
                                            }
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: bucket.icon)
                                                    .font(.system(size: 13.5, weight: .semibold))
                                                    .foregroundStyle(bucket.tint)
                                                    .frame(width: 28, height: 28)
                                                    .background(bucket.soft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                                Text(bucket.label)
                                                    .font(.system(size: 15, weight: .bold))
                                                    .foregroundStyle(STVTheme.text)
                                                Text("\(shownCount)/\(items.count)")
                                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(STVTheme.secondary)
                                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                                    .background(STVTheme.glass, in: Capsule())
                                                Spacer(minLength: 4)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)

                                        if !hideableKeys.isEmpty {
                                            let targetHide = shownCount > 0
                                            Button {
                                                DS.tick()
                                                withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                                    gate.setHomeHiddenBatch(hideableKeys, hidden: targetHide)
                                                    refreshSources()
                                                }
                                            } label: {
                                                Text(targetHide ? "全收起" : "全放回")
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .foregroundStyle(targetHide ? STVTheme.secondary : bucket.tint)
                                                    .padding(.horizontal, 10).frame(height: 26)
                                                    .background(Capsule().fill(targetHide ? STVTheme.glass : bucket.soft))
                                            }
                                            .buttonStyle(PressScale())
                                        }

                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(STVTheme.tertiary)
                                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                                            .animation(DS.motion(DS.select, reduce: reduceMotion), value: isOpen)
                                            .allowsHitTesting(false)
                                    }
                                    .padding(.horizontal, 13).padding(.vertical, 11)

                                    if isOpen {
                                        ForEach(items, id: \.id) { item in
                                            Hairline().padding(.leading, 40)
                                            let isHidden = gate.isHiddenOnHome(item.key)
                                            let isCurrent = item == source
                                            let dotColor: Color = isCurrent ? STVTheme.accent : (isHidden ? STVTheme.tertiary : STVTheme.ok)
                                            let isFirstVisible = visibleItems.first?.key == item.key

                                            HStack(spacing: 8) {
                                                Button {
                                                    DS.tick()
                                                    if isHidden {
                                                        gate.setHomeHidden(item.key, hidden: false)
                                                        refreshSources()
                                                    }
                                                    source = item
                                                    showChannels = false
                                                } label: {
                                                    HStack(spacing: 10) {
                                                        Circle().fill(dotColor).frame(width: 7, height: 7)
                                                        Text(item.label)
                                                            .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                                                            .foregroundStyle(isCurrent ? STVTheme.accent : (isHidden ? STVTheme.secondary : STVTheme.text))
                                                            .lineLimit(1)
                                                        if isCurrent {
                                                            DSStatus(text: "当前", tone: .accent)
                                                        } else if isHidden {
                                                            DSTag(text: "已收起")
                                                        }
                                                        Spacer(minLength: 4)
                                                    }
                                                    .frame(minHeight: 42)
                                                    .contentShape(Rectangle())
                                                }
                                                .buttonStyle(PressScale(scale: 0.99))
                                                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                                                .accessibilityIdentifier("panel.source.\(item.label)")

                                                if !isHidden && !isFirstVisible && visibleItems.count > 1 {
                                                    Button {
                                                        DS.tick()
                                                        withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                                            gate.pinTopBarToken(item.key, allVisibleTokens: topEntries.map(\.token))
                                                            refreshSources()
                                                        }
                                                    } label: {
                                                        Image(systemName: "arrow.up.to.line")
                                                            .font(.system(size: 12, weight: .semibold))
                                                            .foregroundStyle(STVTheme.secondary)
                                                            .frame(width: 28, height: 28)
                                                            .background(STVTheme.glass, in: Circle())
                                                    }
                                                    .buttonStyle(PressScale())
                                                    .accessibilityLabel("置顶 \(item.label)")
                                                }

                                                if item.canHideFromHome {
                                                    DSSwitchControl(
                                                        isOn: Binding(
                                                            get: { !gate.isHiddenOnHome(item.key) },
                                                            set: { showOnHome in
                                                                withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                                                    gate.setHomeHidden(item.key, hidden: !showOnHome)
                                                                    refreshSources()
                                                                }
                                                            }
                                                        ),
                                                        label: "首页显示 \(item.label)"
                                                    )
                                                }
                                            }
                                            .padding(.horizontal, 13).padding(.vertical, 3)
                                        }
                                    }
                                }
                                .dsCard(16)
                            }
                        }

                        // Built-in multi-sub quick jumps
                        if q.isEmpty && (channelFilter == "全部" || channelFilter == "首页显示") {
                            ForEach(multiSubBuiltins) { s in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(s.label + " · 板块").dsFont(13, .semibold, relativeTo: .footnote).foregroundStyle(STVTheme.secondary)
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                                        ForEach(s.subs, id: \.self) { t in
                                            let on = s == source && (subs[s] ?? s.subs[0]) == t
                                            Button { subs[s] = t; source = s; showChannels = false } label: {
                                                Text(t.subLabel).dsFont(13.5, on ? .semibold : .regular, relativeTo: .subheadline)
                                                    .foregroundStyle(on ? STVTheme.accent : STVTheme.text)
                                                    .lineLimit(1).minimumScaleFactor(0.8)
                                                    .frame(maxWidth: .infinity, minHeight: 38)
                                                    .background(on ? STVTheme.accentSoft : STVTheme.glass,
                                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            }
                                            .buttonStyle(PressScale()).accessibilityAddTraits(on ? .isSelected : [])
                                            .accessibilityIdentifier("panel.\(s.label).\(t.subLabel)")
                                        }
                                    }
                                }
                            }
                        }

                        // Collapsible Feature & Navigation Toggles card
                        VStack(spacing: 0) {
                            Button {
                                DS.tick()
                                withAnimation(DS.motion(DS.select, reduce: reduceMotion)) { featuresBucketExpanded.toggle() }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "switch.2")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(STVTheme.secondary)
                                        .frame(width: 28, height: 28)
                                        .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    Text("功能频道与导航开关")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundStyle(STVTheme.text)
                                    Text("\(enabledFeatureCount)/6")
                                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(STVTheme.secondary)
                                        .padding(.horizontal, 7).padding(.vertical, 2)
                                        .background(STVTheme.glass, in: Capsule())
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(STVTheme.tertiary)
                                        .rotationEffect(.degrees(featuresBucketExpanded ? 90 : 0))
                                        .animation(DS.motion(DS.select, reduce: reduceMotion), value: featuresBucketExpanded)
                                }
                                .padding(.horizontal, 13).padding(.vertical, 11)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if featuresBucketExpanded {
                                Hairline().padding(.leading, 13)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                                    homeFeatureChip("频道", on: gate.showChannelsTab) { gate.setShowChannelsTab(!gate.showChannelsTab) }
                                    homeFeatureChip("漫画", on: gate.showMangaTab) { gate.setShowMangaTab(!gate.showMangaTab) }
                                    homeFeatureChip("底部小说", on: gate.showNovelTab) { gate.setShowNovelTab(!gate.showNovelTab) }
                                    homeFeatureChip("底部音乐", on: gate.showMusicTab) { gate.setShowMusicTab(!gate.showMusicTab) }
                                    homeFeatureChip("底部 TVBox", on: gate.showTVBoxTab) { gate.setShowTVBoxTab(!gate.showTVBoxTab) }
                                    homeFeatureChip("苹果 CMS", on: gate.enableCMS) { gate.setEnableCMS(!gate.enableCMS) }
                                }
                                .padding(12)
                            }
                        }
                        .dsCard(16)
                    } else {
                        // Mode 2: 顶栏排序（仅聚焦首页已显示标签的顺序整理）
                        if !importedItems.isEmpty || !gate.homeOrder.isEmpty || !hiddenItems.isEmpty {
                            HStack(spacing: 8) {
                                if !importedItems.isEmpty {
                                    let allImportedHidden = importedItems.allSatisfy { gate.isHiddenOnHome($0.key) }
                                    Button {
                                        DS.tick()
                                        withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                            gate.setHomeHiddenBatch(importedItems.map(\.key), hidden: !allImportedHidden)
                                            refreshSources()
                                        }
                                    } label: {
                                        Text(allImportedHidden ? "展开导入源" : "仅保留内置")
                                            .dsFont(12.5, .semibold, relativeTo: .caption)
                                            .foregroundStyle(STVTheme.accent)
                                            .frame(maxWidth: .infinity, minHeight: 34)
                                            .background(STVTheme.accentSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    }
                                    .buttonStyle(PressScale())
                                }
                                if !hiddenItems.isEmpty {
                                    Button {
                                        DS.tick()
                                        withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                            gate.clearHomeHidden()
                                            refreshSources()
                                        }
                                    } label: {
                                        Text("全部放回")
                                            .dsFont(12.5, .medium, relativeTo: .caption)
                                            .foregroundStyle(STVTheme.text)
                                            .frame(maxWidth: .infinity, minHeight: 34)
                                            .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    }
                                    .buttonStyle(PressScale())
                                }
                                if !gate.homeOrder.isEmpty {
                                    Button {
                                        DS.tick()
                                        withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                            gate.resetHomeOrder()
                                            refreshSources()
                                        }
                                    } label: {
                                        Text("默认顺序")
                                            .dsFont(12.5, .medium, relativeTo: .caption)
                                            .foregroundStyle(STVTheme.secondary)
                                            .frame(maxWidth: .infinity, minHeight: 34)
                                            .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    }
                                    .buttonStyle(PressScale())
                                    .accessibilityIdentifier("home.order.reset")
                                }
                            }
                        }

                        let filteredTopEntries: [HomeTopEntry] = topEntries.filter { entry in
                            guard !q.isEmpty else { return true }
                            switch entry {
                            case .source(let s):
                                return s.label.localizedCaseInsensitiveContains(q)
                            case .folder(let f, let members):
                                return f.name.localizedCaseInsensitiveContains(q)
                                    || members.contains { $0.label.localizedCaseInsensitiveContains(q) }
                            }
                        }
                        if !filteredTopEntries.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("首页顶栏顺序（\(filteredTopEntries.count)）")
                                        .dsFont(13, .semibold, relativeTo: .footnote).foregroundStyle(STVTheme.secondary)
                                    Spacer()
                                    Text("点击置顶或按住右侧 ≡ 拖动排序")
                                        .dsFont(11.5, relativeTo: .caption).foregroundStyle(STVTheme.tertiary)
                                }
                                HomeTopEntryOrderRows(
                                    entries: filteredTopEntries,
                                    isUnlocked: { gate.isFolderUnlocked($0) },
                                    onChange: { updatedSubset in
                                        if q.isEmpty {
                                            gate.setHomeOrder(updatedSubset.map(\.token))
                                        } else {
                                            let subsetTokens = Set(updatedSubset.map(\.token))
                                            var iter = updatedSubset.makeIterator()
                                            let merged = topEntries.map { subsetTokens.contains($0.token) ? (iter.next() ?? $0) : $0 }
                                            gate.setHomeOrder(merged.map(\.token))
                                        }
                                        refreshSources()
                                    },
                                    onPinToTop: { entry in
                                        gate.pinTopBarToken(entry.token, allVisibleTokens: topEntries.map(\.token))
                                        refreshSources()
                                    },
                                    onHideSource: { item in
                                        DS.tick()
                                        withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                            gate.setHomeHidden(item.key, hidden: true)
                                            refreshSources()
                                        }
                                    },
                                    onDraggingChange: { draggingSourceRow = $0 }
                                )
                            }
                        } else {
                            Text("当前筛选下没有首页显示的频道")
                                .dsFont(13.5, relativeTo: .subheadline).foregroundStyle(STVTheme.tertiary)
                                .frame(maxWidth: .infinity).padding(.vertical, 24).dsCard(16)
                        }

                        if !hiddenItems.isEmpty {
                            Button {
                                DS.tick()
                                withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                                    reorderingSources = false
                                    channelFilter = "已收起"
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "eye.slash").font(.system(size: 13)).foregroundStyle(STVTheme.secondary)
                                    Text("另有 \(hiddenItems.count) 个已从顶栏收起（搜索仍可用），去工作台按分类管理")
                                        .font(.system(size: 12.5)).foregroundStyle(STVTheme.secondary).lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(STVTheme.tertiary)
                                }
                                .padding(.horizontal, 14).padding(.vertical, 11)
                                .dsCard(14)
                            }
                            .buttonStyle(PressScale(scale: 0.99))
                        }
                    }
                }
                .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 28)
            }
            .scrollDisabled(draggingSourceRow)
            .onAppear {
                guard !didInitChannelBuckets else { return }
                didInitChannelBuckets = true
                let initialGroups = Dictionary(grouping: allItems, by: channelBucket(for:))
                expandedChannelBuckets = Set(
                    HomeChannelBucket.allCases.filter { bk in
                        let cnt = initialGroups[bk]?.count ?? 0
                        return cnt > 0 && cnt <= 8
                    }.map(\.rawValue)
                )
                if expandedChannelBuckets.isEmpty, let first = HomeChannelBucket.allCases.first(where: { !(initialGroups[$0] ?? []).isEmpty }) {
                    expandedChannelBuckets.insert(first.rawValue)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.channelPanel")
        .dsSheetChrome([.medium, .large])
    }

    private var onboardingSheet: some View {
        let features: [(icon: String, title: String, detail: String)] = [
            ("puzzlepiece.extension", "零内置纯净空壳", "不内置任何第三方源，支持导入 .idjplugin 沙箱插件、订阅链接与苹果 CMS 采集站。"),
            ("arrow.triangle.2.circlepath", "与 PC / 手机 100% 备份互通", "支持导出或导入 .idjbackup 备份与 WebDAV 双向同步，一键迁移片源、观看进度与音乐库。"),
            ("line.3.horizontal", "顶部频道拖动排序与收起", "点击首页右上角「频道」，按住右侧 ≡ 即可直接拖动顺序或隐藏不常用片源。"),
            ("slider.horizontal.3", "全局播放偏好与影音体验", "可在设置中固定默认倍速与弹幕外观，同时畅享漫画、小说与译梦聚合音乐。"),
        ]
        return VStack(spacing: 0) {
            HStack {
                Text("快速上手").dsFont(17, .semibold)
                Spacer()
                Button("跳过") {
                    DS.tick()
                    onboardingDone = true
                    showOnboarding = false
                }
                .dsFont(15, .medium).foregroundStyle(STVTheme.secondary)
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("欢迎使用 i短剧")
                            .dsFont(26, .bold)
                            .foregroundStyle(STVTheme.text)
                        Text("几步接入你的插件订阅，或直接导入 PC / 手机备份即可开始追剧听歌。")
                            .dsFont(14, relativeTo: .subheadline)
                            .foregroundStyle(STVTheme.secondary)
                    }

                    VStack(spacing: 10) {
                        ForEach(features, id: \.title) { f in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: f.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(STVTheme.accent)
                                    .frame(width: 34, height: 34)
                                    .background(STVTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(f.title)
                                        .dsFont(14.5, .semibold)
                                        .foregroundStyle(STVTheme.text)
                                    Text(f.detail)
                                        .dsFont(12.5, relativeTo: .footnote)
                                        .foregroundStyle(STVTheme.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .background(STVTheme.glass, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }

                    VStack(spacing: 10) {
                        Button {
                            DS.tick()
                            onboardingDone = true
                            showOnboarding = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                                Router.push(.plugins)
                            }
                        } label: {
                            PillButtonLabel(title: "去导入插件 / 订阅")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PressScale())

                        Button {
                            DS.tick()
                            onboardingDone = true
                            showOnboarding = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                                Router.push(.webdav)
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.down.doc")
                                    .font(.system(size: 14, weight: .semibold))
                                Text("从 PC / 手机备份还原 (.idjbackup)")
                                    .dsFont(14.5, .semibold)
                            }
                            .foregroundStyle(STVTheme.text)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(STVTheme.glass, in: Capsule())
                        }
                        .buttonStyle(PressScale())

                        Button {
                            DS.tick()
                            onboardingDone = true
                            showOnboarding = false
                        } label: {
                            Text("先自己逛逛")
                                .dsFont(13.5, .medium)
                                .foregroundStyle(STVTheme.secondary)
                                .padding(.vertical, 6)
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(.horizontal, 20).padding(.bottom, 28)
            }
        }
        .dsSheetChrome([.large])
    }

    private func homeFeatureChip(_ label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            DS.tick()
            withAnimation(DS.motion(DS.select, reduce: reduceMotion)) {
                action()
                refreshSources()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13, weight: .semibold))
                Text(label).dsFont(13.5, on ? .semibold : .regular, relativeTo: .subheadline)
            }
            .foregroundStyle(on ? STVTheme.accent : STVTheme.secondary)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(on ? STVTheme.accentSoft : STVTheme.glass, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScale())
    }
}

/// Dedicated wrapper that observes `TopBarCollapseState` so scroll-driven collapse updates ONLY transform
/// the floating header overlay without re-evaluating `HomeView.body` or mounted feed pages.
private struct CollapsibleHomeHeaderOverlay<Header: View>: View {
    @ObservedObject var collapseState: TopBarCollapseState
    let headerTravel: CGFloat
    @Binding var headerSpan: VSpan?
    @ViewBuilder let header: () -> Header

    var body: some View {
        let clampedCollapse = min(max(collapseState.progress, 0), 1)
        header()
            .offset(y: -headerTravel * clampedCollapse)
            .opacity(clampedCollapse >= 0.99 ? 0 : 1)
            .allowsHitTesting(clampedCollapse < 0.85)
            .background { SpanReader(span: $headerSpan) }
    }
}

/// Binds the active page's vertical `UIScrollView` as the home root hosting controller's bottom content scroll view
/// (on iOS 26+ for native `TabView.tabBarMinimizeBehavior(.onScrollDown)`) and tracks its scroll offset on all iOS
/// versions to drive smooth top-header collapsing without ever binding to the outer horizontal pager or neighbor pages.
private struct HomeTabBarScrollBinder: UIViewControllerRepresentable {
    let bindToken: String
    let headerTravel: CGFloat
    let collapseState: TopBarCollapseState

    func makeUIViewController(context: Context) -> BinderVC { BinderVC() }

    func updateUIViewController(_ vc: BinderVC, context: Context) {
        vc.update(token: bindToken, headerTravel: headerTravel, collapseState: collapseState)
    }

    static func dismantleUIViewController(_ vc: BinderVC, coordinator: ()) {
        vc.deactivate()
    }

    /// Zero-cost detach observer attached to the currently bound `UIScrollView`.
    /// Fires synchronously when SwiftUI removes or replaces that scroll view (e.g. skeleton -> feed or sub-tab swap).
    private final class ScrollViewDetachProbe: UIView {
        var onDetach: (() -> Void)?

        override init(frame: CGRect) {
            super.init(frame: .zero)
            isHidden = true
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                onDetach?()
            }
        }
    }

    final class BinderVC: UIViewController {
        private static let retryDelays: [TimeInterval] = [0.0, 0.05, 0.15, 0.35, 0.7, 1.2, 2.0]

        private var lastToken: String = ""
        private var headerTravel: CGFloat = 108
        private weak var collapseState: TopBarCollapseState?
        private var lastExternalResetToken: Int = -1
        private let collapseTracker = TopBarCollapseTracker()
        private var isDeactivated = false
        private var pendingItems: [DispatchWorkItem] = []
        private var settleWorkItem: DispatchWorkItem?
        private weak var boundScrollView: UIScrollView?
        private var detachProbe: ScrollViewDetachProbe?
        private var hiddenObservation: NSKeyValueObservation?
        private var offsetObservation: NSKeyValueObservation?
        private var lastLayoutSize: CGSize = .zero
        private var lastValidCheckAt: CFTimeInterval = 0

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isOpaque = false
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !isDeactivated else { return }
            // Native TabBar always returns expanded on viewDidAppear (e.g. popping back from Detail/Search
            // or switching back from another tab): expand the top header in lockstep.
            if (collapseState?.progress ?? 0) > 0.001 || collapseTracker.progress > 0.001 {
                collapseTracker.sync(progress: 0)
                DispatchQueue.main.async { [weak self] in
                    self?.collapseState?.resetExternal(animated: true)
                }
            }
            scheduleBind(force: true)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            guard !isDeactivated else { return }
            let size = view.bounds.size
            let sizeChanged = abs(size.width - lastLayoutSize.width) > 1 || abs(size.height - lastLayoutSize.height) > 1
            if sizeChanged {
                lastLayoutSize = size
                scheduleBind(force: true)
                return
            }
            if pendingItems.isEmpty && !isCurrentBindingValid() {
                scheduleBind(force: false)
            }
        }

        func update(token: String, headerTravel: CGFloat, collapseState: TopBarCollapseState) {
            isDeactivated = false
            self.headerTravel = max(headerTravel, 64)
            if self.collapseState !== collapseState {
                self.collapseState?.unregisterResetObserver(self)
                self.collapseState = collapseState
                collapseState.registerResetObserver(self) { [weak self] target in
                    self?.collapseTracker.sync(progress: target)
                    if let st = self?.collapseState {
                        self?.lastExternalResetToken = st.externalResetToken
                    }
                }
                lastExternalResetToken = collapseState.externalResetToken
                collapseTracker.sync(progress: collapseState.progress)
            } else if lastExternalResetToken != collapseState.externalResetToken {
                lastExternalResetToken = collapseState.externalResetToken
                collapseTracker.sync(progress: collapseState.progress)
            }
            let changed = token != lastToken
            lastToken = token
            if changed {
                collapseTracker.reset()
                DispatchQueue.main.async { [weak collapseState] in
                    collapseState?.resetExternal(animated: true)
                }
                scheduleBind(force: true)
            } else if pendingItems.isEmpty && !isCurrentBindingValid() {
                scheduleBind(force: false)
            }
        }

        func deactivate() {
            isDeactivated = true
            collapseState?.unregisterResetObserver(self)
            cancelPending()
            detachFromCurrentScrollView()
        }

        deinit {
            let stateRef = collapseState
            let ownerID = ObjectIdentifier(self)
            if let stateRef {
                Task { @MainActor in
                    stateRef.unregisterResetObserver(id: ownerID)
                }
            }
            cancelPending()
            detachFromCurrentScrollView()
        }

        private func cancelPending() {
            pendingItems.forEach { $0.cancel() }
            pendingItems.removeAll()
            settleWorkItem?.cancel()
            settleWorkItem = nil
        }

        private func scheduleSettle(for sv: UIScrollView) {
            settleWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self, weak sv] in
                guard let self, !self.isDeactivated, let sv else { return }
                let active = sv.isTracking || sv.isDragging || sv.isDecelerating
                if let update = self.collapseTracker.settleIfNeeded(isUserInteracting: active) {
                    self.collapseState?.applyScrollProgress(update.progress, animated: update.animated)
                }
            }
            settleWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: item)
        }

        private func detachFromCurrentScrollView() {
            offsetObservation?.invalidate()
            offsetObservation = nil
            hiddenObservation?.invalidate()
            hiddenObservation = nil
            if let probe = detachProbe {
                probe.onDetach = nil
                probe.removeFromSuperview()
                detachProbe = nil
            }
            boundScrollView = nil
            lastValidCheckAt = 0
        }

        private func scheduleBind(force: Bool = false) {
            guard !isDeactivated else { return }
            if !force && (!pendingItems.isEmpty || isCurrentBindingValid()) { return }
            cancelPending()
            for delay in Self.retryDelays {
                let item = DispatchWorkItem { [weak self] in
                    guard let self, !self.isDeactivated else { return }
                    if self.bindActiveVerticalScrollView(forceReattach: force) {
                        self.cancelPending()
                    }
                }
                pendingItems.append(item)
                if delay == 0 {
                    DispatchQueue.main.async(execute: item)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
                }
            }
        }

        private func resolveHomeHostVC() -> UIViewController? {
            if let nav = navigationController {
                guard let rootVC = nav.viewControllers.first else { return nil }
                // Only bind while the home root view controller is on top (never touch pushed detail VCs).
                guard nav.topViewController === rootVC else { return nil }
                return rootVC
            }
            var vc = parent
            while let p = vc?.parent, !(p is UITabBarController) {
                vc = p
            }
            return vc
        }

        private func currentVisibleAnchorFrame(in window: UIWindow) -> CGRect? {
            guard view.window === window, view.bounds.width >= 120, view.bounds.height >= 200 else { return nil }
            let frame = view.convert(view.bounds, to: window)
            let visible = frame.intersection(window.bounds)
            guard !visible.isNull, visible.width >= 120, visible.height >= 200 else { return nil }
            return visible
        }

        private func isCandidateVerticalScrollView(
            _ sv: UIScrollView,
            visibleAnchor: CGRect,
            in window: UIWindow
        ) -> (overlapArea: CGFloat, verticalScore: Int)? {
            guard sv.window === window, !sv.isHidden, sv.alpha > 0.01, sv.isScrollEnabled else { return nil }
            // Rule 1: Never bind to any ancestor of this page cell (100% excludes the outer horizontal pager,
            // regardless of SwiftUI paging implementation or whether there is only 1 source).
            if view.isDescendant(of: sv) { return nil }

            // Rule 2: Explicitly exclude horizontal pagers and horizontal strips/carousels.
            if sv.isPagingEnabled && sv.contentSize.width > sv.bounds.width + 10 { return nil }
            if sv.alwaysBounceHorizontal && !sv.alwaysBounceVertical { return nil }
            if sv.contentSize.width > sv.bounds.width + 20 && sv.contentSize.height <= sv.bounds.height + 2 { return nil }

            let frame = sv.convert(sv.bounds, to: window)
            let overlap = frame.intersection(visibleAnchor)
            guard !overlap.isNull else { return nil }

            // Rule 3: Must belong spatially to the active page (excludes adjacent preloaded pages & top header bars).
            guard frame.midX >= visibleAnchor.minX - 4 && frame.midX <= visibleAnchor.maxX + 4 else { return nil }
            let minWidth = max(160, visibleAnchor.width * 0.6)
            let minHeight = max(200, visibleAnchor.height * 0.45)
            guard overlap.width >= minWidth, overlap.height >= minHeight else { return nil }

            var score = 0
            if sv.alwaysBounceVertical && !sv.alwaysBounceHorizontal { score += 4 }
            if sv.contentSize.height > sv.bounds.height + 1 { score += 2 }
            if sv.contentSize.width <= sv.bounds.width + 4 { score += 1 }
            return (overlap.width * overlap.height, score)
        }

        private func isCurrentBindingValid() -> Bool {
            guard let sv = boundScrollView, sv.window != nil, !sv.isHidden, sv.alpha > 0.01,
                  detachProbe?.superview === sv else {
                return false
            }
            let now = CACurrentMediaTime()
            if sv.isTracking || sv.isDragging || sv.isDecelerating || (now - lastValidCheckAt < 0.25) {
                return true
            }
            guard let hostVC = resolveHomeHostVC(),
                  let rootView = hostVC.view,
                  let window = rootView.window,
                  let visibleAnchor = currentVisibleAnchorFrame(in: window) else {
                return false
            }
            if #available(iOS 26.0, *) {
                guard hostVC.contentScrollView(for: .bottom) === sv else { return false }
            }
            guard sv.isDescendant(of: rootView) else { return false }
            let valid = isCandidateVerticalScrollView(sv, visibleAnchor: visibleAnchor, in: window) != nil
            if valid { lastValidCheckAt = now }
            return valid
        }

        private func attachLifecycleObservers(to sv: UIScrollView) {
            if boundScrollView === sv, detachProbe?.superview === sv {
                lastValidCheckAt = CACurrentMediaTime()
                return
            }
            detachFromCurrentScrollView()
            boundScrollView = sv
            lastValidCheckAt = CACurrentMediaTime()

            let probe = ScrollViewDetachProbe()
            probe.onDetach = { [weak self, weak sv] in
                DispatchQueue.main.async {
                    guard let self, !self.isDeactivated else { return }
                    if self.boundScrollView === sv || self.boundScrollView == nil {
                        self.detachFromCurrentScrollView()
                        self.scheduleBind(force: true)
                    }
                }
            }
            sv.addSubview(probe)
            detachProbe = probe

            hiddenObservation = sv.observe(\.isHidden, options: [.new]) { [weak self, weak sv] _, change in
                guard change.newValue == true else { return }
                DispatchQueue.main.async {
                    guard let self, !self.isDeactivated else { return }
                    if self.boundScrollView === sv {
                        self.detachFromCurrentScrollView()
                        self.scheduleBind(force: true)
                    }
                }
            }

            let y = sv.contentOffset.y + sv.adjustedContentInset.top
            if y <= 12 {
                collapseTracker.sync(progress: 0)
                if (collapseState?.progress ?? 0) > 0.001 {
                    DispatchQueue.main.async { [weak self] in
                        self?.collapseState?.applyScrollProgress(0, animated: true)
                    }
                }
            } else {
                collapseTracker.sync(progress: collapseState?.progress ?? 0)
            }
            offsetObservation = sv.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
                guard let self, !self.isDeactivated else { return }
                if let update = self.collapseTracker.handleScroll(scrollView, travel: self.headerTravel) {
                    DispatchQueue.main.async { [weak self, weak scrollView] in
                        guard let self else { return }
                        self.collapseState?.applyScrollProgress(update.progress, animated: update.animated)
                        if let scrollView, update.progress > 0.01, update.progress < 0.99 {
                            self.scheduleSettle(for: scrollView)
                        } else {
                            self.settleWorkItem?.cancel()
                        }
                    }
                }
            }
        }

        @discardableResult
        private func bindActiveVerticalScrollView(forceReattach: Bool = false) -> Bool {
            guard let hostVC = resolveHomeHostVC(),
                  let rootView = hostVC.view,
                  let window = rootView.window,
                  let visibleAnchor = currentVisibleAnchorFrame(in: window) else {
                return false
            }

            var best: (sv: UIScrollView, score: Int, area: CGFloat)?

            func scan(_ v: UIView) {
                guard !v.isHidden, v.alpha > 0.01 else { return }
                if let sv = v as? UIScrollView,
                   let match = isCandidateVerticalScrollView(sv, visibleAnchor: visibleAnchor, in: window) {
                    if let current = best {
                        if match.verticalScore > current.score || (match.verticalScore == current.score && match.overlapArea > current.area) {
                            best = (sv, match.verticalScore, match.overlapArea)
                        }
                    } else {
                        best = (sv, match.verticalScore, match.overlapArea)
                    }
                }
                for sub in v.subviews { scan(sub) }
            }

            scan(rootView)
            guard let target = best?.sv else { return false }

            if #available(iOS 26.0, *) {
                if hostVC.contentScrollView(for: .bottom) === target {
                    if forceReattach {
                        hostVC.setContentScrollView(nil, for: .bottom)
                        hostVC.setContentScrollView(target, for: .bottom)
                    }
                } else {
                    hostVC.setContentScrollView(target, for: .bottom)
                }
            }
            attachLifecycleObservers(to: target)
            return true
        }
    }
}

