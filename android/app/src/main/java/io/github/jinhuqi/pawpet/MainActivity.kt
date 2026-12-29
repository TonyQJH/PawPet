package io.github.jinhuqi.pawpet

import android.Manifest
import android.app.AlertDialog
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat

class MainActivity : AppCompatActivity() {

    private lateinit var prefs: PetPrefs
    private lateinit var allClips: List<ClipItem>
    private lateinit var statusText: TextView
    private lateinit var toggleBtn: Button
    private lateinit var permOverlayBtn: Button
    private lateinit var permNotifBtn: Button

    private val dp get() = resources.displayMetrics.density
    private fun Int.dp(): Int = (this * dp).toInt()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        prefs = PetPrefs(this)
        allClips = PetPrefs.discoverClips(this)

        val scroll = ScrollView(this).apply {
            setBackgroundColor(Color.parseColor("#F3F6FC"))
        }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(16.dp(), 18.dp(), 16.dp(), 32.dp())
        }
        scroll.addView(root)
        setContentView(scroll)

        // 1) Header Card
        val hero = card()
        hero.addView(TextView(this).apply {
            text = "🐟 PawPet · 大肥鱼桌宠 (Android Beta)"
            textSize = 19f
            setTypeface(null, Typeface.BOLD)
            setTextColor(Color.parseColor("#111827"))
        })
        statusText = TextView(this).apply {
            textSize = 13.5f
            setTextColor(Color.parseColor("#4B5563"))
            setPadding(0, 6.dp(), 0, 12.dp())
        }
        hero.addView(statusText)

        toggleBtn = primaryButton("开启桌面大肥鱼") {
            if (PetOverlayService.isRunning) {
                sendServiceAction(PetOverlayService.ACTION_STOP)
                toggleBtn.postDelayed({ refreshUI() }, 300)
            } else {
                if (!Settings.canDrawOverlays(this)) {
                    Toast.makeText(this, "请先开启「悬浮窗权限」~", Toast.LENGTH_SHORT).show()
                    requestOverlayPermission()
                    return@primaryButton
                }
                val intent = Intent(this, PetOverlayService::class.java)
                ContextCompat.startForegroundService(this, intent)
                toggleBtn.postDelayed({ refreshUI() }, 350)
            }
        }
        hero.addView(toggleBtn)
        root.addView(hero)

        // 2) Permissions Card
        val permCard = card()
        permCard.addView(sectionTitle("权限准备（只需点一次）"))
        permOverlayBtn = outlineButton("1. 开启悬浮窗权限（显示在其他应用上层）") { requestOverlayPermission() }
        permCard.addView(permOverlayBtn)
        permNotifBtn = outlineButton("2. 开启通知权限（前台保活防杀后台）") { requestNotifPermission() }
        permCard.addView(permNotifBtn)
        permCard.addView(outlineButton("3. 忽略电池优化（小米/华为/OPPO 推荐）") { requestBatteryWhitelist() })
        root.addView(permCard)

        // 3) Quick Interactions Card
        val actCard = card()
        actCard.addView(sectionTitle("快捷互动（大肥鱼全套 ${allClips.size} 动作）"))
        actCard.addView(outlineButton("🎣 开启 / 关闭逗鱼模式（拖小鱼干让她满屏追）") { requireRunning { sendServiceAction(PetOverlayService.ACTION_TOGGLE_TEASER) } })
        actCard.addView(outlineButton("🍰 投喂一份小零食（也可双击桌宠）") { requireRunning { sendServiceAction(PetOverlayService.ACTION_FEED) } })
        actCard.addView(outlineButton("🎲 随机表演一个高清动作") { requireRunning { sendServiceAction(PetOverlayService.ACTION_RANDOM_CLIP) } })
        actCard.addView(outlineButton("📋 浏览 183 动作库（按分类点播）") { openActionLibraryDialog() })
        actCard.addView(outlineButton("🌟 试试转晕星星（也可摇一摇手机）") { requireRunning { sendServiceAction(PetOverlayService.ACTION_DIZZY) } })
        root.addView(actCard)

        // 4) Settings Card (1:1 parity with macOS!)
        val setCard = card()
        setCard.addView(sectionTitle("智能陪伴与外观设置"))

        setCard.addView(outlineButton("行为模式：${if (prefs.mode == "wander") "自由散步 (2D)" else "原地陪伴"}") { btn ->
            val next = if (prefs.mode == "wander") "stay" else "wander"
            prefs.mode = next
            (btn as Button).text = "行为模式：${if (next == "wander") "自由散步 (2D)" else "原地陪伴"}"
            syncIfRunning()
        })

        setCard.addView(outlineButton("宠物大小：${prefs.size.label}") { btn ->
            val sizes = PetSize.entries
            AlertDialog.Builder(this)
                .setTitle("选择宠物大小")
                .setItems(sizes.map { it.label }.toTypedArray()) { _, which ->
                    prefs.size = sizes[which]
                    (btn as Button).text = "宠物大小：${prefs.size.label}"
                    syncIfRunning()
                }.show()
        })

        setCard.addView(switchRow("生物钟作息 & 充电/低电量彩蛋", prefs.bioClockEnabled) { prefs.bioClockEnabled = it; syncIfRunning() })
        setCard.addView(switchRow("整点 & 半点报时（:00 / :30）", prefs.chimeEnabled) { prefs.chimeEnabled = it; syncIfRunning() })
        setCard.addView(switchRow("听歌自动蹦迪 / 演奏", prefs.musicReactionEnabled) { prefs.musicReactionEnabled = it; syncIfRunning() })
        setCard.addView(switchRow("实时本地天气联动", prefs.weatherEnabled) { prefs.weatherEnabled = it; syncIfRunning() })

        setCard.addView(outlineButton("设置天气城市：${prefs.weatherCity.ifEmpty { "自动定位" }}") { btn ->
            val input = EditText(this).apply {
                setText(prefs.weatherCity)
                hint = "如 深圳、北京，留空自动定位"
            }
            AlertDialog.Builder(this)
                .setTitle("设置天气城市")
                .setView(input)
                .setPositiveButton("确定") { _, _ ->
                    prefs.weatherCity = input.text.toString().trim()
                    (btn as Button).text = "设置天气城市：${prefs.weatherCity.ifEmpty { "自动定位" }}"
                    syncIfRunning()
                }
                .setNegativeButton("取消", null)
                .show()
        })

        setCard.addView(switchRow("拖到屏幕边边自动靠边偷看", prefs.edgePeekEnabled) { prefs.edgePeekEnabled = it; syncIfRunning() })
        setCard.addView(switchRow("摇一摇手机转晕冒星星", prefs.shakeDizzyEnabled) { prefs.shakeDizzyEnabled = it })
        setCard.addView(switchRow("显示台词气泡", prefs.bubblesEnabled) { prefs.bubblesEnabled = it; syncIfRunning() })
        root.addView(setCard)

        // 5) Credits & Non-Commercial Notice Card
        val creditCard = card()
        creditCard.addView(sectionTitle("关于与非商业声明"))
        creditCard.addView(TextView(this).apply {
            text = "🧪 Android 版为云端 CI 自动构建的 Beta 测试版，欢迎实机反馈！\n\n" +
                "⚠️ 严禁商业化：本项目代码与所有内嵌角色立绘、动画素材遵循 CC BY-NC-SA 4.0 协议，仅供个人免费使用与学习交流。\n\n" +
                "🙏 致谢原作者：lokicorvus/crosspet、PC2005-cloud/dsh-pet、QCYTSN/dsh-dafeiyu、hunmer/aboutme-pets、shenliuyu18/dafeiyu-pet-assets。"
            textSize = 12.5f
            setLineSpacing(4f, 1.15f)
            setTextColor(Color.parseColor("#6B7280"))
        })
        root.addView(creditCard)
    }

    override fun onResume() {
        super.onResume()
        refreshUI()
    }

    private fun refreshUI() {
        val running = PetOverlayService.isRunning
        statusText.text = "${if (running) "✅ 正在桌面陪伴" else "⏸ 未开启"} · 第 ${prefs.companionDays} 天 · 摸 ${prefs.totalPats} · 喂 ${prefs.totalFeeds}"
        toggleBtn.text = if (running) "⏹ 关闭桌面大肥鱼" else "🐟 开启桌面大肥鱼"

        val hasOverlay = Settings.canDrawOverlays(this)
        permOverlayBtn.text = if (hasOverlay) "✅ 1. 悬浮窗权限（已开启）" else "1. 去开启悬浮窗权限（必选）"

        val hasNotif = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        permNotifBtn.text = if (hasNotif) "✅ 2. 通知权限（已开启）" else "2. 去开启通知权限（防杀后台）"
    }

    private fun openActionLibraryDialog() {
        val nonWalk = allClips.filter { it.id != "走路" }
        val byCat = LinkedHashMap<String, MutableList<ClipItem>>()
        for (c in nonWalk) byCat.getOrPut(c.category) { mutableListOf() }.add(c)
        val cats = byCat.keys.toList()
        val labels = cats.map { "$it (${byCat[it]?.size ?: 0})" }.toTypedArray()

        AlertDialog.Builder(this)
            .setTitle("动作库 (${nonWalk.size} 个动作)")
            .setItems(labels) { _, which ->
                val list = byCat[cats[which]] ?: return@setItems
                AlertDialog.Builder(this)
                    .setTitle(cats[which])
                    .setItems(list.map { it.id }.toTypedArray()) { _, idx ->
                        val chosen = list[idx]
                        requireRunning {
                            val i = Intent(this, PetOverlayService::class.java).apply {
                                action = PetOverlayService.ACTION_PLAY_CLIP
                                putExtra(PetOverlayService.EXTRA_CLIP_ID, chosen.id)
                            }
                            startService(i)
                            Toast.makeText(this, "大肥鱼正在「${chosen.id}」~", Toast.LENGTH_SHORT).show()
                        }
                    }.show()
            }.show()
    }

    private fun requireRunning(block: () -> Unit) {
        if (!PetOverlayService.isRunning) {
            Toast.makeText(this, "请先点上方「开启桌面大肥鱼」~", Toast.LENGTH_SHORT).show()
            return
        }
        block()
    }

    private fun syncIfRunning() {
        if (PetOverlayService.isRunning) sendServiceAction(PetOverlayService.ACTION_SYNC_PREFS)
    }

    private fun sendServiceAction(action: String) {
        startService(Intent(this, PetOverlayService::class.java).setAction(action))
    }

    private fun requestOverlayPermission() {
        val intent = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName"))
        startActivity(intent)
    }

    private fun requestNotifPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 101)
        } else {
            Toast.makeText(this, "当前系统已默认开启通知权限~", Toast.LENGTH_SHORT).show()
        }
    }

    private fun requestBatteryWhitelist() {
        try {
            val pm = getSystemService(POWER_SERVICE) as PowerManager
            if (pm.isIgnoringBatteryOptimizations(packageName)) {
                Toast.makeText(this, "已在电池优化白名单中~", Toast.LENGTH_SHORT).show()
            } else {
                val i = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))
                startActivity(i)
            }
        } catch (_: Exception) {
            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
        }
    }

    private fun card(): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(16.dp(), 14.dp(), 16.dp(), 14.dp())
        background = GradientDrawable().apply {
            setColor(Color.WHITE)
            cornerRadius = 16f * dp
            setStroke(1.dp(), Color.parseColor("#E5ECF6"))
        }
        layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = 12.dp() }
    }

    private fun sectionTitle(title: String): TextView = TextView(this).apply {
        text = title
        textSize = 15f
        setTypeface(null, Typeface.BOLD)
        setTextColor(Color.parseColor("#1D4ED8"))
        setPadding(0, 0, 0, 10.dp())
    }

    private fun primaryButton(label: String, onClick: () -> Unit): Button = Button(this).apply {
        text = label
        isAllCaps = false
        textSize = 15f
        setTextColor(Color.WHITE)
        background = GradientDrawable().apply {
            setColor(Color.parseColor("#2563EB"))
            cornerRadius = 12f * dp
        }
        setOnClickListener { onClick() }
    }

    private fun outlineButton(label: String, onClick: (View) -> Unit): Button = Button(this).apply {
        text = label
        isAllCaps = false
        textSize = 13.5f
        gravity = Gravity.START or Gravity.CENTER_VERTICAL
        setPadding(14.dp(), 10.dp(), 14.dp(), 10.dp())
        setTextColor(Color.parseColor("#1F2937"))
        background = GradientDrawable().apply {
            setColor(Color.parseColor("#F8FAFF"))
            cornerRadius = 10f * dp
            setStroke(1.dp(), Color.parseColor("#DBE6FA"))
        }
        layoutParams = LinearLayout.LayoutParams(
            LinearLayout.LayoutParams.MATCH_PARENT,
            LinearLayout.LayoutParams.WRAP_CONTENT
        ).apply { bottomMargin = 8.dp() }
        setOnClickListener { onClick(it) }
    }

    private fun switchRow(label: String, checked: Boolean, onChange: (Boolean) -> Unit): LinearLayout {
        return LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(4.dp(), 8.dp(), 4.dp(), 8.dp())
            addView(TextView(this@MainActivity).apply {
                text = label
                textSize = 14f
                setTextColor(Color.parseColor("#1F2937"))
                layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f)
            })
            addView(Switch(this@MainActivity).apply {
                isChecked = checked
                setOnCheckedChangeListener { _, isChecked -> onChange(isChecked) }
            })
        }
    }
}
