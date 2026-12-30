package io.github.jinhuqi.pawpet

import android.Manifest
import android.annotation.SuppressLint
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.webkit.JavascriptInterface
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import org.json.JSONArray
import org.json.JSONObject

class MainActivity : AppCompatActivity() {

    private lateinit var prefs: PetPrefs
    private lateinit var allPets: List<PetInfo>
    private lateinit var allClips: List<ClipItem>
    private lateinit var webView: WebView

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.statusBarColor = Color.parseColor("#E9F2FF")
        WindowCompat.getInsetsController(window, window.decorView).isAppearanceLightStatusBars = true
        prefs = PetPrefs(this)
        allPets = PetPrefs.discoverPets(this)
        allClips = PetPrefs.discoverClips(this)

        webView = WebView(this).apply {
            setBackgroundColor(Color.parseColor("#E9F2FF"))
            isVerticalScrollBarEnabled = false
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.allowFileAccess = true
            settings.cacheMode = WebSettings.LOAD_NO_CACHE
            addJavascriptInterface(AppBridge(), "AndroidApp")
            webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView?, url: String?) {
                    refreshUI()
                }
            }
            loadUrl("file:///android_asset/app_ui.html")
        }
        setContentView(webView)
    }

    override fun onResume() {
        super.onResume()
        refreshUI()
    }

    private fun refreshUI() {
        webView.post {
            webView.evaluateJavascript("window.refreshAppState && window.refreshAppState()", null)
        }
    }

    private fun syncIfRunning() {
        if (PetOverlayService.isRunning) {
            startService(Intent(this, PetOverlayService::class.java).setAction(PetOverlayService.ACTION_SYNC_PREFS))
        }
    }

    private fun requireRunning(block: () -> Unit) {
        if (!PetOverlayService.isRunning) {
            Toast.makeText(this, "请先点上方「召唤到桌面」~", Toast.LENGTH_SHORT).show()
            return
        }
        block()
    }

    inner class AppBridge {
        @JavascriptInterface
        fun getStateJson(): String {
            val hasOverlay = Settings.canDrawOverlays(this@MainActivity)
            val hasNotif = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
                ContextCompat.checkSelfPermission(this@MainActivity, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
            return JSONObject().apply {
                put("running", PetOverlayService.isRunning)
                put("selectedPetId", prefs.selectedPetId)
                put("days", prefs.companionDays)
                put("pats", prefs.totalPats)
                put("feeds", prefs.totalFeeds)
                put("clipCount", allClips.size)
                put("hasOverlay", hasOverlay)
                put("hasNotif", hasNotif)
                put("mode", prefs.mode)
                put("size", prefs.size.key)
                put("bioClock", prefs.bioClockEnabled)
                put("chime", prefs.chimeEnabled)
                put("music", prefs.musicReactionEnabled)
                put("weather", prefs.weatherEnabled)
                put("weatherCity", prefs.weatherCity)
                put("weatherSummary", prefs.lastWeatherSummary)
                put("edgePeek", prefs.edgePeekEnabled)
                put("shakeDizzy", prefs.shakeDizzyEnabled)
                put("bubbles", prefs.bubblesEnabled)
            }.toString()
        }

        @JavascriptInterface
        fun getPetsJson(): String {
            val arr = JSONArray()
            for (p in allPets) {
                arr.put(JSONObject().apply {
                    put("id", p.id)
                    put("displayName", p.displayName)
                    put("shortName", p.shortName)
                    put("group", p.group)
                    put("kind", p.kind)
                    put("isPixelArt", p.isPixelArt)
                    put("hasSnackFeeding", p.hasSnackFeeding)
                    put("preview", p.previewRelPath)
                    put("sheet", p.sheetRelPath)
                })
            }
            return arr.toString()
        }

        @JavascriptInterface
        fun getClipsJson(): String {
            val arr = JSONArray()
            for (c in allClips) {
                arr.put(JSONObject().apply {
                    put("id", c.id)
                    put("category", c.category)
                })
            }
            return arr.toString()
        }

        @JavascriptInterface
        fun setStatusBarColor(hex: String) = runOnUiThread {
            try {
                window.statusBarColor = Color.parseColor(hex)
            } catch (_: Exception) {}
        }

        @JavascriptInterface
        fun selectPet(id: String) = runOnUiThread {
            prefs.selectedPetId = id
            if (PetOverlayService.isRunning) {
                startService(Intent(this@MainActivity, PetOverlayService::class.java).setAction(PetOverlayService.ACTION_SELECT_PET))
            }
            refreshUI()
        }

        @JavascriptInterface
        fun toggleService() = runOnUiThread {
            if (PetOverlayService.isRunning) {
                startService(Intent(this@MainActivity, PetOverlayService::class.java).setAction(PetOverlayService.ACTION_STOP))
                webView.postDelayed({ refreshUI() }, 300)
            } else {
                if (!Settings.canDrawOverlays(this@MainActivity)) {
                    Toast.makeText(this@MainActivity, "请先解锁「悬浮窗权限」哦~", Toast.LENGTH_SHORT).show()
                    requestOverlay()
                    return@runOnUiThread
                }
                ContextCompat.startForegroundService(this@MainActivity, Intent(this@MainActivity, PetOverlayService::class.java))
                webView.postDelayed({ refreshUI() }, 350)
            }
        }

        @JavascriptInterface
        fun requestOverlay() = runOnUiThread {
            startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
        }

        @JavascriptInterface
        fun requestNotif() = runOnUiThread {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                ActivityCompat.requestPermissions(this@MainActivity, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 101)
            } else {
                Toast.makeText(this@MainActivity, "当前系统已默认开启通知权限~", Toast.LENGTH_SHORT).show()
            }
        }

        @JavascriptInterface
        fun requestBattery() = runOnUiThread {
            try {
                val pm = getSystemService(POWER_SERVICE) as PowerManager
                if (pm.isIgnoringBatteryOptimizations(packageName)) {
                    Toast.makeText(this@MainActivity, "已在电池优化白名单中啦~", Toast.LENGTH_SHORT).show()
                } else {
                    startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
                }
            } catch (_: Exception) {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            }
        }

        @JavascriptInterface
        fun toggleTeaser() = runOnUiThread {
            requireRunning {
                startService(Intent(this@MainActivity, PetOverlayService::class.java).setAction(PetOverlayService.ACTION_TOGGLE_TEASER))
            }
        }

        @JavascriptInterface
        fun feedSnack() = runOnUiThread {
            requireRunning {
                startService(Intent(this@MainActivity, PetOverlayService::class.java).setAction(PetOverlayService.ACTION_FEED))
                webView.postDelayed({ refreshUI() }, 300)
            }
        }

        @JavascriptInterface
        fun randomClip() = runOnUiThread {
            requireRunning {
                startService(Intent(this@MainActivity, PetOverlayService::class.java).setAction(PetOverlayService.ACTION_RANDOM_CLIP))
            }
        }

        @JavascriptInterface
        fun triggerDizzy() = runOnUiThread {
            requireRunning {
                startService(Intent(this@MainActivity, PetOverlayService::class.java).setAction(PetOverlayService.ACTION_DIZZY))
            }
        }

        @JavascriptInterface
        fun playClip(id: String) = runOnUiThread {
            requireRunning {
                val i = Intent(this@MainActivity, PetOverlayService::class.java).apply {
                    action = PetOverlayService.ACTION_PLAY_CLIP
                    putExtra(PetOverlayService.EXTRA_CLIP_ID, id)
                }
                startService(i)
                Toast.makeText(this@MainActivity, "正在表演「$id」~", Toast.LENGTH_SHORT).show()
            }
        }

        @JavascriptInterface
        fun playSpriteAction(act: String) = runOnUiThread {
            requireRunning {
                val i = Intent(this@MainActivity, PetOverlayService::class.java).apply {
                    action = PetOverlayService.ACTION_PLAY_SPRITE
                    putExtra(PetOverlayService.EXTRA_CLIP_ID, act)
                }
                startService(i)
            }
        }

        @JavascriptInterface
        fun setMode(mode: String) = runOnUiThread {
            prefs.mode = if (mode == "stay") "stay" else "wander"
            syncIfRunning()
        }

        @JavascriptInterface
        fun setSize(sizeKey: String) = runOnUiThread {
            prefs.size = PetSize.fromKey(sizeKey)
            syncIfRunning()
        }

        @JavascriptInterface
        fun setBool(key: String, value: Boolean) = runOnUiThread {
            when (key) {
                "bioClock" -> prefs.bioClockEnabled = value
                "chime" -> prefs.chimeEnabled = value
                "music" -> prefs.musicReactionEnabled = value
                "weather" -> prefs.weatherEnabled = value
                "edgePeek" -> prefs.edgePeekEnabled = value
                "shakeDizzy" -> prefs.shakeDizzyEnabled = value
                "bubbles" -> prefs.bubblesEnabled = value
            }
            syncIfRunning()
        }

        @JavascriptInterface
        fun setWeatherCity(city: String) = runOnUiThread {
            val cleaned = city.trim()
            if (cleaned.isEmpty()) {
                Toast.makeText(this@MainActivity, "请输入城市名，例如 深圳", Toast.LENGTH_SHORT).show()
                refreshUI()
                return@runOnUiThread
            }
            prefs.weatherCity = cleaned
            prefs.lastWeatherSummary = "正在查询 $cleaned 天气…"
            refreshUI()
            WeatherFetcher.fetch(cleaned) { res ->
                runOnUiThread {
                    if (res != null) {
                        prefs.lastWeatherSummary = res.summary
                        Toast.makeText(this@MainActivity, "天气已更新：${res.summary}", Toast.LENGTH_SHORT).show()
                    } else {
                        prefs.lastWeatherSummary = "$cleaned（查询失败，请检查网络或城市名）"
                        Toast.makeText(this@MainActivity, "查询 $cleaned 天气失败，请检查网络或城市名", Toast.LENGTH_SHORT).show()
                    }
                    syncIfRunning()
                    refreshUI()
                }
            }
        }
    }
}
