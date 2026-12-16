import XCTest
@testable import STV

final class MusicModuleTests: XCTestCase {

    // MARK: - AppAudioArbiter Smart Resume Policy

    func testSmartResumeWithinThresholdAutoResumes() {
        XCTAssertTrue(
            AppAudioArbiter.shouldAutoResumeMusic(
                policy: .smart,
                wasPlayingBeforeInterrupt: true,
                elapsedSeconds: 45,
                appInForeground: true,
                headphoneUnplugged: false
            )
        )
        XCTAssertTrue(
            AppAudioArbiter.shouldAutoResumeMusic(
                policy: .smart,
                wasPlayingBeforeInterrupt: true,
                elapsedSeconds: 180,
                appInForeground: true,
                headphoneUnplugged: false
            )
        )
    }

    func testSmartResumeOverThresholdStaysPaused() {
        XCTAssertFalse(
            AppAudioArbiter.shouldAutoResumeMusic(
                policy: .smart,
                wasPlayingBeforeInterrupt: true,
                elapsedSeconds: 181,
                appInForeground: true,
                headphoneUnplugged: false
            )
        )
    }

    func testAlwaysAndManualPolicies() {
        XCTAssertTrue(
            AppAudioArbiter.shouldAutoResumeMusic(
                policy: .always,
                wasPlayingBeforeInterrupt: true,
                elapsedSeconds: 3600,
                appInForeground: true,
                headphoneUnplugged: false
            )
        )
        XCTAssertFalse(
            AppAudioArbiter.shouldAutoResumeMusic(
                policy: .manual,
                wasPlayingBeforeInterrupt: true,
                elapsedSeconds: 5,
                appInForeground: true,
                headphoneUnplugged: false
            )
        )
    }

    func testHeadphoneUnplugOrBackgroundNeverAutoResumes() {
        XCTAssertFalse(
            AppAudioArbiter.shouldAutoResumeMusic(
                policy: .always,
                wasPlayingBeforeInterrupt: true,
                elapsedSeconds: 10,
                appInForeground: true,
                headphoneUnplugged: true
            )
        )
        XCTAssertFalse(
            AppAudioArbiter.shouldAutoResumeMusic(
                policy: .smart,
                wasPlayingBeforeInterrupt: true,
                elapsedSeconds: 10,
                appInForeground: false,
                headphoneUnplugged: false
            )
        )
        XCTAssertFalse(
            AppAudioArbiter.shouldAutoResumeMusic(
                policy: .smart,
                wasPlayingBeforeInterrupt: false,
                elapsedSeconds: 10,
                appInForeground: true,
                headphoneUnplugged: false
            )
        )
    }

    // MARK: - LRC Lyrics Parser & Yueqian Hook

    func testLyricsParserMergesTranslationAndRomajiAndSkipsCredits() {
        let mainLrc = """
        [00:00.00]作词：黄伟文
        [00:01.00]作曲：雷颂德
        [00:12.50]谁都只得那双手 靠拥抱亦难任你拥有
        [00:20.00]要拥有必先懂失去怎接受
        """
        let transLrc = """
        [00:12.50]Everyone only has two hands
        [00:20.00]To own you must first learn to lose
        """
        let romaLrc = """
        [00:12.50]seoi4 dou1 zi2 dak1 naa5 soeng1 sau2
        """

        let lines = MusicLyricsParser.parse(lrc: mainLrc, translation: transLrc, romaji: romaLrc)
        XCTAssertEqual(lines.count, 4)
        XCTAssertEqual(lines[2].timeSec, 12.5, accuracy: 0.01)
        XCTAssertEqual(lines[2].text, "谁都只得那双手 靠拥抱亦难任你拥有")
        XCTAssertEqual(lines[2].translation, "Everyone only has two hands")
        XCTAssertEqual(lines[2].romaji, "seoi4 dou1 zi2 dak1 naa5 soeng1 sau2")

        let hook = MusicLyricsParser.pickYueqianHook(from: lines)
        XCTAssertNotNil(hook)
        XCTAssertFalse(hook?.contains("作词") ?? true)
        XCTAssertFalse(hook?.contains("作曲") ?? true)
    }

    // MARK: - Cross-Source Fuzzy Matching

    func testCrossSourceBestMatchPrefersExactTitleAndArtist() {
        let target = MusicTrack(
            id: "netease:1",
            source: .netease,
            sourceId: "1",
            title: "富士山下",
            artist: "陈奕迅",
            album: "What's Going On...?",
            coverURL: "",
            durationSec: 259,
            qualityLabel: "FLAC",
            entitlement: .full
        )
        let wrong = MusicTrack(
            id: "qq:2",
            source: .qq,
            sourceId: "2",
            title: "富士山下 (Live 翻唱版)",
            artist: "某翻唱歌手",
            album: "Cover",
            coverURL: "",
            durationSec: 240,
            qualityLabel: "HQ",
            entitlement: .full
        )
        let right = MusicTrack(
            id: "qq:3",
            source: .qq,
            sourceId: "3",
            title: "富士山下",
            artist: "陈奕迅",
            album: "What's Going On...?",
            coverURL: "",
            durationSec: 259,
            qualityLabel: "FLAC",
            entitlement: .full
        )
        let picked = MusicProviderHub.bestMatch(in: [wrong, right], target: target)
        XCTAssertEqual(picked?.id, "qq:3")
    }

    // MARK: - Store Chart Clone Deduplication

    @MainActor
    func testCloneChartAsPlaylistDeduplicatesTracks() {
        let store = MusicStore.shared
        let t1 = MusicTrack(id: "t1", source: .netease, sourceId: "1", title: "晴天", artist: "周杰伦", album: "叶惠美", coverURL: "", durationSec: 269, qualityLabel: "FLAC", entitlement: .full)
        let t1Dup = MusicTrack(id: "t1-qq", source: .qq, sourceId: "99", title: "晴天", artist: "周杰伦", album: "叶惠美", coverURL: "", durationSec: 269, qualityLabel: "HQ", entitlement: .full)
        let t2 = MusicTrack(id: "t2", source: .netease, sourceId: "2", title: "七里香", artist: "周杰伦", album: "七里香", coverURL: "", durationSec: 299, qualityLabel: "FLAC", entitlement: .full)

        let name = "单元测试榜单_\(UUID().uuidString.prefix(6))"
        let res = store.cloneChartAsPlaylist(name: name, tracks: [t1, t1Dup, t2])
        XCTAssertEqual(res.added, 2)
        XCTAssertEqual(res.skipped, 1)

        if let created = store.playlists.first(where: { $0.name == name }) {
            XCTAssertEqual(created.tracks.count, 2)
            store.deletePlaylist(id: created.id)
        } else {
            XCTFail("Expected cloned playlist to be saved")
        }
    }

    // MARK: - Home Feature Tab Toggles & Global Mini Bar Immersive Suppression

    @MainActor
    func testHomeFeatureTabsCanBeToggledAndRestored() {
        let gate = SourceGate.shared
        let orig = (gate.showChannelsTab, gate.showMangaTab, gate.showNovelTab, gate.showMusicTab, gate.showTVBoxTab, gate.enableCMS)
        defer {
            gate.setShowChannelsTab(orig.0)
            gate.setShowMangaTab(orig.1)
            gate.setShowNovelTab(orig.2)
            gate.setShowMusicTab(orig.3)
            gate.setShowTVBoxTab(orig.4)
            gate.setEnableCMS(orig.5)
        }
        // Music now lives in the bottom TabBar (not Home's top strip).
        XCTAssertFalse(HomeSource.defaultAll.contains { $0.label == "音乐" })

        // TVBox & CMS are opt-in and default OFF
        gate.setShowTVBoxTab(false)
        gate.setEnableCMS(false)
        XCTAssertFalse(gate.showTVBoxTab)
        XCTAssertFalse(gate.enableCMS)

        gate.setShowMangaTab(false)
        XCTAssertFalse(HomeSource.defaultAll.contains(.manga))
        gate.setShowMangaTab(true)
        XCTAssertTrue(HomeSource.defaultAll.contains(.manga))

        gate.setShowMusicTab(false)
        XCTAssertEqual(RootTabView.visibleItems(showTVBox: false, showMusic: gate.showMusicTab, showNovel: false).count, 3)
        XCTAssertFalse(RootTabView.visibleItems(showTVBox: false, showMusic: gate.showMusicTab, showNovel: false).contains { $0.id == RootTabView.musicTabId })
        XCTAssertFalse(RootTabView.visibleItems(showTVBox: false, showMusic: gate.showMusicTab, showNovel: false).contains { $0.id == RootTabView.tvboxTabId })
        gate.setShowMusicTab(true)
        XCTAssertEqual(RootTabView.visibleItems(showTVBox: false, showMusic: gate.showMusicTab, showNovel: false).count, 4)
        XCTAssertTrue(RootTabView.visibleItems(showTVBox: false, showMusic: gate.showMusicTab, showNovel: false).contains { $0.id == RootTabView.musicTabId })
        gate.setShowTVBoxTab(true)
        XCTAssertEqual(RootTabView.visibleItems(showTVBox: true, showMusic: gate.showMusicTab, showNovel: false).count, 5)
        XCTAssertTrue(RootTabView.visibleItems(showTVBox: true, showMusic: gate.showMusicTab, showNovel: false).contains { $0.id == RootTabView.tvboxTabId })

        // Verify direct no-proxy configuration (zero HTTP/HTTPS/SOCKS system proxy).
        let proxyDict = MusicDirectNet.session.configuration.connectionProxyDictionary
        XCTAssertEqual(proxyDict?["HTTPEnable"] as? Int, 0)
        XCTAssertEqual(proxyDict?["HTTPSEnable"] as? Int, 0)
        XCTAssertEqual(proxyDict?["SOCKSEnable"] as? Int, 0)
    }

