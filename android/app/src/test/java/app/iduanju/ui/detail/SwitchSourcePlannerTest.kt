package app.iduanju.ui.detail

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** 换源候选片源汇总回归测试（Issue #98：超过 12 个已启用片源时不得截断）。 */
class SwitchSourcePlannerTest {

    @Test
    fun mergeSwitchableSourcesKeepsMoreThanTwelveSources() {
        val plugins = (1..10).map { "plugin:p$it" to "插件$it" }
        val cms = (1..8).map { "cms:c$it" to "采集$it" }
        val tvbox = (1..6).map { "tvb:t$it" to "TVBox$it" }

        val result = mergeSwitchableSources(
            currentSid = "plugin:p2:drama-42",
            pluginSources = plugins,
            cmsSources = cms,
            tvboxSources = tvbox,
        )

        assertEquals(23, result.size)
        assertFalse(result.any { it.first == "plugin:p2" })
        assertEquals("tvb:t6", result.last().first)
    }

    @Test
    fun mergeSwitchableSourcesDeduplicatesAndExcludesCurrentCmsOrTvbox() {
        val plugins = listOf("plugin:p1" to "插件1")
        val cms = listOf("cms:siteA" to "站点A", "cms:siteB" to "站点B")
        val tvbox = listOf("cms:siteB" to "重复Key", "tvb:u1" to "站点U1", "tvb:u1" to "重复U1")

        val result = mergeSwitchableSources(
            currentSid = "cms:siteA:10086",
            pluginSources = plugins,
            cmsSources = cms,
            tvboxSources = tvbox,
        )

        assertEquals(
            listOf(
                "plugin:p1" to "插件1",
                "cms:siteB" to "站点B",
                "tvb:u1" to "站点U1",
            ),
            result,
        )
    }

    @Test
    fun sourceKeyOfSidExtractsExpectedPrefix() {
        assertEquals("plugin:hg_ai", sourceKeyOfSid("plugin:hg_ai:123"))
        assertEquals("cms:my_site", sourceKeyOfSid("cms:my_site:456"))
        assertEquals("tvb:uid9", sourceKeyOfSid("tvb:uid9:vod1"))
        assertEquals("huangguo", sourceKeyOfSid("hg:abc"))
        assertEquals("hongguo", sourceKeyOfSid("7661844828728085528"))
    }
}
