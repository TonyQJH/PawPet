package io.github.jinhuqi.pawpet

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.media.AudioManager
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.util.DisplayMetrics
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import androidx.core.app.NotificationCompat
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sqrt

class PetOverlayService : Service(), SensorEventListener {

    companion object {
        const val CHANNEL_ID = "pawpet_overlay_channel"
        const val NOTIF_ID = 1001

        const val ACTION_SYNC_PREFS = "io.github.jinhuqi.pawpet.SYNC_PREFS"
        const val ACTION_SELECT_PET = "io.github.jinhuqi.pawpet.SELECT_PET"
        const val ACTION_PLAY_CLIP = "io.github.jinhuqi.pawpet.PLAY_CLIP"
        const val ACTION_PLAY_SPRITE = "io.github.jinhuqi.pawpet.PLAY_SPRITE"
        const val ACTION_RANDOM_CLIP = "io.github.jinhuqi.pawpet.RANDOM_CLIP"
        const val ACTION_FEED = "io.github.jinhuqi.pawpet.FEED"
        const val ACTION_DIZZY = "io.github.jinhuqi.pawpet.DIZZY"
        const val ACTION_TOGGLE_TEASER = "io.github.jinhuqi.pawpet.TOGGLE_TEASER"
        const val ACTION_TOGGLE_HIDE = "io.github.jinhuqi.pawpet.TOGGLE_HIDE"
        const val ACTION_STOP = "io.github.jinhuqi.pawpet.STOP"
        const val EXTRA_CLIP_ID = "clip_id"

        @Volatile
        var isRunning = false
            private set
    }

    private lateinit var prefs: PetPrefs
    private lateinit var wm: WindowManager
    private lateinit var assetServer: LocalAssetServer
    private lateinit var audioManager: AudioManager
    private var sensorManager: SensorManager? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    private var rootContainer: FrameLayout? = null
    private var webView: WebView? = null
    private var petParams: WindowManager.LayoutParams? = null
    private var teaserView: View? = null
    private var teaserParams: WindowManager.LayoutParams? = null

    private var isHidden = false
    private var edgePeek: String? = null // "left" | "right" | null
    private var teaserActive = false
    private val gesture = PetGesture()
    private val longPress = Runnable {
        if (!isHidden && gesture.hold()) {
            startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    // Music debounce (2s play / 3s silence)
    private var musicPlayingSince = -1L
    private var musicSilentSince = -1L
    private var musicConfirmed = false

    // Battery state
    private var prevPlugged: Boolean? = null
    private var warnedLowBat = false

    // Shake-to-dizzy
    private var lastShakeTime = 0L
    private var lastWeatherFetchMs = 0L
    private var lastWeatherCityFetched = ""

    private val screenW: Int get() = resources.displayMetrics.widthPixels
    private val screenH: Int get() = resources.displayMetrics.heightPixels
    private val density: Float get() = resources.displayMetrics.density

    private val batteryReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null || !prefs.bioClockEnabled) return
            val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
            val scale = maxOf(1, intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100))
            val pct = (level * 100) / scale
            val plugged = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0

