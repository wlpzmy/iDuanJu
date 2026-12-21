import XCTest
@testable import STV

/// Danmaku lanes are placed on the SCREEN (top, full width), never on the letterboxed video, and stay clear of the
/// subtitle guard (18 % of the height) unless the user turns it off.
final class DanmakuRegionTests: XCTestCase {
    let lane: CGFloat = 16 * 1.55
    let portrait = CGSize(width: 402, height: 874), landscape = CGSize(width: 874, height: 402)

    func testPortraitStartsUnderTopBarNotAtVideo() {
        let r = DanmakuRegion.compute(screen: portrait, safeTop: 62, safeBottom: 34, landscape: false, showTech: true,
                                      area: DanmakuSettings.Area.third.fraction, laneHeight: lane, maxRows: 4)
        XCTAssertEqual(r.top, 62 + 48, "lane 0 right under the top bar")
        XCTAssertLessThan(r.top, portrait.height * 0.2, "lanes start in the top part of the SCREEN")
        XCTAssertEqual(r.rows, 4, "user's row setting caps the default 1/3 area")
        XCTAssertLessThanOrEqual(r.top + CGFloat(r.rows) * lane, r.bottomLimit)
        // A 16:9 video in portrait sits around y≈280…500; the region must not depend on it (no video input at all)
        // and lane 0 must be above where that video starts.
        XCTAssertLessThan(r.top, 280)
        let noTech = DanmakuRegion.compute(screen: portrait, safeTop: 62, safeBottom: 34, landscape: false, showTech: false,
                                           area: 0.34, laneHeight: lane, maxRows: 4)
        XCTAssertEqual(noTech.top, 62 + 48, "the tech strip does not move the lanes")
    }

    func testPortraitAreaAndBottomControlsLimit() {
        let q = DanmakuRegion.compute(screen: portrait, safeTop: 62, safeBottom: 34, landscape: false, showTech: true,
                                      area: DanmakuSettings.Area.quarter.fraction, laneHeight: lane, maxRows: 8)
        XCTAssertEqual(q.rows, Int((portrait.height - q.top) * 0.25 / lane))
        let most = DanmakuRegion.compute(screen: portrait, safeTop: 62, safeBottom: 34, landscape: false, showTech: true,
                                         area: DanmakuSettings.Area.most.fraction, laneHeight: lane, maxRows: 99)
        XCTAssertLessThanOrEqual(most.top + CGFloat(most.rows) * lane, most.bottomLimit, "never into the subtitle guard")
        XCTAssertEqual(most.bottomLimit, portrait.height - portrait.height * 0.18, accuracy: 0.01)
        let free = DanmakuRegion.compute(screen: portrait, safeTop: 62, safeBottom: 34, landscape: false, showTech: true,
                                         area: DanmakuSettings.Area.most.fraction, laneHeight: lane, avoidSubtitle: false, maxRows: 99)
        XCTAssertGreaterThan(free.bottomLimit, most.bottomLimit)
    }

    func testLandscapeFullWidthFromTop() {
        let r = DanmakuRegion.compute(screen: landscape, safeTop: 0, safeBottom: 21, landscape: true, showTech: true,
                                      area: DanmakuSettings.Area.third.fraction, laneHeight: lane, maxRows: 8)
        XCTAssertEqual(r.top, 16)
        XCTAssertGreaterThanOrEqual(r.rows, 3)
        XCTAssertLessThanOrEqual(r.top + CGFloat(r.rows) * lane, r.bottomLimit)
        let most = DanmakuRegion.compute(screen: landscape, safeTop: 0, safeBottom: 21, landscape: true, showTech: true,
                                         area: 0.75, laneHeight: lane, maxRows: 99)
        XCTAssertLessThanOrEqual(most.top + CGFloat(most.rows) * lane, most.bottomLimit, "landscape: above the subtitle guard")
    }

    func testAtLeastOneLaneOnTinyScreens() {
        let r = DanmakuRegion.compute(screen: CGSize(width: 320, height: 150), safeTop: 20, safeBottom: 0, landscape: false, showTech: true,
                                      area: 0.25, laneHeight: lane, maxRows: 4)
        XCTAssertEqual(r.rows, 1)
    }

