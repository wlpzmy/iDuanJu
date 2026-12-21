import SwiftUI

/// The blocklists behind `ContentFilter`. The defaults ship with the app and are only a seed: every user can
/// trim or extend them from 我的 → 内容过滤词表, the words live in UserDefaults, and the host applies them to
/// every plugin / 采集站 / TVBox / 黄果 result without asking the plugin (plugins cannot opt out).
struct ContentFilterRules {
    var cjk: [String]
    var latin: [String]
    var nonConsent: [String]
    /// nil when `latin` is empty — an empty alternation would match every string.
    let latinRegex: NSRegularExpression?

    init(cjk: [String], latin: [String], nonConsent: [String]) {
        self.cjk = cjk
        self.latin = latin
        self.nonConsent = nonConsent
        let alt = latin
            .map { NSRegularExpression.escapedPattern(for: $0).replacingOccurrences(of: " ", with: "\\s+") }
            .joined(separator: "|")
        latinRegex = alt.isEmpty ? nil
            : try? NSRegularExpression(pattern: "(?<![a-z0-9])(" + alt + ")(?![a-z0-9])", options: [.caseInsensitive])
    }

    /// Anything tagged or titled as involving minors is dropped.
    func blocks(_ texts: [String]) -> Bool {
        for t in texts where !t.isEmpty {
            let s = t.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            if cjk.contains(where: { s.localizedCaseInsensitiveContains($0) }) { return true }
            if let latinRegex, latinRegex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { return true }
        }
        return false
    }

    /// Same rule as Android `Huangguo.blocked`: the minors list plus non-consent themes.
    func blocksWithTheme(_ texts: [String]) -> Bool {
        if blocks(texts) { return true }
        return texts.contains { t in
            !t.isEmpty && nonConsent.contains { !$0.isEmpty && t.localizedCaseInsensitiveContains($0) }
        }
    }
}

/// Holds the user-editable lists. Reads are lock-guarded because providers filter on their own queues;
/// writes come from the settings page on the main actor.
final class ContentFilterStore: ObservableObject {
    static let shared = ContentFilterStore()

    // MARK: defaults (seed + 恢复默认)

    static let defaultCJK: [String] = ["未成年", "幼女", "幼童", "幼儿", "幼児", "儿童", "兒童", "萝莉", "蘿莉", "ロリ", "ショタ", "正太", "小学生", "小學生",
                                       "中学生", "中學生", "初中", "女子中学", "女子小学", "童女", "炼铜", "煉銅", "女高中生", "高中生", "女子校生", "女子高生", "女子中学生", "学生妹", "學生妹", "JK制服"]
    static let defaultLatin: [String] = ["loli", "lolis", "lolicon", "shota", "shotacon", "toddler", "toddlers", "underage", "under age", "preteen", "pre teen",
                                         "child", "children", "kid", "kids", "minor", "minors", "jailbait", "elementary school", "middle school", "junior high",
                                         "schoolgirl", "schoolgirls", "school girl", "school girls", "schoolboy", "school boy", "jk", "jc", "teen", "teens", "age regression", "high school girl", "highschool girl", "joshikousei", "joshi kousei", "jogakusei", "jogakuin", "joshikou", "joshi chuugakusei", "little girl", "little boy"]
    static let defaultNonConsent: [String] = ["强奸", "強姦", "强暴", "強暴", "迷奸", "迷姦", "轮奸", "輪姦", "下药", "下藥", "迷药", "迷藥", "催眠", "胁迫", "脅迫", "强迫", "強迫", "被迫",
                                              "肉偿", "肉償", "凌辱", "侵犯", "猥亵", "猥褻", "非自愿", "囚禁", "绑架", "綁架", "偷拍", "盗摄", "醉奸", "睡奸", "性奴", "调教", "調教", "rape", "forced", "drugged", "hypno"]

    private enum Key {
        static let cjk = "stv.contentFilter.cjk"
        static let latin = "stv.contentFilter.latin"
        static let nonConsent = "stv.contentFilter.nonConsent"
        static let updatedAt = "stv.contentFilter.updatedAt"
    }

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var current: ContentFilterRules

