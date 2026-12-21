import AVFoundation
import XCTest
@testable import STV

final class PlayerEngineTests: XCTestCase {
    func testMPVInputRouting() throws {
        let file = URL(fileURLWithPath: "/tmp/a.mp4")
        guard case .url(let u, _, false)? = MPVPlayerEngine.input(for: .file(file)) else { return XCTFail() }
        XCTAssertEqual(u, file)
        let remote = URL(string: "https://cdn.example.com/v.mp4")!
        guard case .url(_, let h, false)? = MPVPlayerEngine.input(for: .remote(remote, ["Referer": "https://x/"])) else { return XCTFail() }
        XCTAssertEqual(h["Referer"], "https://x/")
        // Loopback HLS (ad-stripped playlist) → HLS path.
        let pl = URL(string: "http://127.0.0.1:5000/abcd/p.m3u8")!
        guard case .url(_, _, true)? = MPVPlayerEngine.input(for: .direct(pl)) else { return XCTFail() }
        // TDLib route → loopback proxy HTTP URL directly consumed by libmpv.
        let tg = URL(string: "http://127.0.0.1:5000/tok1/tg/v.mp4")!
        guard case .url(let tgURL, _, false)? = MPVPlayerEngine.input(for: .direct(tg)) else { return XCTFail() }
        XCTAssertEqual(tgURL, tg)
        // Resource-loader AES / custom playlists stay on AVPlayer.
        XCTAssertNil(MPVPlayerEngine.input(for: .stream(HLSPlayback(headers: [:], keyHex: "00ff"), "https://x/v.mp4")))
        XCTAssertNil(MPVPlayerEngine.input(for: .stream(HLSPlayback(headers: [:], keyHex: ""), "https://x/index.m3u8")))
        guard case .url? = MPVPlayerEngine.input(for: .stream(HLSPlayback(headers: ["Referer": "r"], keyHex: ""), "https://x/v.mp4")) else { return XCTFail() }
    }

    func testHeadersAddUserAgentNotForLoopback() {
        let h = MPVPlayerEngine.headers(["Referer": "r"], for: URL(string: "https://cdn.example.com/a.mp4")!)
        XCTAssertEqual(h["Referer"], "r")
        XCTAssertNotNil(h["User-Agent"])
        let l = MPVPlayerEngine.headers([:], for: URL(string: "http://127.0.0.1:1/a.mp4")!)
        XCTAssertNil(l["Cookie"])
        // Lowercase headers are normalized without duplicating User-Agent/Referer or forwarding hop-by-hop headers.
        let lower = MPVPlayerEngine.headers(
            ["user-agent": "CustomUA/1.0", "referer": "https://ref.example/", "host": "evil.example", "accept-encoding": "gzip", "X-Token": "abc"],
            for: URL(string: "https://cdn.example.com/b.mp4")!
        )
        XCTAssertEqual(lower["User-Agent"], "CustomUA/1.0")
        XCTAssertEqual(lower["Referer"], "https://ref.example/")
        XCTAssertNil(lower["host"])
        XCTAssertNil(lower["accept-encoding"])
        XCTAssertEqual(MPVPlayerEngine.headerFields(lower), "X-Token: abc")
    }

    @MainActor
    func testFailureTextDoesNotAppendZeroToMPVFailure() {
        let text = PlaybackCoordinator.failureText(MPVPlayerEngine.Failure.engine("MPV 播放错误：unrecognized file format (-17)"))
        XCTAssertEqual(text, "MPV 播放错误：unrecognized file format (-17)")
        let netText = PlaybackCoordinator.failureText(URLError(.cannotConnectToHost))
        XCTAssertEqual(netText, "片源服务器连接失败（-1004）")
    }

    func testLabels() {
        XCTAssertEqual(MPVPlayerEngine.codecLabel("hevc"), "HEVC")
        XCTAssertEqual(MPVPlayerEngine.codecLabel("h264"), "H.264")
        XCTAssertEqual(MPVPlayerEngine.codecLabel("av1"), "AV1")
        XCTAssertEqual(MPVPlayerEngine.codecLabel(nil), "")
        XCTAssertEqual(PlayerTech.audioName(codec: "eac3", channels: 6), "E-AC3 5.1")
        XCTAssertEqual(PlayerTech.channelLabel(2), "2.0")
        XCTAssertEqual(MediaTrack.title(name: "UND (aac)", language: "und", codec: "aac", channels: 2, index: 0), "轨道 1 · AAC 2.0")
        XCTAssertEqual(MediaTrack.title(name: "Director Commentary", language: "und", codec: "", channels: 0, index: 1), "Director Commentary")
        XCTAssertTrue(MediaTrack.title(name: "", language: "jpn", codec: "aac", channels: 6, index: 1).hasSuffix("AAC 5.1"))
    }

