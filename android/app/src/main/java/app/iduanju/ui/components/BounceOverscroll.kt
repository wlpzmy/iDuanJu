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
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.math.abs

/**
 * 丝滑优化 P0-2：ColorOS/iOS 式弹簧回弹（替代 Android 默认 stretch 拉伸）。
 *
 * 手感模型（2026-12-14 用户三轮反馈后对齐 iOS UIScrollView）：
 * - 拖拽撞边：起步高跟手（阻力系数 0.78），位移越大阻力渐进增大
 *   （橡皮筋，特征距离 160px），越拉越紧但起步不顿；反向推回时
 *   按同一阻力曲线对称收回，拉出/推回手感一致；位移有硬上限钳制；
 * - 快速滑动惯性撞边：不立刻回弹。惯性衰减的逐帧剩余位移按更强的
 *   渐近橡皮筋（系数 0.55/(1+位移/70)^2）累积成边缘位移，内容被
 *   惯性自然带过边缘、逐渐上提并减速（剩余总位移 1000/3000/6000px
 *   对应上提约 134/221/296px，天然封顶）；惯性耗尽后才由软弹簧
 *   （dampingRatio 0.75、stiffness 55，固有频率约 7.4rad/s）柔和
 *   回落，约 0.85 秒收敛——轨迹是“上提→减速停顿→柔和回落”；
 * - 若惯性在撞边瞬间被框架取消（无逐帧剩余量），则以剩余速度×0.55
 *   作为弹簧初速从零位移冲出上提再回落，轨迹一致、无瞬时跳变；
 * - 位移只走 graphicsLayer translation（绘制阶段），不触发布局/重组，
 *   185Hz 下逐帧跟手。
 *
 * 通过 LocalOverscrollFactory 全局注入，覆盖全部 Lazy 列表与 scroll 容器。
 * 与下拉刷新共存：下拉刷新在 nested scroll 阶段先消费位移，
 * 本效果只处理消费不掉的剩余量，不抢手势。
 *
 * 安全约束（2026-12-14 装机 bug 修复：划到顶刹不住、内容持续下滑后闪退）：
 * - 第一版闪退根因是 Fling 逐帧 leftover 用拖拽阻力无上限累积 +
 *   消费量符号反了。本版 Fling 累积改用平方渐近阻尼（位移越大
 *   系数衰减越快，总上提天然封顶在约 300px 量级），消费量符号
 *   已修正，位移全程钳制在 ±MAX_OFFSET；
 * - 弹簧初速钳制，动画 2 秒超时强制归零；
 * - 任何异常都降级为位移归零，绝不向上抛、绝不闪退。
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
        val safeDelta = delta.sanitized()
        if (source == NestedScrollSource.SideEffect) {
            // 程序化滚动：只透传，不产生回弹位移。
            return performScroll(safeDelta)
        }
        // Drag 与 Fling 都接管位移：新拖拽/新惯性打断回弹动画。
        // Fling 逐帧剩余量按渐近橡皮筋累积成边缘上提（iOS 式惯性
        // 带过边缘），与 Drag 的区别只在阻力曲线更强、天然封顶。
        springJob?.cancel()
        springJob = null
        // 已有回弹位移时，先用反向拖拽把位移收回，再交给列表滚动，
        // 避免内容与手指脱节。
        var remaining = safeDelta
        if (offset != Offset.Zero) {
            val consumedByBounce = consumeBounce(safeDelta)
            remaining = safeDelta - consumedByBounce
            if (remaining == Offset.Zero) return safeDelta
        }
        val consumed = performScroll(remaining)
        val leftover = remaining - consumed
        if (leftover != Offset.Zero) {
            offset = (offset + rubberBand(leftover, offset, source)).clamped()
        }
        return safeDelta // 剩余量已被回弹位移吸收，视为全部消费
    }

    override suspend fun applyToFling(
        velocity: Velocity,
        performFling: suspend (Velocity) -> Velocity,
    ) {
        // 新惯性接管：停掉上一轮回弹弹簧（位移保留，继续上提/回落）。
        springJob?.cancel()
        springJob = null
        val safeVelocity = Velocity(velocity.x.finite(), velocity.y.finite())
        val consumed = performFling(safeVelocity)
        val leftover = Velocity(
            (safeVelocity.x - consumed.x.finite()).finite(),
            (safeVelocity.y - consumed.y.finite()).finite(),
        )
        // 惯性已在 applyToScroll 里逐帧把边缘自然上提；到这里惯性
        // 基本耗尽，只剩柔和回落。若惯性撞边瞬间被框架取消、尚无
        // 位移，则剩余速度作弹簧初速从零冲出上提再回落。两种路径
        // 都不做瞬时位移跳变（旧版一松手立刻弹的来源）。
        // leftover 与位移同号（smooth2/3 实测方向正确），初速同号
        // 即继续向外上提，随后被弹簧柔和拉回。
        val initialVelocity = Offset(
            (leftover.x * FLING_VELOCITY_FACTOR)
                .coerceIn(-MAX_SPRING_VELOCITY, MAX_SPRING_VELOCITY),
            (leftover.y * FLING_VELOCITY_FACTOR)
                .coerceIn(-MAX_SPRING_VELOCITY, MAX_SPRING_VELOCITY),
        )
        if (offset == Offset.Zero &&
            abs(initialVelocity.x) < MIN_SPRING_VELOCITY &&
            abs(initialVelocity.y) < MIN_SPRING_VELOCITY
        ) return
        springBack(initialVelocity = initialVelocity)
    }

    /**
     * 反向拖拽收回回弹位移，返回被回弹消费的 delta。
     * 消费量必须与 delta 同号，否则 remaining 会被反向放大，
     * 列表收到夸张的滚动量。
     *
     * 柔软化：推回时位移按与拉出相同的阻力曲线对称收回
     * （手指移动 delta，位移只收回 delta×阻力系数），而不是 1:1
     * 硬收——旧版拉出慢、推回快的不对称正是“生硬”感来源之一。
     * 位移未收完前，全部手指位移都被回弹吸收（列表不滚动）；
     * 收完后多出的部分才交给列表。
     */
    private fun consumeBounce(delta: Offset): Offset {
        val old = offset
        val (newX, consumedX) = consumeAxis(old.x, delta.x)
        val (newY, consumedY) = consumeAxis(old.y, delta.y)
        offset = Offset(newX, newY)
        return Offset(consumedX, consumedY)
    }

    /** 返回 (新位移, 被回弹消费的 delta)，消费量与 delta 同号。 */
    private fun consumeAxis(current: Float, delta: Float): Pair<Float, Float> {
        if (current == 0f || delta == 0f) return current to 0f
        // delta 与位移同号 = 继续往外拉，交给 performScroll/leftover 处理。
        if ((current > 0f) == (delta > 0f)) return current to 0f
        // 异号 = 往回收：按当前阻力系数对称收回，不越过零点。
        val resistance = axisResistance(current)
        val shrink = abs(delta) * resistance
        return if (shrink >= abs(current)) {
            // 位移收完：消费掉收完所需的手指位移，其余交给列表滚动。
            val needed = abs(current) / resistance
            0f to (if (delta > 0f) needed else -needed)
        } else {
            (current + delta * resistance) to delta
        }
    }

    /** 拖拽橡皮筋阻力系数：起步跟手，位移越大系数越小、越拉越紧。 */
    private fun axisResistance(current: Float): Float =
        BASE_RESISTANCE / (1f + abs(current) / RUBBER_BAND_RANGE)

    /**
     * 惯性橡皮筋阻力系数：平方渐近衰减。惯性剩余总位移再大，
     * 上提位移也只缓慢趋近上限（1000/3000/6000px → 约 134/221/
     * 296px），既有自然上提感，又绝不重演第一版无上限累积。
     */
    private fun flingAxisResistance(current: Float): Float {
        val t = 1f + abs(current) / FLING_RUBBER_RANGE
        return FLING_BASE_RESISTANCE / (t * t)
    }

    private fun rubberBand(
        leftover: Offset,
        current: Offset,
        source: NestedScrollSource,
    ): Offset {
        val resistance: (Float) -> Float =
            if (source == NestedScrollSource.Fling) ::flingAxisResistance
            else ::axisResistance
        return Offset(
            leftover.x * resistance(current.x),
            leftover.y * resistance(current.y),
        )
    }

    private fun springBack(initialVelocity: Offset) {
        springJob?.cancel()
        val start = offset.clamped()
        if (start == Offset.Zero && initialVelocity == Offset.Zero) {
            offset = Offset.Zero
            return
        }
        offset = start
        springJob = scope.launch {
            try {
                val anim = Animatable(start, Offset.VectorConverter)
                // 超时兜底：无论弹簧参数如何，2 秒内必须归零收敛。
                withTimeoutOrNull(SPRING_TIMEOUT_MS) {
                    anim.animateTo(
                        targetValue = Offset.Zero,
                        animationSpec = spring(
                            dampingRatio = SPRING_DAMPING_RATIO,
                            stiffness = SPRING_STIFFNESS,
                        ),
                        initialVelocity = initialVelocity,
                    ) {
                        offset = value.clamped()
                    }
                }
                offset = Offset.Zero
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                // 降级：回弹动画出任何问题都直接归零，绝不闪退。
                offset = Offset.Zero
            }
        }
    }

    private fun Float.finite(): Float = if (isFinite()) this else 0f

    private fun Offset.sanitized(): Offset = Offset(x.finite(), y.finite())

    private fun Offset.clamped(): Offset = Offset(
        x.finite().coerceIn(-MAX_OFFSET, MAX_OFFSET),
        y.finite().coerceIn(-MAX_OFFSET, MAX_OFFSET),
    )

    private companion object {
        /**
         * 拖拽起步跟手系数：手指移动 1px，内容先跟 0.78px（旧版 0.55，
         * 一拉就沉、生硬）；随后随位移渐进收紧。
         */
        const val BASE_RESISTANCE = 0.78f

        /** 阻力减半的特征位移（px）：拉出 160px 时系数降到约 0.39。 */
        const val RUBBER_BAND_RANGE = 160f

        /**
         * 柔和回落弹簧：stiffness 55（smooth3 为 120）固有频率约
         * 7.4rad/s，dampingRatio 0.75，从 180px 上提回落约 0.85 秒
         * 收敛、过冲约 2%，是减速停顿后的柔和回落而非立刻弹回；
         * 仍远在 2 秒超时兜底之内。
         */
        const val SPRING_STIFFNESS = 55f
        const val SPRING_DAMPING_RATIO = 0.75f

        /** 惯性上提起步系数与特征位移：平方渐近，天然封顶。 */
        const val FLING_BASE_RESISTANCE = 0.55f
        const val FLING_RUBBER_RANGE = 70f

        /**
         * 惯性剩余速度转弹簧初速的系数：撞边被取消时 4000px/s
         * 剩余速度 → 初速 2200px/s → 上提峰值约 130px、0.15 秒
         * 到峰、约 0.95 秒收敛，与逐帧上提路径轨迹一致。
         */
        const val FLING_VELOCITY_FACTOR = 0.55f
        /** 初速低于此值且无位移时不触发微回弹。 */
        const val MIN_SPRING_VELOCITY = 45f
        /** 回弹位移硬上限（px）：约一屏的 1/5 量级，绝不无限累积。 */
        const val MAX_OFFSET = 420f
        /** 弹簧初速上限（px/s）：防止极端惯性把位移甩到失控。 */
        const val MAX_SPRING_VELOCITY = 2400f
        const val SPRING_TIMEOUT_MS = 2000L
    }
}
