package app.iduanju.tv

import androidx.test.ext.junit.runners.AndroidJUnit4
import app.iduanju.IdjApp
import app.iduanju.core.cms.CMSSite
import app.iduanju.core.sync.SyncV2Manifest
import app.iduanju.data.AppBackup
import app.iduanju.tv.support.MockWebDav
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

private const val USERNAME = "demo@tv.com"
private const val PASSWORD = "pass"
private const val BLOB_DIR = "/dav/iDuanJu/sync2/blobs/"

/**
 * 同步 v2（`shared/sync/sync-v2.md`）在电视端的整条流程：v1 只读回退与迁移、只传变化段、只下载缺缓存段、
 * 无变化零 PUT、两代 blob 清理。服务器用进程内 MockWebDav，真实走 WebDAVSync 的生产代码路径。
 */
@RunWith(AndroidJUnit4::class)
class TvSyncV2Test {
    private val app get() = IdjApp.instance
    private val sync get() = app.webdav
    private lateinit var dav: MockWebDav
    private var savedAdStrip = true

    @Before fun setUp() {
        sync.clearConfig()
        savedAdStrip = app.settings.adStripEnabled
        dav = MockWebDav(USERNAME, PASSWORD).apply { seedFolder() }
        sync.serverURL = dav.start()
        sync.username = USERNAME
        sync.password = PASSWORD
        sync.saveConfig()
    }

    @After fun tearDown() {
        sync.clearConfig()
        app.settings.adStripEnabled = savedAdStrip
        app.tg.remove("idjsyncv2")
        app.cms.sites.filter { it.origin == "sync-test" }.forEach { app.cms.remove(it.key) }
        dav.shutdown()
    }

    /** 云端只有 v1：本轮读旧文件、写 sync2/，v1 不动；之后无变化零 PUT，有变化只传变化段。 */
    @Test fun migratesV1ThenUploadsOnlyChangedSegments() = runBlocking {
        dav.seed(v1Archive())
        assertTrue(sync.syncNow().startsWith("双向合并完成"))
        assertTrue("应创建 v2 manifest", dav.manifest() != null)
        assertEquals("从 v1 迁移要写六段", 6, dav.putLog.count { it.path.contains(BLOB_DIR) })
        assertNotNull("v1 文件必须保留", dav.cloudFile())

        val afterFirst = dav.putLog.size
        sync.syncNow()
        assertEquals("无变化不得有任何 PUT", afterFirst, dav.putLog.size)

        app.settings.adStripEnabled = !app.settings.adStripEnabled
        sync.syncNow()
        val changed = dav.putLog.drop(afterFirst)
        assertEquals("只应上传 portable 段，实际 $changed", 1, changed.count { it.path.contains(BLOB_DIR) })
        assertTrue("最后一个 PUT 应是 manifest，实际 ${changed.last().path}", changed.last().path.endsWith(SyncV2Manifest.MANIFEST_PATH))
        assertTrue("提交 manifest 必须带条件头，实际 ${changed.last().condition}", changed.last().condition != "none")
    }

    /** adStrip 同时存在于 portable 与原生 idj：切开关只应改变 portable 段，并打印段差异便于排查。 */
    @Test fun adStripToggleOnlyChangesPortable() = runBlocking {
        sync.syncNow()
        val before = requireNotNull(dav.manifest())
        app.settings.adStripEnabled = !app.settings.adStripEnabled
        sync.syncNow()
        val after = requireNotNull(dav.manifest())

        val changed = SyncV2Manifest.SEGMENT_NAMES.filter { before.segment(it).sha256 != after.segment(it).sha256 }
        println("SYNC_V2_SEGMENTS changed=$changed")
        changed.forEach { name ->
            println("SYNC_V2_SEGMENT $name before=${dav.blobBytes(before.segment(name).sha256)?.size} after=${dav.blobBytes(after.segment(name).sha256)?.size}")
        }
        assertEquals("切 adStrip 只应改 portable 段，实际 $changed", listOf("portable"), changed)
    }

    /** 删掉本地某一代的段缓存后，只下载缺失的那一段。 */
    @Test fun downloadsOnlyCacheMissingSegment() = runBlocking {
        sync.syncNow()
        val manifest = requireNotNull(dav.manifest())
        val sha = manifest.segment("legado").sha256
        val cached = File(app.cacheDir, "sync2/blobs/$sha")
        assertTrue("导出段后应写入本地缓存", cached.isFile)
        assertTrue(cached.delete())
        dav.requests.clear()

        sync.syncNow()

        assertEquals(listOf("GET $BLOB_DIR$sha"), dav.requests.filter { it.startsWith("GET $BLOB_DIR") })
    }

    /** 两代保留：提交新 manifest 后把旧代 manifest 写进 previous，只删除新当前与前一代都不再引用的 blob。 */
    @Test fun keepsTwoGenerationsAndDeletesOnlyOrphans() = runBlocking {
        sync.syncNow()
        val first = requireNotNull(dav.manifest())
        app.settings.adStripEnabled = !app.settings.adStripEnabled
        sync.syncNow()
        val second = requireNotNull(dav.manifest())
        app.tg.add("idjsyncv2")
        app.cms.mergeSites(listOf(CMSSite("idjsyncv2", "同步 v2 站点", "https://v2.example/api", origin = "sync-test")))
        dav.deletedPaths.clear()

        sync.syncNow()
        val third = requireNotNull(dav.manifest())

        assertEquals("previous 应被覆盖为更新前的当前 manifest", second.encode().toList(), dav.previousManifestBytes()?.toList())
        val orphans = first.blobHashes() - second.blobHashes() - third.blobHashes()
        assertEquals("只删除前一代独有的 blob", orphans.map { "/dav/iDuanJu/sync2/blobs/$it" }.toSet(), dav.deletedPaths.toSet())
        assertTrue("当前与前一代引用的段都必须仍在", (second.blobHashes() + third.blobHashes()).all { dav.hasBlob(it) })
    }

    /** 云端还没有任何文件：六段全传、创建 manifest，不生成 v1。 */
    @Test fun firstUploadCreatesV2Only() = runBlocking {
        assertTrue(sync.syncNow().startsWith("首次上传完成"))
        assertEquals(6, dav.putLog.count { it.path.contains(BLOB_DIR) })
        assertEquals("If-None-Match=*", dav.putLog.last().condition)
        assertEquals(null, dav.cloudFile())
    }

    /** 云端 v1 文件（AppBackup 归档格式）带另一台设备的便携段。 */
    private fun v1Archive(): ByteArray {
        val portable = JSONObject()
            .put("progress", JSONArray())
            .put("progressMeta", JSONObject())
            .put("favorites", JSONArray())
            .put("favoritesMeta", JSONObject())
            .put("adultUnlocked", false)
        val root = JSONObject().put("magic", AppBackup.MAGIC_STRING).put("portable", portable)
        return AppBackup.encodeArchive(root.toString().toByteArray(Charsets.UTF_8))
    }
}
