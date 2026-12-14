@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)

package app.iduanju.ui.components

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.VectorConverter
import androidx.compose.animation.core.spring
import androidx.compose.foundation.OverscrollEffect
import androidx.compose.foundation.OverscrollFactory
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.node.DelegatableNode
import androidx.compose.ui.node.LayoutModifierNode
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Velocity
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.abs

/**
 * 丝滑优化 P0-2：ColorOS/iOS 式弹簧回弹（替代 Android 默认 stretch 拉伸）。
 *
 * 手感模型：
 * - 拖拽撞边：内容整体位移跟随手指，阻力随位移增大（橡皮筋），
 *   位移上限约一屏的 1/3 量级，越拉越沉；
 * - 松手/惯性撞边：剩余速度注入弹簧（dampingRatio 0.82、stiffness 280），
 *   带速度继承地弹回原位，轻微过冲后收敛；
 * - 位移只走 graphicsLayer translation（绘制阶段），不触发布局/重组，
 *   185Hz 下逐帧跟手。
 *
 * 通过 LocalOverscrollFactory 全局注入，覆盖全部 Lazy 列表与 scroll 容器。
 * 与下拉刷新共存：下拉刷新在 nested scroll 阶段先消费位移，
 * 本效果只处理消费不掉的剩余量，不抢手势。
 */
object BounceOverscrollFactory : OverscrollFactory {
    override fun createOverscrollEffect(): OverscrollEffect = BounceOverscrollEffect()

    // OverscrollFactory 要求实现方显式提供 equals/hashCode（单例用身份语义）。
    override fun equals(other: Any?): Boolean = this === other
    override fun hashCode(): Int = System.identityHashCode(this)
}

private class BounceOverscrollEffect : OverscrollEffect {

    private var offset by mutableStateOf(Offset.Zero)
    private var springJob: Job? = null
    private val scope = CoroutineScope(Dispatchers.Main.immediate)

    override val isInProgress: Boolean
        get() = offset != Offset.Zero

    // foundation 1.8+ 以 node 取代 effectModifier（后者已是 error 级弃用）：
    // 位移在 layer block 里读 offset 状态，只失效图层、不触发布局/重组。
    override val node: DelegatableNode = object : Modifier.Node(), LayoutModifierNode {
        override fun MeasureScope.measure(
            measurable: Measurable,
            constraints: Constraints,
        ): MeasureResult {
            val placeable = measurable.measure(constraints)
            return layout(placeable.width, placeable.height) {
                placeable.placeRelativeWithLayer(0, 0) {
                    translationX = offset.x
                    translationY = offset.y
                }
            }
        }
    }

    override fun applyToScroll(
        delta: Offset,
        source: NestedScrollSource,
        performScroll: (Offset) -> Offset,
    ): Offset {
        // 新拖拽打断回弹动画，立即接管位移。
        springJob?.cancel()
        springJob = null
        // 已有回弹位移时，先用反向拖拽把位移收回，再交给列表滚动，
        // 避免内容与手指脱节。
        var remaining = delta
        if (offset != Offset.Zero) {
            val consumedByBounce = consumeBounce(delta)
            remaining = delta - consumedByBounce
            if (remaining == Offset.Zero) return delta
        }
        val consumed = performScroll(remaining)
        val leftover = remaining - consumed
        if (leftover != Offset.Zero) {
            offset += rubberBand(leftover, offset)
        }
        return delta // 剩余量已被回弹位移吸收，视为全部消费
    }

    override suspend fun applyToFling(
        velocity: Velocity,
        performFling: suspend (Velocity) -> Velocity,
    ) {
        val consumed = performFling(velocity)
        val leftover = Velocity(velocity.x - consumed.x, velocity.y - consumed.y)
        if (offset == Offset.Zero && leftover == Velocity.Zero) return
        // 惯性撞边且尚无位移：先按剩余速度给出一段初始位移，再弹簧归位，
        // 形成“撞边—弹回”的连续手感而非硬停。
        if (offset == Offset.Zero) {
            offset = Offset(
                x = (leftover.x * FLING_DISPLACE_SECONDS).coerceIn(-MAX_FLING_DISPLACE, MAX_FLING_DISPLACE),
                y = (leftover.y * FLING_DISPLACE_SECONDS).coerceIn(-MAX_FLING_DISPLACE, MAX_FLING_DISPLACE),
            )
        }
        springBack(initialVelocity = Offset(leftover.x, leftover.y))
    }

    /** 反向拖拽收回回弹位移，返回被回弹消费的 delta。 */
    private fun consumeBounce(delta: Offset): Offset {
        val newX = consumeAxis(offset.x, delta.x)
        val newY = consumeAxis(offset.y, delta.y)
        val consumed = Offset(offset.x - newX, offset.y - newY)
        offset = Offset(newX, newY)
        // delta 方向与位移相反时，手指移动量需按阻力反推；这里用位移差近似，
        // 保证内容严格跟手（位移变化 = 手指变化的阻尼版本在拖出阶段已处理）。
        return consumed
    }

    private fun consumeAxis(current: Float, delta: Float): Float {
        if (current == 0f) return 0f
        // delta 与位移同号 = 继续往外拉，交给 performScroll/leftover 处理；
        // 异号 = 往回收，直接抵消位移但不越过零点。
        return if ((current > 0f) == (delta > 0f)) current
        else if (abs(delta) >= abs(current)) 0f
        else current + delta
    }

    /** 橡皮筋阻力：位移越大，每像素手指移动换来的位移越少。 */
    private fun rubberBand(leftover: Offset, current: Offset): Offset {
        fun axis(delta: Float, cur: Float): Float {
            val resistance = BASE_RESISTANCE / (1f + abs(cur) / RUBBER_BAND_RANGE)
            return delta * resistance
        }
        return Offset(axis(leftover.x, current.x), axis(leftover.y, current.y))
    }

    private fun springBack(initialVelocity: Offset) {
        springJob?.cancel()
        val start = offset
        if (start == Offset.Zero) return
        springJob = scope.launch {
            val anim = Animatable(start, Offset.VectorConverter)
            anim.animateTo(
                targetValue = Offset.Zero,
                animationSpec = spring(dampingRatio = 0.82f, stiffness = 280f),
                initialVelocity = initialVelocity,
            ) {
                offset = value
            }
            offset = Offset.Zero
        }
    }

    private companion object {
        const val BASE_RESISTANCE = 0.55f
        const val RUBBER_BAND_RANGE = 320f
        const val FLING_DISPLACE_SECONDS = 0.045f
        const val MAX_FLING_DISPLACE = 140f
    }
}
