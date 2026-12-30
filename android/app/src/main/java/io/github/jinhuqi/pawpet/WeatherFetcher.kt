package io.github.jinhuqi.pawpet

import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.Executors

data class WeatherResult(
    val city: String,
    val tempC: Int,
    val windKmph: Int,
    val kind: String, // clear | cloudy | rain | snow | wind
    val label: String,
    val summary: String
)

object WeatherFetcher {
    private val pool = Executors.newSingleThreadExecutor()
    private val snowCodes = setOf(179, 227, 230, 323, 326, 329, 332, 335, 338, 368, 371, 392, 395)
    private val rainCodes = setOf(176, 200, 263, 266, 281, 284, 293, 296, 299, 302, 305, 308, 311, 314, 353, 356, 359, 362, 365, 386, 389)

    fun fetch(city: String, onResult: (WeatherResult?) -> Unit) {
        val trimmed = city.trim()
        if (trimmed.isEmpty()) {
            onResult(null)
            return
        }
        pool.execute {
            var conn: HttpURLConnection? = null
            try {
                val enc = URLEncoder.encode(trimmed, "UTF-8").replace("+", "%20")
                val url = URL("https://wttr.in/$enc?format=j1")
                conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 8000
                    readTimeout = 8000
                    setRequestProperty("User-Agent", "curl/8.0")
                }
                if (conn.responseCode !in 200..299) {
                    onResult(null)
                    return@execute
                }
                val body = conn.inputStream.bufferedReader().use { it.readText() }
                val root = JSONObject(body)
                val cur = root.optJSONArray("current_condition")?.optJSONObject(0)
                if (cur == null) {
                    onResult(null)
                    return@execute
                }
                val code = cur.optString("weatherCode", "116").toIntOrNull() ?: 116
                val tempC = cur.optString("temp_C", "20").toIntOrNull() ?: 20
                val wind = cur.optString("windspeedKmph", "0").toIntOrNull() ?: 0
                val kind = when {
                    snowCodes.contains(code) -> "snow"
                    rainCodes.contains(code) -> "rain"
                    wind >= 28 -> "wind"
                    code == 113 -> "clear"
                    else -> "cloudy"
                }
                val label = when (kind) {
                    "snow" -> "雪"
                    "rain" -> "雨"
                    "wind" -> "大风"
                    "clear" -> "晴"
                    else -> "多云"
                }
                onResult(WeatherResult(trimmed, tempC, wind, kind, label, "$trimmed · $label ${tempC}°C"))
            } catch (_: Exception) {
                onResult(null)
            } finally {
                conn?.disconnect()
            }
        }
    }
}
