package com.goldenfalcons.sailinggps

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Bitmap
import android.graphics.Paint
import android.graphics.RectF
import android.util.AttributeSet
import android.view.View

class SignalMastView @JvmOverloads constructor(context: Context, attrs: AttributeSet? = null) : View(context, attrs) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var previous = emptyList<SignalFlagState>()
    private var flags = emptyList<SignalFlagState>()
    private var progress = 1f
    private val artworkCache = mutableMapOf<String, Bitmap>()

    fun show(states: List<SignalFlagState>, animate: Boolean) {
        if (states == flags) return
        previous = flags
        flags = states
        if (animate) {
            ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 420
                addUpdateListener { progress = it.animatedValue as Float; invalidate() }
                start()
            }
        } else {
            progress = 1f
            invalidate()
        }
    }

    private fun drawInternationalArtwork(canvas: Canvas, state: SignalFlagState, bounds: RectF) {
        val name = when (state.id) {
            "AP" -> "Answering Pennant"
            "第一代表" -> "First Substitute"
            "Z" -> "Zulu"
            "L" -> "Lima"
            else -> state.id.removePrefix("intl:")
        }
        val bitmap = SignalClassLogoAssets.internationalBitmap(context, name) ?: artworkCache.getOrPut(name) {
            val width = 300
            val height = 200
            val image = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val artwork = SignalFlagArtworkView(context, name)
            artwork.measure(
                MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY)
            )
            artwork.layout(0, 0, width, height)
            artwork.draw(Canvas(image))
            image
        }
        canvas.drawBitmap(bitmap, null, bounds, paint)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        canvas.drawColor(0xff63c7f0.toInt())
        val density = resources.displayMetrics.density
        val inset = w * 0.04f
        val polePitch = minOf(28f * density + w * 0.10f, (w - 2 * inset - 28f * density).coerceAtLeast(0f) / 4f)
        val poleXs = (0 until 5).map { inset + it * polePitch + density }
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 2f * density
        poleXs.forEachIndexed { index, x ->
            paint.color = if (index == 1) 0xffff9500.toInt() else 0xff929294.toInt()
            canvas.drawLine(x, 0f, x, h * 0.94f, paint)
        }
        paint.style = Paint.Style.FILL

        flags.forEachIndexed { index, state ->
            if (!state.raised && previous.getOrNull(index)?.raised != true) return@forEachIndexed
            val otherFlagOrdinal = flags.take(index).count { it.id != "橙" && it.id != "orange" }
            val poleIndex = SignalMastLayout.poleIndex(state.id, otherFlagOrdinal)
            val mastX = poleXs[poleIndex]
            val flagWidth = 25f * density
            val flagHeight = 18f * density
            val topY = 8f * density
            val downY = h * 0.72f
            val poleStack = flags.take(index).mapIndexed { priorIndex, priorState ->
                priorIndex to priorState
            }.count { (priorIndex, priorState) ->
                (priorState.raised || previous.getOrNull(priorIndex)?.raised == true) &&
                    SignalMastLayout.poleIndex(priorState.id, flags.take(priorIndex).count { it.id != "橙" && it.id != "orange" }) == poleIndex
            }
            val oldRaised = previous.getOrNull(index)?.raised ?: false
            val stackOffset = poleStack * 13f * density
            val y = if (oldRaised == state.raised) {
                if (state.raised) topY + stackOffset else downY + stackOffset
            } else if (state.raised) {
                downY + stackOffset + (topY - downY) * progress
            } else {
                topY + stackOffset + (downY - topY) * progress
            }
            val flagRect = RectF(mastX, y, (mastX + flagWidth).coerceAtMost(w), (y + flagHeight).coerceAtMost(h))
            val classFlag = state.id.startsWith("class-") || state.id == "級"
            val white = 0xFFFFFFFF.toInt()
            val black = 0xFF111111.toInt()
            val red = 0xFFD71920.toInt()
            val blue = 0xFF1769FF.toInt()
            val yellow = 0xFFE6D300.toInt()
            fun fill(color: Int) { paint.color = color; canvas.drawRect(flagRect, paint) }
            fun triangle(color: Int, points: List<Pair<Float, Float>>) {
                paint.color = color
                val path = android.graphics.Path().apply {
                    moveTo(mastX + flagWidth * points[0].first, y + flagHeight * points[0].second)
                    points.drop(1).forEach { lineTo(mastX + flagWidth * it.first, y + flagHeight * it.second) }
                    close()
                }
                canvas.drawPath(path, paint)
            }
            fun pennant(colors: List<Int>) {
                val path = android.graphics.Path().apply {
                    moveTo(mastX, y)
                    lineTo(mastX + flagWidth, y + flagHeight * 0.5f)
                    lineTo(mastX, y + flagHeight)
                    close()
                }
                val save = canvas.save()
                canvas.clipPath(path)
                colors.forEachIndexed { band, color ->
                    paint.color = color
                    val left = mastX + flagWidth * band / colors.size
                    val right = mastX + flagWidth * (band + 1) / colors.size
                    canvas.drawRect(left, y, right, y + flagHeight, paint)
                }
                canvas.restoreToCount(save)
                paint.color = 0xff333333.toInt()
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = (flagWidth * 0.018f).coerceAtLeast(1f)
                canvas.drawPath(path, paint)
                paint.style = Paint.Style.FILL
            }
            when (state.style) {
                "internationalFlag" -> drawInternationalArtwork(canvas, state, flagRect)
                "textFlag" -> {
                    fill(state.color)
                    val label = state.id.removePrefix("text:")
                    paint.color = if (android.graphics.Color.luminance(state.color) > 0.45f) black else white
                    paint.textAlign = Paint.Align.CENTER
                    paint.typeface = android.graphics.Typeface.create("sans-serif", android.graphics.Typeface.BOLD)
                    paint.textSize = minOf(flagHeight * 0.58f, flagWidth * 1.45f / label.length.coerceAtLeast(1))
                    canvas.drawText(label, flagRect.centerX(), flagRect.centerY() - (paint.ascent() + paint.descent()) / 2f, paint)
                    paint.textAlign = Paint.Align.LEFT
                }
                "blueSquare" -> {
                    fill(state.color)
                    paint.color = white
                    canvas.drawRect(mastX + flagWidth * 0.34f, y + flagHeight * 0.30f, mastX + flagWidth * 0.66f, y + flagHeight * 0.70f, paint)
                }
                "circle" -> {
                    fill(state.color); paint.color = black
                    canvas.drawCircle(flagRect.centerX(), flagRect.centerY(), flagHeight * 0.24f, paint)
                }
                "diagonal" -> { fill(state.color); triangle(state.secondaryColor, listOf(0f to 0f, 1f to 0f, 0f to 1f)) }
                "checker" -> {
                    fill(state.color); paint.color = state.secondaryColor
                    canvas.drawRect(mastX + flagWidth * 0.5f, y, mastX + flagWidth, y + flagHeight * 0.5f, paint)
                    canvas.drawRect(mastX, y + flagHeight * 0.5f, mastX + flagWidth * 0.5f, y + flagHeight, paint)
                }
                "apFlag" -> pennant(listOf(red, white, red, white, red))
                "hFlag" -> {
                    fill(white); paint.color = red
                    canvas.drawRect(mastX + flagWidth * 0.5f, y, mastX + flagWidth, y + flagHeight, paint)
                }
                "lFlag" -> {
                    fill(yellow); paint.color = black
                    canvas.drawRect(mastX + flagWidth * 0.5f, y, mastX + flagWidth, y + flagHeight * 0.5f, paint)
                    canvas.drawRect(mastX, y + flagHeight * 0.5f, mastX + flagWidth * 0.5f, y + flagHeight, paint)
                }
                "zFlag" -> {
                    fill(black)
                    triangle(yellow, listOf(0f to 0f, 1f to 0f, 0.5f to 0.5f))
                    triangle(blue, listOf(1f to 0f, 1f to 1f, 0.5f to 0.5f))
                    triangle(red, listOf(1f to 1f, 0f to 1f, 0.5f to 0.5f))
                }
                "firstSub" -> pennant(listOf(blue, yellow, blue))
                "xFlag" -> {
                    fill(white); paint.color = blue
                    paint.strokeWidth = flagHeight * 0.18f
                    canvas.drawLine(mastX, y, mastX + flagWidth, y + flagHeight, paint)
                    canvas.drawLine(mastX + flagWidth, y, mastX, y + flagHeight, paint)
                }
                "classLogo" -> {
                    val prefs = context.getSharedPreferences("display", Context.MODE_PRIVATE)
                    val bg = prefs.getInt("signalClassLogoBackgroundColor", white)
                    val ink = prefs.getInt("signalClassLogoTextColor", black)
                    fill(bg)
                    val logoName = state.id.removePrefix("class-")
                    val bitmap = artworkCache.getOrPut("class:$logoName") {
                        SignalClassLogoAssets.bitmap(context, logoName) ?: Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
                    }
                    if (bitmap.width > 1) {
                        val oldFilter = paint.colorFilter
                        paint.colorFilter = android.graphics.PorterDuffColorFilter(ink, android.graphics.PorterDuff.Mode.SRC_IN)
                        canvas.drawBitmap(bitmap, null, flagRect, paint)
                        paint.colorFilter = oldFilter
                    } else {
                        paint.color = ink
                        paint.typeface = android.graphics.Typeface.create("sans-serif-black", android.graphics.Typeface.BOLD_ITALIC)
                        paint.textAlign = Paint.Align.CENTER
                        paint.textSize = (flagHeight * 0.52f).coerceAtMost(flagWidth * (1.35f / logoName.length.coerceAtLeast(2)))
                        canvas.drawText(logoName, flagRect.centerX(), flagRect.centerY() - (paint.ascent() + paint.descent()) / 2f, paint)
                        paint.textAlign = Paint.Align.LEFT
                    }
                }
                else -> fill(state.color)
            }
        }
    }
}

