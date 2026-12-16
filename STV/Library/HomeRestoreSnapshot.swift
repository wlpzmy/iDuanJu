import CryptoKit
import Foundation

/// 同步恢复前后的状态指纹：内容一致就说明这一轮恢复没有实际改动，首页不必清缓存、也不必刷新。
///
/// 覆盖恢复会改写的本机数据：参与同步的默认项、插件目录里每个文件的内容、TVBox 配置。
/// 只比路径或时间戳不够 —— 同版本插件被整体替换时 `index.json` 可能原样不动，只有脚本内容变了。
struct HomeRestoreSnapshot: Equatable {
    /// 导出上限内的小文件才读内容做哈希，超出的只记长度。
    private static let maxHashedFileBytes = 8 << 20
    private static let tvboxStateName = "tvbox_store_v2.json"

    private var defaults: String
    private var files: String

    /// 默认项在内存里读；插件与 TVBox 文件放后台线程读内容并哈希，主线程不做磁盘 I/O。
    static func capture() async -> HomeRestoreSnapshot {
        let defaults = await MainActor.run { canonicalDefaults() }
        let files = await Task.detached(priority: .utility) { fileDigest() }.value
        return HomeRestoreSnapshot(defaults: defaults, files: files)
    }

    func differs(from other: HomeRestoreSnapshot) -> Bool { self != other }
}

private extension HomeRestoreSnapshot {
    /// 与导出侧同一套过滤规则，保证比对的正是恢复会写回的那些键。
    static func canonicalDefaults() -> String {
        let all = UserDefaults.standard.dictionaryRepresentation()
            .filter { AppBackup.shouldBackupDefaultsKey($0.key) }
        return all.keys.sorted()
            .map { "\($0)=\(canonicalValue(all[$0] ?? ""))" }
            .joined(separator: "\n")
    }

    static func fileDigest() -> String {
        let state = TVBoxStore.backupRoot.appendingPathComponent(tvboxStateName)
        let lines = pluginFileSignatures() + ["tvbox/\(tvboxStateName)=\(signature(of: state, normalizeJSON: true) ?? "")"]
        return lines.sorted().joined(separator: "\n")
    }

    /// 插件目录下每个文件的相对路径与内容签名：同版本插件被整体替换时，索引可以完全不变。
    static func pluginFileSignatures() -> [String] {
        let root = PluginPaths.root
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return [] }
        var out: [String] = []
        for case let url as URL in walker {
            let fileName = url.lastPathComponent
            if fileName == "plugin.log" || fileName == "log.txt" { continue }
            let isIndex = url.path == root.appendingPathComponent("index.json").path
            guard let sig = signature(of: url, normalizeJSON: isIndex) else { continue }
            out.append("plugins\(url.path.dropFirst(root.path.count))=\(sig)")
        }
        return out
    }

    /// 小文件读内容做 SHA-256；超过导出上限的只记长度，避免为比对整读大文件。
    static func signature(of url: URL, normalizeJSON: Bool) -> String? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
        let size = values.fileSize ?? 0
        guard size <= maxHashedFileBytes, let data = try? Data(contentsOf: url) else { return "size:\(size)" }
        let bytes = normalizeJSON ? canonicalJSON(data).map { Data($0.utf8) } ?? data : data
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return "\(bytes.count):\(digest)"
    }

    /// 取值规范化：字典按键排序、JSON 数据统一键顺序，避免编码顺序差异被当成内容变化。
    static func canonicalValue(_ value: Any) -> String {
        if let data = value as? Data { return canonicalJSON(data) ?? data.base64EncodedString() }
        if let dict = value as? [String: Any] {
            let body = dict.keys.sorted().map { "\($0)=\(canonicalValue(dict[$0] ?? ""))" }
            return "{" + body.joined(separator: "|") + "}"
        }
        if let list = value as? [Any] { return "[" + list.map { canonicalValue($0) }.joined(separator: "|") + "]" }
        return String(describing: value)
    }

    static func canonicalJSON(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let out = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .fragmentsAllowed])
        else { return nil }
        return String(decoding: out, as: UTF8.self)
    }
}
