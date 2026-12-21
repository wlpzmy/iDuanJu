package app.iduanju.tv

import androidx.test.ext.junit.runners.AndroidJUnit4
import app.iduanju.IdjApp
import app.iduanju.core.cms.CMSSite
import app.iduanju.core.hls.HLSAdFilter
import app.iduanju.core.sync.SyncV2Manifest
import app.iduanju.core.tg.TGChannel
import app.iduanju.data.AppBackup
import app.iduanju.data.WebDAVSync
import app.iduanju.tv.support.MockWebDav
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

private const val USERNAME = "demo@tv.com"
private const val PASSWORD = "pass"
private const val CHANNEL_A = "idjsynctesta"
private const val CHANNEL_B = "idjsynctestb"
private const val SITE_A = "idjsynctesta"
private const val SITE_B = "idjsynctestb"
private const val LOCAL_TITLE = "本机改的名字"
private const val REMOTE_NAME = "另一台设备改的名字"
private const val MAX_ROUNDS = 3

/**
 * WebDAV 配置三方合并（shared/sync/README.md）在电视端的端到端场景，v2 分片传输（shared/sync/sync-v2.md）：
 * a 单设备复现「旧配置覆盖新配置」；b 云端改了配置时本机采用；c 云端删除记录生效；d 412 重试与无变化零 PUT。
 * 直接调用 WebDAVSync，服务器用进程内的 MockWebDav（v1 与 sync2/ 都可写）。
 */
@RunWith(AndroidJUnit4::class)
class TvConfigSyncTest {
    private val app get() = IdjApp.instance
    private val sync get() = app.webdav
    private lateinit var dav: MockWebDav
    private var savedAdStrip = true

    @Before fun setUp() {
        sync.clearConfig()
        savedAdStrip = app.settings.adStripEnabled
        removeTestSites()
        dav = MockWebDav(USERNAME, PASSWORD)
        dav.seed(cloudArchive())
        sync.serverURL = dav.start()
        sync.username = USERNAME
        sync.password = PASSWORD
        sync.saveConfig()
    }

    @After fun tearDown() {
        sync.clearConfig()
        removeTestSites()
        app.settings.adStripEnabled = savedAdStrip
        HLSAdFilter.enabled = savedAdStrip
        dav.shutdown()
    }

    /** a. 建立基线后本机修改频道标题、关掉一个采集站与去广告，云端还是旧值：同步后本机不被还原，云端拿到新值。 */
    @Test fun localChangeSurvivesStaleCloud() = runBlocking {
        sync.syncNow()
        assertNotNull(app.tg.channel(CHANNEL_A))
        assertEquals(true, app.cms.site(SITE_A)?.enabled)
        app.tg.upsertMeta(TGChannel(CHANNEL_A, title = LOCAL_TITLE))
        app.cms.setEnabled(SITE_A, false)
        app.settings.adStripEnabled = false
        sync.syncNow()
        assertEquals("本机修改的频道名被云端旧值还原了", LOCAL_TITLE, app.tg.channel(CHANNEL_A)?.title)
        assertEquals("本机关掉的采集站被云端旧值还原了", false, app.cms.site(SITE_A)?.enabled)
        assertFalse("本机关掉的去广告被云端旧值还原了", app.settings.adStripEnabled)
        val cloud = cloudPortable()
        assertEquals(LOCAL_TITLE, cloudChannel(cloud, CHANNEL_A)?.optString("title"))
        assertEquals(false, cloudSite(cloud, SITE_A)?.optBoolean("enabled"))
        assertFalse(cloud.getBoolean("adStripEnabled"))
    }

    /** b. 另一台设备改了云端的配置、本机没改：同步后本机采用云端的新值。 */
    @Test fun remoteChangeIsAdopted() = runBlocking {
        sync.syncNow()
        editCloud { portable ->
            cloudChannel(portable, CHANNEL_A)?.put("title", REMOTE_NAME)
            cloudSite(portable, SITE_A)?.put("name", REMOTE_NAME)
            portable.put("adStripEnabled", false)
        }
        sync.syncNow()
        assertEquals(REMOTE_NAME, app.tg.channel(CHANNEL_A)?.title)
        assertEquals(REMOTE_NAME, app.cms.site(SITE_A)?.name)
        assertFalse(app.settings.adStripEnabled)
    }

    /** c. 云端带着某个频道与采集站的删除记录：同步后本机删除它们，原生段里的旧副本也不会把它们加回来。 */
    @Test fun remoteTombstoneDeletesItem() = runBlocking {
        sync.syncNow()
        assertNotNull(app.tg.channel(CHANNEL_B))
        assertNotNull(app.cms.site(SITE_B))
        val deletedAt = System.currentTimeMillis()
        editCloud { portable ->
            portable.put("tgChannels", JSONArray().put(channel(CHANNEL_A)))
            portable.put("cmsSites", JSONArray().put(site(SITE_A)))
            portable.put(
                "configTombstones",
                JSONObject()
                    .put("tgChannels", JSONObject().put(CHANNEL_B, deletedAt))
                    .put("cmsSites", JSONObject().put(SITE_B, deletedAt)),
            )
        }
        sync.syncNow()
        assertNull("云端删除记录没有生效", app.tg.channel(CHANNEL_B))
        assertNull("云端删除记录没有生效", app.cms.site(SITE_B))
        val cloud = cloudPortable()
        assertNull(cloudChannel(cloud, CHANNEL_B))
        assertNull(cloudSite(cloud, SITE_B))
        assertEquals(deletedAt, cloud.getJSONObject("configTombstones").getJSONObject("tgChannels").getLong(CHANNEL_B))
        assertEquals(deletedAt, cloud.getJSONObject("configTombstones").getJSONObject("cmsSites").getLong(SITE_B))
    }

