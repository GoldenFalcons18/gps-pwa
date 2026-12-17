package com.goldenfalcons.sailinggps

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Typeface
import android.os.Build
import android.view.Gravity
import android.view.ViewGroup
import android.widget.Button
import android.widget.LinearLayout
import android.widget.NumberPicker
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

/** Wheel editor matching the phone UI. Switching axes or formats never changes the stored coordinate. */
internal class WaypointCoordinatePicker(
    context: Context,
    latitude: Double,
    longitude: Double
) : LinearLayout(context) {
    var latitude: Double = latitude
        private set
    var longitude: Double = longitude
        private set
    private var latitudeSelected = true
    private var format = 1
    private val orange = Color.rgb(255, 159, 10)
    private val formats = listOf("度", "度分", "度分秒")
    private val tabs = row()
    private val axes = row()
    private val wheels = row()
    private val formatButtons = formats.mapIndexed { index, name ->
        control(name) { format = index; refresh() }.also { tabs.addView(it, weighted()) }
    }
    private val latitudeButton = control("") { latitudeSelected = true; refresh() }
    private val longitudeButton = control("") { latitudeSelected = false; refresh() }

    init {
        orientation = VERTICAL
        addView(tabs)
        axes.addView(latitudeButton, weighted())
        axes.addView(longitudeButton, weighted())
        addView(axes)
        wheels.setBackgroundColor(Color.rgb(28, 28, 30))
        addView(wheels, LayoutParams(-1, dp(170)))
        refresh()
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).roundToInt()
    private fun row() = LinearLayout(context).apply {
        orientation = HORIZONTAL
        gravity = Gravity.CENTER
        layoutDirection = LAYOUT_DIRECTION_LTR
    }
    private fun weighted() = LayoutParams(0, -2, 1f)
    private fun control(title: String, action: () -> Unit) = Button(context).apply {
        text = title
        isAllCaps = false
        minWidth = 0
        minimumWidth = 0
        minimumHeight = dp(48)
        setTextColor(orange)
        setPadding(dp(2), 0, dp(2), 0)
        setOnClickListener { action() }
    }
    private fun mark(button: Button, selected: Boolean) {
        button.isSelected = selected
        button.backgroundTintList = ColorStateList.valueOf(
            if (selected) Color.rgb(76, 76, 80) else Color.rgb(22, 22, 22)
        )
    }
    private fun formatted(value: Double, isLat: Boolean): String {
        val sign = if (isLat) (if (value < 0) "S" else "N") else (if (value < 0) "W" else "E")
        val v = abs(value)
        return when (format) {
            0 -> String.format(Locale.US, "%.6f°%s", v, sign)
            1 -> NavigationUtils.formatDm(value, isLat)
            else -> {
                val ticks = (v * 360000).roundToInt()
                String.format(Locale.US, "%d°%02d′%05.2f″%s", ticks / 360000, ticks / 6000 % 60, (ticks % 6000) / 100.0, sign)
            }
        }
    }
    private fun refreshHeader() {
        formatButtons.forEachIndexed { index, button -> mark(button, index == format) }
        latitudeButton.text = "${formatted(latitude, true)}\n緯度"
        longitudeButton.text = "${formatted(longitude, false)}\n経度"
        latitudeButton.typeface = Typeface.MONOSPACE
        longitudeButton.typeface = Typeface.MONOSPACE
        mark(latitudeButton, latitudeSelected)
        mark(longitudeButton, !latitudeSelected)
    }
    private fun refresh() {
        refreshHeader()
        wheels.removeAllViews()
        val isLat = latitudeSelected
        val value = if (isLat) latitude else longitude
        val hemisphere = if (isLat) listOf("N", "S") else listOf("E", "W")
        val maxDegree = if (isLat) 90 else 180
        val scale = when (format) { 0 -> 1000000; 1 -> 600000; else -> 360000 }
        val ticks = (abs(value).coerceAtMost(maxDegree.toDouble()) * scale).roundToInt()
        val result = mutableListOf<NumberPicker>()
        fun wheel(name: String, max: Int, current: Int, width: Float = 1f, label: (Int) -> String) {
            val picker = NumberPicker(context).apply {
                minValue = 0
                maxValue = max
                wrapSelectorWheel = false
                displayedValues = Array(max + 1, label)
                this.value = current
                contentDescription = name
                descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
                if (Build.VERSION.SDK_INT >= 29) setTextColor(Color.WHITE)
            }
            result.add(picker)
            wheels.addView(picker, LayoutParams(0, -1, width))
        }
        fun digits(number: Int, count: Int, unit: String) {
            number.toString().padStart(count, '0').forEachIndexed { index, digit ->
                wheel("$unit ${index + 1}桁目", 9, digit.digitToInt()) { it.toString() }
            }
        }
        wheel("度", maxDegree, ticks / scale, 1.8f) { "$it°" }
        when (format) {
            0 -> digits(ticks % scale, 6, "小数")
            1 -> {
                wheel("分", 59, ticks / 10000 % 60, 1.35f) { "$it." }
                digits(ticks % 10000, 4, "分の小数")
            }
            else -> {
                wheel("分", 59, ticks / 6000 % 60, 1.35f) { "$it′" }
                wheel("秒", 59, ticks / 100 % 60, 1.35f) { "$it." }
                digits(ticks % 100, 2, "秒の小数")
            }
        }
        wheel("方角", 1, if (value < 0) 1 else 0) { hemisphere[it] }
        fun fraction(start: Int): Int = result.subList(start, result.lastIndex).fold(0) { acc, picker -> 10 * acc + picker.value }
        result.forEach { picker ->
            picker.setOnValueChangedListener { _, _, _ ->
                val deg = result[0].value
                val decimal = when (format) {
                    0 -> deg + fraction(1) / 1000000.0
                    1 -> deg + (result[1].value + fraction(2) / 10000.0) / 60.0
                    else -> deg + result[1].value / 60.0 + (result[2].value + fraction(3) / 100.0) / 3600.0
                }.coerceAtMost(maxDegree.toDouble())
                val next = if (result.last().value == 1) -decimal else decimal
                if (isLat) latitude = next else longitude = next
                refreshHeader()
            }
        }
    }
}