            val wasPlugged = prevPlugged
            prevPlugged = plugged
            if (wasPlugged == false && plugged) {
                warnedLowBat = false
                evalJS("window.petSystemEvent('pluggedIn', $pct)")
            } else if (plugged || pct > 25) {
                warnedLowBat = false
            } else if (!plugged && pct <= 20 && !warnedLowBat) {
                warnedLowBat = true
                evalJS("window.petSystemEvent('lowBattery', $pct)")
            }
        }
    }

    private val sensorTicker = object : Runnable {
        override fun run() {
            if (!isRunning) return
            pollMusic()
            pollWeatherIfNeeded(announce = false)
            mainHandler.postDelayed(this, 1000L)
        }
    }

    private fun pollWeatherIfNeeded(announce: Boolean) {
        if (!prefs.weatherEnabled) return
        val city = prefs.weatherCity.trim()
        if (city.isEmpty()) return
        val nowMs = System.currentTimeMillis()
        if (!announce && city == lastWeatherCityFetched && nowMs - lastWeatherFetchMs < 1_800_000L) return
        lastWeatherFetchMs = nowMs
        lastWeatherCityFetched = city
        WeatherFetcher.fetch(city) { res ->
            if (res == null) return@fetch
            prefs.lastWeatherSummary = res.summary
            val qKind = org.json.JSONObject.quote(res.kind)
            val qCity = org.json.JSONObject.quote(res.city)
            evalJS("window.petWeatherUpdated($qKind, $qCity, ${res.tempC}, $announce)")
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        prefs = PetPrefs(this)
        wm = getSystemService(WINDOW_SERVICE) as WindowManager
        audioManager = getSystemService(AUDIO_SERVICE) as AudioManager
        sensorManager = getSystemService(SENSOR_SERVICE) as? SensorManager

        startForegroundCompat()

        assetServer = LocalAssetServer(assets).also { it.start() }
        createOverlay()

        registerReceiver(batteryReceiver, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)?.let { acc ->
            sensorManager?.registerListener(this, acc, SensorManager.SENSOR_DELAY_UI)
        }
        mainHandler.postDelayed(sensorTicker, 1500L)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> { stopSelf(); return START_NOT_STICKY }
            ACTION_SYNC_PREFS -> syncSizeAndPrefs()
            ACTION_SELECT_PET -> {
                finishTouch()
                ensureVisible()
                stopTeaser()
                pushCatalogAndPrefs()
            }
            ACTION_PLAY_CLIP -> {
                val id = intent.getStringExtra(EXTRA_CLIP_ID) ?: return START_STICKY
                ensureVisible()
                stopTeaser()
                evalJS("window.petTriggerClip(${org.json.JSONObject.quote(id)})")
            }
            ACTION_PLAY_SPRITE -> {
                val act = intent.getStringExtra(EXTRA_CLIP_ID) ?: return START_STICKY
                ensureVisible()
                stopTeaser()
                evalJS("window.petTriggerSprite(${org.json.JSONObject.quote(act)})")
            }
            ACTION_RANDOM_CLIP -> {
                ensureVisible()
                stopTeaser()
                evalJS("window.petRandomClip()")
            }
            ACTION_FEED -> {
                ensureVisible()
                popOutIfPeeking()
                stopTeaser()
                evalJS("window.petPat('head', true)")
            }
            ACTION_DIZZY -> {
                ensureVisible()
                evalJS("window.petDizzy()")
            }
            ACTION_TOGGLE_TEASER -> {
                if (teaserActive) stopTeaser() else startTeaser()
            }
            ACTION_TOGGLE_HIDE -> {
                finishTouch()
                isHidden = !isHidden
                rootContainer?.visibility = if (isHidden) View.GONE else View.VISIBLE
                if (isHidden) stopTeaser()
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        mainHandler.removeCallbacksAndMessages(null)
        try { unregisterReceiver(batteryReceiver) } catch (_: Exception) {}
        try { sensorManager?.unregisterListener(this) } catch (_: Exception) {}
        stopTeaser()
        saveOrigin()
        try {
            rootContainer?.let { wm.removeView(it) }
        } catch (_: Exception) {}
        webView?.destroy()
        webView = null
        rootContainer = null
        assetServer.stop()
        super.onDestroy()
    }

    private fun startForegroundCompat() {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val ch = NotificationChannel(CHANNEL_ID, "大肥鱼桌宠陪伴服务", NotificationManager.IMPORTANCE_LOW).apply {
            description = "保持大肥鱼桌宠在屏幕上方流畅陪伴"
            setShowBadge(false)
        }
        nm.createNotificationChannel(ch)

        val openIntent = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val hideIntent = PendingIntent.getService(
            this, 1, Intent(this, PetOverlayService::class.java).setAction(ACTION_TOGGLE_HIDE),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val stopIntent = PendingIntent.getService(
            this, 2, Intent(this, PetOverlayService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val notif: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("PawPet · 大肥鱼陪伴中 🐟")
            .setContentText("点击打开设置与 183 动作库（长按桌宠也可打开）")
            .setContentIntent(openIntent)
            .setOngoing(true)
            .addAction(0, "显示/隐藏", hideIntent)
            .addAction(0, "退出", stopIntent)
            .build()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIF_ID, notif)
        }
    }

    @SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
    private fun createOverlay() {
        val sz = prefs.size
        val wPx = (sz.widthDp * density).roundToInt()
        val hPx = (sz.heightDp * density).roundToInt()
        val initX = if (prefs.originX >= 0) prefs.originX.coerceIn(0, maxOf(0, screenW - wPx))
                    else (screenW - wPx - (16 * density).roundToInt()).coerceAtLeast(0)
        val initY = if (prefs.originY >= 0) prefs.originY.coerceIn(0, maxOf(0, screenH - hPx))
                    else (screenH - hPx - (120 * density).roundToInt()).coerceAtLeast(0)

        val params = WindowManager.LayoutParams(
            wPx, hPx,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = initX
            y = initY
        }
        petParams = params

        val container = FrameLayout(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
        }

        val wv = WebView(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
            setLayerType(View.LAYER_TYPE_HARDWARE, null)
            isVerticalScrollBarEnabled = false
            isHorizontalScrollBarEnabled = false
            overScrollMode = View.OVER_SCROLL_NEVER
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.mediaPlaybackRequiresUserGesture = false
            settings.cacheMode = WebSettings.LOAD_NO_CACHE
            settings.mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
            addJavascriptInterface(PetBridge(), "AndroidPet")
            webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView?, url: String?) {
                    pushCatalogAndPrefs()
                }
            }
            loadUrl("${assetServer.baseUrl}/pet.html")
        }
        webView = wv
        container.addView(wv, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))

        // Native 120Hz touch overlay: tap (zone), double-tap (feed), long-press (open app/menu), drag + edge peek!
        val touchLayer = View(this).apply {
            setBackgroundColor(Color.TRANSPARENT)
            var downRawX = 0f
            var downRawY = 0f
            var lastRawX = 0f
            var startX = 0
            var startY = 0

            setOnTouchListener { _, ev ->
                val p = petParams ?: return@setOnTouchListener false
                when (ev.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        if (gesture.active) finishTouch()
                        downRawX = ev.rawX; downRawY = ev.rawY
                        lastRawX = ev.rawX
                        startX = p.x; startY = p.y
                        gesture.begin()
                        mainHandler.postDelayed(longPress, 520L)
                        true
                    }
                    MotionEvent.ACTION_MOVE -> {
                        val dx = ev.rawX - downRawX
                        val dy = ev.rawY - downRawY
                        if (!gesture.dragging && hypot(dx.toDouble(), dy.toDouble()) > 10.0 * density && gesture.startDrag()) {
                            mainHandler.removeCallbacks(longPress)
                            if (edgePeek != null) edgePeek = null
                            evalJS("window.petDragStart()")
                        }
                        if (gesture.dragging) {
                            val stepX = ev.rawX - lastRawX
                            lastRawX = ev.rawX
                            p.x = (startX + dx).roundToInt()
                            p.y = (startY + dy).roundToInt()
                            try { wm.updateViewLayout(container, p) } catch (_: Exception) {}
                            evalJS("window.petDragMove(${dx / density}, ${dy / density}, ${stepX / density})")
                        }
                        true
                    }
                    MotionEvent.ACTION_UP -> {
                        finishTouch(ev)
                        true
                    }
                    MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_POINTER_DOWN -> {
                        finishTouch()
                        true
                    }
                    else -> false
                }
            }
        }
        container.addView(touchLayer, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT))

        rootContainer = container
        wm.addView(container, params)
    }

    private fun finishTouch(release: MotionEvent? = null) {
        mainHandler.removeCallbacks(longPress)
        val result = gesture.finish(SystemClock.uptimeMillis(), release == null, edgePeek == null)
        val p = petParams ?: return
        when (result) {
            PetGesture.Result.DROP, PetGesture.Result.CANCEL_DRAG -> {
                evalJS("window.petDragEnd()")
                if (result == PetGesture.Result.CANCEL_DRAG || !trySnapEdge(p)) {
                    clampParams(p)
                    rootContainer?.let { try { wm.updateViewLayout(it, p) } catch (_: Exception) {} }
                }
                saveOrigin()
            }
            PetGesture.Result.TAP, PetGesture.Result.DOUBLE_TAP -> {
                if (release == null) return
                if (edgePeek != null) {
                    popOutIfPeeking()
                } else {
                    val zone = classifyZone(release.x, release.y, p.width.toFloat(), p.height.toFloat())
                    evalJS("window.petPat('$zone', ${result == PetGesture.Result.DOUBLE_TAP})")
                }
            }
            PetGesture.Result.NONE -> Unit
        }
    }

    private fun classifyZone(x: Float, y: Float, w: Float, h: Float): String {
        val topPad = h * 0.24f
        val bodyH = maxOf(1f, h - topPad)
        val nx = (x / maxOf(1f, w)).coerceIn(0f, 1f)
        val ny = ((y - topPad) / bodyH).coerceIn(0f, 1f)
        if (ny <= 0.44f) return "head"
        if (ny <= 0.66f && nx in 0.26f..0.74f) return "face"
        if (ny > 0.66f && nx >= 0.56f) return "tail"
        return "body"
    }

    private fun trySnapEdge(p: WindowManager.LayoutParams): Boolean {
        if (!prefs.edgePeekEnabled) return false
        val bodyMargin = (p.width * 0.16f).roundToInt()
        val tol = (22 * density).roundToInt()
        if (p.x + bodyMargin <= tol) {
            edgePeek = "left"
            p.x = -(p.width * 0.45f).roundToInt()
            p.y = p.y.coerceIn((32 * density).roundToInt(), maxOf(0, screenH - p.height - (40 * density).roundToInt()))
            rootContainer?.let { try { wm.updateViewLayout(it, p) } catch (_: Exception) {} }
            evalJS("window.petEdgePeek('left')")
            return true
        }
        if (p.x + p.width - bodyMargin >= screenW - tol) {
            edgePeek = "right"
            p.x = screenW - (p.width * 0.55f).roundToInt()
            p.y = p.y.coerceIn((32 * density).roundToInt(), maxOf(0, screenH - p.height - (40 * density).roundToInt()))
            rootContainer?.let { try { wm.updateViewLayout(it, p) } catch (_: Exception) {} }
            evalJS("window.petEdgePeek('right')")
            return true
        }
        return false
    }

    private fun popOutIfPeeking() {
        val edge = edgePeek ?: return
        val p = petParams ?: return
        edgePeek = null
        val pad = (12 * density).roundToInt()
        p.x = if (edge == "left") pad else maxOf(0, screenW - p.width - pad)
        clampParams(p)
        rootContainer?.let { try { wm.updateViewLayout(it, p) } catch (_: Exception) {} }
        evalJS("window.petEdgePopOut()")
        saveOrigin()
    }

    private fun clampParams(p: WindowManager.LayoutParams) {
        val topMin = (24 * density).roundToInt()
        val botMax = maxOf(topMin, screenH - p.height - (24 * density).roundToInt())
        p.x = p.x.coerceIn(0, maxOf(0, screenW - p.width))
        p.y = p.y.coerceIn(topMin, botMax)
    }

    private fun syncSizeAndPrefs() {
        val p = petParams ?: return
        val sz = prefs.size
        val wPx = (sz.widthDp * density).roundToInt()
        val hPx = (sz.heightDp * density).roundToInt()
        if (p.width != wPx || p.height != hPx) {
            p.x = p.x + (p.width - wPx) / 2
            p.y = p.y + (p.height - hPx)
            p.width = wPx
            p.height = hPx
            if (edgePeek == "left") p.x = -(p.width * 0.45f).roundToInt()
            else if (edgePeek == "right") p.x = screenW - (p.width * 0.55f).roundToInt()
            else clampParams(p)
            rootContainer?.let { try { wm.updateViewLayout(it, p) } catch (_: Exception) {} }
        }
        if (!prefs.edgePeekEnabled && edgePeek != null) popOutIfPeeking()
        evalJS("window.petUpdatePrefs(${prefs.toJsonString()})")
        val city = prefs.weatherCity.trim()
        if (prefs.weatherEnabled && city.isNotEmpty() && city != lastWeatherCityFetched) {
            pollWeatherIfNeeded(announce = true)
        }
    }

    private fun pushCatalogAndPrefs() {
        val pets = PetPrefs.discoverPets(this)
        val selected = pets.firstOrNull { it.id == prefs.selectedPetId } ?: pets.first()
        val petMeta = org.json.JSONObject().apply {
            put("id", selected.id)
            put("displayName", selected.displayName)
            put("kind", selected.kind)
            put("isPixelArt", selected.isPixelArt)
            put("hasSnackFeeding", selected.hasSnackFeeding)
            put("sheetUrl", if (selected.sheetRelPath.isNotEmpty()) PetPrefs.encodeUrl(assetServer.baseUrl, selected.sheetRelPath) else "")
        }.toString()
        val clipsJson = if (selected.kind == "webmPack") {
            PetPrefs.clipsToJson(PetPrefs.discoverClips(this), assetServer.baseUrl)
        } else "[]"
        val coverUrl = PetPrefs.encodeUrl(assetServer.baseUrl, selected.previewRelPath)
        evalJS("window.petInit($clipsJson, ${org.json.JSONObject.quote(coverUrl)}, ${prefs.toJsonString()}, $petMeta)")
    }

    private fun pollMusic() {
        val now = SystemClock.uptimeMillis()
        val rawPlaying = prefs.musicReactionEnabled &&
            audioManager.isMusicActive &&
            audioManager.mode == AudioManager.MODE_NORMAL

        if (rawPlaying) {
            musicSilentSince = -1L
            if (musicPlayingSince < 0) musicPlayingSince = now
            if (!musicConfirmed && now - musicPlayingSince >= 2000L) {
                musicConfirmed = true
                evalJS("window.petMusicChanged(true)")
            }
        } else {
            musicPlayingSince = -1L
            if (musicConfirmed) {
                if (musicSilentSince < 0) musicSilentSince = now
                if (now - musicSilentSince >= 3000L) {
                    musicConfirmed = false
                    musicSilentSince = -1L
                    evalJS("window.petMusicChanged(false)")
                }
            }
        }
    }

    // Mobile Teaser Game: draggable golden fish lure that 大肥鱼 chases in 2D across your phone screen!
    @SuppressLint("ClickableViewAccessibility")
    private fun startTeaser() {
        if (teaserActive) return
        ensureVisible()
        popOutIfPeeking()
        teaserActive = true

        val sz = (54 * density).roundToInt()
        val tp = WindowManager.LayoutParams(
            sz, sz,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (screenW * 0.25f).roundToInt()
            y = (screenH * 0.30f).roundToInt()
        }
        teaserParams = tp

        val fishView = object : View(this) {
            private val pBody = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#FFC74D") }
            private val pStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.parseColor("#A85C14"); style = Paint.Style.STROKE; strokeWidth = 2f * density
            }
            private val pTail = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#FFAE38") }
            private val pEye = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#291F1A") }
            private val path = Path()

            override fun onDraw(canvas: Canvas) {
                val cx = width / 2f
                val cy = height / 2f
                val r = width * 0.24f
                path.reset()
                path.moveTo(cx + r * 0.6f, cy)
                path.lineTo(cx + r * 1.45f, cy - r * 0.65f)
                path.lineTo(cx + r * 1.15f, cy)
                path.lineTo(cx + r * 1.45f, cy + r * 0.65f)
                path.close()
                canvas.drawPath(path, pTail)
                canvas.drawOval(cx - r * 1.15f, cy - r * 0.68f, cx + r * 0.9f, cy + r * 0.68f, pBody)
                canvas.drawOval(cx - r * 1.15f, cy - r * 0.68f, cx + r * 0.9f, cy + r * 0.68f, pStroke)
                canvas.drawCircle(cx - r * 0.55f, cy - r * 0.12f, r * 0.14f, pEye)
            }
        }

        var dX = 0f; var dY = 0f; var sX = 0; var sY = 0
        fishView.setOnTouchListener { _, ev ->
            val p = teaserParams ?: return@setOnTouchListener false
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> { dX = ev.rawX; dY = ev.rawY; sX = p.x; sY = p.y; true }
                MotionEvent.ACTION_MOVE -> {
                    p.x = (sX + ev.rawX - dX).roundToInt().coerceIn(0, maxOf(0, screenW - p.width))
                    p.y = (sY + ev.rawY - dY).roundToInt().coerceIn(0, maxOf(0, screenH - p.height))
                    try { wm.updateViewLayout(fishView, p) } catch (_: Exception) {}
                    true
                }
                else -> true
            }
        }

        teaserView = fishView
        wm.addView(fishView, tp)
        evalJS("window.petSetTeaser(true)")
    }

    private fun stopTeaser() {
        if (!teaserActive && teaserView == null) return
        teaserActive = false
        teaserView?.let { try { wm.removeView(it) } catch (_: Exception) {} }
        teaserView = null
        teaserParams = null
        evalJS("window.petSetTeaser(false)")
    }

    private fun ensureVisible() {
        if (isHidden) {
            isHidden = false
            rootContainer?.visibility = View.VISIBLE
        }
    }

    private fun saveOrigin() {
        val p = petParams ?: return
        if (edgePeek == null) {
            prefs.originX = p.x
            prefs.originY = p.y
        }
    }

    private fun evalJS(script: String) {
        mainHandler.post {
            webView?.evaluateJavascript(script, null)
        }
    }

    // Shake phone -> dizzy stars!
    override fun onSensorChanged(event: SensorEvent?) {
        if (event == null || !prefs.shakeDizzyEnabled || isHidden) return
        val gX = event.values[0] / SensorManager.GRAVITY_EARTH
        val gY = event.values[1] / SensorManager.GRAVITY_EARTH
        val gZ = event.values[2] / SensorManager.GRAVITY_EARTH
        val gForce = sqrt(gX * gX + gY * gY + gZ * gZ)
        val now = SystemClock.uptimeMillis()
        if (gForce > 2.45f && now - lastShakeTime > 4000L) {
            lastShakeTime = now
            evalJS("window.petDizzy()")
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    inner class PetBridge {
        @JavascriptInterface
        fun moveBy(dxDp: Double, dyDp: Double) {
            mainHandler.post {
                val p = petParams ?: return@post
                val c = rootContainer ?: return@post
                if (edgePeek != null || isHidden || gesture.active) return@post

                var nx = p.x + (dxDp * density).roundToInt()
                var ny = p.y + (dyDp * density).roundToInt()
                val minY = (24 * density).roundToInt()
                val maxX = maxOf(0, screenW - p.width)
                val maxY = maxOf(minY, screenH - p.height - (24 * density).roundToInt())

                if (nx <= 0) { nx = 0; evalJS("window.petHitWall(true)") }
                else if (nx >= maxX) { nx = maxX; evalJS("window.petHitWall(false)") }

                if (ny <= minY) { ny = minY; evalJS("window.petHitVerticalWall(true)") }
                else if (ny >= maxY) { ny = maxY; evalJS("window.petHitVerticalWall(false)") }

                p.x = nx; p.y = ny
                try { wm.updateViewLayout(c, p) } catch (_: Exception) {}
            }
        }

        @JavascriptInterface
        fun getTeaserDeltaDp(): String {
            val p = petParams ?: return "0,0"
            val tp = teaserParams ?: return "0,0"
            val petCx = p.x + p.width / 2f
            val petCy = p.y + p.height * 0.60f
            val fishCx = tp.x + tp.width / 2f
            val fishCy = tp.y + tp.height / 2f
            return "${(fishCx - petCx) / density},${(fishCy - petCy) / density}"
        }

        @JavascriptInterface
        fun onTeaserCaught() {
            mainHandler.post {
                prefs.totalFeeds += 1
                teaserActive = false
                teaserView?.let { try { wm.removeView(it) } catch (_: Exception) {} }
                teaserView = null
                teaserParams = null
            }
        }

        @JavascriptInterface
        fun onStatUpdate(isFeed: Boolean) {
            mainHandler.post {
                if (isFeed) prefs.totalFeeds += 1 else prefs.totalPats += 1
            }
        }
    }
}