    @MainActor
    func testBottomTabOrderingLabelsForeignKeysResetAndYMTabGlyphMapping() {
        let gate = SourceGate.shared
        let origOrder = gate.bottomTabOrder
        let origLabels = gate.bottomTabLabels
        defer {
            gate.resetBottomTabs()
            if !origOrder.isEmpty { gate.setBottomTabOrder(origOrder) }
            for (k, v) in origLabels { gate.setBottomTabLabel(v, for: k) }
        }

        // 1. Default glyph mapping (regression check for YMTabGlyph rawValue mismatch).
        let defaults = RootTabView.visibleItems(showMusic: true, showNovel: true, order: [], labels: [:])
        XCTAssertEqual(defaults.map(\.key), ["home", "discover", "music", "novel", "profile"])
        XCTAssertEqual(defaults.map(\.id), [0, 2, RootTabView.musicTabId, RootTabView.novelTabId, RootTabView.profileTabId])
        XCTAssertEqual(defaults.map(\.glyph), [.home, .discover, .music, nil, .profile])

        // 2. Custom ordering + foreign desktop keys ("comic", "telegram") preservation.
        UserDefaults.standard.set(["home", "comic", "discover", "telegram", "profile"], forKey: SourceGate.bottomTabOrderKey)
        gate.reloadFromDefaults()
        XCTAssertEqual(gate.bottomTabOrder, ["home", "comic", "discover", "telegram", "profile"])

        gate.setBottomTabOrder(["discover", "home", "music", "profile"])
        XCTAssertEqual(gate.bottomTabOrder, ["discover", "home", "music", "profile", "comic", "telegram"])

        // 3. Custom labels: trim, cap at 12 chars, empty clears back to default.
        gate.setBottomTabLabel("  追剧中心  ", for: "home")
        gate.setBottomTabLabel("一二三四五六七八九十十一十二", for: "discover")
        gate.setBottomTabLabel("   ", for: "music")
        XCTAssertEqual(gate.bottomTabLabels["home"], "追剧中心")
        XCTAssertEqual(gate.bottomTabLabels["discover"]?.count, SourceGate.bottomTabLabelMaxLength)
        XCTAssertNil(gate.bottomTabLabels["music"])

        let customItems = RootTabView.visibleItems(showMusic: true, showNovel: false)
        XCTAssertEqual(customItems.map(\.key), ["discover", "home", "music", "profile"])
        XCTAssertEqual(customItems[0].glyph, .discover)
        XCTAssertEqual(customItems[1].title, "追剧中心")
        XCTAssertEqual(customItems[1].glyph, .home)
        XCTAssertEqual(customItems[2].title, "音乐")
        XCTAssertEqual(customItems[2].glyph, .music)
        XCTAssertEqual(customItems[3].glyph, .profile)

        // 4. Explicit reset returns [] and {}.
        gate.resetBottomTabs()
        XCTAssertEqual(gate.bottomTabOrder, [])
        XCTAssertEqual(gate.bottomTabLabels, [:])
        let restored = RootTabView.visibleItems(showMusic: true, showNovel: true)
        XCTAssertEqual(restored.map(\.key), ["home", "discover", "music", "novel", "profile"])
        XCTAssertEqual(restored.map(\.title), ["首页", "找剧", "音乐", "小说", "我的"])
    }

    @MainActor
    func testGlobalMiniBarStaysVisibleOnSecondaryPagesAndHidesOnlyInImmersiveSurfaces() {
        let engine = MusicPlayerEngine.shared
        let track = MusicTrack(id: "netease:1973665667", source: .netease, sourceId: "1973665667", title: "海屿你", artist: "马也_Crabbit", album: "海屿你", coverURL: "", durationSec: 210, qualityLabel: "HQ 320k", entitlement: .full)
        engine.play(track: track, openFull: false)
        XCTAssertTrue(engine.shouldShowGlobalMiniBar)

        engine.enterImmersive("video")
        XCTAssertFalse(engine.shouldShowGlobalMiniBar)
        engine.leaveImmersive("video")
        XCTAssertTrue(engine.shouldShowGlobalMiniBar)

        engine.enterImmersive("novelReader")
        XCTAssertFalse(engine.shouldShowGlobalMiniBar)
        engine.leaveImmersive("novelReader")
        XCTAssertTrue(engine.shouldShowGlobalMiniBar)

        engine.dismissMiniBar()
    }

    // MARK: - Live AVPlayer Playback Progress (Zero 0:00 Stall Proof) & Artist/Album/QR APIs

    @MainActor
    func testLiveAudioPlaybackAdvancesPastZeroAndFetchesArtistAlbumAndQR() async throws {
        guard ProcessInfo.processInfo.environment["STV_LIVE_MUSIC"] == "1" else {
            throw XCTSkip("Built-in third-party music sources are stripped; set STV_LIVE_MUSIC=1 with music plugin installed to run live playback test")
        }
        let engine = MusicPlayerEngine.shared
        let track = MusicTrack(
            id: "netease:1973665667",
            source: .netease,
            sourceId: "1973665667",
            title: "海屿你",
            artist: "马也_Crabbit",
            album: "海屿你",
            coverURL: "",
            durationSec: 210,
            qualityLabel: "HQ 320k",
            entitlement: .full,
            artistId: "13288861",
            albumId: "150006421"
        )
        engine.play(track: track, openFull: false)
        var advanced = false
        for _ in 0..<24 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if engine.currentTime > 0.35 {
                advanced = true
                break
            }
        }
        let playedSec = engine.currentTime
        let diag = engine.debugPlaybackState()
        engine.dismissMiniBar()
        XCTAssertTrue(advanced, "Expected real AVPlayer playback to advance past 0.35s, got \(playedSec)s | diag=\(diag)")

        async let qrKey = MusicProviderHub.shared.createNetEaseQRKey()
        async let artist = MusicProviderHub.shared.fetchArtistDetail(ref: MusicArtistRef(name: "孙燕姿", artistId: "9272", source: .netease, coverURL: nil))
        async let album = MusicProviderHub.shared.fetchAlbumDetail(ref: MusicAlbumRef(name: "海屿你", albumId: "150006421", artist: "马也_Crabbit", artistId: "13288861", source: .netease, coverURL: nil))

