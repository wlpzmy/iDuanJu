package app.iduanju.ui.profile

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Build
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.MenuBook
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material.icons.filled.RssFeed
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material.icons.rounded.RestartAlt
import androidx.compose.material3.Icon
import java.util.Locale
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.iduanju.IdjApp
import app.iduanju.core.playback.PrefetchSettings
import app.iduanju.data.BottomTabPrefs
import app.iduanju.ui.LocalNavigate
import app.iduanju.ui.components.ButtonTone
import app.iduanju.ui.components.DS
import app.iduanju.ui.components.GlassBottomSheet
import app.iduanju.ui.components.GlassButton
import app.iduanju.ui.components.GlassConfirm
import app.iduanju.ui.components.GlassDialog
import app.iduanju.ui.components.GlassSlider
import app.iduanju.ui.components.GlassTextField
import app.iduanju.ui.components.Motion
import app.iduanju.ui.components.pressClick
import app.iduanju.ui.components.rememberDeviceAuth
import app.iduanju.ui.components.rowClick
import app.iduanju.ui.player.DanmakuPrefs
import app.iduanju.ui.player.PlayerPrefs
import app.iduanju.ui.theme.IdjThemeColors
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * iOS SourcesView (我的 → 片源管理): 内置 sources, adult gate (with 18+ confirmation), 插件与采集站 link,
 * playback options. The 红果 device override is an advanced option, folded at the bottom.
 */