    @Published private(set) var cjk: [String]
    @Published private(set) var latin: [String]
    @Published private(set) var nonConsent: [String]
    private(set) var updatedAtMs: Int64

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let c = Self.load(defaults, Key.cjk, Self.defaultCJK)
        let l = Self.load(defaults, Key.latin, Self.defaultLatin)
        let n = Self.load(defaults, Key.nonConsent, Self.defaultNonConsent)
        cjk = c
        latin = l
        nonConsent = n
        updatedAtMs = Int64(defaults.double(forKey: Key.updatedAt))
        current = ContentFilterRules(cjk: c, latin: l, nonConsent: n)
    }

    var rules: ContentFilterRules {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    var isDefault: Bool {
        cjk == Self.defaultCJK && latin == Self.defaultLatin && nonConsent == Self.defaultNonConsent
    }

    /// Nothing is filtered when both minors lists are empty.
    var isMinorsFilterOff: Bool { cjk.isEmpty && latin.isEmpty }

    func save(cjk: [String], latin: [String], nonConsent: [String], updatedAtMs stamp: Int64? = nil) {
        let c = Self.normalize(cjk), l = Self.normalize(latin), n = Self.normalize(nonConsent)
        let ts = stamp ?? max(Int64(Date().timeIntervalSince1970 * 1000.0), self.updatedAtMs + 1)
        lock.lock()
        current = ContentFilterRules(cjk: c, latin: l, nonConsent: n)
        lock.unlock()
        self.cjk = c
        self.latin = l
        self.nonConsent = n
        self.updatedAtMs = ts
        for (key, words) in [(Key.cjk, c), (Key.latin, l), (Key.nonConsent, n)] {
            if let data = try? JSONEncoder().encode(words) { defaults.set(data, forKey: key) }
        }
        defaults.set(Double(ts), forKey: Key.updatedAt)
    }

    func reloadFromDefaults() {
        let c = Self.load(defaults, Key.cjk, Self.defaultCJK)
        let l = Self.load(defaults, Key.latin, Self.defaultLatin)
        let n = Self.load(defaults, Key.nonConsent, Self.defaultNonConsent)
        let ts = Int64(defaults.double(forKey: Key.updatedAt))
        lock.lock()
        current = ContentFilterRules(cjk: c, latin: l, nonConsent: n)
        lock.unlock()
        cjk = c
        latin = l
        nonConsent = n
        updatedAtMs = ts
    }

    func mergeFromSync(cjk: [String], latin: [String], nonConsent: [String], updatedAtMs incTs: Int64) {
        guard incTs > 0, incTs >= updatedAtMs else { return }
        save(cjk: cjk, latin: latin, nonConsent: nonConsent, updatedAtMs: incTs)
    }

    func resetToDefaults() {
        save(cjk: Self.defaultCJK, latin: Self.defaultLatin, nonConsent: Self.defaultNonConsent)
    }

    // MARK: text <-> words

    /// Trim, drop blanks, dedupe case-insensitively, keep the author's order/width/spacing.
    static func normalize(_ words: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for w in words {
            let s = w.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty || !seen.insert(s.lowercased()).inserted { continue }
            out.append(s)
        }
        return out
    }

    /// One word per line; commas / 、 / | are accepted as separators too.
    static func parse(_ text: String) -> [String] {
        normalize(text.components(separatedBy: CharacterSet(charactersIn: "\n,，、|;；")).map { $0 })
    }

    static func joined(_ words: [String]) -> String { words.joined(separator: "\n") }

    private static func load(_ d: UserDefaults, _ key: String, _ fallback: [String]) -> [String] {
        guard let data = d.data(forKey: key), let v = try? JSONDecoder().decode([String].self, from: data) else { return fallback }
        return v
    }
}

// MARK: - 我的 → 内容过滤词表

struct ContentFilterSettingsView: View {
    @ObservedObject private var store = ContentFilterStore.shared