    @MainActor
    func testDanmakuExpandedFontScaleAndSevenSpeeds() {
        let s = DanmakuSettings.shared
        let prevScale = s.fontScale
        let prevSpeed = s.speed
        defer {
            s.fontScale = prevScale
            s.speed = prevSpeed
        }

        XCTAssertEqual(DanmakuSettings.Speed.allCases.count, 7)
        XCTAssertEqual(DanmakuSettings.Speed(rawValue: "ultraSlow")?.duration, 16.0)
        XCTAssertEqual(DanmakuSettings.Speed(rawValue: "medium")?.duration, 8.5)
        XCTAssertEqual(DanmakuSettings.Speed(rawValue: "turbo")?.duration, 3.8)
        // Legacy 5 rawValues remain valid for persisted settings & WebDAV backups.
        for legacy in ["verySlow", "slow", "medium", "fast", "veryFast"] {
            XCTAssertNotNil(DanmakuSettings.Speed(rawValue: legacy))
        }

        s.fontScale = 2.40
        XCTAssertEqual(s.fontPoints, DanmakuSettings.baseFontPoints * 2.40, accuracy: 0.01)
        s.fontScale = 9.0
        XCTAssertEqual(s.fontPoints, DanmakuSettings.baseFontPoints * CGFloat(DanmakuSettings.maxFontScale), accuracy: 0.01)
        s.fontScale = 0.1
        XCTAssertEqual(s.fontPoints, DanmakuSettings.baseFontPoints * CGFloat(DanmakuSettings.minFontScale), accuracy: 0.01)
    }

