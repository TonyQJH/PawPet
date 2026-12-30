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
    val group: String,
    val kind: String, // "webmPack" | "spritesheet"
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
        private val CHIIKAWA_ORDER = listOf("jiyi", "hachiware", "usagi", "momonga", "shisa", "kurimanju", "tashi", "na-haizi", "goblin")

        fun discoverPets(context: Context): List<PetInfo> {
            val am = context.assets
            val out = ArrayList<PetInfo>()

            // 1) DSH 大肥鱼 (183 actions)
            out.add(PetInfo(
                id = "dsh-dafeiyu",
                displayName = "大肥鱼 (183动作)",
                group = "大肥鱼",
                kind = "webmPack",
                previewRelPath = "pets/dsh-dafeiyu/cover.webp"
            ))

            // 2) Chiikawa friends (spritesheet.webp packs!)
            val dirs = try { am.list("pets")?.toList() ?: emptyList() } catch (_: Exception) { emptyList() }
            val ordered = CHIIKAWA_ORDER.filter { dirs.contains(it) } + dirs.filter { it != "dsh-dafeiyu" && !CHIIKAWA_ORDER.contains(it) }
            for (dir in ordered) {
                try {
                    val raw = am.open("pets/$dir/pet.json").bufferedReader().use { it.readText() }
                    val meta = JSONObject(raw)
                    val id = meta.optString("id", dir).ifEmpty { dir }
                    val name = meta.optString("displayName", id).ifEmpty { id }
                    val sheetFile = meta.optString("spritesheetPath", "spritesheet.webp").ifEmpty { "spritesheet.webp" }
                    val files = am.list("pets/$dir")?.toSet() ?: emptySet()
                    if (!files.contains(sheetFile)) continue
                    val preview = if (files.contains("preview.png")) "pets/$dir/preview.png" else "pets/$dir/$sheetFile"
                    out.add(PetInfo(
                        id = id,
                        displayName = name,
                        group = if (CHIIKAWA_ORDER.contains(dir)) "吉伊卡哇" else "其他宠物",
                        kind = "spritesheet",
                        previewRelPath = preview,
                        sheetRelPath = "pets/$dir/$sheetFile"
                    ))
                } catch (_: Exception) {}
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
