import Foundation

/// Which upstream a series comes from. All requests go directly from the device to that upstream.
/// Built-in sources are fixed; plugin sources are `p.<plugin id>` (JS plugins) or `cms.<key>` (苹果 CMS 采集站).
/// TVBox sources are `tvb.<site uid>` (点播站点, any spider type) and `tvl.<live uid>` (直播列表).
struct DramaSource: RawRepresentable, Hashable, Codable, Identifiable, Sendable {
    let rawValue: String
    init?(rawValue: String) {
        guard rawValue == "legado" || Self.builtins.contains(where: { $0.rawValue == rawValue })
                || (rawValue.hasPrefix("p.") && rawValue.count > 2) || (rawValue.hasPrefix("cms.") && rawValue.count > 4)
                || (rawValue.hasPrefix("tvb.") && rawValue.count > 4) || (rawValue.hasPrefix("tvl.") && rawValue.count > 4) else { return nil }
        self.rawValue = rawValue
    }
    private init(_ raw: String) { rawValue = raw }

    static let hongguo = DramaSource("hongguo")
    static let huangguo = DramaSource("huangguo")
    static let jable = DramaSource("jable")
    static let missav = DramaSource("missav")
    static let hanime1 = DramaSource("hanime1")
    static let supjav = DramaSource("supjav")
    static let eporner = DramaSource("eporner")
    static let xvideos = DramaSource("xvideos")
    static let xnxx = DramaSource("xnxx")
    static let pornhub = DramaSource("pornhub")
    static let youporn = DramaSource("youporn")
    static let redtube = DramaSource("redtube")
    static let hqporner = DramaSource("hqporner")
    static let legado = DramaSource("legado")
    static let telegram = DramaSource("telegram")
    static let builtins: [DramaSource] = [.hongguo, .huangguo, .jable, .missav, .hanime1, .supjav, .eporner, .xvideos, .xnxx, .pornhub, .youporn, .redtube, .hqporner, .telegram]

    static func plugin(_ id: String) -> DramaSource { DramaSource("p." + id) }
    static func cms(_ key: String) -> DramaSource { DramaSource("cms." + key) }
    static func tvbox(_ uid: String) -> DramaSource { DramaSource("tvb." + uid) }
    static func tvboxLive(_ uid: String) -> DramaSource { DramaSource("tvl." + uid) }
    /// JS plugin id when this is a plugin source.
    var pluginID: String? { rawValue.hasPrefix("p.") ? String(rawValue.dropFirst(2)) : nil }
    /// 苹果 CMS site key when this is a 采集站.
    var cmsKey: String? { rawValue.hasPrefix("cms.") ? String(rawValue.dropFirst(4)) : nil }
    /// TVBox 点播站点 uid (`TVBoxSite.uid`) when this is a TVBox VOD source.
    var tvboxUID: String? { rawValue.hasPrefix("tvb.") ? String(rawValue.dropFirst(4)) : nil }
    /// TVBox 直播列表 uid (`TVBoxLiveSource.uid`) when this is a live channel list.
    var tvboxLiveUID: String? { rawValue.hasPrefix("tvl.") ? String(rawValue.dropFirst(4)) : nil }
    var isTVBox: Bool { tvboxUID != nil || tvboxLiveUID != nil }
    var isDynamic: Bool { pluginID != nil || cmsKey != nil || isTVBox }

    var id: String { rawValue }
    var label: String {
        switch self {
        case .hongguo: "红果短剧"
        case .huangguo: "黄果短剧"
        case .jable: "Jable"
        case .missav: "MissAV"
        case .hanime1: "Hanime1"
        case .supjav: "SupJav"
        case .eporner: "Eporner"
        case .xvideos: "XVideos"
        case .xnxx: "XNXX"
        case .pornhub: "Pornhub"
        case .youporn: "YouPorn"
        case .redtube: "RedTube"
        case .hqporner: "HQPorner"
        case .legado: "视频书"
        case .telegram: "Telegram"
        default:
            if let p = pluginID { PluginStore.snapshot(p)?.manifest.name ?? "插件（已移除）" }
            else if let k = cmsKey { CMSStore.site(k)?.name ?? "采集站（已移除）" }
            else if let u = tvboxUID { TVBoxStore.site(u)?.name ?? "TVBox" }
            else if let u = tvboxLiveUID { TVBoxStore.live(u)?.name ?? "TVBox 直播" }
            else { rawValue }
        }
    }
}

