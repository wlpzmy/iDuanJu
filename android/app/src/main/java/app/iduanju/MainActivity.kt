package app.iduanju

import android.content.res.Configuration
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.Surface
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import app.iduanju.ui.RootScreen
import app.iduanju.ui.theme.IdjTheme
import app.iduanju.ui.theme.IdjThemeColors

object PipHost {
    val isInPip = mutableStateOf(false)
    var onUserLeaveHint: (() -> Unit)? = null
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (app.iduanju.ui.tv.TvModePrefs.shouldRedirectToTv(this, intent)) {
            app.iduanju.ui.tv.TvModePrefs.openTvActivity(this)
            return
        }
        enableEdgeToEdge()
        // 丝滑优化 P0-1：申请屏幕最高刷新率模式（185Hz），否则高刷屏只跑默认帧率。
        app.iduanju.ui.components.RefreshRate.applyHighest(this)
        val defaultOrientation = app.iduanju.ui.player.defaultAppOrientation(this)
        if (requestedOrientation != defaultOrientation) runCatching { requestedOrientation = defaultOrientation }
        if(BuildConfig.DEBUG) {
            app.iduanju.ui.UiEvidence.keepChrome=intent?.getBooleanExtra("qaKeepChrome",false) ?: false
            app.iduanju.ui.UiEvidence.page=intent?.getStringExtra("qaPage").orEmpty()
            if(app.iduanju.ui.UiEvidence.page=="novel")app.iduanju.ui.home.HomeJump.label="小说"
            app.iduanju.ui.UiEvidence.panel=intent?.getStringExtra("qaPanel")
            app.iduanju.ui.UiEvidence.scroll=intent?.getBooleanExtra("qaScroll",false) ?: false
            app.iduanju.ui.UiEvidence.landscape=intent?.getBooleanExtra("qaLandscape",false) ?: false
            app.iduanju.ui.UiEvidence.switchEpisode=intent?.getBooleanExtra("qaSwitch",false) ?: false
        }
        app.iduanju.ui.components.GlassRenderSafety.beginStartupRenderProbe()
        setContent {
            IdjTheme {
                Surface(Modifier.fillMaxSize(), color = IdjThemeColors.bg) {
                    RootScreen(initialRoute = intent?.getStringExtra("route"))
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        // 部分 ROM 回前台会重置显示模式，重新申请最高刷新率。
        app.iduanju.ui.components.RefreshRate.applyHighest(this)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        PipHost.onUserLeaveHint?.invoke()
    }

    override fun onStop() {
        super.onStop()
        app.iduanju.ui.components.GlassRenderSafety.cancelPendingStartupProbe()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (!app.iduanju.ui.player.isPlayerWindowActive()) {
            val want = app.iduanju.ui.player.defaultAppOrientation(newConfig.smallestScreenWidthDp)
            if (requestedOrientation != want) runCatching { requestedOrientation = want }
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        PipHost.isInPip.value = isInPictureInPictureMode
    }
}
