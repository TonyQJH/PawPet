package io.github.jinhuqi.pawpet

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

data class ClipItem(
    val id: String,
    val category: String,
    val relPath: String,
    val durationSec: Double
)

data class PetInfo(
    val id: String,
    val displayName: String,
    val shortName: String,
    val group: String,
    val kind: String, // "webmPack" | "spritesheet"
    val isPixelArt: Boolean,
    val hasSnackFeeding: Boolean,
    val previewRelPath: String,
    val sheetRelPath: String = ""
)

enum class PetSize(val key: String, val label: String, val widthDp: Int, val heightDp: Int) {
    SMALL("small", "小", 142, 134),
    MEDIUM("medium", "中 (推荐)", 176, 162),
    LARGE("large", "大", 214, 194),
    XLARGE("xlarge", "超大", 252, 226);

    companion object {
        fun fromKey(k: String?): PetSize = entries.firstOrNull { it.key == k } ?: MEDIUM
    }
}

class PetPrefs(context: Context) {
    private val sp = context.getSharedPreferences("pawpet_state", Context.MODE_PRIVATE)

    init {
        if (!sp.contains("firstMetMs")) {
            sp.edit().putLong("firstMetMs", System.currentTimeMillis()).apply()
        }
    }

    var selectedPetId: String
        get() = sp.getString("selectedPetId", "dsh-dafeiyu") ?: "dsh-dafeiyu"
        set(v) { sp.edit().putString("selectedPetId", v).apply() }

    var mode: String
        get() = sp.getString("mode", "wander") ?: "wander"
        set(v) { sp.edit().putString("mode", v).apply() }

    var size: PetSize
        get() = PetSize.fromKey(sp.getString("size", "medium"))
        set(v) { sp.edit().putString("size", v.key).apply() }

    var bubblesEnabled: Boolean
        get() = sp.getBoolean("bubbles", true)
        set(v) { sp.edit().putBoolean("bubbles", v).apply() }

    var bioClockEnabled: Boolean
        get() = sp.getBoolean("bioClock", true)
        set(v) { sp.edit().putBoolean("bioClock", v).apply() }

    var chimeEnabled: Boolean
        get() = sp.getBoolean("chime", true)
        set(v) { sp.edit().putBoolean("chime", v).apply() }

    var musicReactionEnabled: Boolean
        get() = sp.getBoolean("music", true)
        set(v) { sp.edit().putBoolean("music", v).apply() }

    var weatherEnabled: Boolean
        get() = sp.getBoolean("weather", true)
        set(v) { sp.edit().putBoolean("weather", v).apply() }

    var weatherCity: String
        get() = sp.getString("weatherCity", "") ?: ""
        set(v) { sp.edit().putString("weatherCity", v.trim()).apply() }

    var lastWeatherSummary: String
        get() = sp.getString("lastWeatherSummary", "") ?: ""
        set(v) { sp.edit().putString("lastWeatherSummary", v).apply() }

    var edgePeekEnabled: Boolean
        get() = sp.getBoolean("edgePeek", true)
        set(v) { sp.edit().putBoolean("edgePeek", v).apply() }

    var shakeDizzyEnabled: Boolean
        get() = sp.getBoolean("shakeDizzy", true)
        set(v) { sp.edit().putBoolean("shakeDizzy", v).apply() }

    var totalPats: Int
        get() = sp.getInt("totalPats", 0)
        set(v) { sp.edit().putInt("totalPats", v).apply() }

    var totalFeeds: Int
        get() = sp.getInt("totalFeeds", 0)
        set(v) { sp.edit().putInt("totalFeeds", v).apply() }

    var originX: Int
        get() = sp.getInt("originX", -1)
        set(v) { sp.edit().putInt("originX", v).apply() }

    var originY: Int
        get() = sp.getInt("originY", -1)
        set(v) { sp.edit().putInt("originY", v).apply() }

    val companionDays: Int
        get() {
            val first = sp.getLong("firstMetMs", System.currentTimeMillis())
            return maxOf(1, ((System.currentTimeMillis() - first) / 86_400_000L).toInt() + 1)
        }

    fun toJsonString(): String {
        return JSONObject().apply {
            put("mode", mode)
            put("bubblesEnabled", bubblesEnabled)
            put("bioClockEnabled", bioClockEnabled)
            put("chimeEnabled", chimeEnabled)
            put("musicReactionEnabled", musicReactionEnabled)
            put("weatherEnabled", weatherEnabled)
            put("weatherCity", weatherCity)
        }.toString()
    }