struct HGSeries: Identifiable, Hashable, Codable {
    var source: DramaSource = .hongguo
    /// hongguo: numeric seriesId. huangguo: "<sub-source>:<sourceId>" reference.
    var seriesId: String
    var title: String
    var cover: String
    var rank: Int? = nil
    var subtitle: String? = nil
    var author: String? = nil
    var actors: [String] = []
    var episodeCount: Int = 0
    var duration: Int = 0
    var playCount: Int = 0
    var followCount: Int = 0
    var onlineTime: Int = 0
    var orientation: String? = nil
    var isNew: Bool = false
    var tags: [String] = []
    /// huangguo detail page URL, if any.
    var page: String? = nil
    var id: String { source.rawValue + ":" + seriesId }
    /// Long-video sites use 16:9 thumbnails; grids switch to 2 columns.
    /// Long-video sites use 16:9 thumbnails, except items that say otherwise (Hanime1 裏番/泡麵番 portrait covers).
    var isLandscapeCover: Bool { orientation == "portrait" ? false : source.isLongVideo }
}

struct HGEpisode: Identifiable, Hashable {
    let ep: Int
    /// hongguo: vid. huangguo: episode key.
    let vid: String
    let duration: Int
    let title: String
    var page: String? = nil
    var media: String? = nil
    var id: String { vid.isEmpty ? "ep\(ep)" : vid }
}

/// One playback line (线路) of a multi-line title: same episodes, different upstream (`vod_play_from`).
struct HGPlayLine: Hashable, Identifiable {
    let id: String
    let name: String
    let episodes: [HGEpisode]
}

/// External subtitle delivered together with a stream (TVBox `subs`).
struct HGSubtitle: Hashable {
    var name: String
    var url: String
    var language: String? = nil
    var format: String? = nil
    var headers: [String: String] = [:]
}

/// Ordered read-only content block returned by idj1 plugins (`detail().blocks`).
struct HGDetailBlock: Identifiable, Hashable {
    enum Kind: Hashable {
        case text(String, heading: Bool)
        case image(url: String, caption: String?)
        case video(url: String, format: String, poster: String?, headers: [String: String], caption: String?)
        case audio(url: String, format: String, poster: String?, headers: [String: String], caption: String?)
    }
    let id: String
    let kind: Kind
}

struct HGSeriesDetail: Hashable {
    var source: DramaSource = .hongguo
    let seriesId: String
    let title: String
    var cover: String = ""
    var desc: String = ""
    let author: String?
    let actors: [String]
    let onlineTime: Int
    let totalEps: Int
    let episodes: [HGEpisode]
    /// Same-franchise seasons / related series (hongguo). Empty when upstream has none.
    var relatedSeries: [HGSeries] = []
    /// Cast with celebrity ids (hongguo official web page). Empty when unknown.
    var cast: [HGCelebrity] = []
    var tags: [String] = []
    var favoriteCount: Int = 0
    var episodeLabel: String = ""
    /// Scheduled release timestamp (epoch seconds) for upcoming / reserved series (e.g. Hongguo next season).
    var releaseTime: Int = 0
    /// 观众评分 / 评分人数 / 全网热度 (官网 seriesSocialInfo)
    var rating: Double = 0
    var ratingCount: String = ""
    var hotText: String = ""
    /// All playback lines (TVBox / multi-line sources). Empty for single-line sources; `episodes` is always the default line.
    var lines: [HGPlayLine] = []
    /// Live channel list: `episodes` are channels (`page` = group name) and there is no timeline to seek.
    var isLive: Bool = false
    /// Optional ordered rich-content blocks (text / image / video) for idj1 plugins.
    var blocks: [HGDetailBlock] = []
    /// Optional secondary list items returned by `detail({ mode: "list", items })`.
    var nestedItems: [HGSeries] = []
    /// Pagination state for `detail({ mode: "list", items, hasMore, total, nextCursor })`.
    var nestedHasMore: Bool = false
    var nestedTotal: Int = 0
    var nestedNextPage: Int = 2
    var nestedNextCursor: String? = nil

    /// Effective scheduled release timestamp (epoch seconds): prefers `releaseTime`, falls back to parsing `"预计 YYYY-MM-DD 上线"` from `episodeLabel`.
    var effectiveReleaseTime: Int {
        if releaseTime > 0 { return releaseTime }
        return Self.parseReleaseDateFromLabel(episodeLabel)
    }