    func testEngineSettingDefaultsToAuto() {
        let d = UserDefaults.standard
        let old = d.object(forKey: PlayerEngineSettings.key)
        defer { d.set(old, forKey: PlayerEngineSettings.key) }
        d.removeObject(forKey: PlayerEngineSettings.key)
        switch ProcessInfo.processInfo.environment["STV_ENGINE"] {
        case "avplayer": XCTAssertEqual(PlayerEngineSettings.preferred, .avplayer)
        case "mpv", "aether": XCTAssertEqual(PlayerEngineSettings.preferred, .mpv)
        default: XCTAssertEqual(PlayerEngineSettings.preferred, .auto)
        }
        d.set("avplayer", forKey: PlayerEngineSettings.key)
        if ProcessInfo.processInfo.environment["STV_ENGINE"] == nil { XCTAssertEqual(PlayerEngineSettings.preferred, .avplayer) }
    }

    func testEngineOrderFollowsContainerCodecAndStrictLock() {
        PlayerEngineSettings.resetDecoderMemory()
        defer { PlayerEngineSettings.resetDecoderMemory() }
        for c in [MediaContainer.hls, .mp4, .audio, .unknown] {
            XCTAssertEqual(PlayerEngineSettings.order(c, preferred: .auto), [.avplayer, .mpv], c.rawValue)
        }
        for c in [MediaContainer.ffmpeg, .dash] {
            XCTAssertEqual(PlayerEngineSettings.order(c, preferred: .auto), [.mpv, .avplayer], c.rawValue)
            // Strict lock: user-selected AVPlayer or MPVKit never silently crosses to the other core.
            XCTAssertEqual(PlayerEngineSettings.order(c, preferred: .avplayer), [.avplayer], c.rawValue)
            XCTAssertEqual(PlayerEngineSettings.order(c, preferred: .mpv), [.mpv], c.rawValue)
        }
        XCTAssertEqual(PlayerEngineSettings.order(.hls, preferred: .avplayer), [.avplayer])
        XCTAssertEqual(PlayerEngineSettings.order(.hls, preferred: .mpv), [.mpv])

        // Codec pre-selection in Auto mode: VP9 / DV Profile 7 / DTS / 4K Dolby route straight to MPVKit.
        let vp9Stream = HGStream(quality: "4K", url: "https://cdn.example/v.mp4", key: "", width: 3840, height: 2160, codec: "vp9", kind: .mp4Clear)
        XCTAssertEqual(PlayerEngineSettings.order(.mp4, preferred: .auto, stream: vp9Stream), [.mpv, .avplayer])
        XCTAssertEqual(PlayerEngineSettings.order(.mp4, preferred: .avplayer, stream: vp9Stream), [.avplayer])

        let hevc4k = HGStream(quality: "4K", url: "https://cdn.example/4k.m3u8", key: "", width: 3840, height: 2160, codec: "hevc", kind: .hls)
        XCTAssertEqual(PlayerEngineSettings.order(.hls, preferred: .auto, stream: hevc4k), [.avplayer, .mpv])

        // Session decoder memory: once 4K on a host fails AVPlayer decoding, subsequent episodes jump straight to MPVKit
        // while 1080P on the same host continues preferring AVPlayer.
        let h1080 = HGStream(quality: "1080P", url: "https://cdn.example/1080.m3u8", key: "", width: 1920, height: 1080, codec: "h264", kind: .hls)
        PlayerEngineSettings.rememberAVPlayerDecoderFailure(sourceKey: "tvbox", host: "cdn.example", stream: hevc4k)
        XCTAssertTrue(PlayerEngineSettings.shouldPreferMPVFromMemory(sourceKey: "tvbox", host: "cdn.example", stream: hevc4k))
        XCTAssertFalse(PlayerEngineSettings.shouldPreferMPVFromMemory(sourceKey: "tvbox", host: "cdn.example", stream: h1080))
        XCTAssertEqual(PlayerEngineSettings.order(.hls, preferred: .auto, stream: hevc4k, preferMPV: true), [.mpv, .avplayer])
    }