        let (key, artDetail, albDetail) = await (qrKey, artist, album)
        XCTAssertNotNil(key)
        XCTAssertFalse(artDetail.hotSongs.isEmpty, "Artist detail should return hot songs")
        XCTAssertFalse(artDetail.albums.isEmpty, "Artist detail should return albums")
        XCTAssertFalse(albDetail.tracks.isEmpty, "Album detail should return tracks")
    }

    // MARK: - Search History Tombstone Merge (Deleted Entries Never Resurrect)

    func testSearchHistoryTombstonePreventsResurrectionOnSync() {
        // 1. User deleted "霸总" locally at t=2000; older remote backup still has ["霸总", "穿越"].
        let localMeta = SearchHistoryMeta(added: ["穿越": 1000], deleted: ["霸总": 2000], clearedAt: 0)
        let remoteMeta = SearchHistoryMeta(added: ["霸总": 900, "穿越": 1000], deleted: [:], clearedAt: 0)
        let (merged1, meta1) = LibraryStore.mergeSearchHistory(
            localItems: ["穿越"],
            localMeta: localMeta,
            incomingItems: ["霸总", "穿越"],
            incomingMeta: remoteMeta,
            limit: 10
        )
        XCTAssertEqual(merged1, ["穿越"], "Deleted term must not resurrect from older remote snapshot")
        XCTAssertEqual(meta1.deleted["霸总"], 2000)

        // 2. User clicked 全部删除 locally at t=3000; legacy remote backup (no metadata) still has old items.
        let clearedLocal = SearchHistoryMeta(added: [:], deleted: ["穿越": 3000], clearedAt: 3000)
        let legacyRemote = SearchHistoryMeta()
        let (merged2, _) = LibraryStore.mergeSearchHistory(
            localItems: [],
            localMeta: clearedLocal,
            incomingItems: ["霸总", "穿越", "重生"],
            incomingMeta: legacyRemote,
            limit: 10
        )
        XCTAssertTrue(merged2.isEmpty, "Cleared search history must stay empty against legacy remote backup")

        // 3. Re-searching a previously deleted term later (t=4000 > deletedAt=2000) restores it cleanly.
        let researchedRemote = SearchHistoryMeta(added: ["霸总": 4000], deleted: [:], clearedAt: 0)
        let (merged3, _) = LibraryStore.mergeSearchHistory(
            localItems: [],
            localMeta: clearedLocal,
            incomingItems: ["霸总"],
            incomingMeta: researchedRemote,
            limit: 10
        )
        XCTAssertEqual(merged3, ["霸总"])

        // 4. Fresh install restoring a legacy backup (no timestamps) preserves items.
        let (merged4, _) = LibraryStore.mergeSearchHistory(
            localItems: [],
            localMeta: SearchHistoryMeta(),
            incomingItems: ["古装", "悬疑"],
            incomingMeta: SearchHistoryMeta(),
            limit: 10
        )
        XCTAssertEqual(merged4, ["古装", "悬疑"])
    }

    @MainActor
    func testHomeSourceFoldingPreservesNonEmptyHomeAndReversibility() {
        let gate = SourceGate.shared
        let prevHidden = gate.homeHidden
        let prevNovel = gate.showNovelTab
        defer {
            gate.clearHomeHidden()
            if !prevHidden.isEmpty { gate.setHomeHiddenBatch(Array(prevHidden), hidden: true) }
            gate.setShowNovelTab(prevNovel)
        }
        gate.clearHomeHidden()
        gate.setShowNovelTab(true)

        // Built-in third-party video tabs are removed; Home still exposes built-in tools like 小说.
        XCTAssertFalse(HomeSource.allManageable.contains(.hongguo))
        XCTAssertFalse(HomeSource.allManageable.contains(.ai))
        XCTAssertTrue(HomeSource.all.contains(.novel))

        // Folding 小说 removes it from Home top bar while keeping it manageable and reversible.
        gate.setHomeHidden("builtin:novel", hidden: true)
        XCTAssertTrue(gate.isHiddenOnHome("builtin:novel"))
        XCTAssertFalse(HomeSource.all.contains(.novel))
        XCTAssertTrue(HomeSource.allManageable.contains(.novel))

        // Restoring brings it right back.
        gate.setHomeHidden("builtin:novel", hidden: false)
        XCTAssertTrue(HomeSource.all.contains(.novel))
    }

    @MainActor
    func testRemoveFromQueueAdjustsIndexAndAdvancesCleanly() {
        let engine = MusicPlayerEngine.shared
        let t1 = MusicTrack(id: "q-1", source: .netease, sourceId: "1", title: "第一首", artist: "A", album: "", coverURL: "", durationSec: 180, qualityLabel: "HQ", entitlement: .full)
        let t2 = MusicTrack(id: "q-2", source: .netease, sourceId: "2", title: "第二首", artist: "B", album: "", coverURL: "", durationSec: 200, qualityLabel: "HQ", entitlement: .full)
        let t3 = MusicTrack(id: "q-3", source: .netease, sourceId: "3", title: "第三首", artist: "C", album: "", coverURL: "", durationSec: 220, qualityLabel: "HQ", entitlement: .full)

        engine.play(track: t2, in: [t1, t2, t3], openFull: false)
        if engine.isPlaying { engine.togglePlayPause() }
        XCTAssertEqual(engine.queue.map(\.id), ["q-1", "q-2", "q-3"])
        XCTAssertEqual(engine.currentIndex, 1)

        // Removing an item BEFORE currentIndex decrements currentIndex without disturbing currentTrack.
        engine.removeFromQueue(trackId: "q-1")
        XCTAssertEqual(engine.queue.map(\.id), ["q-2", "q-3"])
        XCTAssertEqual(engine.currentIndex, 0)
        XCTAssertEqual(engine.currentTrack?.id, "q-2")

        // Removing the currently active item shifts cleanly to the next item.
        engine.removeFromQueue(trackId: "q-2")
        XCTAssertEqual(engine.queue.map(\.id), ["q-3"])
        XCTAssertEqual(engine.currentIndex, 0)
        XCTAssertEqual(engine.currentTrack?.id, "q-3")

        // Removing the last remaining track clears queue and dismisses mini bar cleanly.
        engine.removeFromQueue(trackId: "q-3")
        XCTAssertTrue(engine.queue.isEmpty)
        XCTAssertNil(engine.currentTrack)
        XCTAssertTrue(engine.miniBarDismissed)
    }

    // MARK: - Anti-H5 Desktop WebView Guard & Native Phone / Kugou QR Auth

    func testMusicWebLoginGuardBlocksAppSchemesAndAllowsDesktopAuth() {
        let blocked = [
            "orpheus://login",
            "qqmusic://qq.com/ui/openUrl",
            "kugou://start.weixin",
            "weixin://dl/business/",
            "mqqapi://forward/url",
            "wtloginmqq://ptlogin/qlogin",
            "intent://music.163.com#Intent;scheme=orpheus;end",
            "itms-apps://itunes.apple.com/app/id590338362",
            "https://music.163.com/m/applink?param=abc",
            "https://a.app.qq.com/o/simple.jsp?pkgname=com.tencent.qqmusic",
            "https://y.qq.com/m/down/index.html",
            "https://durl.kugou.com/download",
            "https://m.kugou.com/",
            "douyin://luna/open",
            "snssdk1128://aweme",
            "qishui://open",
            "luna://open",
            "https://lf-luna.douyin.com/download"
        ]
        for raw in blocked {
            let url = URL(string: raw)!
            XCTAssertTrue(MusicWebLoginGuard.shouldBlock(url: url), "Should block app jump / H5 redirect URL: \(raw)")
        }

        let allowed = [
            "https://music.163.com/#/login",
            "https://y.qq.com/",
            "https://xui.ptlogin2.qq.com/cgi-bin/xlogin?appid=716027609",
            "https://graph.qq.com/oauth2.0/authorize",
            "https://open.weixin.qq.com/connect/qrconnect",
            "https://www.kugou.com/",
            "https://login-user.kugou.com/v2/qrcode",
            "https://music.douyin.com/",
            "about:blank"
        ]
        for raw in allowed {
            let url = URL(string: raw)!
            XCTAssertFalse(MusicWebLoginGuard.shouldBlock(url: url), "Should allow legitimate desktop auth URL: \(raw)")
        }

        XCTAssertFalse(MusicWebLoginGuard.desktopUserAgent.contains("iPhone"))
        XCTAssertFalse(MusicWebLoginGuard.desktopUserAgent.contains("Mobile"))
        XCTAssertFalse(MusicWebLoginGuard.desktopLoginURL(for: .netease).absoluteString.contains("/m/"))
        XCTAssertFalse(MusicWebLoginGuard.desktopLoginURL(for: .kugou).absoluteString.contains("m.kugou.com"))
        XCTAssertEqual(MusicWebLoginGuard.desktopLoginURL(for: .qishui).host, "music.douyin.com")
        XCTAssertTrue(MusicWebLoginGuard.matchesLoggedInCookies(["sessionid": "abc123"], for: .qishui))
        XCTAssertFalse(MusicWebLoginGuard.matchesLoggedInCookies(["foo": "bar"], for: .qishui))
    }

    func testNetEasePhoneNormalizationEAPIEncryptionAndCookieMatching() {
        let n1 = MusicProviderHub.normalizePhone("+86 138-0013-8000", countryCode: "+86")
        XCTAssertEqual(n1.phone, "13800138000")
        XCTAssertEqual(n1.ctcode, "86")

        let n2 = MusicProviderHub.normalizePhone("13912345678", countryCode: "")
        XCTAssertEqual(n2.phone, "13912345678")
        XCTAssertEqual(n2.ctcode, "86")

        let enc = MusicProviderHub.eapiEncrypt(apiPath: "/api/login/cellphone", payload: ["phone": "13800138000", "countrycode": "86"])
        XCTAssertNotNil(enc)
        XCTAssertTrue((enc?.count ?? 0) >= 32 && (enc?.count ?? 1) % 32 == 0, "AES-128-ECB hex output must be 16-byte block aligned")

        XCTAssertTrue(MusicWebLoginGuard.matchesLoggedInCookies(["MUSIC_U": "abc"], for: .netease))
        XCTAssertFalse(MusicWebLoginGuard.matchesLoggedInCookies(["NMTID": "abc"], for: .netease))
        XCTAssertTrue(MusicWebLoginGuard.matchesLoggedInCookies(["qm_keyst": "Q_H_L_123"], for: .qq))
        XCTAssertTrue(MusicWebLoginGuard.matchesLoggedInCookies(["uin": "o123", "skey": "@xyz"], for: .qq))
        XCTAssertFalse(MusicWebLoginGuard.matchesLoggedInCookies(["uin": "o123"], for: .qq))
        XCTAssertTrue(MusicWebLoginGuard.matchesLoggedInCookies(["KugooID": "12345"], for: .kugou))
    }

    func testLiveKugouQRCreateAndNetEaseEAPIDirectWithoutProxy() async {
        let kg = await MusicProviderHub.shared.createKugouQR()
        XCTAssertNotNil(kg, "Kugou serverless QR should succeed directly without proxy")
        XCTAssertFalse(kg?.key.isEmpty ?? true)
        XCTAssertNotNil(kg?.imageData)

        // Verify NetEase EAPI login rejects dummy invalid captcha cleanly (business error 503, NOT network failure or -460)
        let neRes = await MusicProviderHub.shared.loginNetEaseByPhone(phone: "10000000000", countryCode: "86", captcha: "0000")
        switch neRes {
        case .failed(let msg):
            XCTAssertFalse(msg.isEmpty)
        case .requiresWebOrQR(let msg):
            XCTAssertFalse(msg.isEmpty)
        case .authorized:
            XCTFail("Dummy invalid phone/captcha must never authorize")
        }
    }

    func testQQMusicSigningAndLiveQRAndSMSDirectWithoutProxy() async {
        // 1. Verify hash33 handles long 128-char qrsig without overflow and matches 31-bit mask.
        let longSig = String(repeating: "a67a2d9f", count: 16)
        let h = MusicProviderHub.qqHash33(longSig)
        XCTAssertTrue(h >= 0 && h <= 0x7fff_ffff)
        let gtk = MusicProviderHub.qqHash33("Q_H_L_5test", seed: 5381)
        XCTAssertTrue(gtk >= 0 && gtk <= 0x7fff_ffff)

        // 2. Verify zzc_sign format.
        let sig = MusicProviderHub.qqZZCSign("{\"comm\":{\"ct\":\"11\"}}")
        XCTAssertTrue(sig.hasPrefix("zzc"))
        XCTAssertFalse(sig.contains("/"))
        XCTAssertFalse(sig.contains("+"))
        XCTAssertFalse(sig.contains("="))

        // 3. Verify QQ cookie parser.
        let parsed = MusicProviderHub.parseQQCookie("uin=123456; qm_keyst=W_X_token999")
        XCTAssertEqual(parsed.uin, "123456")
        XCTAssertEqual(parsed.musickey, "W_X_token999")
        XCTAssertEqual(parsed.loginType, 1)

        // 4. Live direct no-proxy QQ QR + WeChat QR + QQ SMS validation check (dummy phone, zero real SMS sent).
        async let qqQR = MusicProviderHub.shared.createQQQR(kind: .qq)
        async let wxQR = MusicProviderHub.shared.createQQQR(kind: .wechat)
        async let smsRes = MusicProviderHub.shared.sendQQSMSCode(phone: "10000000000", countryCode: "86")
        let (qq, wx, sms) = await (qqQR, wxQR, smsRes)
        XCTAssertNotNil(qq, "QQ QR should succeed directly without proxy")
        XCTAssertFalse(qq?.imageData.isEmpty ?? true)
        XCTAssertNotNil(wx, "WeChat QR for QQ Music should succeed directly without proxy")
        XCTAssertFalse(wx?.imageData.isEmpty ?? true)
        switch sms {
        case .failed(let msg):
            XCTAssertFalse(msg.isEmpty)
        case .captchaRequired:
            break
        case .sent:
            XCTFail("Dummy invalid phone 10000000000 must not send real SMS")
        }
    }

    func testKugouCryptoNetEaseAnonQQQimeiAndQishuiDirectWithoutProxy() async {
        // 1. Kugou AES-256-CBC round-trip + Raw Textbook RSA-1024 crypto checks
        let enc = MusicProviderHub.kugouAesEncrypt(["mobile": "13800138000", "code": "000000"])
        XCTAssertNotNil(enc)
        XCTAssertFalse(enc?.hex.isEmpty ?? true)
        XCTAssertEqual(enc?.tempKey.count, 16)
        if let enc {
            let dec = MusicProviderHub.kugouAesDecrypt(hex: enc.hex, tempKey: enc.tempKey)
            XCTAssertEqual(dec?["mobile"] as? String, "13800138000")
            XCTAssertEqual(dec?["code"] as? String, "000000")
        }
        let rsaHex = MusicProviderHub.kugouRawRSAEncryptHex(Data("{\"p2\":\"test\"}".utf8))
        XCTAssertNotNil(rsaHex)
        XCTAssertEqual(rsaHex?.count, 256, "Raw textbook RSA-1024 output must be 128 bytes (256 hex chars)")

        // 2. Live direct no-proxy checks across third-party platforms (opt-in only; pure shell has zero built-in platforms)
        guard ProcessInfo.processInfo.environment["STV_LIVE_MUSIC"] == "1" else { return }
        async let kgPhone = MusicProviderHub.shared.loginKugouByPhone(phone: "13800138000", countryCode: "86", code: "000000")
        async let kgWX = MusicProviderHub.shared.createKugouWeChatQR()
        async let neAnon = MusicProviderHub.shared.ensureNetEaseAnonCookie()
        async let qqQimei = MusicProviderHub.shared.ensureQQQimei()
        async let qsCharts = MusicProviderHub.shared.fetchQishuiCharts()
        async let qsQR = MusicProviderHub.shared.createQishuiQR()
        let (kgPhoneRes, kgWXRes, neAnonRes, qqQimeiRes, qsChartsRes, qsQRRes) = await (kgPhone, kgWX, neAnon, qqQimei, qsCharts, qsQR)

        switch kgPhoneRes {
        case .failed(let msg):
            XCTAssertFalse(msg.isEmpty)
        case .requiresWebOrQR(let msg):
            XCTAssertFalse(msg.isEmpty)
        case .authorized:
            XCTFail("Dummy Kugou SMS code 000000 must not authorize")
        }
        XCTAssertNotNil(kgWXRes, "Kugou WeChat QR should succeed directly without proxy")
        XCTAssertFalse(kgWXRes?.uuid.isEmpty ?? true)
        XCTAssertNotNil(neAnonRes, "NetEase anonymous visitor cookie should succeed directly")
        XCTAssertTrue(neAnonRes?.contains("MUSIC_A=") ?? false)
        XCTAssertFalse(qqQimeiRes.isEmpty, "QQ Music QIMEI36 fingerprint should succeed directly")
        XCTAssertGreaterThanOrEqual(qqQimeiRes.count, 16)

        XCTAssertFalse(qsChartsRes.isEmpty, "Qishui discover charts should return playlists directly without login")
        let firstTrack = qsChartsRes.first?.tracks.first
        XCTAssertNotNil(firstTrack, "Qishui chart should contain tracks")
        XCTAssertTrue(firstTrack?.coverURL.contains("~c5_500x500.jpeg") ?? false, "Qishui cover URL must include image resize suffix")
        if let tid = firstTrack?.sourceId {
            let resolved = await MusicProviderHub.shared.resolveQishuiStream(trackId: tid, cookie: nil)
            XCTAssertNotNil(resolved, "Qishui SEO direct playback should resolve a stream URL without login")
            XCTAssertEqual(resolved?.url.scheme, "https")
        }
        XCTAssertNotNil(qsQRRes, "Qishui QR should succeed directly without proxy")
        XCTAssertFalse(qsQRRes?.token.isEmpty ?? true)
        XCTAssertNil(qsQRRes?.imageData, "Qishui QR must render scan_login URL locally instead of Passport's 404 sdk-next PNG")
        XCTAssertTrue(qsQRRes?.qrText.hasPrefix("https://bff-pc.qishui.com/light/invoke/scan_login?token=") ?? false, "Qishui QR text must point to light/invoke/scan_login")
        if let qsQRRes {
            let qsPoll = await MusicProviderHub.shared.pollQishuiQR(session: qsQRRes)
            if case .waiting = qsPoll {
                // Fresh QR must poll as .waiting
            } else {
                XCTFail("Expected fresh Qishui QR poll to return .waiting, got \(qsPoll)")
            }
        }

        // 3. NetEase PC EAPI QR session must include chainId tied to its random deviceId and poll 801 waiting
        let neQR = await MusicProviderHub.shared.createNetEaseQRSession()
        XCTAssertNotNil(neQR, "NetEase PC EAPI QR session should succeed directly")
        if let neQR {
            XCTAssertEqual(neQR.deviceId.count, 32)
            XCTAssertTrue(neQR.url.contains("codekey=\(neQR.key)"))
            XCTAssertTrue(neQR.url.contains("chainId=v1_\(neQR.deviceId)_pc_login_"), "NetEase QR URL must include PC chainId to prevent 8821 refusal")
            let poll = await MusicProviderHub.shared.pollNetEaseQR(session: neQR)
            if case .waiting = poll {
                // 801 waiting as expected
            } else {
                XCTFail("Expected fresh NetEase PC EAPI QR poll to return .waiting (801), got \(poll)")
            }
        }
    }

    func testMusicAudioQualitySettingsBackwardsCompatibility() throws {
        // Legacy saved JSON without preferredQuality must decode cleanly and default to .hires
        let legacyJSON = #"{"lrclibEnabled":true,"musicBrainzEnabled":true,"wifiOnlyCache":false,"maxCacheMB":1024,"autoFallback":true}"#
        let decoded = try JSONDecoder().decode(MusicStore.Settings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.preferredQuality, .hires)
        XCTAssertEqual(decoded.maxCacheMB, 1024)

        var updated = decoded
        updated.preferredQuality = .lossless
        let roundTrip = try JSONDecoder().decode(MusicStore.Settings.self, from: JSONEncoder().encode(updated))
        XCTAssertEqual(roundTrip.preferredQuality, .lossless)
    }

    func testCachedFlacNeverReportsPreviewEntitlementAndDerivesLosslessLabel() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("test_cached_287398.flac")
        try Data(repeating: 0x42, count: 64_000).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let vipCatalogTrack = MusicTrack(
            id: "netease:287398",
            source: .netease,
            sourceId: "287398",
            title: "我不难过",
            artist: "孙燕姿",
            album: "未完成",
            coverURL: "",
            durationSec: 320,
            qualityLabel: "320k / 自动换源",
            entitlement: .preview
        )
        let resolved = await MusicProviderHub.shared.resolveStream(
            for: vipCatalogTrack,
            cachedFile: tmp,
            cookies: [.netease: "MUSIC_U=dummy"],
            enabledSources: [.netease],
            nasConfigs: [],
            autoFallback: true,
            preferredQuality: .hires
        )
        XCTAssertNotNil(resolved)
        XCTAssertEqual(resolved?.entitlement, .full, "Cached full FLAC must never inherit stale catalog .preview entitlement")
        XCTAssertTrue(resolved?.qualityLabel.contains("FLAC 无损") ?? false, "Cached .flac must show FLAC 无损 label, got \(resolved?.qualityLabel ?? "nil")")
    }

    func testDailyRecommendationsDifferFromHotChart() async {
        async let hotCharts = MusicProviderHub.shared.fetchCharts(for: .netease, forceRefresh: false)
        async let daily = MusicProviderHub.shared.fetchDailyRecommendations(cookies: [:], enabledSources: [.netease, .qq, .kugou, .qishui], forceRefresh: true)
        let (charts, dailyRes) = await (hotCharts, daily)
        if PluginStore.musicPlugins().isEmpty {
            XCTAssertTrue(charts.isEmpty, "Pure shell with 0 music plugins must not leak built-in charts")
            XCTAssertTrue(dailyRes.tracks.isEmpty, "Pure shell with 0 music plugins must not leak built-in daily recommendations")
            return
        }
        guard ProcessInfo.processInfo.environment["STV_LIVE_MUSIC"] == "1" else { return }
        XCTAssertGreaterThanOrEqual(dailyRes.tracks.count, 10, "Daily recommendations should return a rich mix of tracks")
        if let hot = charts.first(where: { $0.id == "ne-3778678" || $0.name.contains("热歌") }) {
            let hotTop10 = hot.tracks.prefix(10).map(\.id)
            let dailyTop10 = dailyRes.tracks.prefix(10).map(\.id)
            XCTAssertNotEqual(dailyTop10, hotTop10, "Daily recommendations must not simply copy the Hot Chart")
        }
    }

    func testQishuiKRCAndQQEntitiesAndMultiPlatformNativeLyricsDirectWithoutProxy() async {
        // 1. Qishui / Douyin KRC word-timed syntax `[startMs,durMs]<wStart,wDur,0>word` must parse cleanly
        let krcSample = """
        [16580,15260]<0,1920,0>You <1920,750,0>ain&apos;t <2670,650,0>been <3320,4210,0>blue
        [31840,8540]<0,2180,0>You <2180,1750,0>ain&apos;t <3930,410,0>been <4340,3400,0>blue &amp; gold
        """
        let parsedKRC = MusicLyricsParser.parse(lrc: krcSample)
        XCTAssertEqual(parsedKRC.count, 2)
        XCTAssertEqual(parsedKRC[0].timeSec, 16.58, accuracy: 0.01)
        XCTAssertEqual(parsedKRC[0].text, "You ain't been blue")
        XCTAssertEqual(parsedKRC[1].timeSec, 31.84, accuracy: 0.01)
        XCTAssertEqual(parsedKRC[1].text, "You ain't been blue & gold")

        // Pure shell check: zero built-in music sources when no music plugins are installed
        if PluginStore.musicPlugins().isEmpty {
            let emptyKg = await MusicProviderHub.shared.fetchCharts(for: .kugou, forceRefresh: false)
            let emptyQs = await MusicProviderHub.shared.fetchCharts(for: .qishui, forceRefresh: false)
            XCTAssertTrue(emptyKg.isEmpty, "Pure shell must not return built-in Kugou charts")
            XCTAssertTrue(emptyQs.isEmpty, "Pure shell must not return built-in Qishui charts")
            return
        }
        guard ProcessInfo.processInfo.environment["STV_LIVE_MUSIC"] == "1" else { return }

        // 2. Live direct no-proxy synced lyrics across QQ Music, Kugou, and Qishui
        let qqTrack = MusicTrack(id: "qq:0039MnYb0qxYhV", source: .qq, sourceId: "0039MnYb0qxYhV", title: "晴天", artist: "周杰伦", album: "叶惠美", coverURL: "", durationSec: 269, qualityLabel: "HQ", entitlement: .full)
        async let qqLyrics = MusicProviderHub.shared.fetchLyrics(for: qqTrack, lrclibEnabled: false)
        async let kgCharts = MusicProviderHub.shared.fetchCharts(for: .kugou, forceRefresh: false)
        async let qsCharts = MusicProviderHub.shared.fetchCharts(for: .qishui, forceRefresh: false)
        let (qqLrc, kgList, qsList) = await (qqLyrics, kgCharts, qsCharts)
        XCTAssertGreaterThan(qqLrc.count, 10, "QQ Music native synced lyrics must return parsed LRC lines")

        if let kgTrack = kgList.first?.tracks.first {
            let kgLrc = await MusicProviderHub.shared.fetchLyrics(for: kgTrack, lrclibEnabled: false)
            XCTAssertGreaterThan(kgLrc.count, 5, "Kugou native synced lyrics must return parsed LRC lines for chart track \(kgTrack.title)")
        } else {
            XCTFail("Expected Kugou chart to contain tracks")
        }

        let qsVocalTrack = MusicTrack(id: "qishui:6826684108123408385", source: .qishui, sourceId: "6826684108123408385", title: "Mood Indigo", artist: "Nina Simone", album: "", coverURL: "", durationSec: 240, qualityLabel: "汽水直连", entitlement: .full)
        let qsLrc = await MusicProviderHub.shared.fetchLyrics(for: qsVocalTrack, lrclibEnabled: false)
        XCTAssertGreaterThan(qsLrc.count, 3, "Qishui KRC synced lyrics must parse into MusicLyricLines for \(qsVocalTrack.title)")
        XCTAssertFalse(qsList.isEmpty, "Expected Qishui chart to contain playlists")
    }

    func testRecommendedPlaylistsRemoteDetailAndCloudPlaylistCodableDirectWithoutProxy() async throws {
        // 1. Legacy saved local MusicPlaylist JSON without new cloud fields must decode cleanly
        let legacyPlJSON = #"{"id":"local-1","name":"我的收藏","subtitle":"1 首","createdAt":0,"tracks":[]}"#
        let decoded = try JSONDecoder().decode(MusicPlaylist.self, from: Data(legacyPlJSON.utf8))
        XCTAssertEqual(decoded.id, "local-1")
        XCTAssertFalse(decoded.isCloud)

        // Pure shell check: zero built-in playlists or charts when no music plugins are installed
        if PluginStore.musicPlugins().isEmpty {
            let emptyRec = await MusicProviderHub.shared.fetchRecommendedPlaylists(cookies: [:], enabledSources: [.netease, .qq, .qishui], forceRefresh: true)
            let emptyCharts = await MusicProviderHub.shared.fetchCharts(for: nil, enabledSources: [.netease], forceRefresh: false)
            XCTAssertTrue(emptyRec.playlists.isEmpty, "Pure shell with 0 music plugins must not leak built-in recommended playlists")
            XCTAssertTrue(emptyCharts.isEmpty, "Pure shell with 0 music plugins must not leak built-in charts")
            return
        }
        guard ProcessInfo.processInfo.environment["STV_LIVE_MUSIC"] == "1" else { return }

        // 2. Live direct zero-proxy recommended playlists across NetEase, QQ, Qishui
        let rec = await MusicProviderHub.shared.fetchRecommendedPlaylists(cookies: [:], enabledSources: [.netease, .qq, .qishui], forceRefresh: true)
        XCTAssertGreaterThanOrEqual(rec.playlists.count, 4, "Discover recommended playlists must return multi-source curated playlists")

        // 3. Live direct zero-proxy remote playlist detail on NetEase (must hydrate >10 tracks via trackIds + v3/song/detail) & QQ (musicu.fcg)
        if let nePl = rec.playlists.first(where: { $0.source == .netease && ($0.trackCountHint ?? 0) > 10 }), let rid = nePl.remoteId {
            let neTracks = await MusicProviderHub.shared.fetchRemotePlaylistTracks(source: .netease, remoteId: rid, cookie: nil)
            XCTAssertGreaterThan(neTracks.count, 10, "NetEase playlist detail must fetch full tracks via v3/song/detail, not truncate at 10")
        }
        if let qqPl = rec.playlists.first(where: { $0.source == .qq }), let rid = qqPl.remoteId {
            let qqTracks = await MusicProviderHub.shared.fetchRemotePlaylistTracks(source: .qq, remoteId: rid, cookie: nil)
            XCTAssertGreaterThan(qqTracks.count, 5, "QQ playlist detail via musicu.fcg uniform_get_Dissinfo must return tracks")
        }

        // 4. Disabled sources must NEVER leak into charts when caller restricts enabledSources
        let onlyNE = await MusicProviderHub.shared.fetchCharts(for: nil, enabledSources: [.netease], forceRefresh: false)
        XCTAssertFalse(onlyNE.isEmpty)
        XCTAssertTrue(onlyNE.allSatisfy { $0.source == .netease }, "Charts must strictly filter out disabled sources")
        let disabledQQ = await MusicProviderHub.shared.fetchCharts(for: .qq, enabledSources: [.netease], forceRefresh: false)
        XCTAssertTrue(disabledQQ.isEmpty, "Explicitly requesting a disabled source chart must return empty")
    }

    // MARK: - LX Music (洛雪自定义音源 .js) QuickJS Sandbox & Protocol Tests

    func testLXMusicSourceScriptProbeCryptoAndDispatch() async throws {
        // 1. Private/loopback SSRF guard
        for blocked in ["localhost", "127.0.0.1", "10.0.0.5", "192.168.1.20", "172.16.0.1", "172.31.255.1", "::1", "mybox.local", ""] {
            XCTAssertTrue(LXMusicRuntime.isBlockedHost(blocked), "Should block host: \(blocked)")
        }
        for allowed in ["music.example.com", "172.32.0.1", "8.8.8.8"] {
            XCTAssertFalse(LXMusicRuntime.isBlockedHost(allowed), "Should allow host: \(allowed)")
        }

        // 2. Standard LX Music v2 script exercising lx.on / lx.send / lx.utils.{buffer,crypto,zlib}
        let sampleScript = """
        /**
         * @name 测试洛雪源
         * @description 本地单测验证 LX Music v2 协议
         * @version 2.1.0
         * @author iDuanJuTest
         * @homepage https://example.com/lx
         */
        const { EVENT_NAMES, on, send, utils } = globalThis.lx;
        // Exercise browser-bundled obfuscator globals + self-script integrity check (like Sixyin v1.0.7)
        if (typeof window !== 'object' || !document.getElementsByTagName('script')[0].innerText.includes('@name 测试洛雪源')) {
            throw new Error('missing browser/script shim');
        }
        localStorage.setItem('lx_k', 'v1');
        const u = new URL('https://cdn.example.com/path?a=1');
        if (u.searchParams.get('a') !== '1' || localStorage.getItem('lx_k') !== 'v1') {
            throw new Error('url/storage shim mismatch');
        }
        setInterval(() => {}, 4000);
        on(EVENT_NAMES.request, async ({ source, action, info }) => {
            if (action === 'musicUrl') {
                if (info.type === 'flac24bit') throw new Error('tier unavailable');
                const sig = utils.crypto.md5(source + ':' + info.musicInfo.songmid + ':' + info.type);
                const key = utils.buffer.from('0123456789abcdef', 'utf8');
                const iv = utils.buffer.from('abcdef0123456789', 'utf8');
                const enc = utils.crypto.aesEncrypt(utils.buffer.from('ok', 'utf8'), 'aes-128-cbc', key, iv);
                const dec = utils.buffer.bufToString(utils.crypto.aesDecrypt(enc, 'aes-128-cbc', key, iv), 'utf8');
                const z = await utils.zlib.deflate(utils.buffer.from('hello-lx', 'utf8'));
                const unzip = utils.buffer.bufToString(await utils.zlib.inflate(z), 'utf8');
                const zSync = utils.zlib.deflateSync(utils.buffer.from('sync-ok', 'utf8'));
                const unzipSync = utils.buffer.bufToString(utils.zlib.inflateSync(zSync), 'utf8');
                return 'https://cdn.example.com/' + source + '/' + info.musicInfo.songmid + '/' + info.type + '.flac?sig=' + sig + '&dec=' + dec + '&z=' + unzip + '&zs=' + unzipSync;
            }
            if (action === 'lyric') {
                return Promise.resolve({
                    lyric: '[00:01.00]第一句测试歌词\\n[00:05.50]第二句测试歌词',
                    tlyric: '[00:01.00]First translated line'
                });
            }
            return Promise.reject(new Error('unsupported action'));
        });
        send(EVENT_NAMES.inited, {
            status: true,
            openDevTools: false,
            sources: {
                wy: { name: '网易云', type: 'music', actions: ['musicUrl', 'lyric'], qualitys: ['128k', '320k', 'flac', 'flac24bit'] },
                tx: { name: 'QQ音乐', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k'] }
            }
        });
        """

        let meta = LXScriptHeaderMeta.parse(from: sampleScript)
        XCTAssertEqual(meta.name, "测试洛雪源")
        XCTAssertEqual(meta.version, "2.1.0")
        XCTAssertEqual(meta.author, "iDuanJuTest")

        let declared = try await LXMusicRuntime.probe(script: sampleScript, meta: meta)
        XCTAssertEqual(declared["wy"]?.qualitys, ["128k", "320k", "flac", "flac24bit"])
        XCTAssertEqual(declared["tx"]?.actions, ["musicUrl"])

        let cfg = LXMusicSourceConfig(
            id: "test-lx-1",
            name: meta.name,
            description: meta.description,
            version: meta.version,
            author: meta.author,
            homepage: meta.homepage,
            sourceURL: nil,
            script: sampleScript,
            enabled: true,
            sources: declared,
            addedAt: Date(),
            lastError: nil
        )
        let track = MusicTrack(
            id: "ne:123456",
            source: .netease,
            sourceId: "123456",
            title: "测试曲目",
            artist: "测试歌手",
            album: "测试专辑",
            coverURL: "",
            durationSec: 200,
            qualityLabel: "试听",
            entitlement: .preview
        )

        // Requesting .hires tries flac24bit (throws) -> seamlessly falls back to flac in the SAME QuickJS VM!
        let resolved = await LXMusicRuntime.resolveAudio(for: track, preferredQuality: .hires, sources: [cfg])
        XCTAssertNotNil(resolved, "LXMusicRuntime must resolve musicUrl via QuickJS")
        XCTAssertEqual(resolved?.entitlement, .full)
        XCTAssertTrue(resolved?.url.absoluteString.contains("https://cdn.example.com/wy/123456/flac.flac") == true)
        XCTAssertTrue(resolved?.url.absoluteString.contains("&dec=ok&z=hello-lx&zs=sync-ok") == true, "Crypto AES + zlib round-trip must succeed, got: \(resolved?.url.absoluteString ?? "nil")")
        XCTAssertEqual(resolved?.qualityLabel, "FLAC 无损 · 测试洛雪源")

        let lyrics = await LXMusicRuntime.resolveLyrics(for: track, sources: [cfg])
        XCTAssertEqual(lyrics.count, 2)
        XCTAssertEqual(lyrics[0].text, "第一句测试歌词")
        XCTAssertEqual(lyrics[0].translation, "First translated line")

        // 3. Invalid script without LX protocol must fail probe cleanly
        do {
            _ = try await LXMusicRuntime.probe(script: "const x = 1 + 1;", meta: LXScriptHeaderMeta.parse(from: ""))
            XCTFail("Expected invalid non-LX script to throw")
        } catch {
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
    }

    // MARK: - Novel Book-Source Bulk Management (3,000+ Sources O(N) Performance)

    @MainActor
    func testLegadoSourceStoreBulk3000ImportAndBatchManagement() throws {
        let store = LegadoSourceStore.shared
        let backup = store.sources
        defer {
            store.removeAll()
            if !backup.isEmpty { store.add(backup) }
        }

        store.removeAll()
        let start = CFAbsoluteTimeGetCurrent()
        let count = 3000
        var jsonParts: [String] = []
        jsonParts.reserveCapacity(count)
        for i in 0..<count {
            let group = i % 3 == 0 ? "精选" : (i % 3 == 1 ? "玄幻" : "都市")
            jsonParts.append(#"{"bookSourceUrl":"https://bulk-test-\#(i).example.com","bookSourceName":"测试书源 \#(i)","bookSourceGroup":"\#(group)","bookSourceType":0,"enabled":true,"searchUrl":"/s?q={{key}}"}"#)
        }
        let payload = "[\(jsonParts.joined(separator: ","))]"
        let parsed = try LegadoSourceStore.parse(Data(payload.utf8))
        XCTAssertEqual(parsed.count, count)

        let res = store.add(parsed)
        XCTAssertEqual(res.added, count)
        XCTAssertEqual(store.sources.count, count)

        // Batch disable first 1,500 atomically
        let firstHalf = Set(store.sources.prefix(1500).map(\.id))
        store.setEnabledBatch(firstHalf, false)
        XCTAssertEqual(store.sources.filter { !$0.isOn }.count, 1500)
        XCTAssertEqual(store.sources.filter { $0.isOn }.count, 1500)

        // Batch delete 750 atomically
        let quarter = Set(store.sources.prefix(750).map(\.id))
        store.remove(quarter)
        XCTAssertEqual(store.sources.count, 2250)

        // Clear all atomically
        store.removeAll()
        XCTAssertTrue(store.sources.isEmpty)

        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertLessThan(elapsed, 4.0, "Bulk 3,000-source parse + import + batch disable + delete + clear must finish quickly (took \(elapsed)s)")
    }

    // MARK: - Qishui Accurate Preview Detection, Real Bitrate Selection & Per-Platform Quality + Yimeng EQ DSP

    func testQishuiPreviewDetectionAndRealBitrateSelection() async {
        let previewVM: [String: Any] = [
            "video_id": "v_preview_123",
            "video_duration": 30.001,
            "video_list": [
                ["main_url": "https://cdn.example.com/med.m4a", "video_meta": ["quality": "medium", "vtype": "m4a", "codec_type": "aac", "real_bitrate": 65940, "audio_sample_rate": "44100"]],
                ["main_url": "https://cdn.example.com/high.m4a", "video_meta": ["quality": "highest", "vtype": "m4a", "codec_type": "aac", "real_bitrate": 258021, "audio_sample_rate": "44100"]],
                ["main_url": "https://cdn.example.com/mid.m4a", "video_meta": ["quality": "higher", "vtype": "m4a", "codec_type": "aac", "real_bitrate": 129937, "audio_sample_rate": "44100"]]
            ]
        ]

        let highPicked = MusicProviderHub.parseQishuiVideoModel(previewVM, previewVid: "v_preview_123", fullDurationSec: 199.7, preferredQuality: .hires)
        XCTAssertNotNil(highPicked)
        XCTAssertTrue(highPicked?.isPreview == true, "Matching previewVid + 30s stream on 199s song must be flagged as preview")
        XCTAssertEqual(highPicked?.url, "https://cdn.example.com/high.m4a", "Must pick highest bitrate instead of v[0] medium 64k")
        XCTAssertTrue(highPicked?.qualityLabel.contains("258k") == true && highPicked?.qualityLabel.contains("30s试听") == true, "Got: \(highPicked?.qualityLabel ?? "nil")")

        let stdPicked = MusicProviderHub.parseQishuiVideoModel(previewVM, previewVid: "v_preview_123", fullDurationSec: 199.7, preferredQuality: .standard)
        XCTAssertEqual(stdPicked?.url, "https://cdn.example.com/mid.m4a", "Standard quality should pick higher 128k tier")
        XCTAssertTrue(stdPicked?.isPreview == true)

        let fullVM: [String: Any] = [
            "video_id": "v_full_999",
            "video_duration": 267.314,
            "video_list": [
                ["main_url": "https://cdn.example.com/med.m4a", "video_meta": ["quality": "medium", "vtype": "m4a", "codec_type": "aac", "real_bitrate": 65405, "audio_sample_rate": "44100"]],
                ["main_url": "https://cdn.example.com/high.m4a", "video_meta": ["quality": "highest", "vtype": "m4a", "codec_type": "aac", "real_bitrate": 257418, "audio_sample_rate": "44100"]]
            ]
        ]
        let fullPicked = MusicProviderHub.parseQishuiVideoModel(fullVM, previewVid: "v_preview_other", fullDurationSec: 267.3, preferredQuality: .exhigh)
        XCTAssertEqual(fullPicked?.isPreview, false)
        XCTAssertEqual(fullPicked?.qualityLabel, "AAC 257k")

        // Live Qishui check: full track vs 30s preview track
        async let liveFull = MusicProviderHub.shared.resolveQishuiStream(trackId: "7089913034272933890", cookie: nil, preferredQuality: .hires, expectedDurationSec: 267.0)
        async let livePrev = MusicProviderHub.shared.resolveQishuiStream(trackId: "6715018485514110978", cookie: nil, preferredQuality: .hires, expectedDurationSec: 199.7)
        let (fRes, pRes) = await (liveFull, livePrev)
        if let fRes {
            XCTAssertEqual(fRes.entitlement, .full, "Full Qishui track 7089913034272933890 must resolve as .full, got \(fRes.qualityLabel)")
            XCTAssertTrue(fRes.qualityLabel.contains("25") || fRes.qualityLabel.contains("AAC") || fRes.qualityLabel.contains("FLAC"), "Got \(fRes.qualityLabel)")
        }
        if let pRes {
            XCTAssertEqual(pRes.entitlement, .preview, "30s Qishui audition track 6715018485514110978 must NEVER be mislabeled .full! got \(pRes.qualityLabel)")
            XCTAssertTrue(pRes.qualityLabel.contains("试听"), "Preview Qishui badge must show 试听, got \(pRes.qualityLabel)")
        }
    }

    func testPerPlatformQualityTiersAndYimengEQDSP() {
        // Per-platform distinct quality tiers & copy
        XCTAssertEqual(MusicAudioQuality.supportedQualities(for: .netease), [.hires, .lossless, .exhigh, .standard])
        XCTAssertFalse(MusicAudioQuality.supportedQualities(for: .qishui).contains(.hires))
        XCTAssertTrue(MusicAudioQuality.exhigh.platformDetail(for: .qishui).contains("256"))
        XCTAssertNotEqual(MusicAudioQuality.exhigh.platformDetail(for: .netease), MusicAudioQuality.exhigh.platformDetail(for: .qishui))
        XCTAssertEqual(MusicAudioQuality.supportedQualities(for: .navidrome), [.hires])

        // Yimeng EQ presets + auto-headroom + RBJ 12-biquad DSP coefficients
        XCTAssertEqual(MusicFXSettings.presets.count, 11)
        var fx = MusicFXSettings()
        fx.on = true
        fx.bands = [6, 5, 3, 1, -1, 1, 2, 3, 4, 5]
        fx.bass = 4
        fx.vocal = 2
        fx.autoHeadroom = true
        // peak = 6 + 4*0.7 + 2*0.5 = 9.8 -> effectivePreamp = -9.8 dB
        XCTAssertEqual(fx.effectivePreamp, -9.8, accuracy: 0.01)

        let coeffs44 = MusicFXParams.coefficients(fx, sampleRate: 44_100)
        XCTAssertEqual(coeffs44.count, 12 * 5, "10 non-zero bands + 80Hz low-shelf + 2.8kHz vocal peak = 12 biquads (60 coeffs)")
        XCTAssertTrue(coeffs44.allSatisfy(\.isFinite))

        let coeffs48 = MusicFXParams.coefficients(fx, sampleRate: 48_000)
        XCTAssertEqual(coeffs48.count, 12 * 5)
        XCTAssertTrue(coeffs48.allSatisfy(\.isFinite))
    }

    // MARK: - Multi-Season Hongguo Short-Drama Episode Numbering Normalization

    func testHongguoMultiSeasonCumulativeEpisodesNormalizeToLocalSeasonNumbers() {
        // Season 3 upstream returns cumulative indices 161..164 with mixed numeric, prefixed, and plot titles
        let rawS3 = [
            HGEpisode(ep: 161, vid: "v1", duration: 90, title: "第161集"),
            HGEpisode(ep: 162, vid: "v2", duration: 90, title: "第162集 反转归来"),
            HGEpisode(ep: 163, vid: "v3", duration: 90, title: "云渺破局"),
            HGEpisode(ep: 164, vid: "v4", duration: 90, title: ""),
        ]
        let norm = HongguoClient.normalizeSeasonEpisodes(rawS3)
        XCTAssertEqual(norm.map(\.ep), [1, 2, 3, 4], "Season 3 episodes must re-index to 1...N within the season")
        XCTAssertEqual(norm[0].title, "第1集")
        XCTAssertEqual(norm[1].title, "第2集 · 反转归来")
        XCTAssertEqual(norm[2].title, "云渺破局", "Genuine plot title must be preserved")
        XCTAssertEqual(norm[3].title, "第4集")

        // Normal Season 1 starting at 1 remains untouched
        let rawS1 = [
            HGEpisode(ep: 1, vid: "a1", duration: 90, title: "第1集"),
            HGEpisode(ep: 2, vid: "a2", duration: 90, title: "第2集"),
        ]
        let normS1 = HongguoClient.normalizeSeasonEpisodes(rawS1)
        XCTAssertEqual(normS1.map(\.ep), [1, 2])
        XCTAssertEqual(normS1.map(\.title), ["第1集", "第2集"])
    }

    func testLXMusicXinghaiQualityMappingQsAndPostInitGuard() async throws {
        // 1. Qishui `qs` mapping, `hires`/`master` quality ranking, and badges
        XCTAssertEqual(LXMusicRuntime.lxSourceKey(for: .qishui), "qs")
        let qsTrack = MusicTrack(
            id: "plugin:com.iduanju.music.catalog:7089913034272933890",
            source: .plugin,
            sourceId: "7089913034272933890",
            title: "测试汽水",
            artist: "歌手",
            album: "",
            coverURL: "",
            durationSec: 210,
            qualityLabel: "洛雪解析",
            entitlement: .preview,
            pluginId: "com.iduanju.music.catalog",
            lxPlatform: "qs"
        )
        XCTAssertEqual(LXMusicRuntime.lxSourceKey(for: qsTrack), "qs")
        XCTAssertEqual(
            LXMusicRuntime.qualityCandidates(for: .hires, declared: ["128k", "320k", "flac", "hires", "master"]),
            ["hires", "master", "flac", "320k", "128k"]
        )

        // 2. Post-inited background probe requests (like Xinghai probeDomains/checkUpdate) must skip cleanly without blocking
        let bgScript = """
        /*!
         * @name 星海模拟源
         * @version 3.2.22
         */
        const { EVENT_NAMES, request, on, send } = globalThis.lx;
        let bgSkipped = false;
        on(EVENT_NAMES.request, async ({ source, action, info }) => {
          if (action === 'musicUrl') {
            return 'https://cdn.example.com/' + source + '/' + info.musicInfo.songmid + '/' + info.type + '?aid=' + (info.musicInfo.albumId || '') + '&bg=' + bgSkipped;
          }
          return null;
        });
        send(EVENT_NAMES.inited, {
          status: true,
          sources: {
            qs: { name: '汽水音乐', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'hires'] },
            kg: { name: '酷狗音乐', type: 'music', actions: ['musicUrl'], qualitys: ['128k', '320k', 'flac', 'hires', 'master'] }
          }
        });
        request('https://unreachable.invalid/probe', { method: 'GET' }, (err) => { if (err) bgSkipped = true; });
        """
        let meta = LXScriptHeaderMeta.parse(from: bgScript)
        let declared = try await LXMusicRuntime.probe(script: bgScript, meta: meta)
        let cfg = LXMusicSourceConfig(
            id: "test-xh-sim", name: meta.name, description: "", version: meta.version,
            author: "", homepage: "", sourceURL: nil, script: bgScript, enabled: true,
            sources: declared, addedAt: Date(), lastError: nil
        )
        XCTAssertTrue(cfg.platformBadges.contains("汽水"))
        XCTAssertTrue(cfg.qualitySummary.contains("master") && cfg.qualitySummary.contains("hires"))

        let kgTrack = MusicTrack(
            id: "plugin:com.iduanju.music.catalog:ABCDEF0123456789ABCDEF0123456789",
            source: .plugin,
            sourceId: "ABCDEF0123456789ABCDEF0123456789",
            title: "酷狗测试",
            artist: "歌手",
            album: "专辑",
            coverURL: "",
            durationSec: 200,
            qualityLabel: "试听",
            entitlement: .preview,
            pluginId: "com.iduanju.music.catalog",
            extraHash: "ABCDEF0123456789ABCDEF0123456789",
            albumId: "998877",
            lxPlatform: "kg"
        )
        let resolvedKG = await LXMusicRuntime.resolveAudio(for: kgTrack, preferredQuality: .hires, sources: [cfg])
        XCTAssertEqual(resolvedKG?.url.absoluteString, "https://cdn.example.com/kg/ABCDEF0123456789ABCDEF0123456789/hires?aid=998877&bg=true")
        XCTAssertEqual(resolvedKG?.qualityLabel, "Hi-Res 24bit · 星海模拟源")

        let resolvedQS = await LXMusicRuntime.resolveAudio(for: qsTrack, preferredQuality: .hires, sources: [cfg])
        XCTAssertEqual(resolvedQS?.url.absoluteString, "https://cdn.example.com/qs/7089913034272933890/hires?aid=&bg=true")

        // 3. Optional live test against real Xinghai v3.2.22 script
        if ProcessInfo.processInfo.environment["STV_LIVE_XINGHAI"] == "1" {
            let liveCfg = try await LXMusicSourceStore.shared.importFromURL("https://zrcdy.dpdns.org/lx/xinghai-music-sourcev3.2.22.js")
            defer { Task { @MainActor in LXMusicSourceStore.shared.remove(liveCfg.id) } }
            XCTAssertTrue(liveCfg.sources.keys.contains("wy"))
            XCTAssertTrue(liveCfg.sources.keys.contains("qs"))
            let neTrack = MusicTrack(
                id: "plugin:com.iduanju.music.catalog:1973665667",
                source: .plugin,
                sourceId: "1973665667",
                title: "海屿你",
                artist: "马也_Crabbit",
                album: "海屿你",
                coverURL: "",
                durationSec: 210,
                qualityLabel: "试听",
                entitlement: .preview,
                pluginId: "com.iduanju.music.catalog",
                lxPlatform: "wy"
            )
            let liveResolved = await LXMusicRuntime.resolveAudio(for: neTrack, preferredQuality: .lossless, sources: [liveCfg])
            XCTAssertNotNil(liveResolved, "Live Xinghai script should resolve a playable URL for wy:1973665667")
            print("[LIVE XINGHAI OK] quality=\(liveResolved?.qualityLabel ?? "nil") url=\(liveResolved?.url.host ?? "nil")")
        }
    }

    func testMusicFreeSandboxShimsAndRealCommunityPlugin() async throws {
        // 1. Offline MusicFree CommonJS plugin exercising cheerio, crypto-js, dayjs, he, qs, big-integer, search, charts, sheets, mediaSource, lyric
        let mfScript = """
        const cheerio = require('cheerio');
        const CryptoJS = require('crypto-js');
        const dayjs = require('dayjs');
        const he = require('he');
        const qs = require('qs');
        const bigInt = require('big-integer');

        module.exports = {
          platform: '网易云测试源',
          version: '1.2.3',
          author: 'iDuanJuTest',
          supportedSearchType: ['music'],
          async search(query, page, type) {
            const $ = cheerio.load('<div class="song"><a href="/id/42"><b>' + he.encode('晴天 &amp; 彩虹') + '</b></a></div>');
            const title = he.decode($('.song a b').text());
            const md5 = CryptoJS.MD5(query).toString();
            const key = CryptoJS.enc.Utf8.parse('1234567890123456');
            const iv = CryptoJS.enc.Utf8.parse('abcdef1234567890');
            const enc = CryptoJS.AES.encrypt('ok', key, { iv, mode: CryptoJS.mode.CBC, padding: CryptoJS.pad.Pkcs7 }).toString();
            const dec = CryptoJS.AES.decrypt(enc, key, { iv, mode: CryptoJS.mode.CBC, padding: CryptoJS.pad.Pkcs7 }).toString(CryptoJS.enc.Utf8);
            const dt = dayjs.unix(1700000000).format('YYYY-MM-DD');
            const bi = bigInt('9007199254740993').add(2).toString();
            const q = qs.stringify({ a: 1, b: dec });
            return {
              isEnd: true,
              data: [{
                id: '42',
                title,
                artist: '周杰伦',
                album: dt,
                artwork: 'https://img.example.com/c.jpg',
                duration: 245,
                customSig: md5.slice(0, 8) + '|' + bi + '|' + q
              }]
            };
          },
          async getTopLists() {
            return [{ title: '精选', data: [{ id: 'hot1', title: '测试热歌榜', coverImg: 'https://img.example.com/b.jpg' }] }];
          },
          async getTopListDetail(board) {
            return { topListItem: board, musicList: [{ id: '99', title: '热榜曲目', artist: '歌手A', duration: 200 }] };
          },
          async getRecommendSheetsByTag() {
            return { isEnd: true, data: [{ id: 'sh1', title: '深夜歌单', artist: '编辑', worksNum: 20 }] };
          },
          async getMusicSheetInfo(sheet) {
            return { isEnd: true, musicList: [{ id: '77', title: '歌单曲目-' + sheet.id, artist: '歌手B', duration: 180 }] };
          },
          async getMediaSource(musicItem, quality) {
            return { url: 'https://cdn.example.com/mf/' + musicItem.id + '/' + quality + '.flac?sig=' + encodeURIComponent(musicItem.customSig || ''), headers: { Referer: 'https://example.com/' } };
          },
          async getLyric(musicItem) {
            return { rawLrc: '[00:01.00]MusicFree 第一句\\n[00:04.00]第二句', translation: '[00:01.00]Line 1' };
          }
        };
        """

        let probe = try await MusicFreeRuntime.probe(script: mfScript)
        XCTAssertEqual(probe.platform, "网易云测试源")
        XCTAssertEqual(probe.version, "1.2.3")
        XCTAssertEqual(Set(probe.capabilities), Set(["search", "topLists", "recommendSheets", "mediaSource", "lyric"]))

        let cfg = MusicFreePluginConfig(
            id: "test-mf-1", name: probe.platform, version: probe.version, author: probe.author,
            srcUrl: nil, sourceURL: nil, script: mfScript, enabled: true,
            capabilities: probe.capabilities, supportedSearchType: probe.supportedSearchType,
            addedAt: Date(), lastError: nil
        )
        let hits = await MusicFreeRuntime.search(cfg: cfg, query: "晴天")
        XCTAssertEqual(hits.count, 1)
        let t = try XCTUnwrap(hits.first)
        XCTAssertEqual(t.title, "晴天 & 彩虹")
        XCTAssertEqual(t.album, "2023-11-14")
        XCTAssertEqual(t.lxPlatform, "wy", "NetEase-named MusicFree plugin should infer wy for LX synergy")

        let audio = await MusicFreeRuntime.resolveAudio(cfg: cfg, track: t, preferredQuality: .hires)
        XCTAssertNotNil(audio)
        XCTAssertTrue(audio?.url.absoluteString.contains("/mf/42/super.flac") == true)
        XCTAssertTrue(audio?.url.absoluteString.contains("9007199254740995") == true, "BigInt + raw musicItem round-trip must preserve customSig, got: \(audio?.url.absoluteString ?? "nil")")
        XCTAssertTrue(audio?.url.absoluteString.contains("b%3Dok") == true)
        XCTAssertEqual(audio?.headers["Referer"], "https://example.com/")

        let lrc = await MusicFreeRuntime.resolveLyrics(cfg: cfg, track: t)
        XCTAssertEqual(lrc.count, 2)
        XCTAssertEqual(lrc[0].text, "MusicFree 第一句")
        XCTAssertEqual(lrc[0].translation, "Line 1")

        let charts = await MusicFreeRuntime.fetchCharts(cfg: cfg)
        XCTAssertEqual(charts.first?.name, "测试热歌榜")
        XCTAssertEqual(charts.first?.tracks.first?.title, "热榜曲目")

        let sheets = await MusicFreeRuntime.fetchRecommendedPlaylists(cfg: cfg)
        XCTAssertEqual(sheets.first?.name, "深夜歌单")
        if let rid = sheets.first?.remoteId {
            let sheetTracks = await MusicFreeRuntime.fetchPlaylistTracks(cfg: cfg, sheetPayload: rid)
            XCTAssertEqual(sheetTracks.first?.title, "歌单曲目-sh1")
        } else {
            XCTFail("Expected sheet remoteId")
        }

        // 2. Optional live test with real official MusicFree bilibili plugin
        if ProcessInfo.processInfo.environment["STV_LIVE_MUSICFREE"] == "1" {
            let summary = try await MusicFreePluginStore.shared.importFromURL("https://raw.githubusercontent.com/maotoumao/MusicFreePlugins/v0.1/dist/bilibili/index.js")
            let bili = try XCTUnwrap(summary.plugins.first)
            defer { Task { @MainActor in MusicFreePluginStore.shared.remove(bili.id) } }
            XCTAssertEqual(bili.name.lowercased(), "bilibili")
            XCTAssertTrue(bili.supports("search") && bili.supports("topLists") && bili.supports("mediaSource"))
            let liveSearch = await MusicFreeRuntime.search(cfg: bili, query: "周杰伦", page: 1, limit: 5)
            XCTAssertFalse(liveSearch.isEmpty, "Real MusicFree bilibili plugin search should return tracks")
            if let first = liveSearch.first {
                let liveStream = await MusicFreeRuntime.resolveAudio(cfg: bili, track: first, preferredQuality: .exhigh)
                XCTAssertNotNil(liveStream, "Real MusicFree bilibili plugin getMediaSource should return playable URL")
                print("[LIVE MUSICFREE BILI OK] tracks=\(liveSearch.count) title=\(first.title) host=\(liveStream?.url.host ?? "nil")")
            }
        }
    }

    // MARK: - Qishui QR Login Protocol & Status State Machine

    func testQishuiQRPollStatusParsingAndCookieHarvesting() {
        // Status "2" must be treated as scanned, NOT expired.
        XCTAssertEqual(
            MusicProviderHub.parseQishuiQRPollPayload(root: ["data": ["status": "2", "error_code": 0]]),
            .scanned
        )
        XCTAssertEqual(
            MusicProviderHub.parseQishuiQRPollPayload(root: ["data": ["status": 2, "error_code": 0]]),
            .scanned
        )
        XCTAssertEqual(
            MusicProviderHub.parseQishuiQRPollPayload(root: ["data": ["status": "scanned", "error_code": 0]]),
            .scanned
        )
        XCTAssertEqual(
            MusicProviderHub.parseQishuiQRPollPayload(root: ["data": ["status": "new", "error_code": 0]]),
            .waiting
        )
        XCTAssertEqual(
            MusicProviderHub.parseQishuiQRPollPayload(root: ["data": ["status": "expired", "error_code": 0]]),
            .expired
        )
        XCTAssertEqual(
            MusicProviderHub.parseQishuiQRPollPayload(root: ["data": ["status": "new", "error_code": 2]]),
            .expired
        )
        XCTAssertEqual(
            MusicProviderHub.parseQishuiQRPollPayload(root: ["data": ["status": "new", "error_code": 7, "description": "访问太频繁"]]),
            .rateLimited
        )
        XCTAssertEqual(
            MusicProviderHub.parseQishuiQRPollPayload(root: ["data": ["error_code": 2046, "description": "需要二次验证"]]),
            .secondVerifyRequired("需要二次验证")
        )
        XCTAssertEqual(
            MusicProviderHub.parseQishuiQRPollPayload(root: ["data": ["status": "refused", "error_code": 0]]),
            .refused
        )

        // Confirmed event harvests cookies & redirect_url
        let confirmed = MusicProviderHub.parseQishuiQRPollPayload(root: [
            "data": [
                "status": "confirmed",
                "error_code": 0,
                "sessionid_ss": "ss_abc123",
                "redirect_url": "https://api.qishui.com/passport/web/redirect/"
            ]
        ])
        XCTAssertEqual(
            confirmed,
            .confirmed(extraCookies: ["sessionid_ss": "ss_abc123"], redirectURL: "https://api.qishui.com/passport/web/redirect/")
        )

        // Login state validation requires real auth cookies (not just passport_csrf_token)
        XCTAssertFalse(MusicProviderHub.hasQishuiLoginCookie(["passport_csrf_token": "tok"]))
        XCTAssertTrue(MusicProviderHub.hasQishuiLoginCookie(["sessionid_ss": "ss_abc123"]))
        XCTAssertTrue(MusicProviderHub.hasQishuiLoginCookie(["sid_tt": "sid_1"]))
    }

    func testQishuiQRSessionCookieAccumulationCooldownAndParams() {
        let profile = MusicProviderHub.qishuiDeviceProfile()
        XCTAssertEqual(profile.deviceId.count, 16)
        XCTAssertEqual(profile.installId.count, 15)
        XCTAssertNotEqual(profile.deviceId.first, "0")
        XCTAssertNotEqual(profile.installId.first, "0")

        let msToken = MusicProviderHub.randomQishuiMsToken()
        XCTAssertEqual(msToken.count, 120)
        XCTAssertTrue(msToken.hasSuffix("=="))

        let session = MusicProviderHub.QishuiQRSession(
            token: "tok_test",
            imageData: nil,
            qrText: "https://bff-pc.qishui.com/ucenter_web/app/sdk-next?token=tok_test&uc_sdk=scan-auth",
            initialCookie: "passport_csrf_token=csrf1; Path=/; HttpOnly"
        )
        XCTAssertEqual(session.csrfToken(), "csrf1")
        XCTAssertNil(session.snapshotCookies()["Path"])

        session.mergeCookies(["odin_tt": "odin123"])
        XCTAssertEqual(session.snapshotCookies()["odin_tt"], "odin123")
        XCTAssertTrue(session.currentCookieHeader().contains("passport_csrf_token=csrf1"))
        XCTAssertTrue(session.currentCookieHeader().contains("odin_tt=odin123"))

        let now = Date()
        session.recordResult(.scanned)
        _ = session.markCooldown(seconds: 5.0, fallback: .waiting, now: now)
        if case .scanned = session.activeCooldownResult(now: now.addingTimeInterval(2.0)) {
            // Expected: retains last non-error status during cooldown
        } else {
            XCTFail("Expected active cooldown to return last recorded .scanned state")
        }
        XCTAssertNil(session.activeCooldownResult(now: now.addingTimeInterval(6.0)))

        // Base64 decoding handles data-URL prefix & missing padding
        let pngHeader = Data([0x89, 0x50, 0x4E, 0x47])
        let unpadded = "data:image/png;base64," + pngHeader.base64EncodedString().replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(MusicProviderHub.decodeQishuiQRImageData(unpadded), pngHeader)
    }

    // MARK: - Local Playlist Lifecycle (Create / Rename / Remove Track / Delete + Tombstone)

    @MainActor
    func testLocalPlaylistCreateRenameRemoveTrackAndDeleteWithTombstone() throws {
        let store = MusicStore.shared
        let suffix = UUID().uuidString.prefix(8)
        let originalName = "测试本地歌单_\(suffix)"
        let renamedName = "重命名歌单_\(suffix)"
        let t1 = MusicTrack(
            id: "test:pl:1:\(suffix)",
            source: .plugin,
            sourceId: "1",
            title: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            coverURL: "",
            durationSec: 269,
            qualityLabel: "FLAC",
            entitlement: .full
        )
        let t2 = MusicTrack(
            id: "test:pl:2:\(suffix)",
            source: .plugin,
            sourceId: "2",
            title: "七里香",
            artist: "周杰伦",
            album: "七里香",
            coverURL: "",
            durationSec: 299,
            qualityLabel: "FLAC",
            entitlement: .full
        )

        store.createPlaylist(name: "  \(originalName)  ", initialTrack: t1)
        let created = try XCTUnwrap(store.playlists.first(where: { $0.name == originalName }))
        let pid = created.id
        defer {
            if store.playlists.contains(where: { $0.id == pid }) {
                store.deletePlaylist(id: pid)
            }
        }
        XCTAssertEqual(created.tracks.map(\.id), [t1.id])
        XCTAssertFalse(created.isCloud)

        store.addTrack(t2, toPlaylistId: pid)
        let afterAdd = try XCTUnwrap(store.playlists.first(where: { $0.id == pid }))
        XCTAssertEqual(afterAdd.tracks.count, 2)

        // Blank rename is ignored; trimmed non-empty rename persists.
        store.renamePlaylist(id: pid, name: "   \n ")
        XCTAssertEqual(store.playlists.first(where: { $0.id == pid })?.name, originalName)

        store.renamePlaylist(id: pid, name: "  \(renamedName)  ")
        XCTAssertEqual(store.playlists.first(where: { $0.id == pid })?.name, renamedName)

        // Removing a track updates tracks and subtitle count.
        store.removeTrack(trackId: t1.id, fromPlaylistId: pid)
        let afterRemove = try XCTUnwrap(store.playlists.first(where: { $0.id == pid }))
        XCTAssertEqual(afterRemove.tracks.map(\.id), [t2.id])
        XCTAssertTrue(afterRemove.subtitle.contains("1 首"), "Expected updated subtitle count, got: \(afterRemove.subtitle)")

        // Deleting removes playlist and records a Sync v2 deletion tombstone.
        store.deletePlaylist(id: pid)
        XCTAssertNil(store.playlists.first(where: { $0.id == pid }))
        let tombstoneTs = try XCTUnwrap(store.syncMeta.deletedPlaylists[pid])
        XCTAssertGreaterThan(tombstoneTs, 0)
    }

    // MARK: - Music Search Pagination Deduplication & Stop-on-Zero-New-Tracks

    func testMusicSearchPaginationMergeDeduplicatesAndStopsWhenNoNewTracks() async throws {
        func makeTrack(_ id: String, source: String) -> MusicTrack {
            MusicTrack(
                id: "\(source):\(id)",
                source: .plugin,
                sourceId: id,
                title: "曲目 \(id)",
                artist: "周杰伦",
                album: "专辑",
                coverURL: "",
                durationSec: 210,
                qualityLabel: "HQ",
                entitlement: .full,
                pluginId: source
            )
        }

        // 1. Interleaving across buckets preserves round-robin fairness and deduplicates by id.
        let b1 = [makeTrack("1", source: "p1"), makeTrack("2", source: "p1"), makeTrack("shared", source: "p1")]
        let b2 = [makeTrack("1", source: "p2"), makeTrack("shared", source: "p1"), makeTrack("3", source: "p2")]
        let interleaved = MusicProviderHub.interleaveSearchBuckets([b1, b2])
        XCTAssertEqual(interleaved.map(\.id), ["p1:1", "p2:1", "p1:2", "p1:shared", "p2:3"])

        // 2. Page 2 appends only unseen tracks and preserves hasMore when new tracks arrive.
        let page1 = (1...25).map { makeTrack("\($0)", source: "p1") }
        let page2Incoming = [makeTrack("24", source: "p1"), makeTrack("25", source: "p1"), makeTrack("26", source: "p1"), makeTrack("27", source: "p1")]
        let merged2 = MusicProviderHub.mergeSearchPage(existing: page1, incoming: page2Incoming, incomingHasMore: true)
        XCTAssertEqual(merged2.addedCount, 2)
        XCTAssertEqual(merged2.tracks.count, 27)
        XCTAssertTrue(merged2.hasMore)

        // 3. Plugin ignoring `page` (repeats already-seen tracks with incomingHasMore=true) must stop pagination cleanly.
        let repeatedPage3 = [makeTrack("1", source: "p1"), makeTrack("26", source: "p1"), makeTrack("27", source: "p1")]
        let merged3 = MusicProviderHub.mergeSearchPage(existing: merged2.tracks, incoming: repeatedPage3, incomingHasMore: true)
        XCTAssertEqual(merged3.addedCount, 0)
        XCTAssertEqual(merged3.tracks.count, 27)
        XCTAssertFalse(merged3.hasMore, "Pagination must stop when an incoming page yields 0 unseen tracks")

        // 4. MusicFreeRuntime.searchPage preserves isEnd & allows >18 tracks (default limit 50).
        let pagedMFScript = """
        module.exports = {
          platform: 'PagedMockMF',
          version: '1.0.0',
          async search(query, page, type) {
            if (page === 1) {
              const items = [];
              for (let i = 1; i <= 35; i++) {
                items.push({ id: 'p1_' + i, title: query + ' #' + i, artist: '周杰伦', album: 'Album', duration: 200 });
              }
              return { isEnd: false, data: items };
            }
            return {
              isEnd: true,
              data: [
                { id: 'p1_35', title: query + ' #35', artist: '周杰伦', album: 'Album', duration: 200 },
                { id: 'p2_36', title: query + ' #36', artist: '周杰伦', album: 'Album', duration: 205 }
              ]
            };
          }
        };
        """
        let cfg = MusicFreePluginConfig(
            id: "paged_mf_\(UUID().uuidString.prefix(6))",
            name: "PagedMockMF",
            version: "1.0.0",
            author: "Test",
            srcUrl: nil,
            sourceURL: nil,
            script: pagedMFScript,
            enabled: true,
            capabilities: ["search"],
            supportedSearchType: ["music"],
            addedAt: Date(),
            lastError: nil
        )
        let mfPage1 = await MusicFreeRuntime.searchPage(cfg: cfg, query: "周杰伦", page: 1)
        XCTAssertEqual(mfPage1.tracks.count, 35, "MusicFree searchPage must not truncate at 18")
        XCTAssertTrue(mfPage1.hasMore)

        let mfPage2 = await MusicFreeRuntime.searchPage(cfg: cfg, query: "周杰伦", page: 2)
        XCTAssertEqual(mfPage2.tracks.count, 2)
        XCTAssertFalse(mfPage2.hasMore)

        let mfCombined = MusicProviderHub.mergeSearchPage(
            existing: mfPage1.tracks,
            incoming: mfPage2.tracks,
            incomingHasMore: mfPage2.hasMore
        )
        XCTAssertEqual(mfCombined.addedCount, 1)
        XCTAssertEqual(mfCombined.tracks.count, 36)
        XCTAssertFalse(mfCombined.hasMore)
    }
}