@Composable
fun SourcesScreen(onBack: () -> Unit) {
    val c = IdjThemeColors
    val ia = IdjApp.instance
    val ctx = LocalContext.current
    val go = LocalNavigate.current
    var confirmAdult by remember { mutableStateOf(false) }
    // U14：18+ 片源管理弹窗（对标 iOS AdultSourcesManageSheet）。
    var showAdultManage by remember { mutableStateOf(false) }
    var adultManageQuery by remember { mutableStateOf("") }
    var adStrip by remember { mutableStateOf(app.iduanju.core.hls.HLSAdFilter.enabled) }
    var prefetch by remember { mutableStateOf(ia.settings.prefetchEnabled) }
    var cacheMB by remember { mutableIntStateOf(ia.settings.playbackCacheMB) }
    // U17：长视频预缓冲档位与已用缓存（上限 2GB，独立于播放缓存上限）。
    var longPrefetchMB by remember { mutableIntStateOf(ia.settings.longVideoPrefetchMB) }
    var prefetchCacheBytes by remember { mutableLongStateOf(-1L) }
    val prefetchScope = rememberCoroutineScope()
    LaunchedEffect(Unit) {
        prefetchCacheBytes = withContext(Dispatchers.IO) { app.iduanju.ui.player.LongVideoCache.totalBytes() }
    }
    val speedOptions = remember { listOf(0.75f, 1.0f, 1.25f, 1.5f, 2.0f) }
    var defaultSpeed by remember {
        val saved = PlayerPrefs.getSpeed(ctx)
        mutableFloatStateOf(speedOptions.minByOrNull { abs(it - saved) } ?: 1.0f)
    }
    var autoNext by remember { mutableStateOf(PlayerPrefs.getAutoNext(ctx)) }
    var autoContinueNextDrama by remember { mutableStateOf(PlayerPrefs.getAutoContinueNextDrama(ctx)) }
    var backgroundPlay by remember { mutableStateOf(PlayerPrefs.getBackgroundPlay(ctx)) }
    var danmakuOn by remember { mutableStateOf(PlayerPrefs.getDanmaku(ctx)) }
    var message by remember { mutableStateOf<String?>(null) }
    var renamingBottomTabKey by remember { mutableStateOf<String?>(null) }
    var tvboxResidueBytes by remember { mutableLongStateOf(0L) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(Unit) { tvboxResidueBytes = ia.tvbox.jarSandboxBytes() }
    val visibleBottomTabs = ia.settings.orderedBottomTabKeys(ia.settings.showMusicTab, ia.settings.showNovelTab, ia.settings.showRssTab, ia.settings.showToolsTab, ia.settings.showTVBoxTab)
    val bottomTabCustomized = ia.settings.bottomTabOrder.isNotEmpty() || ia.settings.bottomTabLabels.isNotEmpty()
    // U15：隐藏片源锁（对标 iOS SourcesView 隐私组的 Face ID 锁）。
    val deviceAuth = rememberDeviceAuth(
        onUnavailable = { message = it },
        onFailed = { message = "身份验证未通过" },
    )
    val sourceLockOn = ia.settings.lockEnabled
    val sourceUnlocked = ia.settings.sourceLockUnlocked
    val adult = ia.settings.adultUnlocked
    // U14：18+ 插件（成人视频 / 短剧 / 直播插件），用于管理入口计数与管理弹窗。
    val adultPlugins = ia.plugins.plugins.filter { it.adult && app.iduanju.plugin.PluginStore.isPlayableVideoType(it.type) }
    val adultEnabledCount = adultPlugins.count { it.enabled }

    SettingsPage("片源管理", onBack) {
        Group("首页功能模块", footer = "可按个人使用习惯开启或隐藏首页的频道、漫画、小说、音乐模块；关闭后仍可从频道管理或我的进入。") {
            SwitchRow("频道", ProfileIcons.telegram, "在首页顶栏显示 Telegram 频道入口", ia.settings.showChannelsTab) {
                ia.settings.updateShowChannelsTab(it)
            }
            RowDivider()
            SwitchRow("漫画", ProfileIcons.manga, "在首页顶栏显示「漫画」模块", ia.settings.showMangaTab) {
                ia.settings.updateShowMangaTab(it)
            }
            RowDivider()
            SwitchRow("底部小说入口", Icons.Filled.MenuBook, "在底部导航栏（平板侧栏）显示独立「小说」标签，与音乐平级", ia.settings.showNovelTab) {
                ia.settings.updateShowNovelTab(it)
            }
            RowDivider()
            SwitchRow("底部音乐入口", Icons.Filled.MusicNote, "在底部导航栏（平板侧栏）显示独立「音乐」标签", ia.settings.showMusicTab) {
                ia.settings.updateShowMusicTab(it)
            }
            RowDivider()
            SwitchRow("底部 TVBox 入口", Icons.Filled.Tv, "默认关闭；开启后在底部导航栏（平板侧栏）显示「TVBox」标签", ia.settings.showTVBoxTab) {
                ia.settings.updateShowTVBoxTab(it)
                if (!it) ia.tvbox.unloadJars()
            }
            if (tvboxResidueBytes > 0L) {
                RowDivider()
                val mb = String.format(Locale.US, "%.1f MB", tvboxResidueBytes / (1024.0 * 1024.0))
                LinkRow("清理 TVBox 历史残留（$mb）", ProfileIcons.reset, sub = "一键清扫旧版 TVBox JAR 写入的 .so、隔离笼与 Android/data 垃圾") {
                    scope.launch {
                        val r = ia.tvbox.purgeJarSandboxAndResidue()
                        tvboxResidueBytes = ia.tvbox.jarSandboxBytes()
                        val freed = String.format(Locale.US, "%.1f", r.freedBytes / (1024.0 * 1024.0))
                        message = if (r.deletedFiles > 0) "已清理 ${r.deletedFiles} 个残留文件（释放 $freed MB）" else "已清理干净"
                    }
                }
            }
            RowDivider()
            SwitchRow("启用苹果 CMS 采集站", ProfileIcons.server, "默认关闭；开启后在「插件」中管理采集站并在首页与搜索中显示", ia.settings.enableCMS) {
                ia.settings.updateEnableCMS(it)
            }
            RowDivider()
            SwitchRow("RSS 阅读入口", Icons.Filled.RssFeed, "显示独立 RSS 阅读标签；可在页面内添加订阅", ia.settings.showRssTab) {
                ia.settings.updateShowRssTab(it)
            }
            RowDivider()
            SwitchRow("工具入口", Icons.Filled.Build, "显示工具库、收藏和最近结果", ia.settings.showToolsTab) {
                ia.settings.updateShowToolsTab(it)
            }
        }
        Group("底栏排序与命名", footer = "调整底部导航栏（平板与电视端侧栏）的顺序与短标签名称，支持 WebDAV 多端同步；建议 2–4 字（最多 12 字）。") {
            visibleBottomTabs.forEachIndexed { idx, tabKey ->
                if (idx > 0) RowDivider()
                val defaultLabel = BottomTabPrefs.DEFAULT_LABELS[tabKey] ?: if (tabKey == "tvbox") "TVBox" else tabKey
                val currentLabel = ia.settings.bottomTabDisplayLabel(tabKey, defaultLabel)
                val renamed = currentLabel != defaultLabel
                val icon = when (tabKey) {
                    BottomTabPrefs.KEY_HOME -> Icons.Filled.Home
                    BottomTabPrefs.KEY_DISCOVER -> Icons.Filled.GridView
                    BottomTabPrefs.KEY_MUSIC -> Icons.Filled.MusicNote
                    BottomTabPrefs.KEY_NOVEL -> Icons.Filled.MenuBook
                    "tvbox" -> Icons.Filled.Tv
                    BottomTabPrefs.KEY_RSS -> Icons.Filled.RssFeed
                    BottomTabPrefs.KEY_TOOLS -> Icons.Filled.Build
                    else -> Icons.Filled.Person
                }
                Row(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = 52.dp)
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Icon(icon, null, tint = c.text, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(6.dp))
                    Column(Modifier.weight(1f)) {
                        Text(currentLabel, color = c.text, fontSize = 15.5.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (renamed) {
                            Text("默认：$defaultLabel", color = c.secondary, fontSize = 11.5.sp, maxLines = 1)
                        }
                    }
                    Box(
                        Modifier
                            .size(32.dp)
                            .clip(CircleShape)
                            .background(c.glass)
                            .graphicsLayer { alpha = if (idx > 0) 1f else 0.35f }
                            .pressClick(enabled = idx > 0, label = "上移 $currentLabel") {
                                if (idx > 0) {
                                    val next = visibleBottomTabs.toMutableList()
                                    val moved = next.removeAt(idx)
                                    next.add(idx - 1, moved)
                                    ia.settings.setBottomTabOrder(next)
                                }
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(Icons.Rounded.KeyboardArrowUp, null, tint = c.text, modifier = Modifier.size(18.dp))
                    }
                    Box(
                        Modifier
                            .size(32.dp)
                            .clip(CircleShape)
                            .background(c.glass)
                            .graphicsLayer { alpha = if (idx < visibleBottomTabs.lastIndex) 1f else 0.35f }
                            .pressClick(enabled = idx < visibleBottomTabs.lastIndex, label = "下移 $currentLabel") {
                                if (idx < visibleBottomTabs.lastIndex) {
                                    val next = visibleBottomTabs.toMutableList()
                                    val moved = next.removeAt(idx)
                                    next.add(idx + 1, moved)
                                    ia.settings.setBottomTabOrder(next)
                                }
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(Icons.Rounded.KeyboardArrowDown, null, tint = c.text, modifier = Modifier.size(18.dp))
                    }
                    Box(
                        Modifier
                            .size(32.dp)
                            .clip(CircleShape)
                            .background(c.glass)
                            .pressClick(label = "重命名 $currentLabel") {
                                renamingBottomTabKey = tabKey
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(Icons.Rounded.Edit, null, tint = c.accent, modifier = Modifier.size(16.dp))
                    }
                }
            }
            RowDivider()
            Row(
                Modifier
                    .fillMaxWidth()
                    .graphicsLayer { alpha = if (bottomTabCustomized) 1f else 0.45f }
                    .rowClick(enabled = bottomTabCustomized) {
                        ia.settings.resetBottomTabs()
                        message = "已恢复默认底栏排序与命名"
                    }
                    .heightIn(min = 48.dp)
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Icon(Icons.Rounded.RestartAlt, null, tint = c.accent, modifier = Modifier.size(20.dp))
                Text("恢复默认", color = c.accent, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        Group(if (ia.settings.enableCMS) "插件与采集站" else "插件") {
            LinkRow(
                "插件管理",
                ProfileIcons.plugin,
                sub = if (ia.settings.enableCMS) "导入 .idjplugin 插件包、订阅、苹果 CMS 采集站与账号登录" else "导入 .idjplugin 插件包、订阅与账号登录",
            ) { go("plugins") }
        }
        // U14 成人开关拆分（对标 iOS SourceGate 三分开关 + 18+ 管理）：
        // 总开关是主闸，关掉后三个分开关全部失效（置灰不可点）；分开关各自只管一类内容。
        Group("成人内容（默认隐藏）", footer = "开启后你自行安装的成人插件、采集站、成人频道与漫画插件才会显示；所有结果一律过滤未成年人与非自愿题材。") {
            SwitchRow("显示成人片源", ProfileIcons.film, "成人插件 / 采集站 / 频道 / 漫画 · 仅限年满 18 周岁", adult) {
                if (it) confirmAdult = true else { ia.settings.adultUnlocked = false; ia.cms.adultUnlocked = false; message = "已隐藏成人片源" }
            }
            RowDivider()
            SwitchRow("成人频道", ProfileIcons.telegram, "控制标记为成人的 Telegram 频道", ia.settings.adultChannels, enabled = adult) {
                ia.settings.adultChannels = it
            }
            RowDivider()
            SwitchRow("成人漫画源", ProfileIcons.manga, "控制你自行安装的成人漫画插件；插件结果一律过滤未成年人相关标签", ia.settings.adultManga, enabled = adult) {
                ia.settings.adultManga = it
            }
            RowDivider()
            SwitchRow("黄果", ProfileIcons.film, "黄果视频站 / App 源 / AI 站；开启后才出现在「黄果」与「AI剧」", ia.settings.adultHuangguo, enabled = adult) {
                ia.settings.adultHuangguo = it
            }
            if (adultPlugins.isNotEmpty()) {
                RowDivider()
                LinkRow(
                    "管理 18+ 片源",
                    ProfileIcons.sources,
                    sub = "支持搜索过滤与一键全开 / 全停，避免长列表占屏",
                    trailing = "已启用 $adultEnabledCount/${adultPlugins.size}",
                ) { showAdultManage = true }
                if (adultEnabledCount > 0) {
                    RowDivider()
                    LinkRow("一键停用全部 18+ 片源", ProfileIcons.play, sub = "保留已装插件，仅暂停首页与搜剧展示") {
                        ia.plugins.setEnabledBatch(adultPlugins.map { it.id }.toSet(), false)
                        message = "已停用全部 $adultEnabledCount 个 18+ 片源"
                    }
                }
            }
        }
        // U15 隐藏片源锁（源级锁，对标 iOS SourceGate + SourcesView 隐私组）：
        // 锁住全部成人内容（总开关 + 三分开关 + 成人插件源）；锁开后每次启动
        // （含切后台回来）都要验证才显示；验证方式是系统锁屏验证（指纹 / 面容 /
        // 锁屏密码），与文件夹锁同一套 Keyguard 模式。
        Group("隐私", footer = "开启后，每次启动（包括从后台切回来）都要验证身份才显示 18+ 片源；未验证时它们不在列表里出现，也搜不到、打不开。") {
            SwitchRow("隐藏片源锁（指纹 / 面容）", Icons.Outlined.Lock, "每次启动后需验证才显示 18+ 片源", sourceLockOn) { on ->
                if (on) {
                    deviceAuth("开启隐藏片源锁", "请验证指纹、面容或锁屏密码以开启 18+ 片源锁") {
                        ia.settings.setSourceLock(true)
                        message = "已开启隐藏片源锁，重启后需验证才显示 18+ 片源"
                    }
                } else if (ia.settings.needsAuthToTurnOffSourceLock) {
                    deviceAuth("关闭隐藏片源锁", "请验证身份以关闭隐藏片源锁") {
                        ia.settings.setSourceLock(false)
                        message = "已关闭隐藏片源锁"
                    }
                } else {
                    ia.settings.setSourceLock(false)
                    message = "已关闭隐藏片源锁"
                }
            }
            if (sourceLockOn && !sourceUnlocked) {
                RowDivider()
                LinkRow("验证以显示 18+ 片源", Icons.Outlined.Lock, sub = "18+ 片源已锁定，验证身份后显示") {
                    deviceAuth("解锁隐藏片源", "请验证指纹、面容或锁屏密码以显示 18+ 片源") {
                        ia.settings.unlockSources()
                        message = "已解锁 18+ 片源"
                    }
                }
            }
        }
        Group("播放设置") {
            Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("默认播放倍速", color = c.text, fontSize = 16.sp, modifier = Modifier.weight(1f))
                    Text(
                        String.format(Locale.US, if (defaultSpeed % 1f == 0f) "%.1f×" else "%.2f×", defaultSpeed),
                        color = c.accent,
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
                Spacer(Modifier.height(8.dp))
                PreferencePillRow(
                    labels = listOf("0.75×", "1.0×", "1.25×", "1.5×", "2.0×"),
                    selectedIndex = speedOptions.indexOf(defaultSpeed).coerceAtLeast(0),
                    onSelect = { idx ->
                        val v = speedOptions[idx]
                        defaultSpeed = v
                        PlayerPrefs.setSpeed(ctx, v)
                    },
                )
            }
            RowDivider()
            SwitchRow("自动连播下一集", ProfileIcons.play, "当前剧集播完后自动切至下一集", autoNext) {
                autoNext = it
                PlayerPrefs.setAutoNext(ctx, it)
            }
            RowDivider()
            SwitchRow("播完连刷推荐", ProfileIcons.film, "追完最后一集后自动衔接推荐短剧", autoContinueNextDrama) {
                autoContinueNextDrama = it
                PlayerPrefs.setAutoContinueNextDrama(ctx, it)
            }
            RowDivider()
            SwitchRow("后台播放（熄屏听剧）", ProfileIcons.play, "切到后台或锁屏时保持音频继续播放", backgroundPlay) {
                backgroundPlay = it
                PlayerPrefs.setBackgroundPlay(ctx, it)
            }
            RowDivider()
            SwitchRow("去广告", ProfileIcons.adblock, "去掉 HLS 片源里插播的广告片段（adjump、异域名短片段、重复片段）", adStrip) {
                adStrip = it; app.iduanju.core.hls.HLSAdFilter.enabled = it
                ia.settings.adStripEnabled = it
            }
            RowDivider()
            SwitchRow("预加载下一集", ProfileIcons.download, "播放时提前缓存下一集，可减少切集等待", prefetch) {
                prefetch = it; ia.settings.prefetchEnabled = it
            }
            RowDivider()
            // U17：长视频预缓冲（对标 iOS SourcesView 的 BufferSettings 行）：只管长视频在同一条流内
            // 向前预取多少字节；短剧仍按预加载后续集数，与播放缓存上限分开算。
            Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("长视频预缓冲", color = c.text, fontSize = 16.sp, modifier = Modifier.weight(1f))
                    Text(PrefetchSettings.label(longPrefetchMB), color = c.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                Text("播放长视频时从当前位置向后预先下载到本机，弱网下拖动/连续观看更流畅；短剧仍按预加载后续集数", color = c.secondary, fontSize = 12.sp, lineHeight = 16.sp, modifier = Modifier.padding(top = 2.dp, bottom = 8.dp))
                PreferencePillRow(
                    labels = PrefetchSettings.OPTIONS.map { PrefetchSettings.label(it) },
                    selectedIndex = PrefetchSettings.OPTIONS.indexOf(longPrefetchMB).coerceAtLeast(0),
                    onSelect = { idx ->
                        longPrefetchMB = PrefetchSettings.OPTIONS[idx]
                        ia.settings.longVideoPrefetchMB = longPrefetchMB
                    },
                )
            }
            RowDivider()
            LinkRow(
                "清空预缓冲缓存", ProfileIcons.trash,
                trailing = if (prefetchCacheBytes < 0) "…" else formatPrefetchBytes(prefetchCacheBytes),
                sub = "上限 2GB · 长视频预缓冲专用，与播放缓存分开",
            ) {
                prefetchScope.launch {
                    withContext(Dispatchers.IO) { app.iduanju.ui.player.LongVideoCache.clear() }
                    prefetchCacheBytes = withContext(Dispatchers.IO) { app.iduanju.ui.player.LongVideoCache.totalBytes() }
                    message = "已清空预缓冲缓存"
                }
            }
            RowDivider()
            Column(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 6.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("播放缓存上限", color = c.text, fontSize = 16.sp, modifier = Modifier.weight(1f))
                    Text("${cacheMB} MB", color = c.secondary, fontSize = 14.sp)
                }
                GlassSlider(cacheMB.toFloat(), { cacheMB = (it / 100f).roundToInt() * 100 }, valueRange = 100f..2000f, steps = 18,
                    onValueChangeFinished = { ia.settings.playbackCacheMB = cacheMB }, label = "播放缓存上限", valueText = { "${it.roundToInt()} MB" })
            }
        }
        Group("全局弹幕偏好") {
            SwitchRow("默认开启弹幕", ProfileIcons.telegram, "进入播放器时默认展示弹幕流", danmakuOn) {
                danmakuOn = it
                PlayerPrefs.setDanmaku(ctx, it)
            }
            RowDivider()
            Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("弹幕显示区域", color = c.text, fontSize = 16.sp, modifier = Modifier.weight(1f))
                    Text(DanmakuPrefs.areaLabel, color = c.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                Spacer(Modifier.height(8.dp))
                PreferencePillRow(
                    labels = DanmakuPrefs.AREA_STEPS,
                    selectedIndex = DanmakuPrefs.areaLevel,
                    onSelect = { DanmakuPrefs.areaLevel = it },
                )
            }
            RowDivider()
            Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("弹幕滚动速度", color = c.text, fontSize = 16.sp, modifier = Modifier.weight(1f))
                    Text("${DanmakuPrefs.speedLabel} · ${DanmakuPrefs.speedDurationLabel}", color = c.accent, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                Spacer(Modifier.height(8.dp))
                PreferencePillRow(
                    labels = DanmakuPrefs.SPEED_LABELS,
                    selectedIndex = DanmakuPrefs.speedLevel,
                    onSelect = { DanmakuPrefs.speedLevel = it },
                )
            }
            RowDivider()
            Column(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 6.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("弹幕不透明度", color = c.text, fontSize = 16.sp, modifier = Modifier.weight(1f))
                    Text("${(DanmakuPrefs.opacity * 100f).roundToInt()}%", color = c.secondary, fontSize = 14.sp)
                }
                GlassSlider(
                    value = DanmakuPrefs.opacity,
                    onValueChange = { DanmakuPrefs.opacity = it },
                    valueRange = 0.20f..1.0f,
                    steps = 15,
                    label = "弹幕不透明度",
                    valueText = { "${(it * 100f).roundToInt()}%" },
                )
            }
            RowDivider()
            Column(Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 10.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("弹幕字号缩放", color = c.text, fontSize = 16.sp, modifier = Modifier.weight(1f))
                    Text("${DanmakuPrefs.fontPercent}% · ${DanmakuPrefs.fontSp.roundToInt()} sp", color = c.secondary, fontSize = 14.sp)
                }
                GlassSlider(
                    value = DanmakuPrefs.fontScale,
                    onValueChange = { DanmakuPrefs.fontScale = it },
                    valueRange = DanmakuPrefs.MIN_FONT_SCALE..DanmakuPrefs.MAX_FONT_SCALE,
                    steps = 37,
                    label = "弹幕字号缩放",
                    valueText = { "${(it * 100f).roundToInt()}% · ${(DanmakuPrefs.BASE_FONT_SP * it).roundToInt()} sp" },
                )
                Spacer(Modifier.height(6.dp))
                PreferencePillRow(
                    labels = DanmakuPrefs.FONT_PRESETS.map { it.first },
                    selectedIndex = DanmakuPrefs.FONT_PRESETS.indexOfFirst { kotlin.math.abs(DanmakuPrefs.fontScale - it.second) < 0.05f },
                    onSelect = { idx -> DanmakuPrefs.fontScale = DanmakuPrefs.FONT_PRESETS[idx].second },
                )
            }
            RowDivider()
            SwitchRow("防挡字幕", ProfileIcons.sources, "自动避开画面底部字幕显示区", DanmakuPrefs.avoidSubtitle) {
                DanmakuPrefs.avoidSubtitle = it
            }
        }
        Note(message)
    }
    if (confirmAdult) GlassConfirm(
        onDismissRequest = { confirmAdult = false },
        title = "显示成人片源？",
        message = "仅限年满 18 周岁的用户。开启后你自行安装的成人片源与漫画插件才会显示；可随时在这里关闭。",
        confirmText = "我已年满 18 周岁",
        onConfirm = { ia.settings.adultUnlocked = true; ia.cms.adultUnlocked = true; confirmAdult = false; message = "已显示成人片源" },
    )
    renamingBottomTabKey?.let { tabKey ->
        val defaultLabel = BottomTabPrefs.DEFAULT_LABELS[tabKey] ?: if (tabKey == "tvbox") "TVBox" else tabKey
        var draft by remember(tabKey) { mutableStateOf(ia.settings.bottomTabLabels[tabKey] ?: defaultLabel) }
        GlassDialog({ renamingBottomTabKey = null }, title = "修改底栏名称") {
            Text("修改底栏名称", color = c.text, fontSize = 17.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(4.dp))
            Text("默认：$defaultLabel · 建议 2–4 字，最多 ${BottomTabPrefs.MAX_LABEL_LENGTH} 字（留空恢复默认）", color = c.secondary, fontSize = 12.5.sp)
            Spacer(Modifier.height(10.dp))
            GlassTextField(
                value = draft,
                onValueChange = { draft = it.take(BottomTabPrefs.MAX_LABEL_LENGTH) },
                placeholder = "输入短标签名称…",
            )
            Spacer(Modifier.height(14.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                GlassButton("恢复默认", Modifier.weight(1f), ButtonTone.Glass) {
                    ia.settings.setBottomTabLabel(tabKey, null)
                    renamingBottomTabKey = null
                }
                GlassButton("保存", Modifier.weight(1f), ButtonTone.Tinted) {
                    ia.settings.setBottomTabLabel(tabKey, draft)
                    renamingBottomTabKey = null
                }
            }
        }
    }
    // U14：18+ 片源管理弹窗（对标 iOS AdultSourcesManageSheet）。
    if (showAdultManage) {
        val q = adultManageQuery.trim()
        val shown = adultPlugins.filter { q.isEmpty() || it.name.contains(q, ignoreCase = true) || it.id.contains(q, ignoreCase = true) }
        GlassBottomSheet(
            onDismissRequest = { showAdultManage = false },
            title = "18+ 片源管理",
            doneText = "完成",
            scroll = true,
        ) {
            Text("共 ${shown.size} 个匹配片源", color = c.secondary, fontSize = 13.sp, modifier = Modifier.padding(bottom = 10.dp))
            GlassTextField(value = adultManageQuery, onValueChange = { adultManageQuery = it }, placeholder = "搜索 18+ 插件…")
            Spacer(Modifier.height(10.dp))
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(
                    Modifier.weight(1f).height(36.dp).clip(RoundedCornerShape(10.dp)).background(c.glass)
                        .border(0.6.dp, c.hairline, RoundedCornerShape(10.dp))
                        .clickable { ia.plugins.setEnabledBatch(shown.map { it.id }.toSet(), true) },
                    contentAlignment = Alignment.Center,
                ) { Text("当前全开", color = c.text, fontSize = 14.sp) }
                Box(
                    Modifier.weight(1f).height(36.dp).clip(RoundedCornerShape(10.dp)).background(c.glass)
                        .border(0.6.dp, c.hairline, RoundedCornerShape(10.dp))
                        .clickable { ia.plugins.setEnabledBatch(shown.map { it.id }.toSet(), false) },
                    contentAlignment = Alignment.Center,
                ) { Text("当前全停", color = c.text, fontSize = 14.sp) }
            }
            Spacer(Modifier.height(6.dp))
            shown.forEach { p ->
                SwitchRow(p.name, ProfileIcons.plugin, "JS 插件 · ${p.id}", p.enabled) { ia.plugins.setEnabled(p.id, it) }
                RowDivider()
            }
        }
    }
}

/** U17：预缓冲缓存占用，B/KB/MB/GB 四档（与 iOS 的 ByteCountFormatter 展示一致）。 */
private fun formatPrefetchBytes(bytes: Long): String = when {
    bytes < 0 -> "…"
    bytes < 1_024L -> "$bytes B"
    bytes < 1_048_576L -> "${bytes / 1_024L} KB"
    bytes < 1_073_741_824L -> String.format(Locale.US, "%.1f MB", bytes / 1_048_576.0)
    else -> String.format(Locale.US, "%.2f GB", bytes / 1_073_741_824.0)
}

@Composable
private fun PreferencePillRow(
    labels: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
) {
    val c = IdjThemeColors
    val rows = remember(labels) {
        if (labels.size <= 6) listOf(labels.indices.toList())
        else {
            val split = (labels.size + 1) / 2
            listOf((0 until split).toList(), (split until labels.size).toList())
        }
    }
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        rows.forEach { rowIndices ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                rowIndices.forEach { idx ->
                    val label = labels[idx]
                    val on = idx == selectedIndex
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .height(34.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(if (on) c.accentSoft else c.glass)
                            .border(
                                width = if (on) 1.dp else 0.6.dp,
                                color = if (on) c.accent.copy(alpha = 0.65f) else c.hairline,
                                shape = RoundedCornerShape(10.dp),
                            )
                            .clickable { if (!on) onSelect(idx) },
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            label,
                            color = if (on) c.accent else c.secondary,
                            fontSize = 12.sp,
                            fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                            maxLines = 1,
                        )
                    }
                }
            }
        }
    }
}
