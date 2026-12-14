package app.iduanju.ui.components

import android.app.Activity
import android.os.Build
import android.view.Display

/**
 * 丝滑优化 P0-1：向系统申请屏幕最高刷新率显示模式。
 *
 * 原版从未设置 preferredDisplayModeId，高刷屏（185Hz）上应用大概率只跑
 * 60/90Hz。本工具在同分辨率模式中选刷新率最高的一个（避免切分辨率导致
 * 画面缩放/重排），并同步设置 preferredRefreshRate 作为 ROM 兜底提示。
 * 全部 runCatching 包裹：个别 ROM 忽略或抛异常时静默回退系统默认，
 * 不影响任何功能。
 */
object RefreshRate {

    /** 申请最高刷新率模式；在 onCreate 与 onResume 调用（部分 ROM 回前台会重置）。 */
    fun applyHighest(activity: Activity) {
        runCatching {
            val display: Display? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                activity.display
            } else {
                @Suppress("DEPRECATION")
                activity.windowManager.defaultDisplay
            }
            val modes = display?.supportedModes ?: return
            if (modes.isEmpty()) return
            val current = display.mode
            // 同分辨率（物理宽高一致）中刷新率最高者；无同分辨率候选时退回全体最高。
            val sameSize = modes.filter {
                it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight
            }
            val best = (sameSize.ifEmpty { modes.toList() }).maxByOrNull { it.refreshRate } ?: return
            val attrs = activity.window.attributes
            var changed = false
            if (attrs.preferredDisplayModeId != best.modeId) {
                attrs.preferredDisplayModeId = best.modeId
                changed = true
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                attrs.preferredRefreshRate != best.refreshRate
            ) {
                attrs.preferredRefreshRate = best.refreshRate
                changed = true
            }
            if (changed) activity.window.attributes = attrs
        }
    }
}
