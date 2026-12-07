package com.goldenfalcons.sailinggps

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.util.AttributeSet
import android.view.View
import java.util.Locale

/** Seven segment SOG display, scaled to the available width. */
class SpeedDisplayView(context: Context, attrs: AttributeSet? = null) : View(context, attrs) {
    var speedValue: Double? = null
        set(value) { field = value; invalidate(); contentDescription = value?.let { "対地速度 %.1f".format(it) } ?: "対地速度 未取得" }
    var largeDecimal=true
        set(value) { field=value;invalidate() }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val masks = intArrayOf(0x3f, 0x06, 0x5b, 0x4f, 0x66, 0x6d, 0x7d, 0x07, 0x7f, 0x6f)

    private val lit = Color.rgb(52, 199, 89)
    private val unlit = Color.rgb(14, 14, 14)
    private val shapes = arrayOf(
        floatArrayOf(14.08f,0f,73.92f,0f,59.84f,14.08f,28.16f,14.08f),
        floatArrayOf(88f,14.08f,88f,82.96f,73.92f,75.92f,73.92f,28.16f),
        floatArrayOf(88f,97.04f,88f,165.92f,73.92f,151.84f,73.92f,104.08f),
        floatArrayOf(14.08f,180f,73.92f,180f,59.84f,165.92f,28.16f,165.92f),
        floatArrayOf(0f,97.04f,14.08f,104.08f,14.08f,151.84f,0f,165.92f),
        floatArrayOf(0f,14.08f,14.08f,28.16f,14.08f,75.92f,0f,82.96f),
        floatArrayOf(14.08f,90f,28.16f,82.96f,59.84f,82.96f,73.92f,90f,59.84f,97.04f,28.16f,97.04f)
    ).map { points ->
        Path().apply {
            moveTo(points[0], points[1])
            for (i in 2 until points.size step 2) lineTo(points[i], points[i + 1])
            close()
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val value = speedValue?.takeIf { it.isFinite() && it >= 0 }?.let { String.format(Locale.US, "%.1f", it) } ?: "--.-"
        val slots = value.fold(0f) { total, char -> total + if (char == '.') 32f else 100f }
        val scale = minOf(width / slots, height / 180f)
        canvas.save()
        canvas.translate((width - slots * scale) / 2f, (height - 180f * scale) / 2f)
        canvas.scale(scale, scale)
        value.forEach { char ->
            if (char == '.') {
                paint.color = lit
                val radius = if (largeDecimal) 12f else 8f
                canvas.drawCircle(16f, 180f - radius, radius, paint)
                canvas.translate(32f, 0f)
            } else {
                val mask = if (char.isDigit()) masks[char.digitToInt()] else 0x40
                canvas.save()
                canvas.translate(6f, 0f)
                shapes.forEachIndexed { index, path ->
                    paint.color = if (mask and (1 shl index) != 0) lit else unlit
                    canvas.drawPath(path, paint)
                }
                canvas.restore()
                canvas.translate(100f, 0f)
            }
        }
        canvas.restore()
    }
}
