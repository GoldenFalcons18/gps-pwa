package com.goldenfalcons.sailinggps

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.Instant
import java.util.Locale

data class MarkLogRow(
    val date: String,
    val time: String,
    val markTag: String,
    val latitude: Double,
    val longitude: Double
)

data class WindLogRow(
    val time: String,
    val latitude: Double,
    val longitude: Double,
    val windFromDegrees: Double,
    val windSpeedKnots: Double,
    val date: String? = null
)

class WindMarkLogStore(context: Context) {
    private val directory = File(context.filesDir, "wind-mark-logs").apply { mkdirs() }

    fun marks(): List<MarkLogRow> = readObjects("mark-log.json").flatMap(::decodeMarks)

    private fun decodeMarks(o: JSONObject): List<MarkLogRow> =
        if (o.has("markTag")) {
            val date = recordDay(o).orEmpty()
            val time = o.optString("time")
            listOf(MarkLogRow(date, time, o.optString("markTag"), o.getDouble("latitude"), o.getDouble("longitude")))
        } else if (o.has("markALatitude") && o.has("markBLatitude")) {
            val (date, time) = dateAndTime(o.optString("time"))
            listOf(
                MarkLogRow(date, time, "A", o.getDouble("markALatitude"), o.getDouble("markALongitude")),
                MarkLogRow(date, time, "B", o.getDouble("markBLatitude"), o.getDouble("markBLongitude"))
            )
        } else emptyList()

    fun winds(): List<WindLogRow> = readObjects("wind-log.json").mapNotNull(::decodeWind)

    private fun decodeWind(o: JSONObject): WindLogRow? =
        runCatching {
            WindLogRow(localTime(o.optString("time")), o.getDouble("latitude"), o.getDouble("longitude"),
                o.getDouble("windFromDegrees"), o.getDouble("windSpeedKnots"), recordDay(o))
        }.getOrNull()

    private fun encodeMark(row: MarkLogRow) = JSONObject().put("date", row.date).put("time", row.time)
        .put("markTag", row.markTag).put("latitude", row.latitude).put("longitude", row.longitude)

    fun add(row: MarkLogRow) = append("mark-log.json", encodeMark(row))

    fun add(row: WindLogRow) = append("wind-log.json", JSONObject().put("date", row.date).put("time", row.time)
        .put("latitude", row.latitude).put("longitude", row.longitude)
        .put("windFromDegrees", row.windFromDegrees).put("windSpeedKnots", row.windSpeedKnots))

    private fun recordDay(row: JSONObject): String? {
        val date = row.optString("date")
        if (date.matches(Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}"))) return date
        return dateAndTime(row.optString("time")).first.ifBlank { null }
    }

    fun availableDays(): List<String> = (marks().map { it.date.takeIf { d -> d.matches(Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}")) } }
        + winds().map { it.date }).filterNotNull().distinct().sortedDescending()

    fun dayCounts(day: String): Pair<Int, Int> = marks().count { it.date == day } to winds().count { it.date == day }

    fun hasUndatedRows(): Boolean = marks().any { it.date.isBlank() } || winds().any { it.date == null }

    fun deleteDay(day: String) {
        require(day in availableDays())
        val edits = listOf("mark-log.json", "wind-log.json").mapNotNull { name ->
            val file = File(directory, name)
            if (!file.exists()) return@mapNotNull null
            val atomic = android.util.AtomicFile(file)
            val rows = JSONArray(String(atomic.readFully(), Charsets.UTF_8))
            val kept = JSONArray()
            for (i in 0 until rows.length()) {
                val row = rows.get(i)
                if (row !is JSONObject || recordDay(row) != day) kept.put(row)
            }
            if (kept.length() == rows.length()) null else atomic to kept
        }
        edits.forEach { (file, rows) -> write(file, rows) }
    }

    fun clearAll() {
        if (!directory.exists()) return
        val retired = File(directory.parentFile, ".deleted-wind-mark-${java.util.UUID.randomUUID()}")
        // Move the private log store as one unit; tracks are outside it.
        check(directory.renameTo(retired)) { "風・マークの記録を全削除できませんでした" }
        retired.deleteRecursively()
    }

    fun markCsv(): String = buildString {
        appendLine("date,time,mark_tag,latitude,longitude")
        marks().forEach { appendLine("${it.date},${it.time},${csv(it.markTag)},${decimal(it.latitude)},${decimal(it.longitude)}") }
    }

    fun windCsv(): String = buildString {
        appendLine("time,latitude,longitude,wind_from_deg,wind_speed_kn")
        winds().forEach { appendLine("${it.time},${decimal(it.latitude)},${decimal(it.longitude)},${decimal(it.windFromDegrees)},${decimal(it.windSpeedKnots)}") }
    }

    private fun decimal(value: Double) = String.format(Locale.US, "%.6f", value)
    private fun csv(value: String): String = if (value.any { it == ',' || it == '"' || it == '\n' || it == '\r' }) "\"${value.replace("\"", "\"\"")}\"" else value
    private fun localTime(value: String): String = runCatching {
        java.time.Instant.parse(value).atZone(java.time.ZoneId.systemDefault()).toLocalTime().format(java.time.format.DateTimeFormatter.ofPattern("HH:mm:ss", Locale.US))
    }.getOrElse { value }
    private fun dateAndTime(value: String): Pair<String, String> = runCatching {
        val local = java.time.Instant.parse(value).atZone(java.time.ZoneId.systemDefault())
        local.toLocalDate().toString() to local.toLocalTime().format(java.time.format.DateTimeFormatter.ofPattern("HH:mm:ss", Locale.US))
    }.getOrElse { "" to value }
    private fun readObjects(name: String): List<JSONObject> {
        val array = runCatching { JSONArray(File(directory, name).readText()) }.getOrNull() ?: return emptyList()
        return (0 until array.length()).mapNotNull { i -> runCatching { array.getJSONObject(i) }.getOrNull() }
    }
    private fun append(name: String, value: JSONObject) {
        check(directory.isDirectory || directory.mkdirs()) { "記録フォルダを作成できません" }
        val file = File(directory, name)
        val atomic = android.util.AtomicFile(file)
        val array = if (file.exists()) JSONArray(String(atomic.readFully(), Charsets.UTF_8)) else JSONArray()
        array.put(value)
        write(atomic, array)
    }

    private fun write(atomic: android.util.AtomicFile, array: JSONArray) {
        val stream = atomic.startWrite()
        try {
            stream.write(array.toString().toByteArray(Charsets.UTF_8))
            atomic.finishWrite(stream)
        } catch (error: Exception) {
            atomic.failWrite(stream)
            throw error
        }
    }
    companion object {
        private val localDateTimeFormatter = java.time.format.DateTimeFormatter.ofPattern("yyyy-MM-dd,HH:mm:ss", Locale.US)
        fun markDateTime(): Pair<String, String> {
            val values = java.time.LocalDateTime.now().format(localDateTimeFormatter).split(',')
            return values[0] to values[1]
        }
        fun windTime(): String = java.time.LocalTime.now().format(java.time.format.DateTimeFormatter.ofPattern("HH:mm:ss", Locale.US))
        fun timestamp(): String = Instant.now().toString()
    }
}
