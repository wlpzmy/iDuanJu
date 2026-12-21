package app.iduanju.ui.home

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 同步恢复的首页刷新判定：只有首页结构真的变了才清缓存并重载，没有变更一律不动。 */
class HomeRefreshGateTest {
    private fun fingerprint(
        plugins: List<String> = listOf("plugin-a@1.0#true"),
        cmsSites: List<String> = listOf("site-1@采集站A#true"),
        homePrefs: List<String> = listOf("order=hongguo,plugin-a", "hidden=", "folders=", "aliases=", "pinned=", "tabs=true,true,true,true,false,false"),
    ) = HomeFingerprint(plugins, cmsSites, homePrefs)

    @Test
    fun noRealChangeKeepsHomeCache() {
        val gate = HomeRefreshGate()
        gate.begin(fingerprint())
        var resets = 0
        val rebuilt = gate.applyRestore(fingerprint()) { resets++ }
        assertFalse("同步没有实际变更时不得重建首页", rebuilt)
        assertEquals("同步没有实际变更时不得清首页缓存", 0, resets)
    }

    @Test
    fun newPluginRebuildsHome() {
        val gate = HomeRefreshGate()
        gate.begin(fingerprint())
        var resets = 0
        val rebuilt = gate.applyRestore(fingerprint(plugins = listOf("plugin-a@1.0#true", "plugin-b@1.0#true"))) { resets++ }
        assertTrue("同步装上了新插件，首页必须重建", rebuilt)
        assertEquals("有实际变更时首页缓存只清一次", 1, resets)
    }

    @Test
    fun pluginUpgradeRebuildsHome() {
        val gate = HomeRefreshGate()
        gate.begin(fingerprint())
        var resets = 0
        val rebuilt = gate.applyRestore(fingerprint(plugins = listOf("plugin-a@1.1#true"))) { resets++ }
        assertTrue("插件版本变了，首页榜单会变，必须重建", rebuilt)
        assertEquals(1, resets)
    }

    @Test
    fun homeOrderChangeRebuildsHome() {
        val gate = HomeRefreshGate()
        gate.begin(fingerprint())
        var resets = 0
        val rebuilt = gate.applyRestore(
            fingerprint(homePrefs = listOf("order=plugin-a,hongguo", "hidden=", "folders=", "aliases=", "pinned=", "tabs=true,true,true,true,false,false")),
        ) { resets++ }
        assertTrue("首页排序变了，首页必须重建", rebuilt)
        assertEquals(1, resets)
    }

    @Test
    fun pluginRemovalRebuildsHome() {
        val gate = HomeRefreshGate()
        gate.begin(fingerprint())
        var resets = 0
        val rebuilt = gate.applyRestore(fingerprint(plugins = emptyList())) { resets++ }
        assertTrue("插件被同步删除，首页页面列表会变，必须重建", rebuilt)
        assertEquals(1, resets)
    }

    @Test
    fun cmsSiteRemovalRebuildsHome() {
        val gate = HomeRefreshGate()
        gate.begin(fingerprint())
        var resets = 0
        val rebuilt = gate.applyRestore(fingerprint(cmsSites = emptyList())) { resets++ }
        assertTrue("采集站被同步删除，首页页面列表会变，必须重建", rebuilt)
        assertEquals(1, resets)
    }

    @Test
    fun restoreWithoutBeginDoesNotTouchHome() {
        var resets = 0
        val rebuilt = HomeRefreshGate().applyRestore(fingerprint()) { resets++ }
        assertFalse("没有登记恢复前状态时不得动首页", rebuilt)
        assertEquals(0, resets)
    }

    @Test
    fun repeatedFinishAfterSameRestoreDoesNotRebuildAgain() {
        val gate = HomeRefreshGate()
        gate.begin(fingerprint())
        var resets = 0
        assertTrue(gate.applyRestore(fingerprint(plugins = emptyList())) { resets++ })
        val rebuiltAgain = gate.applyRestore(fingerprint(plugins = emptyList())) { resets++ }
        assertFalse("同一轮恢复结束后再收尾不得重复刷新", rebuiltAgain)
        assertEquals("整轮恢复只清一次首页缓存", 1, resets)
    }

    @Test
    fun everyHomeDerivedCacheResetsOnlyWhenStructureChanged() {
        // 与 AppBackup.resetHomeCaches 一一对应的动作清单：任何一个被无条件执行都是回归。
        val calls = LinkedHashMap<String, Int>()
        val bundle: () -> Unit = {
            listOf("boards", "editorial", "searchHot", "actorRank", "revision").forEach { calls[it] = (calls[it] ?: 0) + 1 }
        }
        val gate = HomeRefreshGate()
        gate.begin(fingerprint())
        assertFalse(gate.applyRestore(fingerprint()) { bundle() })
        assertTrue("没有实际变更时任何首页派生缓存都不得清", calls.isEmpty())
        // 每轮同步都是「begin -> 恢复 -> applyRestore」，所以第二轮要重新登记恢复前状态。
        gate.begin(fingerprint())
        assertTrue("有实际变更时必须重建首页", gate.applyRestore(fingerprint(plugins = emptyList())) { bundle() })
        assertEquals("有实际变更时每个首页派生缓存只清一次", ONCE_EACH, calls)
    }

    @Test
    fun cacheRevisionAdvancesOnlyWhenBumped() {
        val before = HomeCacheRevision.value
        HomeCacheRevision.bump()
        assertEquals("修订号只随 bump 前进一步", before + 1, HomeCacheRevision.value)
    }

    private companion object {
        val ONCE_EACH = mapOf("boards" to 1, "editorial" to 1, "searchHot" to 1, "actorRank" to 1, "revision" to 1)
    }
}
