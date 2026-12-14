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
import kotlinx.coroutines.delay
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
 * - 快速滑动惯性撞边（smooth6）：applyToScroll 对 Fling 逐帧把
 *   leftover 按平方渐近橡皮筋累积成边缘位移（自然上提），但返回值
 *   只报 performScroll 的如实消费量、绝不把 leftover 报成已消费——
 *   DefaultFlingBehavior 靠“有未消费量”在撞边帧取消衰减动画；
 *   随后 applyToFling 若已有累积位移就走软弹簧回落
 *   （dampingRatio 0.75、stiffness 55，约 0.85 秒收敛），
 *   performFling 的返回值（剩余速度，见下）只作弹簧初速参考、
 *   不作唯一触发条件；无位移且剩余速度大时保留初速上提兜底。
 *   若某容器不走 applyToFling，累积后 150ms 无新帧的静止看门狗
 *   同样触发回落，无瞬时跳变、不拉弓；
 * - 位移只走 graphicsLayer translation（绘制阶段），不触发布局/重组，
 *   185Hz 下逐帧跟手。
 *
 * 通过 LocalOverscrollFactory 全局注入，覆盖全部 Lazy 列表与 scroll 容器。
 * 与下拉刷新共存：下拉刷新在 nested scroll 阶段先消费位移，
 * 本效果只处理消费不掉的剩余量，不抢手势。
 *
 * 安全约束（2026-12-14 装机 bug 修复：划到顶刹不住、内容持续下滑后闪退）：
 * - 第一版闪退根因是 Fling 逐帧 leftover 无上限累积 + 消费量符号
 *   反了。smooth4 改渐近累积仍实测失败（到底停死、无上提）：它对
 *   Fling 返回“全部消费”，违反官方契约——Android 官方实现
 *   applyToScroll 只对 Drag 拉边、Fling 剩余量如实返回未消费，
 *   DefaultFlingBehavior 在 abs(delta-consumed)>0.5 时取消衰减并
 *   把剩余速度交给 applyToFling；返回全部消费使衰减动画撞边后
 *   继续空转把速度烧完，applyToFling 剩余速度≈0，无惯性上提。
 *   smooth5 改为只透传+剩余速度驱动弹簧仍实测失败（到底停死、
 *   上抬全靠硬拽）：applyToFling 的 performFling 返回值本身就是
 *   剩余速度（官方 AndroidOverscroll 直接拿它 onAbsorb），smooth5
 *   误作已消费量用 velocity 减它，撞边时返回值≈传入速度、
 *   相减≈0，弹簧从未触发。本版逐帧累积位移作主触发（返回值仍
 *   如实、leftover 与 delta/位移同号有官方源码依据）、剩余速度
 *   语义修正后只作初速参考；位移全程钳制在 ±MAX_OFFSET；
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
    private var flingSettleJob: Job? = null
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
            // 程序化滚动：只透传，不回弹。
            return performScroll(safeDelta)
        }
        if (source == NestedScrollSource.Fling) {
            // 惯性逐帧累积上提，但返回值只报 performScroll 的如实
            // 消费量，绝不把 leftover 报成已消费：DefaultFlingBehavior
            // 靠 abs(delta-consumed)>0.5 在撞边帧取消衰减动画；若返回
            // 全部消费，衰减动画撞边后空转把速度烧完、到底停死
            // （smooth4 实测失败根因）。符号依据官方 AndroidOverscroll
            // 源码：leftover 与 delta 同号、位移平移同号即向外上提。
            // 累积走平方渐近橡皮筋封顶 + ±MAX_OFFSET 硬上限，防
            // smooth1 式无上限累积。verticalScroll 与 Lazy 均经
            // Modifier.scrollable 的同一 overscroll 路径到此。
            val consumed = performScroll(safeDelta)
            val leftover = safeDelta - consumed
            if (leftover != Offset.Zero) {
                offset = (offset + flingRubberBand(leftover, offset)).clamped()
                scheduleFlingSettle()
            }
            return consumed
        }
        // 新拖拽打断回弹动画与静止看门狗。
        springJob?.cancel()
        springJob = null
        flingSettleJob?.cancel()
        flingSettleJob = null
        // 已有回弹位移时，先用反向拖拽把位移收回，再交给列表滚动，
        // 避免内容与手指脱节。performScroll 必须恰好调用一次
        // （官方契约），remaining 为零时也要调用。
        var remaining = safeDelta
        var consumedByBounce = Offset.Zero
        if (offset != Offset.Zero) {
            consumedByBounce = consumeBounce(safeDelta)
            remaining = safeDelta - consumedByBounce
        }
        val consumed = performScroll(remaining)
        val leftover = remaining - consumed
        if (leftover != Offset.Zero) {
            offset = (offset + rubberBand(leftover, offset)).clamped()
        }
        // 剩余量已被回弹位移吸收，消费量如实合计。
        return consumedByBounce + consumed + leftover
    }

    override suspend fun applyToFling(
        velocity: Velocity,
        performFling: suspend (Velocity) -> Velocity,
    ) {
        // 新惯性接管：停掉上一轮回弹弹簧与静止看门狗（位移保留，
        // 继续上提/回落；本函数即回落触发点，不再等看门狗）。
        springJob?.cancel()
        springJob = null
        flingSettleJob?.cancel()
        flingSettleJob = null
        val safeVelocity = Velocity(velocity.x.finite(), velocity.y.finite())
        // performFling 的返回值本身就是剩余速度（官方
        // AndroidOverscroll 直接拿它 onAbsorb），不是已消费量；
        // smooth5 误用 velocity 减它，撞边时相减≈0、弹簧未触发。
        // 本版主触发是 applyToScroll 已累积的位移，剩余速度只作
        // 弹簧初速参考；无位移且剩余速度大时靠初速上提兜底。
        // 符号依据官方实现：velocity.y<0 为向底部惯性
        // （bottomEffect.onAbsorb），与 delta/位移同号，作弹簧初速
        // 即继续向外上提，随后被软弹簧柔和拉回；不做瞬时位移跳变。
        val leftover = performFling(safeVelocity)
        val initialVelocity = Offset(
            (leftover.x.finite() * FLING_VELOCITY_FACTOR)
                .coerceIn(-MAX_SPRING_VELOCITY, MAX_SPRING_VELOCITY),
            (leftover.y.finite() * FLING_VELOCITY_FACTOR)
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

    private fun rubberBand(leftover: Offset, current: Offset): Offset = Offset(
        leftover.x * axisResistance(current.x),
        leftover.y * axisResistance(current.y),
    )

    /**
     * 惯性累积橡皮筋：平方渐近封顶，系数随位移平方衰减，
     * 累积总量天然收敛（剩余总位移 1000/3000/6000px 约上提
     * 134/221/296px），再叠 ±MAX_OFFSET 硬上限，绝不无上限累积。
     */
    private fun flingRubberBand(leftover: Offset, current: Offset): Offset = Offset(
        leftover.x * flingResistance(current.x),
        leftover.y * flingResistance(current.y),
    )

    private fun flingResistance(current: Float): Float {
        val ratio = 1f + abs(current) / FLING_RUBBER_RANGE
        return FLING_BASE_RESISTANCE / (ratio * ratio)
    }

    /**
     * 静止看门狗：惯性累积位移后若 150ms 无新帧、且 applyToFling
     * 未被调用（个别容器路径差异），自行触发软弹簧回落；正常路径
     * 下 applyToFling 紧随撞边帧到达并取消本看门狗。逐帧累积时
     * 每帧重置计时，只在真正静止后触发。
     */
    private fun scheduleFlingSettle() {
        flingSettleJob?.cancel()
        flingSettleJob = scope.launch {
            delay(FLING_SETTLE_DELAY_MS)
            if (offset != Offset.Zero) springBack(initialVelocity = Offset.Zero)
        }
    }

    private fun springBack(initialVelocity: Offset) {
        flingSettleJob?.cancel()
        flingSettleJob = null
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

        /**
         * 惯性剩余速度转弹簧初速的系数：剩余速度 3000px/s →
         * 初速 1350px/s，软弹簧（ω≈7.4rad/s、ζ=0.75）上提峰值
         * 约 100px、约 0.85 秒收敛；速度越大上提越多，初速钳制
         * 封顶后峰值约 120px 量级，柔和不拉弓。
         */
        const val FLING_VELOCITY_FACTOR = 0.45f
        /** 惯性累积起步系数与平方渐近特征位移（px）。 */
        const val FLING_BASE_RESISTANCE = 0.55f
        const val FLING_RUBBER_RANGE = 70f
        /** 惯性累积后静止多久触发看门狗回落（ms）。 */
        const val FLING_SETTLE_DELAY_MS = 150L
        /** 初速低于此值且无位移时不触发微回弹。 */
        const val MIN_SPRING_VELOCITY = 45f
        /** 回弹位移硬上限（px）：约一屏的 1/5 量级，绝不无限累积。 */
        const val MAX_OFFSET = 420f
        /** 弹簧初速上限（px/s）：防止极端惯性把位移甩到失控。 */
        const val MAX_SPRING_VELOCITY = 1600f
        const val SPRING_TIMEOUT_MS = 2000L
    }
}
