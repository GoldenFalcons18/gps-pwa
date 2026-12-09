package com.goldenfalcons.sailinggps

import android.app.Activity
import android.graphics.Color
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.BaseAdapter
import android.widget.LinearLayout
import android.widget.ListView
import android.widget.TextView
import androidx.appcompat.app.AlertDialog

internal fun <T> Activity.showWindMarkHistory(
    title: String,
    load: () -> List<T>,
    summary: (T) -> String,
    delete: (Int, T) -> Unit,
    onChanged: (Int) -> Unit,
    onError: (Throwable) -> Unit
) {
    fun dp(value: Int) = (resources.displayMetrics.density * value).toInt()
    var rows = load()
    val list = ListView(this)
    val empty = TextView(this).apply {
        text = "記録はありません"
        gravity = Gravity.CENTER
        setTextColor(Color.LTGRAY)
    }
    val content = android.widget.FrameLayout(this).apply {
        setBackgroundColor(0xff232325.toInt())
        layoutParams = ViewGroup.LayoutParams(-1, dp(320))
        minimumHeight = dp(240)
        addView(list, android.widget.FrameLayout.LayoutParams(-1, -1))
        addView(empty, android.widget.FrameLayout.LayoutParams(-1, -1))
    }
    val adapter = object : BaseAdapter() {
        override fun getCount() = rows.size
        override fun getItem(position: Int): T = rows[rows.lastIndex - position]
        override fun getItemId(position: Int) = position.toLong()
        override fun getView(position: Int, recycled: View?, parent: ViewGroup): View {
            val row = recycled as? LinearLayout ?: LinearLayout(this@showWindMarkHistory).apply {
                gravity = Gravity.CENTER_VERTICAL
                minimumHeight = dp(48)
                setPadding(dp(16), dp(8), dp(16), dp(8))
                addView(TextView(context).apply {
                    setTextColor(Color.WHITE)
                    textSize = 16f
                }, LinearLayout.LayoutParams(0, -2, 1f))
                addView(TextView(context).apply {
                    text = "削除"
                    setTextColor(0xffff6961.toInt())
                    setPadding(dp(12), 0, 0, 0)
                })
            }
            val details = summary(getItem(position))
            (row.getChildAt(0) as TextView).text = details
            row.contentDescription = "$details 削除"
            return row
        }
    }
    list.adapter = adapter
    list.emptyView = empty
    list.setOnItemClickListener { _, _, position, _ ->
        val index = rows.lastIndex - position
        val target = rows[index]
        AlertDialog.Builder(this)
            .setTitle("この記録を削除しますか？")
            .setMessage(summary(target))
            .setNegativeButton("キャンセル", null)
            .setPositiveButton("削除") { _, _ ->
                runCatching { delete(index, target) }
                    .onSuccess {
                        rows = load()
                        adapter.notifyDataSetChanged()
                        onChanged(rows.size)
                    }
                    .onFailure(onError)
            }.show()
    }
    AlertDialog.Builder(this)
        .setTitle(title)
        .setView(content)
        .setPositiveButton("完了", null)
        .show()
}