    var isUpcoming: Bool {
        guard episodes.isEmpty else { return false }
        let ts = effectiveReleaseTime
        if ts > Int(Date().timeIntervalSince1970) { return true }
        return episodeLabel.contains("预约") || episodeLabel.contains("暂未上线")
    }

    var releaseDateLabel: String? {
        let ts = effectiveReleaseTime
        guard ts > 0 else { return nil }
        let cal = Calendar.current
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let nowYear = cal.component(.year, from: Date())
        guard let y = comps.year, let m = comps.month, let d = comps.day else { return nil }
        return y == nowYear ? "预计 \(m) 月 \(d) 日上线" : "预计 \(y) 年 \(m) 月 \(d) 日上线"
    }

    static func parseReleaseDateFromLabel(_ label: String) -> Int {
        guard let r = label.range(of: #"\b(20\d{2})-(\d{1,2})-(\d{1,2})\b"#, options: .regularExpression) else { return 0 }
        let parts = label[r].split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return 0 }
        var comps = DateComponents()
        comps.year = parts[0]; comps.month = parts[1]; comps.day = parts[2]; comps.hour = 10; comps.minute = 0
        guard let d = Calendar.current.date(from: comps) else { return 0 }
        return Int(d.timeIntervalSince1970)
    }
}

/// A celebrity (actor) from a plugin or catalog source. `pluginID` identifies which plugin owns `id`.
struct HGCelebrity: Hashable, Codable, Identifiable {
    var id: String
    var name: String
    var avatar: String = ""
    /// e.g. "饰 霍衍"
    var role: String = ""
    var intro: String = ""
    var pluginID: String? = nil
}

struct HGActorProfile: Hashable {
    var actor: HGCelebrity
    var related: [HGCelebrity]
}

struct HGActorWorks: Hashable {
    var items: [HGSeries]
    var total: Int
}

struct HGFilterOption: Hashable, Identifiable { let id: String; let name: String }
struct HGFilterRow: Hashable, Identifiable { let type: String; let name: String; let selectType: Int?; let items: [HGFilterOption]; var id: String { type } }
struct HGPanel { let rows: [HGFilterRow] }

struct HGPage {
    var items: [HGSeries]
    var hasMore: Bool
    var nextOffset: Int?
    var nextCursor: String?
    var sessionId: String?
}

struct HGStreamAudio: Hashable {
    var codec: String?; var profile: String?; var language: String?; var channels: Int?; var sampleRate: Int?; var bitrate: Int?
}

enum MediaKind: String, Hashable {
    case mp4Cenc = "MP4 (CENC AES-CTR)", mp4Clear = "MP4", hls = "HLS", hlsAES = "HLS (AES-128)"
    var isProgressiveMP4: Bool { self == .mp4Clear || self == .mp4Cenc }
}

struct HGStream: Hashable, Identifiable {
    var streamId: String?
    var quality: String?
    var url: String
    /// hongguo: 32-hex CENC content key ("" = clear). huangguo: HLS AES-128 key hex if known.
    var key: String
    var width: Int? = nil
    var height: Int? = nil
    var codec: String? = nil
    var size: Int? = nil
    var bitrate: Int? = nil
    var audio: HGStreamAudio? = nil
    var kind: MediaKind = .mp4Cenc
    var backupURL: URL? = nil
    var headers: [String: String] = [:]
    var subtitles: [HGSubtitle] = []
    /// MIME hint from the source (TVBox `format`), used to pick the playback core before opening the URL.
    var format: String? = nil
    /// TVBox: whether this stream may be on the local network (see `LanPolicy`); nil = no policy.
    var lan: Bool? = nil
    /// Optional pre-resolved/rewritten HLS playlist text (e.g. plugins decrypting out-of-band AES-128 keys).
    var hlsManifest: String? = nil
    var id: String { streamId ?? quality ?? url }
}

struct HGResolvedVideo: Hashable {
    let vid: String
    let url: String?
    let key: String?
    let duration: Double?
    let expiresAt: Int?
    let err: String?
    let streams: [HGStream]
    var note: String? = nil
    /// TVBox 弹幕 (XML / JSON) address, when the source provides one.
    var danmaku: String? = nil
}
