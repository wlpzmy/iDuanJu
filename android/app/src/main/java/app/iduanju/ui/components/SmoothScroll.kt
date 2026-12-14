package app.iduanju.ui.components

import android.os.SystemClock
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.unit.Velocity

/**
 * 丝滑优化 P0-3：全局滚动活动信号。
 *
 * 根部挂一个不消费任何位移的 NestedScrollConnection，任意列表滚动/
 * 惯性滑动都会刷新时间戳。玻璃背景录制（glassBackdropSource）据此在
 * 滚动期间跳过整屏 RenderNode 录制，底栏玻璃采样上一帧录制结果
 * （视觉仍为玻璃、文字可读），滚动停稳后的下一帧自动恢复实时录制。
 * 只降渲染成本，不删任何视觉功能入口。
 */
object ScrollActivity {
    @Volatile
    private var lastScrollUptimeMs: Long = 0L

    fun mark() {
        lastScrollUptimeMs = SystemClock.uptimeMillis()
    }

    /** 最近 [windowMs] 内发生过滚动位移即视为滚动中。 */
    fun isScrollingRecently(windowMs: Long = 90L): Boolean =
        SystemClock.uptimeMillis() - lastScrollUptimeMs < windowMs

    /** 不消费位移、只打时间戳的连接；挂在根容器上覆盖全部子列表。 */
    val connection: NestedScrollConnection = object : NestedScrollConnection {
        override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
            if (available != Offset.Zero) mark()
            return Offset.Zero
        }

        override fun onPostScroll(
            consumed: Offset,
            available: Offset,
            source: NestedScrollSource,
        ): Offset {
            if (consumed != Offset.Zero || available != Offset.Zero) mark()
            return Offset.Zero
        }

        override suspend fun onPreFling(available: Velocity): Velocity {
            mark()
            return Velocity.Zero
        }

        override suspend fun onPostFling(consumed: Velocity, available: Velocity): Velocity {
            mark()
            return Velocity.Zero
        }
    }
}
