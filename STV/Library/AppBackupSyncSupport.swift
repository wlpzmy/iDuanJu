import Foundation

/// `AppBackup` 为 WebDAV 三方合并提供的恢复辅助：删除合并结果里没有的本机条目、按 id 更新列表、归档容错解码。
extension AppBackup {
    private static let musicField = "music"
    private static let musicTrackListFields = ["favorites", "recents"]
    private static let musicPlaylistsField = "playlists"
    private static let playlistTracksField = "tracks"

    // MARK: 删除合并结果里没有的条目

    /// 先于文件恢复执行：卸载合并结果里没有的插件（`PluginStore` 同步写 `index.json`，不会覆盖随后合并进来的记录）。
    @MainActor
    static func removePluginsBeforeRestore(_ removals: SyncRemovals) {
        let ids = removals.ids(in: SyncArchiveDoc.CollectionName.pluginBundles)
        guard !ids.isEmpty else { return }
        PluginStore.shared.uninstallBatch(ids)
    }

    /// 先于 `mergeDefaults` / `applyPortable` 执行：删除本机多出的键与条目。
    @MainActor
    static func applyRemovalsBeforeMerge(_ removals: SyncRemovals) {
        guard !removals.isEmpty else { return }
        for key in removals.defaultsKeys { UserDefaults.standard.removeObject(forKey: key) }
        filterStored(key: "stv.cms.sites", removing: removals.ids(in: SyncArchiveDoc.CollectionName.cmsSites), id: \CMSSite.key)
        filterStored(key: PluginStore.subsKey, removing: removals.ids(in: SyncArchiveDoc.CollectionName.pluginSubscriptions), id: \PluginSubscription.url)
        filterStored(key: "stv.tg.channels", removing: removals.ids(in: SyncArchiveDoc.CollectionName.tgChannels), id: \TGChannel.id)
        filterStored(key: "stv.home.folders", removing: removals.ids(in: SyncArchiveDoc.CollectionName.homeFolders), id: \HomeFolder.id)
        let legadoIDs = removals.ids(in: SyncArchiveDoc.CollectionName.legadoSources)
        if !legadoIDs.isEmpty { LegadoSourceStore.shared.remove(legadoIDs) }
    }

    private static func filterStored<T: Codable>(key: String, removing ids: Set<String>, id: (T) -> String) {
        let defaults = UserDefaults.standard
        guard !ids.isEmpty,
              let data = defaults.data(forKey: key),
              let list = try? JSONDecoder().decode([T].self, from: data) else { return }
        let kept = list.filter { !ids.contains(id($0)) }
        guard let encoded = try? JSONEncoder().encode(kept) else { return }
        defaults.set(encoded, forKey: key)
    }

    // MARK: 按 id 更新

    /// 恢复内容在前、按 id 去重；本机已有的条目由 `update` 写入可同步字段，保留 portable 未携带的本机字段（缓存、头像等）。
    static func upsertByID<T>(_ incoming: [T], into current: [T], id: (T) -> String, update: (T, T) -> T) -> [T] {
        var localByID: [String: T] = [:]
        for item in current where localByID[id(item)] == nil { localByID[id(item)] = item }
        var seen = Set<String>()
        var out: [T] = []
        for item in incoming where seen.insert(id(item)).inserted {
            out.append(localByID[id(item)].map { update($0, item) } ?? item)
        }
        for item in current where seen.insert(id(item)).inserted {
            out.append(item)
        }
        return out
    }

    // MARK: 容错解码

    /// 丢弃 `portable` 中无法解码的字段；音乐段先逐条过滤收藏、最近播放与歌单曲目，仍失败再整段丢弃。
    nonisolated static func sanitizedPortable(_ portable: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in portable {
            let candidate: Any? = key == musicField ? sanitizedMusic(value) : value
            guard let candidate, decodes(PortableData.self, [key: candidate]) else { continue }
            out[key] = candidate
        }
        return out
    }

    private nonisolated static func sanitizedMusic(_ value: Any) -> Any? {
        guard var music = value as? [String: Any] else { return nil }
        for field in musicTrackListFields {
            music[field] = (music[field] as? [Any])?.filter { decodes(PortableData.MusicTrackItem.self, $0) }
        }
        music[musicPlaylistsField] = (music[musicPlaylistsField] as? [Any])?.compactMap(sanitizedPlaylist)
        return music
    }

    private nonisolated static func sanitizedPlaylist(_ value: Any) -> Any? {
        guard var playlist = value as? [String: Any] else { return nil }
        playlist[playlistTracksField] = (playlist[playlistTracksField] as? [Any])?.filter { decodes(PortableData.MusicTrackItem.self, $0) }
        return decodes(PortableData.MusicPlaylistItem.self, playlist) ? playlist : nil
    }

    private nonisolated static func decodes<T: Decodable>(_ type: T.Type, _ value: Any) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]) else { return false }
        return (try? JSONDecoder().decode([T].self, from: data)) != nil
    }
}