    /** d. 无变化零 PUT；有变化时提交 manifest 带 If-Match；412 整轮重来；连续 412 给出中文提示。 */
    @Test fun uploadUsesConditionalManifestAndRetriesOn412() = runBlocking {
        sync.syncNow()
        assertTrue(
            "首次创建 manifest 应带 If-None-Match: *，实际 ${dav.putLog}",
            dav.putLog.any { it.path.endsWith(SyncV2Manifest.MANIFEST_PATH) && it.condition == "If-None-Match=*" && it.code == 204 },
        )
        val afterFirst = dav.putLog.size
        sync.syncNow()
        assertEquals("无变化不得有任何 PUT", afterFirst, dav.putLog.size)

        app.settings.adStripEnabled = !app.settings.adStripEnabled
        dav.failNextPuts(1)
        sync.syncNow()
        val attempts = dav.putLog.drop(afterFirst)
        assertTrue("第一轮应以 412 结束，实际 $attempts", attempts.any { it.code == 412 })
        val success = attempts.last { it.path.endsWith(SyncV2Manifest.MANIFEST_PATH) }
        assertEquals("重试后应提交成功", 204, success.code)
        assertTrue("有变化时提交 manifest 必须带 If-Match，实际 ${success.condition}", success.condition.startsWith("If-Match="))

        app.settings.adStripEnabled = !app.settings.adStripEnabled
        dav.failNextPuts(MAX_ROUNDS)
        try {
            sync.syncNow()
            fail("连续 412 应当报错")
        } catch (e: WebDAVSync.SyncException) {
            assertTrue(e.message.orEmpty(), e.message.orEmpty().contains("重试 $MAX_ROUNDS 次"))
        }
    }

    /** e. 云端根本没有文件：六段全传并创建 manifest，v1 文件不生成。 */
    @Test fun firstUploadCreatesV2ManifestOnly() = runBlocking {
        val fresh = MockWebDav(USERNAME, PASSWORD).apply { seedFolder() }
        try {
            sync.serverURL = fresh.start()
            sync.saveConfig()
            assertTrue(sync.syncNow().startsWith("首次上传完成"))
            val manifestPut = fresh.putLog.single { it.path.endsWith(SyncV2Manifest.MANIFEST_PATH) }
            assertEquals("If-None-Match=*", manifestPut.condition)
            assertEquals("首次上传应写六段", 6, fresh.putLog.count { it.path.contains("/sync2/blobs/") })
            assertNull("v2 同步不得写 v1 文件", fresh.cloudFile())
        } finally {
            fresh.shutdown()
        }
    }

    private fun removeTestSites() {
        listOf(CHANNEL_A, CHANNEL_B).forEach { id -> if (app.tg.channel(id) != null) app.tg.remove(id) }
        listOf(SITE_A, SITE_B).forEach { key -> if (app.cms.site(key) != null) app.cms.remove(key) }
    }

    private fun channel(username: String): JSONObject = TGChannel(username, title = username.uppercase(), addedAt = 1_700_000_000_000L).toJSON()

    private fun site(key: String): JSONObject = CMSSite(key, key.uppercase(), "http://127.0.0.1:9/$key", origin = "sync-test").toJSON()

    /** 云端初始文件：只有两个频道、两个采集站和去广告开关的便携段（v1 形态，验证只读回退与迁移）。 */
    private fun cloudArchive(): ByteArray {
        val portable = JSONObject()
            .put("tgChannels", JSONArray().put(channel(CHANNEL_A)).put(channel(CHANNEL_B)))
            .put("cmsSites", JSONArray().put(site(SITE_A)).put(site(SITE_B)))
            .put("adStripEnabled", true)
        return encode(JSONObject().put("magic", AppBackup.MAGIC_STRING).put("portable", portable))
    }

    /** 模拟另一台设备：优先改云端 v2（已迁移过），否则改 v1 文件。 */
    private fun editCloud(change: (JSONObject) -> Unit) {
        val v2 = dav.v2Archive()
        if (v2 != null) {
            change(v2.getJSONObject("portable"))
            dav.writeV2(v2)
            return
        }
        val root = decodeCloud()
        change(root.getJSONObject("portable"))
        dav.replaceCloudFile(encode(root))
    }

    private fun decodeCloud(): JSONObject {
        val bytes = requireNotNull(dav.cloudFile()) { "云端没有 v1 同步文件" }
        return JSONObject(String(AppBackup.decodeArchive(bytes), Charsets.UTF_8))
    }

    private fun cloudPortable(): JSONObject =
        (dav.v2Archive() ?: decodeCloud()).getJSONObject("portable")

    private fun cloudSite(portable: JSONObject, key: String): JSONObject? {
        val sites = portable.optJSONArray("cmsSites") ?: return null
        return (0 until sites.length()).map(sites::getJSONObject).firstOrNull { it.optString("key") == key }
    }

    private fun cloudChannel(portable: JSONObject, username: String): JSONObject? {
        val channels = portable.optJSONArray("tgChannels") ?: return null
        return (0 until channels.length()).map(channels::getJSONObject).firstOrNull { it.optString("username").equals(username, ignoreCase = true) }
    }

    private fun encode(root: JSONObject): ByteArray = AppBackup.encodeArchive(root.toString().toByteArray(Charsets.UTF_8))
}
