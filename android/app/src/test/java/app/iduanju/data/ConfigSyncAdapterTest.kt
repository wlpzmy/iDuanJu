package app.iduanju.data

import app.iduanju.core.sync.CanonicalJson
import app.iduanju.core.sync.SyncBaseline
import app.iduanju.core.sync.ThreeWayMerger
import app.iduanju.core.util.Base64Codec
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 归档 ⇄ 三方合并文档的纯 JSON 部分：分组与集合的建模、写回 R' 时的单一权威来源。 */
class ConfigSyncAdapterTest {
    private val merger = ThreeWayMerger()

    @Test
    fun nativePrefsBecomeCompleteGroupsWithoutOwnedOrLocalKeys() {
        val doc = ConfigDocExtractor.extract(archive(nativePrefs(), JSONObject()))
        val idj = doc.groups.getValue("android:idj")
        assertTrue(idj.isComplete)
        assertEquals(setOf("stv.danmaku.opacity", "stv.tg.filterMode"), idj.values.keys)
        assertEquals(setOf("lineChoice"), doc.groups.getValue("android:library").values.keys)
        assertEquals(setOf("reader.offset.s|u.3"), doc.groups.getValue("android:novel").values.keys)
        assertTrue("每个 prefs 文件都算完整快照", AppBackup.BACKUP_PREFS.all { doc.groups.containsKey("android:$it") })
        assertEquals(setOf("r1"), doc.collections.getValue("android:idj/stv.tg.rules").keys)
    }

    @Test
    fun portableCollectionsUseSharedIdsAndSkipCookies() {
        val doc = ConfigDocExtractor.extract(archive(nativePrefs(), portable()))
        assertEquals(listOf("ch_a", "ch_b"), doc.collections.getValue("tgChannels").keys.toList())
        assertEquals(listOf("a", "b"), doc.collections.getValue("cmsSites").keys.toList())
        assertEquals(setOf("r1"), doc.collections.getValue("tvboxRepos").keys)
        assertEquals(setOf("d1"), doc.collections.getValue("tvboxDepots").keys)
        assertEquals("\"r1\"", doc.groups.getValue("tvbox").values["active"])
        assertEquals("true", doc.groups.getValue("tvbox").values["allowLan"])
        assertFalse(doc.collections.getValue("pluginBundles").getValue("p1").containsKey("cookies"))
        assertEquals(setOf("f1"), doc.collections.getValue("homeFolders").keys)
        assertFalse(doc.groups.getValue("homePrefs").isComplete)
        assertFalse(doc.groups.getValue("homePrefs").values.containsKey("homeFolders"))
        assertEquals("true", doc.groups.getValue("portable").values["adStripEnabled"])
    }

    /** 用户报告的单设备场景：首次同步后本机关掉去广告、停用一个频道和一个采集站，云端还是旧值，同步后不能被还原。 */
    @Test
    fun localChangeSurvivesStaleRemote() {
        val remote = archive(nativePrefs(), portable())
        val base = SyncBaseline.hash(ConfigDocExtractor.extract(remote))
        val localPortable = portable().put("adStripEnabled", false)
        localPortable.getJSONArray("tgChannels").getJSONObject(0).put("enabled", false)
        localPortable.getJSONArray("cmsSites").getJSONObject(0).put("enabled", false)
        val local = ConfigDocExtractor.extract(archive(nativePrefs(), localPortable))
        val merged = merger.merge(local, base, ConfigDocExtractor.extract(remote), NOW)
        ConfigDocWriter.apply(remote, merged)
        val written = remote.getJSONObject("portable")
        assertFalse(written.getBoolean("adStripEnabled"))
        assertFalse(written.getJSONArray("tgChannels").getJSONObject(0).getBoolean("enabled"))
        assertFalse(written.getJSONArray("cmsSites").getJSONObject(0).getBoolean("enabled"))
    }