    companion object {
        private val CURATED_SPRITE_PETS = listOf(
            Triple("ohmy-chiikawa", "吉伊 · 原画风", "吉伊·原画"),
            Triple("ohmy-hachiware", "小八 · 原画风", "小八·原画"),
            Triple("pixel-chiikawa", "吉伊 · 像素风", "吉伊·像素"),
            Triple("pixel-hachiware", "小八 · 像素风", "小八·像素"),
            Triple("phrolova-nuonuo", "弗洛洛 · 糯糯 Q版", "糯糯"),
            Triple("phrolova-violin", "弗洛洛 · 原设小提琴", "弗洛洛"),
        )

        fun discoverPets(context: Context): List<PetInfo> {
            val am = context.assets
            val out = ArrayList<PetInfo>()

            out.add(PetInfo(
                id = "dsh-dafeiyu",
                displayName = "大肥鱼 · 全套原版",
                shortName = "🐟 大肥鱼",
                group = "大肥鱼",
                kind = "webmPack",
                isPixelArt = false,
                hasSnackFeeding = true,
                previewRelPath = "pets/dsh-dafeiyu/cover.webp"
            ))

            for ((dir, fullName, shortName) in CURATED_SPRITE_PETS) {
                val files = try { am.list("pets/$dir")?.toSet() ?: emptySet() } catch (_: Exception) { emptySet() }
                if (!files.contains("spritesheet.webp")) continue
                val isPix = dir.startsWith("pixel-")
                val icon = when (dir) {
                    "ohmy-chiikawa" -> "🍓 "
                    "ohmy-hachiware" -> "🐱 "
                    "pixel-chiikawa" -> "👾 "
                    "pixel-hachiware" -> "🕹 "
                    "phrolova-nuonuo" -> "🎀 "
                    "phrolova-violin" -> "🎻 "
                    else -> "🐾 "
                }
                val group = if (dir.startsWith("phrolova")) "鸣潮" else "吉伊卡哇"
                out.add(PetInfo(
                    id = dir,
                    displayName = fullName,
                    shortName = icon + shortName,
                    group = group,
                    kind = "spritesheet",
                    isPixelArt = isPix,
                    hasSnackFeeding = false,
                    previewRelPath = "pets/$dir/spritesheet.webp",
                    sheetRelPath = "pets/$dir/spritesheet.webp"
                ))
            }
            return out
        }

        fun discoverClips(context: Context): List<ClipItem> {
            val am = context.assets
            val out = ArrayList<ClipItem>(190)
            val seen = HashSet<String>()

            try {
                val coreFiles = am.list("pets/dsh-dafeiyu/core")?.sorted() ?: emptyList()
                for (name in coreFiles) {
                    if (!name.endsWith(".webm", ignoreCase = true)) continue
                    val id = name.removeSuffix(".webm")
                    if (seen.add(id)) {
                        out.add(ClipItem(id, "核心原版", "pets/dsh-dafeiyu/core/$name", 10.0))
                    }
                }
            } catch (_: Exception) {}

            try {
                val raw = am.open("pets/dsh-dafeiyu/manifest.json").bufferedReader().use { it.readText() }
                val root = JSONObject(raw)
                val actions = root.optJSONArray("actions") ?: JSONArray()
                for (i in 0 until actions.length()) {
                    val item = actions.getJSONObject(i)
                    val id = item.optString("id")
                    val file = item.optString("file")
                    if (id.isEmpty() || file.isEmpty() || !seen.add(id)) continue
                    val cat = item.optString("category", "其他").ifEmpty { "其他" }
                    val dur = maxOf(4.0, item.optInt("durationMs", 10000) / 1000.0)
                    out.add(ClipItem(id, cat, "pets/dsh-dafeiyu/$file", dur))
                }
            } catch (_: Exception) {}

            return out
        }

        fun encodeUrl(baseUrl: String, relPath: String): String {
            val encodedPath = relPath.split("/").joinToString("/") { seg ->
                java.net.URLEncoder.encode(seg, "UTF-8").replace("+", "%20")
            }
            return "$baseUrl/$encodedPath"
        }

        fun clipsToJson(clips: List<ClipItem>, baseUrl: String): String {
            val arr = JSONArray()
            for (c in clips) {
                arr.put(JSONObject().apply {
                    put("id", c.id)
                    put("category", c.category)
                    put("url", encodeUrl(baseUrl, c.relPath))
                    put("duration", c.durationSec)
                })
            }
            return arr.toString()
        }
    }
}
