package app.iduanju.ui.home

import app.iduanju.core.cms.CMSCategory
import app.iduanju.core.cms.CMSSite
import app.iduanju.plugin.PluginStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** 首页结构指纹必须抓住「看起来没变、实际影响首页数据」的变更：同版本换脚本、站点换接口/分类。 */
class HomeFingerprintTest {
    @get:Rule val tmp = TemporaryFolder()

    private val plugin = PluginStore.Installed("plugin-a", "插件A", "video", false, "1.0.0", true, "manual")
    private val site = CMSSite("site-key", "采集站A", "https://a.example.com/api.php/provide/vod")

    private fun pluginDir(vararg files: Pair<String, String>): File = tmp.newFolder().also { dir ->
        files.forEach { (name, text) -> File(dir, name).writeText(text) }
    }

    @Test
    fun sameScriptKeepsPluginEntry() {
        val dir = pluginDir("bundle.idjplugin" to """{"script":"v1"}""")
        assertEquals("同一个插件目录必须得到同一个指纹", pluginEntry(plugin, dir), pluginEntry(plugin, dir))
    }

    @Test
    fun sameVersionScriptSwapChangesPluginEntry() {
        val before = pluginEntry(plugin, pluginDir("bundle.idjplugin" to """{"script":"v1"}"""))
        val after = pluginEntry(plugin, pluginDir("bundle.idjplugin" to """{"script":"v2"}"""))
        assertNotEquals("版本号没变但脚本换了，首页必须重建", before, after)
    }

    @Test
    fun storageChangeChangesPluginEntry() {
        val before = pluginEntry(plugin, pluginDir("bundle.idjplugin" to """{"script":"v1"}""", "storage.json" to """{"api":"a"}"""))
        val after = pluginEntry(plugin, pluginDir("bundle.idjplugin" to """{"script":"v1"}""", "storage.json" to """{"api":"b"}"""))
        assertNotEquals("插件存储变了（换了接口地址），首页必须重建", before, after)
    }

    @Test
    fun missingBundleDiffersFromEmptyBundle() {
        val missing = pluginEntry(plugin, pluginDir("storage.json" to """{"api":"a"}"""))
        val empty = pluginEntry(plugin, pluginDir("bundle.idjplugin" to "", "storage.json" to """{"api":"a"}"""))
        assertNotEquals("脚本被删掉与脚本为空不是一回事", missing, empty)
    }

    @Test
    fun disabledPluginChangesPluginEntry() {
        val dir = pluginDir("bundle.idjplugin" to """{"script":"v1"}""")
        assertNotEquals("插件被停用后首页少一个页，指纹必须变", pluginEntry(plugin, dir), pluginEntry(plugin.copy(enabled = false), dir))
    }

    @Test
    fun sameSiteConfigKeepsEntry() {
        assertEquals("同一份站点配置必须得到同一个指纹", cmsSiteEntry(site), cmsSiteEntry(site.copy()))
    }

    @Test
    fun siteApiChangeChangesEntry() {
        assertNotEquals("采集站换了接口地址，首页数据全变", cmsSiteEntry(site), cmsSiteEntry(site.copy(api = "https://b.example.com/api.php/provide/vod")))
    }

    @Test
    fun siteCategoriesChangeChangesEntry() {
        val changed = site.copy(categories = listOf(CMSCategory("1", "电影"), CMSCategory("2", "剧集")))
        assertNotEquals("采集站分类影响首页榜单，指纹必须变", cmsSiteEntry(site), cmsSiteEntry(changed))
    }

    @Test
    fun digestIsStableAndShort() {
        val first = stableDigest("""{"script":"v1"}""".toByteArray(Charsets.UTF_8))
        val second = stableDigest("""{"script":"v1"}""".toByteArray(Charsets.UTF_8))
        assertEquals("同一内容必须得到同一摘要（跨设备、跨进程可重复）", first, second)
        assertEquals("指纹里只放短摘要，不塞大内容", DIGEST_HEX_LENGTH, first.length)
        assertNotEquals(first, stableDigest("""{"script":"v2"}""".toByteArray(Charsets.UTF_8)))
    }

    private companion object {
        const val DIGEST_HEX_LENGTH = 16
    }
}