    @Test
    fun writeBackKeepsSingleAuthorityAndTombstones() {
        val remote = archive(nativePrefs(), portable())
        val local = ConfigDocExtractor.extract(archive(nativePrefs(), portable().put("tgChannels", JSONArray().put(channel("ch_a")))))
        val base = SyncBaseline.hash(ConfigDocExtractor.extract(remote))
        val merged = merger.merge(local, base, ConfigDocExtractor.extract(remote), NOW)
        ConfigDocWriter.apply(remote, merged)

        val portable = remote.getJSONObject("portable")
        assertEquals(1, portable.getJSONArray("tgChannels").length())
        assertEquals(NOW, portable.getJSONObject("configTombstones").getJSONObject("tgChannels").getLong("ch_b"))
        assertEquals("cookies 沿用云端，交给原有的 cookie 合并", 1, portable.getJSONArray("pluginBundles").getJSONObject(0).getJSONArray("cookies").length())
        val pluginFiles = remote.getJSONObject("pluginFiles")
        assertFalse("与 pluginBundles 同 id 的目录不再覆盖", pluginFiles.has("p1"))
        assertTrue(pluginFiles.has("big"))

        val idj = decodeNative(remote).getJSONObject("idj")
        assertFalse("采集站只认 portable", idj.has("stv.cms.sites"))
        val tvboxState = JSONObject(String(Base64Codec.decode(remote.getJSONObject("tvboxFiles").getString("tvbox_store_v2.json"))))
        assertEquals("r1", tvboxState.getJSONArray("repos").getJSONObject(0).getString("id"))
        assertEquals("d1", tvboxState.getJSONArray("depots").getJSONObject(0).getString("id"))
        assertFalse(idj.has("gate.adult"))
        assertFalse(idj.has("stv.tg.rules"))
        assertTrue("时间戳键原样保留", idj.has("stv.manga.favorites"))
        assertEquals(listOf("big"), pluginIndexIds(idj))
        assertTrue(decodeNative(remote).getJSONObject("library").has("history"))
    }

    @Test
    fun remoteTombstoneDeletesUntouchedLocalItem() {
        val remotePortable = portable().put("tgChannels", JSONArray().put(channel("ch_a")))
            .put("configTombstones", JSONObject().put("tgChannels", JSONObject().put("ch_b", NOW - 1)))
        val remote = archive(nativePrefs(), remotePortable)
        val localDoc = ConfigDocExtractor.extract(archive(nativePrefs(), portable()))
        val merged = merger.merge(localDoc, null, ConfigDocExtractor.extract(remote), NOW)
        assertNull(merged.item("tgChannels", "ch_b"))
        ConfigDocWriter.apply(remote, merged)
        assertEquals(1, remote.getJSONObject("portable").getJSONArray("tgChannels").length())
    }

    @Test
    fun preferLXSourceSurvivesStaleRemoteAndAdoptsRemoteChange() {
        val baseArchive = archive(nativePrefs(), portable().put("music", JSONObject().put("preferLXSource", true)))
        val base = SyncBaseline.hash(ConfigDocExtractor.extract(baseArchive))
        val localOff = ConfigDocExtractor.extract(archive(nativePrefs(), portable().put("music", JSONObject().put("preferLXSource", false))))
        val staleRemote = archive(nativePrefs(), portable().put("music", JSONObject().put("preferLXSource", true)))
        val mergedLocal = merger.merge(localOff, base, ConfigDocExtractor.extract(staleRemote), NOW)
        ConfigDocWriter.apply(staleRemote, mergedLocal)
        assertFalse("本机关掉 preferLXSource 不能被云端旧值打开", staleRemote.getJSONObject("portable").getJSONObject("music").getBoolean("preferLXSource"))

        val localUnchanged = ConfigDocExtractor.extract(baseArchive)
        val remoteOff = archive(nativePrefs(), portable().put("music", JSONObject().put("preferLXSource", false)))
        val mergedRemote = merger.merge(localUnchanged, base, ConfigDocExtractor.extract(remoteOff), NOW)
        ConfigDocWriter.apply(remoteOff, mergedRemote)
        assertFalse("云端关掉 preferLXSource 应同步到本机", remoteOff.getJSONObject("portable").getJSONObject("music").getBoolean("preferLXSource"))
    }

    @Test
    fun interimBasePreventsStaleR1FromOverwritingNewerR2OnRetry() {
        val baseArchive = archive(nativePrefs(), portable().put("adStripEnabled", true).put("adultUnlocked", false))
        val base = SyncBaseline.hash(ConfigDocExtractor.extract(baseArchive))
        // 本机只改了 adultUnlocked=true，adStripEnabled 未动；R1 把 adStripEnabled 改成了 false
        val local1 = ConfigDocExtractor.extract(archive(nativePrefs(), portable().put("adStripEnabled", true).put("adultUnlocked", true)))
        val r1Archive = archive(nativePrefs(), portable().put("adStripEnabled", false).put("adultUnlocked", false))
        val r1Doc = ConfigDocExtractor.extract(r1Archive)
        val merged1 = merger.merge(local1, base, r1Doc, NOW)
        // 第一轮 restore 后本机状态变成 merged1，且先落盘 interimBase = hash(R1 + merged1.tombstones)
        val interimBase = SyncBaseline.hash(r1Doc.copy(tombstones = merged1.tombstones))
        // PUT 412：设备 C 已把 R2 的 adStripEnabled 重新改回 true；第二轮重来时应保留本机 adultUnlocked=true 且采用 R2 的 adStripEnabled=true
        val r2Archive = archive(nativePrefs(), portable().put("adStripEnabled", true).put("adultUnlocked", false))
        val merged2 = merger.merge(merged1, interimBase, ConfigDocExtractor.extract(r2Archive), NOW + 1)
        assertEquals("true", merged2.groups["portable"]?.values?.get("adultUnlocked"))
        assertEquals("true", merged2.groups["portable"]?.values?.get("adStripEnabled"))
    }