    func testDecoderFailureClassificationSeparatesNetworkAndCodecErrors() {
        XCTAssertTrue(PlaybackCoordinator.isDecoderFailure(AVError(.decoderNotFound)))
        XCTAssertTrue(PlaybackCoordinator.isDecoderFailure(AVError(.formatUnsupported)))
        XCTAssertTrue(PlaybackCoordinator.isDecoderFailure(AVError(.fileFormatNotRecognized)))
        XCTAssertTrue(PlaybackCoordinator.isDecoderFailure(NSError(
            domain: AVFoundationErrorDomain,
            code: AVError.unknown.rawValue,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: "CoreMediaErrorDomain", code: -12911)]
        )))
        XCTAssertFalse(PlaybackCoordinator.isDecoderFailure(URLError(.timedOut)))
        XCTAssertFalse(PlaybackCoordinator.isDecoderFailure(URLError(.cannotConnectToHost)))
        XCTAssertFalse(PlaybackCoordinator.isDecoderFailure(NSError(domain: "CoreMediaErrorDomain", code: -12660)))
        XCTAssertTrue(PlaybackCoordinator.sourceIsDead(NSError(domain: "CoreMediaErrorDomain", code: -12661)))
    }

    func testContainerDetection() throws {
        func c(_ s: String, _ stream: HGStream? = nil) throws -> MediaContainer { MediaContainer.of(try XCTUnwrap(URL(string: s)), stream: stream) }
        XCTAssertEqual(try c("https://v.example/a/index.m3u8?x=1"), .hls)
        XCTAssertEqual(try c("http://127.0.0.1:1/abcd/p.m3u8?u=x"), .hls)
        XCTAssertEqual(try c("https://v.example/play.php?url=https://x/a.m3u8"), .hls)
        XCTAssertEqual(try c("https://v.example/a.mp4"), .mp4)
        XCTAssertEqual(try c("https://v.example/a.flv?auth=1"), .ffmpeg)
        XCTAssertEqual(try c("https://v.example/a.mkv"), .ffmpeg)
        XCTAssertEqual(try c("rtmp://l.example/app/s"), .ffmpeg)
        XCTAssertEqual(try c("rtsp://l.example/s"), .ffmpeg)
        XCTAssertEqual(try c("https://v.example/a.mpd"), .dash)
        XCTAssertEqual(try c("https://v.example/live/1"), .unknown)
        // The source's MIME hint wins over the URL; a plain "mp4" tag on an extensionless link proves nothing.
        let hinted = HGStream(url: "https://v.example/live/1", key: "", kind: .mp4Clear, format: "application/x-mpegURL")
        XCTAssertEqual(try c(hinted.url, hinted), .hls)
        XCTAssertEqual(try c("https://v.example/live/1", HGStream(url: "https://v.example/live/1", key: "", kind: .mp4Clear)), .unknown)
        XCTAssertEqual(try c("https://v.example/x", HGStream(url: "https://v.example/x", key: "", kind: .hls)), .hls)
        // Hongguo CDN URLs carry `mime_type=video_mp4` in query without `.mp4` path extension.
        XCTAssertEqual(try c("https://v3-vod.hongguoduanju.com/abc123?mime_type=video_mp4&br=1200"), .mp4)
    }

    func testTVBoxStreamFormatPrefersExplicitContainerOverBoilerplateSpiderHint() {
        // Explicit path extensions win over generic spider boilerplate formats.
        let mkv = TVBoxEngine.resolveStreamFormat(url: "https://cdn.example.com/movie.mkv?token=1", spiderFormat: "application/x-mpegURL")
        XCTAssertFalse(mkv.hls)
        XCTAssertEqual(mkv.mime, "video/x-matroska")

        let mp4 = TVBoxEngine.resolveStreamFormat(url: "https://cdn.example.com/ep1.mp4", spiderFormat: "application/x-mpegURL")
        XCTAssertFalse(mp4.hls)
        XCTAssertEqual(mp4.mime, "video/mp4")

        // Unknown spider hint ("application/octet-stream") falls back to URL HLS markers.
        let hls = TVBoxEngine.resolveStreamFormat(url: "https://m3u8.example.com/m3u8/109301?auth=1&.m3u8", spiderFormat: "application/octet-stream")
        XCTAssertTrue(hls.hls)
        XCTAssertEqual(hls.mime, "application/x-mpegURL")

        // Extensionless stream still honors valid spider MIME hint.
        let live = TVBoxEngine.resolveStreamFormat(url: "https://live.example.com/channel/1", spiderFormat: "application/x-mpegURL")
        XCTAssertTrue(live.hls)
        XCTAssertEqual(live.mime, "application/x-mpegURL")
    }

    func testContainerSniffing() {
        XCTAssertEqual(MediaContainer.sniff(Data("\u{FEFF}#EXTM3U\n#EXTINF:1,\n".utf8)), .hls)
        XCTAssertEqual(MediaContainer.sniff(Data([0, 0, 0, 0x20]) + Data("ftypisom".utf8)), .mp4)
        XCTAssertEqual(MediaContainer.sniff(Data("FLV".utf8) + Data([1, 5, 0, 0])), .ffmpeg)
        XCTAssertEqual(MediaContainer.sniff(Data([0x1A, 0x45, 0xDF, 0xA3, 0])), .ffmpeg)
        var ts = Data(count: 376); ts[0] = 0x47; ts[188] = 0x47
        XCTAssertEqual(MediaContainer.sniff(ts), .ffmpeg)
        XCTAssertEqual(MediaContainer.sniff(Data("<html><body>".utf8)), .unknown)
        XCTAssertEqual(MediaContainer.sniff(Data()), .unknown)
    }

    func testDeadSourcesSkipTheOtherCore() {
        XCTAssertTrue(PlaybackCoordinator.sourceIsDead(URLError(.cannotFindHost)))
        XCTAssertTrue(PlaybackCoordinator.sourceIsDead(URLError(.cannotConnectToHost)))
        XCTAssertTrue(PlaybackCoordinator.sourceIsDead(URLError(.notConnectedToInternet)))
        XCTAssertTrue(PlaybackCoordinator.sourceIsDead(NSError(domain: "AVFoundationErrorDomain", code: -11800,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: "CoreMediaErrorDomain", code: -12938)])))
        // Timeouts and AVPlayer Range-probe BadServerResponse must allow MPVKit fallback on the same source.
        XCTAssertFalse(PlaybackCoordinator.sourceIsDead(URLError(.timedOut)))
        XCTAssertFalse(PlaybackCoordinator.sourceIsDead(URLError(.badServerResponse)))
        XCTAssertFalse(PlaybackCoordinator.sourceIsDead(NSError(domain: "AVFoundationErrorDomain", code: -11828)))
        XCTAssertFalse(PlaybackCoordinator.sourceIsDead(nil))
    }

    func testExternalSubtitleParsing() {
        let srt = "1\r\n00:00:01,000 --> 00:00:02,500\r\n<i>第一句</i>\r\n第二行\r\n\r\n2\r\n00:01:00,000 --> 00:01:01,000\r\n第二句\r\n"
        let a = ExternalSubtitles.parse(Data(srt.utf8), format: "application/x-subrip", name: "a.srt")
        XCTAssertEqual(a.map(\.text), ["第一句\n第二行", "第二句"])
        XCTAssertEqual(a[0].start, 1, accuracy: 0.001); XCTAssertEqual(a[0].end, 2.5, accuracy: 0.001); XCTAssertEqual(a[1].start, 60, accuracy: 0.001)
        let vtt = "WEBVTT\n\n00:01.000 --> 00:02.000 align:start\nhello\n"
        XCTAssertEqual(ExternalSubtitles.parse(Data(vtt.utf8), format: nil, name: "a.vtt"), [.init(start: 1, end: 2, text: "hello")])
        let ass = "[Script Info]\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:03.00,0:00:04.50,Default,,0,0,0,,{\\an8}一\\N二,三\n"
        XCTAssertEqual(ExternalSubtitles.parse(Data(ass.utf8), format: nil, name: "a.ass"), [.init(start: 3, end: 4.5, text: "一\n二,三")])
    }

    @MainActor
    func testExternalSubtitlesAttachAndPreferredTrackSelection() {
        let ext = ExternalSubtitles()
        ext.attach([
            HGSubtitle(name: "English (SRT)", url: "https://110.42.52.12/en.srt", language: "en", format: "srt"),
            HGSubtitle(name: "简体中文 (VTT)", url: "https://110.42.52.12/zh.vtt", language: "zh", format: "vtt"),
        ])
        XCTAssertEqual(ext.tracks.count, 2)
        XCTAssertEqual(ext.tracks.map(\.title), ["English (SRT)", "简体中文 (VTT)"])
        XCTAssertEqual(ext.preferredTrackID(), ExternalSubtitles.idBase + 1)

        ext.attach([
            HGSubtitle(name: "日本語 (ASS)", url: "https://110.42.52.12/ja.ass", language: "ja", format: "ass"),
        ])
        XCTAssertEqual(ext.preferredTrackID(), ExternalSubtitles.idBase)
    }

    func testDanmakuFileParsing() {
        let xml = "<?xml version=\"1.0\"?><i><d p=\"2.5,1,25,16711680,0,0,0,0\">红</d><d p=\"1,5,25,16777215\">顶 &amp; 部</d><d p=\"x\">坏</d></i>"
        let a = DanmakuFile.parse(Data(xml.utf8))
        XCTAssertEqual(a.map(\.text), ["顶 & 部", "红"])
        XCTAssertEqual(a[0].mode, .top); XCTAssertEqual(a[1].color, "#FF0000")
        let json = "{\"danmuku\":[[3,\"right\",\"#00FF00\",\"u\",\"绿\"]]}"
        XCTAssertEqual(DanmakuFile.parse(Data(json.utf8)).first?.color, "#00FF00")
    }

    func testPlaybackIdleTimerPolicyKeepsScreenAwakeOnlyWhileActivelyPlayingVideo() {
        XCTAssertTrue(PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
            paused: false, pipActive: false, backgrounded: false, sceneActive: true, isAudioOnly: false
        ))
        XCTAssertFalse(PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
            paused: true, pipActive: false, backgrounded: false, sceneActive: true, isAudioOnly: false
        ))
        XCTAssertFalse(PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
            paused: false, pipActive: true, backgrounded: false, sceneActive: true, isAudioOnly: false
        ))
        XCTAssertFalse(PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
            paused: false, pipActive: false, backgrounded: true, sceneActive: true, isAudioOnly: false
        ))
        XCTAssertFalse(PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
            paused: false, pipActive: false, backgrounded: false, sceneActive: false, isAudioOnly: false
        ))
        XCTAssertFalse(PlaybackIdleTimerPolicy.shouldKeepScreenAwake(
            paused: false, pipActive: false, backgrounded: false, sceneActive: true, isAudioOnly: true
        ))
    }

    func testEpisodeFeedSyncMathIgnoresRotationHeightChangesAndSelectsUserSwipe() {
        let now = Date()
        // Rotation changed pageHeight from 852 -> 393 before sync completed: must NOT select a new episode.
        XCTAssertNil(EpisodeFeedSyncMath.shouldSelectOnSettle(
            alignedOnce: true,
            userInitiatedScroll: false,
            now: now,
            programmaticScrollUntil: now.addingTimeInterval(-1),
            pageHeight: 393,
            syncedPageHeight: 852,
            count: 20,
            lastOffsetY: 5 * 852,
            current: 5
        ))
        // Even if scroll phase fired without user drag, stale height mismatch is rejected.
        XCTAssertNil(EpisodeFeedSyncMath.shouldSelectOnSettle(
            alignedOnce: true,
            userInitiatedScroll: true,
            now: now,
            programmaticScrollUntil: now.addingTimeInterval(-1),
            pageHeight: 393,
            syncedPageHeight: 852,
            count: 20,
            lastOffsetY: 5 * 852,
            current: 5
        ))
        // Genuine user swipe at matched pageHeight selects the landed episode.
        XCTAssertEqual(EpisodeFeedSyncMath.shouldSelectOnSettle(
            alignedOnce: true,
            userInitiatedScroll: true,
            now: now,
            programmaticScrollUntil: now.addingTimeInterval(-1),
            pageHeight: 393,
            syncedPageHeight: 393,
            count: 20,
            lastOffsetY: 6 * 393,
            current: 5
        ), 6)
    }
}
