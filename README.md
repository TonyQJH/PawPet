# PawPet 🐟🐾

一款轻量、丝滑的原生跨平台桌面 & 手机悬浮电子宠物（内置 **「大肥鱼」全套 183 个原版高清动作** + 精选 **「吉伊 & 小八」双画风**（`OhMyChiikawa` 原画风 + `tac0de` 复古像素风） + **《鸣潮》「弗洛洛 · 糯糯 & 原设小提琴」双款**，覆盖 **macOS / Windows / Android** 三端！）。

> **平台进度**：
> - **macOS 版**：正式可用（Apple Silicon & Intel 通用，已实机完整验证）
> - **Windows 版（Beta 测试版 🧪）**：已 1:1 对齐 macOS 全部 183 动作与智能陪伴功能（由 GitHub Actions `windows-latest` 自动构建）。**需 Windows 实机测试，不保障完美运行**，欢迎提 [Issue](https://github.com/TonyQJH/PawPet/issues) 反馈！
> - **Android 版（Beta 测试版 🧪）**：全新支持 Android 8–15 全局悬浮窗桌宠（内置全套 183 动作，支持靠边偷看、听歌蹦迪、摇一摇转晕、拖小鱼干逗鱼、整点半点报时、实时天气与充放电彩蛋，由 GitHub Actions 自动构建直装 `.apk`）。**需实机测试，不保障所有机型完美运行**！
>
> **⚠️ 重要声明（严禁商业化）**：本项目完全免费开源，所有代码与内嵌的角色立绘、动画动作素材均遵循 **CC BY-NC-SA 4.0** 协议，**严禁任何形式的商业化使用、付费售卖、捆绑变现或二次商业分发**。向所有原素材创作者致以最诚挚的感谢！

---

## ✨ 特色功能

- **纯原生超轻量化**：零 Electron、零透明底板、零权限弹窗。使用 Swift + AppKit + CoreGraphics + macOS 硬件解码透明视频（HEVC-with-Alpha），日常常驻仅约 **~95–100 MB 内存、~2% CPU**。
- **183 套原版高清动作**：完整收录大肥鱼 16 套 24fps 高清核心动作 + 167 套 `dsh1` 透明高清扩展动作，覆盖日常起居、吃喝、才艺表演、娱乐休闲、情绪反应、运动健身、工作职业、手工节日与换装造型，右键「动作库」可随时按分类点播。
- **全向 2D 自由散步**：真实迈步走路（左右 / 斜向）、向上蹦跳（`开合跳`）、向下俯冲（`滑雪`），四边自动折返，绝不出现“站着平移”。
- **真实生物钟作息 & Mac 状态彩蛋**：
  - 按一天 7 个时段自动切换生活日常（清晨刷牙冲咖啡、午饭煮泡面摇奶茶、午后吃甜品、傍晚运动打太极、深夜护肝打瞌睡）。
  - 电脑状态彩蛋：低电量喊饿、插上电源放礼花、CPU 飙高在风扇前啊啊叫降温、连续专注 45 分钟拉伸提醒。
  - 智能休眠：干活时保持活跃轮播，离开电脑满 10 分钟自动打盹，回来动键鼠自动伸懒腰醒来打招呼。
- **整点 & 半点报时**：每逢 `:00` 和 `:30` 自动摇铃铛 / 敲木鱼报时，并按时段给出贴心台词。
- **听歌自动蹦迪 / 演奏**：通过 macOS 原生 CoreAudio 进程音频监测（支持 Apple Music、Spotify、QQ 音乐、网易云音乐、汽水音乐、B 站及主流浏览器），放歌时自动切入 16 套原版舞蹈与乐器演奏动作并飘起彩色音符；自动过滤企微/微信/会议软件，通话麦克风开启时自动安静。
- **实时本地天气联动**：输入或选择城市后，向公开天气接口 `wttr.in` 查询当地天气；下雨、下雪、大风、大晴天与晴朗夜晚会自动触发对应动作。三端都不做自动定位。
- **超丰富的桌面互动**：
  - **分部位触控**：摸头顶（爱心贴贴 / 3 连击彩蛋）、戳脸蛋（害羞捂脸 / 鼓腮跺脚）、挠鲸鱼尾巴（梳理尾巴 / 喷泡泡）。
  - **双击投喂**：双击桌宠随机端出奶茶、小蛋糕、冰淇淋、糖葫芦、泡面等 10 种零食。
  - **绕圈转晕**：拖着她快速画圈会头顶冒旋转小星星。
  - **🎣 逗鱼小游戏**：鼠标挂出金色小鱼干，她会全向 2D + 跨多屏追着跑（上跳、下滑、侧跑），抓到小鱼干自动吃掉庆祝并结束。
  - **📂 拖文件围观吐槽**：把代码、图片、音视频或大文件拖到她身上松手会按类型表演吐槽（**纯只读，绝不改动原文件**）。
  - **📌 趴在窗口顶栏 & 👀 靠边探头偷看**：拖到窗口标题栏上方自动吸附巡逻并跟随窗口移动；拖到屏幕外侧边缘松手自动缩进半个身子歪头偷看，鼠标悬停会探出身子，点一下蹦回屏幕。
- **多角色兼容**：自动扫描 `~/.codex/pets/` 与自定义导入的 `.pawskin` / 精灵图角色。

---

## 📦 下载与安装

前往 [**v1.0.3 发布页**](https://github.com/TonyQJH/PawPet/releases/tag/v1.0.3) 或使用下面对应平台的下载链接。本版全平台新增《鸣潮》**弗洛洛 · 糯糯 Q版**（抱电脑干活/跑步/害羞/哭哭）与 **弗洛洛 · 原设小提琴**（听歌自动拉小提琴、双击独奏、安卓端专属绯红蝴蝶结 & 彼岸花乐谱双主题 UI）。

### macOS（无需 `.dmg`，直接拖进应用程序）
1. 下载 [**`PawPet-v1.0.3-macOS-Universal.zip`**](https://github.com/TonyQJH/PawPet/releases/download/v1.0.3/PawPet-v1.0.3-macOS-Universal.zip) 并双击解压，得到 **`PawPet.app`**。升级时请先从菜单栏退出旧版。
2. 直接把 **`PawPet.app`** 拖进 **「应用程序」(`/Applications`)** 文件夹。
3. 双击打开即可在桌面与顶部菜单栏看到大肥鱼 🐟！右键或菜单栏可「设置天气城市」，填写如「深圳」后才会查询天气。

> **首次打开提示**：由于开源个人应用未购买苹果年度开发者签名，macOS 可能会对浏览器下载的压缩包加上隔离属性。如首次双击提示“无法验证开发者”或“已损坏”，在终端运行一行命令解除隔离即可正常打开：
> ```bash
> xattr -cr /Applications/PawPet.app
> ```

### Windows（🧪 Beta 尝鲜版 · 暂不保障可用性）
> ⚠️ **免责说明**：Windows 版为云端 CI 自动编译打包的 **Beta 测试版**，作者本地没有 Windows 实机环境，**无法保证在你的电脑上 100% 正常运行**（如遇透明边框、杀软误报或闪退欢迎提 Issue 帮我们一起完善！）。

1. 下载 [**`PawPet-v1.0.3-Windows-Beta-x64.zip`**](https://github.com/TonyQJH/PawPet/releases/download/v1.0.3/PawPet-v1.0.3-Windows-Beta-x64.zip) 并解压到任意文件夹（免安装、绿色便携）。
2. 双击文件夹里的 **`PawPet.exe`** 运行（如 Windows SmartScreen 弹窗，点「更多信息 → 仍要运行」）。
3. 右键桌宠或点击右下角系统托盘图标 🐟 即可切换动作、开启逗鱼模式、设置天气城市或退出。天气需先手动填写城市，不会自动定位。

### Android（🧪 Beta 尝鲜版 · 全局悬浮窗 · 需实机测试）
> ⚠️ **免责说明**：Android 版为云端 CI 自动编译签名的 **Beta 测试版**（支持 Android 8.0–15），**暂不保障在所有安卓机型与定制 ROM 上完美运行**，欢迎安装尝鲜并在 Issues 反馈体验！

1. 在手机上下载 [**`PawPet-v1.0.3-Android-Beta.apk`**](https://github.com/TonyQJH/PawPet/releases/download/v1.0.3/PawPet-v1.0.3-Android-Beta.apk) 安装。测试版每次构建使用独立签名，旧版不能直接覆盖安装。**卸载会清除本地设置和互动记录**，请先确认可以接受。
2. 打开 **「PawPet 大肥鱼」** App，按界面提示点一下开启 **「悬浮窗权限」**（和推荐的「通知权限 / 忽略电池优化」防国产手机杀后台）。
3. 点 **「🐟 开启桌面大肥鱼」**，大肥鱼就会常驻在微信、桌面和所有 App 的最上层陪你玩啦！（长按桌宠可随时回到设置页与 183 动作库；拖到屏幕左右边边可半隐藏探头偷看；摇一摇手机还会把她摇晕冒星星！）
4. 打开设置页，在 **「🌦 城市天气联动」** 里点选城市（如「深圳」）或手动输入后点 **「查询保存」**。手机端不会自动定位，选好城市后才会显示当地天气。

---

## 🛠️ 从源码编译（macOS 13+）

需要 Xcode Command Line Tools（`xcode-select --install`）：

```bash
git clone https://github.com/TonyQJH/PawPet.git
cd PawPet
make test      # 运行全量单元测试
make test-menu # 在已登录的 Mac 桌面逐屏检查右键、Control 点按及菜单不可见时的恢复
make install   # 编译并安装到 /Applications/PawPet.app
```

Windows 在 `windows/` 下运行 `npm test` 检查输入和行为逻辑；在 Windows 安装依赖后运行 `npm run test:electron` 检查真实窗口、透明区域和菜单。Android 在 `android/` 下运行 `gradle :app:testDebugUnitTest` 验证轻触、双击、长按和手势取消。

> 说明：Git 源码仓库仅包含纯 Swift 代码（不含百兆级二进制动画素材）。如果你直接从 Releases 下载 `.zip`，已完整内嵌大肥鱼 183 套动作；若从源码构建，可将大肥鱼素材放到 `~/Library/Application Support/PawPet/pets/dsh-dafeiyu/`（或直接导入其他 Codex 宠物 / `.pawskin` 皮肤）。

---

## 🙏 致谢原作者 / Credits

PawPet 能这么可爱，全靠开源社区各位创作者的无私分享，在此向所有原作者致以诚挚感谢：

- **角色立绘原作**：[`lokicorvus/crosspet`](https://github.com/lokicorvus/crosspet)
- **原版 16 套 24fps 高清核心动画**：[`PC2005-cloud/dsh-pet`](https://github.com/PC2005-cloud/dsh-pet) & [`QCYTSN/dsh-dafeiyu`](https://github.com/QCYTSN/dsh-dafeiyu)
- **167 套 `dsh1` 原版高清扩展动作包**：[`hunmer/aboutme-pets`](https://github.com/hunmer/aboutme-pets) & [`shenliuyu18/dafeiyu-pet-assets`](https://github.com/shenliuyu18/dafeiyu-pet-assets)（`CC BY-NC-SA 4.0`）
- **吉伊 & 小八 · 原画风精灵图**：[`WayneYe912/OhMyChiikawa`](https://github.com/WayneYe912/OhMyChiikawa)（MIT）
- **吉伊 & 小八 · 像素风精灵图**：[`tac0de/codex-chiikawa-pets`](https://github.com/tac0de/codex-chiikawa-pets)（MIT）
  （以上《Chiikawa》角色原著版权均归 **Nagano / ナガノ** 所有，仅限个人非商业粉丝交流使用）
- **《鸣潮》弗洛洛 · 糯糯手绘 Q 版精灵图**：[`sherlidian01-web/Phrolova-codex-pet`](https://github.com/sherlidian01-web/Phrolova-codex-pet)
- **《鸣潮》弗洛洛 · 原设小提琴 Q 版精灵图**：[`esttwald` / Petdex `phrolova-3`](https://petdex.dev/pets/phrolova-3)
  （以上《鸣潮》角色原著版权均归 **库洛游戏（Kuro Games）** 所有，仅限个人非商业粉丝交流使用）
- **Codex Q 版 AI 娘宠物格式参考**：[`savanna0425/llm-pet`](https://github.com/savanna0425/llm-pet)

再次强调：**请尊重原作者版权，严禁将本项目及任何内嵌素材用于任何商业用途！**

---

## 🚧 Roadmap

- [x] macOS 原生版（Apple Silicon + Intel 通用，183 套大肥鱼高清动作）
- [x] Windows Beta 测试版（已 1:1 对齐 macOS 全部 183 动作与智能陪伴功能，待 Windows 实机测试反馈）
- [x] Android Beta 测试版（全局悬浮窗 + 183 套高清动作 + 靠边偷看 + 听歌蹦迪 + 摇一摇转晕，待实机测试反馈）
- [ ] 根据 Windows & Android 实机反馈持续打磨至稳定正式版