    func testPluginDanmakuSupportsHongguoXmlAndTupleFormats() {
        let hg = PluginDanmaku.parseAnyPayload([
            "items": [
                ["time": 12.5, "text": "标准弹幕", "color": "#FF6600", "mode": "top", "likes": 88],
                ["progress": 5000, "content": "毫秒字段弹幕", "color": 0x00FF88, "mode": 4],
                ["p": "2.0,5,25,16711680", "m": "B站属性弹幕"],
            ],
            "truncated": false,
        ])
        XCTAssertEqual(hg.items.count, 3)
        XCTAssertEqual(hg.items[0].time, 2.0, accuracy: 0.001)
        XCTAssertEqual(hg.items[0].color, "#FF0000")
        XCTAssertEqual(hg.items[0].mode, .top)
        XCTAssertEqual(hg.items[1].time, 5.0, accuracy: 0.001)
        XCTAssertEqual(hg.items[1].color, "#00FF88")
        XCTAssertEqual(hg.items[1].mode, .bottom)
        XCTAssertEqual(hg.items[2].time, 12.5, accuracy: 0.001)
        XCTAssertEqual(hg.items[2].likes, 88)

        let xml = PluginDanmaku.parseAnyPayload(["xml": #"<i><d p="3.5,1,25,16777215,0,0,0,1">XML弹幕</d></i>"#])
        XCTAssertEqual(xml.items.count, 1)
        XCTAssertEqual(xml.items[0].text, "XML弹幕")

        let tuple = PluginDanmaku.parseAnyPayload([[8.25, 5, 0xABCDEF, "u1", "DPlayer数组弹幕"]])
        XCTAssertEqual(tuple.items.count, 1)
        XCTAssertEqual(tuple.items[0].color, "#ABCDEF")
        XCTAssertEqual(tuple.items[0].mode, .top)
    }

    func testContinuousVirtualDanmakuStageOffsetAndLaneTailCarryOver() {
        // 1. Continuous offset prefers lastRenderedStageTime when active, falling back to currentOffset + prevDuration.
        XCTAssertEqual(
            DanmakuVirtualStageMath.nextStageOffset(currentOffset: 0, lastRenderedStageTime: 89.75, previousEpisodeDuration: 90.0),
            89.75,
            accuracy: 0.001
        )
        XCTAssertEqual(
            DanmakuVirtualStageMath.nextStageOffset(currentOffset: 90.0, lastRenderedStageTime: 90.0, previousEpisodeDuration: 85.0),
            175.0,
            accuracy: 0.001
        )

        // 2. Trailing lane tails capture live in-flight comments from ep N and ignore already-finished ones.
        let stageOffset = 90.0
        let travelDur = 8.5
        let screenW: CGFloat = 400
        let liveEntries: [DanmakuVirtualStageMath.LiveEntry] = [
            // Expired before handoff (70 + 8.5 < 90): ignored
            .init(lane: 0, stageStartTime: 70.0, width: 120, duration: travelDur),
            // Still entering lane 0 near the right edge at t=89.5 (started 0.5s before handoff!)
            .init(lane: 0, stageStartTime: 89.5, width: 180, duration: travelDur),
            // Earlier comment in lane 0 should not overwrite newer 89.5 tail
            .init(lane: 0, stageStartTime: 84.0, width: 100, duration: travelDur),
            // Lane 1 cleared the right edge long ago (started at 82.0; gap ~ 2.5s -> clear by 84.5)
            .init(lane: 1, stageStartTime: 82.0, width: 100, duration: travelDur),
        ]
        let tails = DanmakuVirtualStageMath.trailingLaneTails(active: liveEntries, rows: 3, atStageTime: stageOffset)
        XCTAssertEqual(tails.count, 3)
        XCTAssertEqual(tails[0]?.startTime ?? -1, 89.5, accuracy: 0.001)
        XCTAssertEqual(tails[1]?.startTime ?? -1, 82.0, accuracy: 0.001)
        XCTAssertNil(tails[2])

        // 3. Episode N+1 comment at local t=0.2s (stageTime=90.2s) must NOT collide with lane 0's tail at 89.5s.
        let epNextItems = [
            HGDanmaku(time: 0.2, text: "下一集无缝衔接弹幕", likes: 10),
            HGDanmaku(time: 5.0, text: "后续弹幕", likes: 5),
        ]
        let placed = DanmakuLayout.layout(
            epNextItems,
            rows: 3,
            screen: screenW,
            font: 16,
            duration: travelDur,
            likesPriority: true,
            timeOffset: stageOffset,
            initialLaneTails: tails
        )
        XCTAssertEqual(placed.count, 2)
        XCTAssertEqual(placed[0].stageTime, 90.2, accuracy: 0.001)
        XCTAssertNotEqual(placed[0].lane, 0, "Lane 0 is still blocked by ep N's trailing comment at 89.5s")
        XCTAssertEqual(placed[1].stageTime, 95.0, accuracy: 0.001)
    }

    @MainActor
    func testHomeSourceOrderingPreservesCustomAndAppendsNewSources() {
        let gate = SourceGate.shared
        let prev = gate.homeOrder
        defer { if prev.isEmpty { gate.resetHomeOrder() } else { gate.setHomeOrder(prev) } }

        gate.setHomeOrder(["builtin:novel", "builtin:hongguo", "site:plugin:com.test.hidden"])
        let ordered = gate.orderedKeys(["builtin:hongguo", "builtin:ai", "builtin:novel", "site:plugin:com.test.new"])
        XCTAssertEqual(ordered, ["builtin:novel", "builtin:hongguo", "builtin:ai", "site:plugin:com.test.new"])
    }

    func testDetailInlineEpisodePreviewRangeAnchorsAroundResume() {
        // <= 12 episodes: show everything inline
        XCTAssertEqual(EpisodeGroups.previewRange(total: 8, columns: 6, rows: 2, resume: nil, ascending: true), EpisodeRange(0, 7))
        // Fresh 80-ep drama (ascending): first 2 rows (0...11)
        XCTAssertEqual(EpisodeGroups.previewRange(total: 80, columns: 6, rows: 2, resume: nil, ascending: true), EpisodeRange(0, 11))
        // Fresh 80-ep drama (descending): latest 12 episodes (68...79)
        XCTAssertEqual(EpisodeGroups.previewRange(total: 80, columns: 6, rows: 2, resume: nil, ascending: false), EpisodeRange(68, 79))
        // Mid-series resume at index 37 (Ep 38): snaps to row boundary 36...47
        XCTAssertEqual(EpisodeGroups.previewRange(total: 80, columns: 6, rows: 2, resume: 37, ascending: true), EpisodeRange(36, 47))
        // Near-end resume at index 78 (Ep 79): clamps to full 12-cell window 68...79
        XCTAssertEqual(EpisodeGroups.previewRange(total: 80, columns: 6, rows: 2, resume: 78, ascending: true), EpisodeRange(68, 79))
    }

    func testTruncatedCENCHeadersDoNotCrash() {
        // Malformed moov with truncated trak/tkhd/senc boxes must fail gracefully rather than trap on subscript.
        var badMoov: [UInt8] = [
            0, 0, 0, 24, 0x6D, 0x6F, 0x6F, 0x76, // moov (24B)
            0, 0, 0, 16, 0x74, 0x72, 0x61, 0x6B, // trak (16B)
            0, 0, 0, 8,  0x74, 0x6B, 0x68, 0x64, // empty tkhd (0-byte body!)
        ]
        XCTAssertNoThrow(try {
            _ = try? CENCDecryptor.rangePlan(header: badMoov, keyHex: String(repeating: "00", count: 16))
        }())
        badMoov.append(contentsOf: [0, 0, 0, 12, 0x6D, 0x64, 0x61, 0x74, 1, 2, 3, 4])
        XCTAssertEqual(CENCDecryptor.moovLocation(badMoov), .end(24))
    }

    @MainActor
    func testAppBackupRoundTripAndSmartMerge() async throws {
        let lib = LibraryStore.shared
        let store = PluginStore.shared
        let s1 = HGSeries(seriesId: "backup_ut_1", title: "备份测试剧1", cover: "", episodeCount: 20)
        let s2 = HGSeries(seriesId: "backup_ut_2", title: "新包本地收藏2", cover: "", episodeCount: 10)
        let hadDemo = store.plugin(DebugPlugins.demoID) != nil
        defer {
            if lib.isFavorite(s1) { lib.toggleFavorite(s1) }
            if lib.isFavorite(s2) { lib.toggleFavorite(s2) }
            lib.removeProgress(s1)
            lib.removeProgress(s2)
            if !hadDemo { store.uninstall(DebugPlugins.demoID) }
        }

        if let pending = DebugPlugins.demoPending(update: false) {
            try store.commit(pending)
        }
        if !lib.isFavorite(s1) { lib.toggleFavorite(s1) }
        lib.record(s1, index: 4, ep: 5, seconds: 66, duration: 120)

        let backupData = try await AppBackup.createBackupData()
        XCTAssertTrue(AppBackup.isBackupData(backupData))

        // Simulate genuine fresh install (no prior records or deletion tombstones), while user already favorited s2.
        store.uninstall(DebugPlugins.demoID)
        XCTAssertNil(store.plugin(DebugPlugins.demoID))
        lib.resetAllForFreshInstallTest()
        if !lib.isFavorite(s2) { lib.toggleFavorite(s2) }

        let summary = try await AppBackup.restore(from: backupData)
        XCTAssertNotNil(store.plugin(DebugPlugins.demoID))
        XCTAssertTrue(lib.isFavorite(s1))
        XCTAssertTrue(lib.isFavorite(s2), "Smart merge must keep favorites added in the new install")
        XCTAssertEqual(lib.progress(for: s1)?.episodeNumber, 5)
        XCTAssertGreaterThanOrEqual(summary.plugins, 1)
    }

    @MainActor
    func testWatchHistoryAndFavoritesDeletionPropagatesAcrossSync() async throws {
        let lib = LibraryStore.shared
        let s1 = HGSeries(seriesId: "tomb_ut_1", title: "同步删除剧A", cover: "", episodeCount: 20)
        let s2 = HGSeries(seriesId: "tomb_ut_2", title: "同步保留剧B", cover: "", episodeCount: 15)
        defer { lib.resetAllForFreshInstallTest() }
        lib.resetAllForFreshInstallTest()

        // Both Device A and Device B start with s1 & s2 in watch history and favorites.
        lib.record(s1, index: 4, ep: 5, seconds: 60, duration: 120)
        lib.record(s2, index: 1, ep: 2, seconds: 30, duration: 120)
        lib.toggleFavorite(s1)
        lib.toggleFavorite(s2)
        lib.flush()
        let initialSharedBackup = try await AppBackup.createBackupData()

        // Device A deletes s1 from watch history and unfavorites s1, then exports.
        lib.removeProgress(s1)
        lib.removeFavorite(s1)
        lib.flush()
        let deviceAAfterDelete = try await AppBackup.createBackupData()

        // 1) Even if Device A pulls the older cloud snapshot (syncNow pull-before-push), s1 must NOT resurrect on A.
        _ = try await AppBackup.restore(from: initialSharedBackup)
        XCTAssertNil(lib.progress(for: s1), "Deleted watch progress must not resurrect on A from older cloud snapshot")
        XCTAssertFalse(lib.isFavorite(s1), "Removed favorite must not resurrect on A from older cloud snapshot")
        XCTAssertNotNil(lib.progress(for: s2))
        XCTAssertTrue(lib.isFavorite(s2))

        // 2) Device B (which still has initialSharedBackup state) pulls A's backup -> s1 must be deleted on B too.
        lib.resetAllForFreshInstallTest()
        _ = try await AppBackup.restore(from: initialSharedBackup)
        XCTAssertNotNil(lib.progress(for: s1))
        XCTAssertTrue(lib.isFavorite(s1))

        _ = try await AppBackup.restore(from: deviceAAfterDelete)
        XCTAssertNil(lib.progress(for: s1), "Watch progress deleted on A must also be removed on B after sync")
        XCTAssertFalse(lib.isFavorite(s1), "Favorite removed on A must also be removed on B after sync")
        XCTAssertNotNil(lib.progress(for: s2), "Untouched watch progress s2 must remain on B")
        XCTAssertTrue(lib.isFavorite(s2), "Untouched favorite s2 must remain on B")

        // 3) Re-watching s1 later must cleanly revive it and survive subsequent sync with older tombstone backup.
        lib.record(s1, index: 6, ep: 7, seconds: 42, duration: 120)
        lib.flush()
        _ = try await AppBackup.restore(from: deviceAAfterDelete)
        XCTAssertEqual(lib.progress(for: s1)?.episodeNumber, 7, "Re-watching after deletion must revive watch progress")

        // 4) Cross-platform SID normalization for Huangguo & Telegram.
        let hgSeries = HGSeries(source: .huangguo, seriesId: "video:abc/123", title: "HG", cover: "")
        let hgPortable = LibraryStore.portableSid(for: hgSeries)
        XCTAssertEqual(hgPortable, "huangguo:video:abc~123")
        let (hgSrc, hgId) = LibraryStore.parsePortableSid(hgPortable)
        XCTAssertEqual(hgSrc, .huangguo)
        XCTAssertEqual(hgId, "video:abc/123")
        let (legacyHgSrc, legacyHgId) = LibraryStore.parsePortableSid("hg:video:abc~123")
        XCTAssertEqual(legacyHgSrc, .huangguo)
        XCTAssertEqual(legacyHgId, "video:abc/123")

        let tgSeries = HGSeries(source: .telegram, seriesId: "chan/99/0", title: "TG", cover: "")
        let tgPortable = LibraryStore.portableSid(for: tgSeries)
        XCTAssertEqual(tgPortable, "tg:chan:99:0")
        let (tgSrc, tgId) = LibraryStore.parsePortableSid(tgPortable)
        XCTAssertEqual(tgSrc, .telegram)
        XCTAssertEqual(tgId, "chan/99/0")
    }

    @MainActor
    func testNovelDedupeMusicLoginMergeAndCarryoverPreservation() async throws {
        let novelStore = NovelStore.shared
        let musicStore = MusicStore.shared
        let testSource = "https://sync-test.example.invalid"
        let testBookURL = "https://sync-test.example.invalid/book/42"
        let item = LegadoSearchItem(name: "同步测试小说", author: "作者", kind: "", intro: "", cover: "", latest: "", bookURL: testBookURL, sourceURL: testSource, sourceName: "测试书源")
        let toc = [
            LegadoChapter(title: "第一章", url: "https://sync-test.example.invalid/c1"),
            LegadoChapter(title: "第二章", url: "https://sync-test.example.invalid/c2"),
            LegadoChapter(title: "第三章", url: "https://sync-test.example.invalid/c3"),
        ]
        defer {
            if let existing = novelStore.webBook(source: testSource, url: testBookURL) {
                novelStore.remove(existing)
            }
            musicStore.logoutSource("netease")
            LegadoSourceState.logout(testSource)
        }

        // Snapshot before login (simulating an older cloud backup without music login)
        musicStore.logoutSource("netease")
        let olderNoLoginBackup = try await AppBackup.createBackupData()

        // Device A adds web novel + reads to chapter 2 + logs into NetEase Music + logs into Legado book source
        let bookA = novelStore.addWeb(item, info: nil, toc: toc)
        novelStore.record(bookA, chapter: 2, offset: 180)
        novelStore.addReadTime(bookA, 320)
        musicStore.setSourceAccount("netease", cookie: "MUSIC_U=ut_fresh_token_123", nickname: "测试用户", avatarURL: nil)
        LegadoSourceState.setLoginInfo(testSource, ["token": "legado_tok_1"])
        let deviceABackup = try await AppBackup.createBackupData()

        // Verify portable payload contains novel book, novel progress, music login, and legado auth
        let decodedA = try AppBackup.decodeArchive(deviceABackup)
        XCTAssertTrue(decodedA.portable?.novelBooks?.contains(where: { $0.bookURL == testBookURL }) == true)
        XCTAssertTrue(decodedA.portable?.novelProgress?.contains(where: { $0.key == "web|\(testSource)|\(testBookURL)" && $0.chapter == 2 && $0.offset == 180 }) == true)
        XCTAssertEqual(decodedA.portable?.music?.sources?.first(where: { $0.kind == "netease" })?.customCookie, "MUSIC_U=ut_fresh_token_123")
        XCTAssertNotNil(decodedA.portable?.legadoAuth?.states?[testSource])

        // 1) Pulling older backup (where netease wasn't logged in) MUST NOT wipe newly logged-in music account
        _ = try await AppBackup.restore(from: olderNoLoginBackup)
        XCTAssertEqual(musicStore.cookie(for: .netease), "MUSIC_U=ut_fresh_token_123", "Pulling stale remote backup must not clobber newer music login")

        // 2) Device B independently adds the SAME web novel (different random UUID!) with older progress (chapter 0)
        //    Clear tombstone manually to simulate a separate fresh device B, then add the book locally.
        novelStore.remove(bookA)
        UserDefaults.standard.removeObject(forKey: "stv.novel.meta")
        novelStore.reloadFromDefaults()
        let bookB = novelStore.addWeb(item, info: nil, toc: Array(toc.prefix(2)))
        XCTAssertNotEqual(bookA.id, bookB.id)
        let oldProg = [bookB.id: NovelProgress(chapter: 0, offset: 10, updatedAt: Date(timeIntervalSinceNow: -3600))]
        if let d = try? JSONEncoder().encode(oldProg) { UserDefaults.standard.set(d, forKey: "stv.novel.progress") }
        novelStore.reloadFromDefaults()

        // Restore Device A's backup on Device B -> must dedupe into 1 book and merge chapter 2, offset 180!
        _ = try await AppBackup.restore(from: deviceABackup)
        let matchingBooks = novelStore.books.filter { $0.sourceURL == testSource && $0.bookURL == testBookURL }
        XCTAssertEqual(matchingBooks.count, 1, "Same web novel on two devices must deduplicate instead of creating duplicates")
        let winner = try XCTUnwrap(matchingBooks.first)
        XCTAssertEqual(novelStore.progress[winner.id]?.chapter, 2)
        XCTAssertEqual(novelStore.progress[winner.id]?.offset, 180)
        XCTAssertGreaterThanOrEqual(novelStore.readTime[winner.id] ?? 0, 320)

        // 3) Peer-platform native snapshot (`androidPrefsBase64`) is preserved across iOS carryover round-trip.
        var syntheticAndroidArchive = AppBackup.Archive(appVersion: "1.6")
        syntheticAndroidArchive.androidPrefsBase64 = Data("{\"idj\":{}}".utf8).base64EncodedString()
        let syntheticBytes = try AppBackup.encodeArchive(syntheticAndroidArchive)
        let carryover = AppBackup.extractCarryover(from: syntheticBytes)
        let iosNextBytes = try await AppBackup.createBackupData(preserving: carryover)
        let decodedNext = try AppBackup.decodeArchive(iosNextBytes)
        XCTAssertEqual(decodedNext.androidPrefsBase64, syntheticAndroidArchive.androidPrefsBase64, "iOS must preserve Android native prefs blob during cross-platform sync")
    }

    @MainActor
    func testFavoritesBatchManagementAndWebDAVTargetAndVolumeZones() throws {
        let lib = LibraryStore.shared
        let a = HGSeries(seriesId: "fav_ut_a", title: "收藏A", cover: "", episodeCount: 10)
        let b = HGSeries(seriesId: "fav_ut_b", title: "收藏B", cover: "", episodeCount: 10)
        defer { lib.removeFavorites([a.id, b.id]) }

        if !lib.isFavorite(a) { lib.toggleFavorite(a) }
        if !lib.isFavorite(b) { lib.toggleFavorite(b) }
        XCTAssertTrue(lib.isFavorite(a) && lib.isFavorite(b))
        lib.removeFavorite(a)
        XCTAssertFalse(lib.isFavorite(a))
        XCTAssertTrue(lib.isFavorite(b))
        lib.removeFavorites([b.id])
        XCTAssertFalse(lib.isFavorite(b))

        let t = try WebDAVSync.buildTarget(serverURL: "https://dav.jianguoyun.com/dav", folder: "/iDuanJu/sync/", username: "u", password: "p")
        XCTAssertEqual(t.folder, "iDuanJu/sync")
        XCTAssertEqual(t.fileURL.absoluteString, "https://dav.jianguoyun.com/dav/iDuanJu/sync/sync.idjbackup")
        XCTAssertTrue(t.authHeader.hasPrefix("Basic "))

        XCTAssertEqual(PlayerAdjuster.zone(x: 70, width: 393, landscape: false, edge: 36), .brightness)
        XCTAssertNil(PlayerAdjuster.zone(x: 90, width: 393, landscape: false, edge: 36))
        XCTAssertNil(PlayerAdjuster.zone(x: 200, width: 393, landscape: false, edge: 36))
        XCTAssertNil(PlayerAdjuster.zone(x: 310, width: 393, landscape: false, edge: 36))
        XCTAssertEqual(PlayerAdjuster.zone(x: 330, width: 393, landscape: false, edge: 36), .volume)
        XCTAssertNil(PlayerAdjuster.zone(x: 520, width: 852, landscape: true, edge: 36))
        XCTAssertEqual(PlayerAdjuster.zone(x: 720, width: 852, landscape: true, edge: 36), .volume)
    }

    func testSeasonParserHandlesSubtitleSuffixesAndDeduplicatesImplicitSeasonOne() {
        let s1 = HGSeries(seriesId: "s1", title: "和离后我带女儿横扫魔域", cover: "", episodeCount: 1000)
        let s3 = HGSeries(seriesId: "s3", title: "和离后我带女儿横扫魔域第三季完结篇", cover: "", episodeCount: 520)
        let s2 = HGSeries(seriesId: "s2", title: "和离后我带女儿横扫魔域第二季", cover: "", episodeCount: 521)
        let spin = HGSeries(seriesId: "s_spin", title: "和离后我带女儿横扫魔域番外篇", cover: "", episodeCount: 12)

        let p3 = SeasonParser.parse(s3.title)
        XCTAssertEqual(p3.base, "和离后我带女儿横扫魔域")
        XCTAssertEqual(p3.number, 3)
        XCTAssertTrue(p3.explicit)

        XCTAssertEqual(SeasonParser.parse("某剧第三季·大结局").number, 3)
        XCTAssertEqual(SeasonParser.parse("某剧第4部（精编版）").number, 4)
        XCTAssertEqual(SeasonParser.parse("某剧 Season 2 Finale").number, 2)
        XCTAssertFalse(SeasonParser.parse("春风四季").explicit, "Normal title containing 四季 must not parse as Season 4")

        let sorted = SeasonParser.sorted([s3, spin, s2, s1])
        XCTAssertEqual(sorted.map(\.seriesId), ["s1", "s2", "s3", "s_spin"])
        XCTAssertEqual(SeasonParser.label(s1, in: sorted), "第1季")
        XCTAssertEqual(SeasonParser.label(s2, in: sorted), "第2季")
        XCTAssertEqual(SeasonParser.label(s3, in: sorted), "第3季")
        XCTAssertEqual(SeasonParser.label(spin, in: sorted), "番外")

        // Even if two unnumbered non-spinoff entries exist, never print duplicate "第1季"
        let extraUnnumbered = HGSeries(seriesId: "s_extra", title: "和离后我带女儿横扫魔域重制", cover: "", episodeCount: 80)
        let dupList = [s1, extraUnnumbered, s2]
        XCTAssertEqual(SeasonParser.label(s1, in: dupList), "第1季")
        XCTAssertNil(SeasonParser.label(extraUnnumbered, in: dupList))
    }

    @MainActor
    func testBackupPreservesMusicFreeHomePrefsAndPluginMetadata() async throws {
        let gate = SourceGate.shared
        let mfStore = MusicFreePluginStore.shared
        let origOrder = gate.homeOrder
        let origHidden = gate.homeHidden
        let origTVBox = gate.showTVBoxTab
        let origCMS = gate.enableCMS
        let testMFId = "ut-mf-sync-test"
        defer {
            if origOrder.isEmpty { gate.resetHomeOrder() } else { gate.setHomeOrder(origOrder) }
            gate.setHomeHidden("plugin:ut.hidden", hidden: false)
            for h in origHidden { gate.setHomeHidden(h, hidden: true) }
            gate.setShowTVBoxTab(origTVBox)
            gate.setEnableCMS(origCMS)
            mfStore.remove(testMFId)
            if let subId = mfStore.subscriptions.first(where: { $0.url == "https://example.invalid/mf.json" })?.id {
                mfStore.removeSubscription(subId)
            }
        }

        gate.setHomeOrder(["plugin:ut.first", "plugin:ut.second"])
        gate.setHomeHidden("plugin:ut.hidden", hidden: true)
        gate.setShowTVBoxTab(true)
        gate.setEnableCMS(true)
        let cfg = MusicFreePluginConfig(
            id: testMFId, name: "同步测试音源", version: "1.0.0", author: "UT",
            srcUrl: nil, sourceURL: "https://example.invalid/mf.js",
            script: "module.exports = { platform: '同步测试音源' };",
            enabled: true, capabilities: ["search"], supportedSearchType: ["music"],
            addedAt: Date(), lastError: nil
        )
        mfStore.mergeFromSync([cfg], subscriptions: [
            MusicFreeSubscription(id: "ut-mf-sub", url: "https://example.invalid/mf.json", name: "测试订阅", updatedAt: Date(), pluginCount: 1)
        ])

        let data = try await AppBackup.createBackupData()
        let decoded = try AppBackup.decodeArchive(data)
        XCTAssertEqual(decoded.portable?.homePrefs?.showTVBoxTab, true)
        XCTAssertEqual(decoded.portable?.homePrefs?.enableCMS, true)
        XCTAssertTrue(decoded.portable?.homePrefs?.homeOrder?.contains("plugin:ut.first") == true)
        XCTAssertTrue(decoded.portable?.music?.musicFreePlugins?.contains(where: { $0.id == testMFId }) == true)
        XCTAssertTrue(decoded.portable?.music?.musicFreeSubscriptions?.contains(where: { $0.url == "https://example.invalid/mf.json" }) == true)

        // Wipe local MusicFree & HomePrefs and verify restore brings everything back
        mfStore.remove(testMFId)
        gate.setShowTVBoxTab(false)
        gate.setEnableCMS(false)
        gate.resetHomeOrder()

        _ = try await AppBackup.restore(from: data)
        XCTAssertTrue(mfStore.plugins.contains(where: { $0.id == testMFId }))
        XCTAssertTrue(mfStore.subscriptions.contains(where: { $0.url == "https://example.invalid/mf.json" }))
        XCTAssertTrue(gate.showTVBoxTab)
        XCTAssertTrue(gate.enableCMS)
        XCTAssertTrue(gate.homeOrder.contains("plugin:ut.first"))
    }
}