    @State private var cjkText = ""
    @State private var latinText = ""
    @State private var nonConsentText = ""
    @State private var loaded = false
    @State private var toast: String?
    @Environment(\.colorScheme) private var scheme

    private var pendingCJK: [String] { ContentFilterStore.parse(cjkText) }
    private var pendingLatin: [String] { ContentFilterStore.parse(latinText) }
    private var pendingNonConsent: [String] { ContentFilterStore.parse(nonConsentText) }
    private var dirty: Bool {
        pendingCJK != store.cjk || pendingLatin != store.latin || pendingNonConsent != store.nonConsent
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("内容过滤词表")
                        .dsFont(17, .bold, relativeTo: .headline).foregroundStyle(STVTheme.text)
                    Text("插件、采集站、TVBox、黄果与漫画的结果都会按这份词表过滤：标题或标签命中任意一个词，该条结果直接丢弃。词表随本机保存，改完立即生效，不需要重启。")
                        .dsFont(12.5, relativeTo: .caption).foregroundStyle(STVTheme.secondary).lineSpacing(3)
                    Text("清空任意一组即等于关闭该组过滤；离线安装到新设备时本词表不会随备份迁移。")
                        .dsFont(12, relativeTo: .caption2).foregroundStyle(STVTheme.tertiary).lineSpacing(3)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).dsCard(20)

                editor(title: "未成年相关 · 中文", note: "命中标题 / 标签的简体、繁体、日文词。每行一个。",
                       text: $cjkText, count: pendingCJK.count, height: 220)

                editor(title: "未成年相关 · 拉丁字母", note: "按整词匹配（前置 / 后置不接字母数字），空格与连字符会自动兼容。每行一个。",
                       text: $latinText, count: pendingLatin.count, height: 200)

                editor(title: "非自愿题材", note: "只作用于黄果的剧集标题与副标题。每行一个。",
                       text: $nonConsentText, count: pendingNonConsent.count, height: 150)

                HStack(spacing: 12) {
                    Button { save() } label: {
                        Text(dirty ? "保存并立即生效" : "已是最新")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(dirty ? (scheme == .dark ? .black : .white) : STVTheme.tertiary)
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .background(Capsule().fill(dirty ? STVTheme.accent : STVTheme.glass))
                    }
                    .buttonStyle(PressScale())
                    .disabled(!dirty)

                    Button { reset() } label: {
                        MiniButtonLabel(title: "恢复默认", tint: STVTheme.secondary, ground: STVTheme.glass)
                    }
                    .buttonStyle(PressScale())
                    .disabled(store.isDefault && !dirty)
                }
                .padding(.top, 2)

                if let toast {
                    Text(toast).dsFont(12.5, relativeTo: .caption).foregroundStyle(STVTheme.accent)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 36)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear(perform: reload)
    }

    private func editor(title: String, note: String, text: Binding<String>, count: Int, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).dsFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(STVTheme.text)
                Spacer(minLength: 8)
                Text("\(count) 词").dsFont(12, relativeTo: .caption).foregroundStyle(count == 0 ? STVTheme.accent : STVTheme.tertiary)
            }
            Text(note).dsFont(12, relativeTo: .caption).foregroundStyle(STVTheme.secondary).lineSpacing(2)
            DSTextEditor(placeholder: "每行一个词", text: text, mono: true)
                .frame(height: height)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).dsCard(18)
    }

    private func reload() {
        cjkText = ContentFilterStore.joined(store.cjk)
        latinText = ContentFilterStore.joined(store.latin)
        nonConsentText = ContentFilterStore.joined(store.nonConsent)
        loaded = true
    }

    private func save() {
        store.save(cjk: pendingCJK, latin: pendingLatin, nonConsent: pendingNonConsent)
        reload()
        dismissKeyboard()
        flash(store.isMinorsFilterOff ? "已保存 · 未成年词表为空，当前不过滤" : "已保存 · 立即生效")
    }

    private func reset() {
        store.resetToDefaults()
        reload()
        flash("已恢复默认词表")
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func flash(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toast == text { withAnimation(.easeIn(duration: 0.2)) { toast = nil } }
        }
    }
}