    private fun nativePrefs(): JSONObject = JSONObject()
        .put("idj", JSONObject()
            .put("stv.cms.sites", stringEntry(JSONArray().put(site("a")).toString()))
            .put("stv.plugins.index", stringEntry(JSONArray().put(JSONObject().put("id", "p1")).put(JSONObject().put("id", "big")).toString()))
            .put("stv.tg.rules", stringEntry(JSONArray().put(JSONObject().put("id", "r1").put("pattern", "x")).toString()))
            .put("stv.tg.filterMode", stringEntry("fold"))
            .put("gate.adult", JSONObject().put("t", "b").put("v", true))
            .put("stv.danmaku.opacity", JSONObject().put("t", "f").put("v", 0.5))
            .put("stv.onboarding.done", JSONObject().put("t", "b").put("v", true))
            .put("stv.manga.favorites", stringEntry("[]")))
        .put("library", JSONObject()
            .put("history", stringEntry("[]"))
            .put("lineChoice", stringEntry("{}")))
        .put("novel", JSONObject()
            .put("reader.time.s|u", JSONObject().put("t", "l").put("v", 1000))
            .put("reader.offset.s|u.3", JSONObject().put("t", "i").put("v", 42))
            .put("rankSource", stringEntry("x")))

    private fun portable(): JSONObject = JSONObject()
        .put("cmsSites", JSONArray().put(site("a")).put(site("b")))
        .put("tgChannels", JSONArray().put(channel("ch_a")).put(channel("ch_b")))
        .put("pluginBundles", JSONArray().put(JSONObject().put("id", "p1").put("enabled", true).put("bundleText", "{}")
            .put("cookies", JSONArray().put(JSONObject().put("name", "sid")))))
        .put("homePrefs", JSONObject().put("homeOrder", JSONArray().put("x")).put("homeHidden", JSONArray())
            .put("homeFolders", JSONArray().put(JSONObject().put("id", "f1").put("name", "F"))))
        .put("adStripEnabled", true)
        .put("adultUnlocked", false)

    private fun site(key: String): JSONObject = JSONObject().put("key", key).put("name", key.uppercase()).put("api", "http://$key").put("enabled", true)

    private fun channel(username: String): JSONObject =
        JSONObject().put("username", username).put("title", username.uppercase()).put("enabled", true)

    private fun stringEntry(text: String): JSONObject = JSONObject().put("t", "s").put("v", text)

    private fun archive(native: JSONObject, portable: JSONObject): JSONObject = JSONObject()
        .put("magic", AppBackup.MAGIC_STRING)
        .put("portable", portable)
        .put("androidPrefsBase64", Base64Codec.encode(native.toString().toByteArray()))
        .put("pluginFiles", JSONObject().put("p1", JSONObject().put("bundle.idjplugin", "e30=")).put("big", JSONObject().put("bundle.idjplugin", "e30=")))
        .put("tvboxFiles", JSONObject().put("tvbox_store_v2.json", Base64Codec.encode(
            JSONObject().put("active", "r1").put("allowLan", true).put("doh", "")
                .put("repos", JSONArray().put(JSONObject().put("id", "r1")))
                .put("depots", JSONArray().put(JSONObject().put("id", "d1"))).toString().toByteArray())))

    private fun decodeNative(root: JSONObject): JSONObject = JSONObject(String(Base64Codec.decode(root.getString("androidPrefsBase64"))))

    private fun pluginIndexIds(idj: JSONObject): List<String> {
        val index = JSONArray(idj.getJSONObject("stv.plugins.index").getString("v"))
        return (0 until index.length()).map { index.getJSONObject(it).getString("id") }
    }

    private companion object {
        const val NOW = 1_800_000_000_000L
        init {
            // 确认单测 classpath 上是 org.json 的真实实现，而不是 android.jar 的桩
            CanonicalJson.of(JSONObject().put("probe", 1))
        }
    }
}
