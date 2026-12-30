import CoreGraphics
import Foundation

@main
enum PetTests {
    static func main() {
        testCatalogDiscoveryAndAllReferencedClipNames()
        testSpinDetector()
        testBrainStateMachineAndZones()
        testBioClockAndMusicParty()
        testMusicMonitorClassificationAndDebounce()
        testMacStatusEventsAndSedentaryReset()
        testWindowDockingMultiMonitorMath()
        testWeatherTeaserFileDropAndFlingPhysics()
        testPreferencesRoundTripAndMigration()
        print("ALL PAWPET TESTS PASSED")
    }

    static let allReferencedPlusIDs: [String] = {
        var ids = Set<String>()
        for period in BioPeriod.allCases { ids.formUnion(period.plusClipIDs) }
        ids.formUnion(PetBrain.musicClipIDs)
        ids.formUnion(PetBrain.snackClips.map(\.id))
        ids.formUnion([
            "走路", "狂喜原地跳", "得意炫耀转圈", "放礼花筒",
            "害羞捂脸偷看", "生气鼓腮跺脚", "尴尬抠手指", "打滚-原地",
            "梳理鲸鱼尾巴", "吹泡泡", "衣服标签刺痒", "惊讶下巴掉",
            "冰箱翻吃的", "风扇前啊啊叫", "打太极拳", "压腿拉伸", "瑜伽树式", "开合跳", "沙发打瞌睡",
            "堆雪人", "打雪仗", "滑雪", "被雨淋", "看恐怖片捂眼", "被风吹跑帽子",
            "观星指认", "点许愿灯", "被阳光晃眼", "放风筝",
            "换装侦探服思考", "工作加班", "侧身举相机拍别人", "水彩作画",
            "举荧光棒应援", "蹦迪-戴墨镜", "拆礼物", "踩到香蕉皮",
            "摇铃铛报喜", "敲木鱼祈福",
        ])
        return Array(ids).sorted()
    }()

    static func testPlusClips() -> [PlusClip] {
        if let dsh = PetCatalog.discover().first(where: { $0.id == "dsh-dafeiyu" }),
           let sheet = PetCatalog.loadSheet(for: dsh), !sheet.plusClips.isEmpty {
            return sheet.plusClips
        }
        return allReferencedPlusIDs.map {
            PlusClip(id: $0, category: "测试", url: URL(fileURLWithPath: "/tmp/\($0).mov"), duration: 15.0)
        }
    }

    static func testCatalogDiscoveryAndAllReferencedClipNames() {
        let entries = PetCatalog.discover()
        guard let dshEntry = entries.first(where: { $0.id == "dsh-dafeiyu" }),
              let dshSheet = PetCatalog.loadSheet(for: dshEntry) else {
            print("SKIP: local dsh-dafeiyu asset pack not installed; running synthetic logic tests")
            return
        }
        precondition(entries[0].id == "dsh-dafeiyu", "Expected dsh-dafeiyu first, got \(entries[0].id)")
        precondition(dshSheet.plusClips.count == 167, "Expected 167 plus .mov clips, got \(dshSheet.plusClips.count)")
        precondition(dshSheet.walkMovURL != nil && dshSheet.hasRealWalkAnimation, "Expected real 走路.mov")
        for act: PetAction in [.idle, .thinking, .work, .review, .eatToken, .bubbles, .celebrate, .stretch, .yawn, .wave, .jump, .wait] {
            precondition(dshSheet.frameCount(for: act) == 241)
            let f0 = dshSheet.firstFrameSync(for: act)!
            precondition(f0.pixelWidth == 412 && f0.pixelHeight == 344)
        }

        // Verify EVERY SINGLE Chinese plus clip name referenced in BioClock / Music / Snacks / Touch / Status exists on disk!
        for id in allReferencedPlusIDs {
            precondition(dshSheet.plusByID[id] != nil, "Missing referenced plus clip: \(id)")
        }

        if let codexEntry = entries.first(where: { $0.id == "hunyuan-chibi" }),
           let codexSheet = PetCatalog.loadSheet(for: codexEntry) {
            precondition(codexSheet.hasRealWalkAnimation)
            for act in PetAction.allCases where act.codexRow != nil {
                precondition(codexSheet.frameCount(for: act) == act.maxCodexFrames)
            }
        }
        for pid in ["phrolova-nuonuo", "phrolova-violin"] {
            if let entry = entries.first(where: { $0.id == pid }),
               let sheet = PetCatalog.loadSheet(for: entry) {
                precondition(entry.seriesGroup == "鸣潮", "Expected 鸣潮 group for \(pid)")
                precondition(sheet.hasRealWalkAnimation && !sheet.hasSnackFeeding)
                for act in PetAction.allCases where act.codexRow != nil {
                    precondition(sheet.frameCount(for: act) == act.maxCodexFrames, "Bad frame count for \(pid).\(act)")
                }
            }
        }
        var violinBrain = PetBrain(now: 0)
        violinBrain.hasRealWalk = true
        violinBrain.onMusicStateChanged(playing: true, appName: "Spotify", petID: "phrolova-violin", now: 10)
        let vTick = violinBrain.tick(now: 10.1, petID: "phrolova-violin", period: .afternoon)
        precondition(vTick.action == .review && vTick.isGrooving && vTick.bubble?.contains("小提琴") == true)
        print("PASS: catalog (\(entries.count) pets), 16 core + 167 plus clips, Phrolova dual-pack & violin music check verified")
    }

    static func testSpinDetector() {
        for dir in [-1.0, 1.0] {
            var spin = SpinDetector()
            var hits = 0
            for i in 0...64 {
                let t = Double(i) / 32.0
                let angle = dir * t * 2.0 * .pi
                if spin.push(x: 65 * cos(angle), y: 60 * sin(angle), time: t) { hits += 1 }
            }
            precondition(hits == 1)
        }
        print("PASS: spin-dizzy detector")
    }

    static func testBrainStateMachineAndZones() {
        let clips = testPlusClips()

        // 1) Never slide horizontally when pet has no real walk animation
        var noWalk = PetBrain(now: 0)
        noWalk.mode = .wander
        noWalk.hasRealWalk = false
        for seed in [0, 5, 10, 20, 25, 40, 60, 80] {
            let t = noWalk.tick(now: 10.0 + Double(seed) * 12.0, petID: "test", period: .focusMorning, seed: seed)
            precondition(t.velocityX == 0, "Pet without walk animation must never slide horizontally!")
        }

        // 2) Multi-zone touch reactions & double-click feeding
        var brain = PetBrain(now: 0)
        brain.hasRealWalk = true
        brain.plusClips = clips
        brain.onLaunch(petID: "dsh-dafeiyu", now: 0, period: .focusMorning)
        precondition(brain.tick(now: 0.1, petID: "dsh-dafeiyu", period: .focusMorning).action == .wave)

        let headRes = brain.onPat(petID: "dsh-dafeiyu", now: 5.0, zone: .head, doubleClick: false)
        precondition(!headRes.isFeed && brain.action == .wave && brain.activePlusClipID == nil)

        let faceRes = brain.onPat(petID: "dsh-dafeiyu", now: 10.0, zone: .face, doubleClick: false)
        precondition(!faceRes.isFeed && brain.activePlusClipID != nil)
        precondition(["害羞捂脸偷看", "生气鼓腮跺脚", "尴尬抠手指", "打滚-原地"].contains(brain.activePlusClipID!))

        let tailRes = brain.onPat(petID: "dsh-dafeiyu", now: 15.0, zone: .tail, doubleClick: false)
        precondition(!tailRes.isFeed)
        let tailTick = brain.tick(now: 15.1, petID: "dsh-dafeiyu", period: .focusMorning)
        precondition(tailTick.action == .bubbles || tailTick.plusClipID == "梳理鲸鱼尾巴" || tailTick.plusClipID == "得意炫耀转圈")

        let feedRes = brain.onPat(petID: "dsh-dafeiyu", now: 20.0, zone: .body, doubleClick: true)
        precondition(feedRes.isFeed && feedRes.hearts == 4)
        let snackIDs = Set(PetBrain.snackClips.map(\.id))
        precondition(brain.activePlusClipID.map { snackIDs.contains($0) } == true)

        // Directional drag -> walkRight / walkLeft
        brain.onDragStart(now: 35.0)
        for step in 1...4 { brain.onDragVelocity(dx: 8.0, dy: 0, now: 35.05 + Double(step) * 0.02) }
        precondition(brain.tick(now: 35.15, petID: "dsh-dafeiyu", period: .focusMorning).action == .walkRight)
        for step in 1...6 { brain.onDragVelocity(dx: -10.0, dy: 0, now: 35.20 + Double(step) * 0.02) }
        precondition(brain.tick(now: 35.35, petID: "dsh-dafeiyu", period: .focusMorning).action == .walkLeft)
        brain.onDragEnd(now: 35.5)

        // Wander triggers real 2D walkRight, upward hop (开合跳), and downhill ski (滑雪) + vertical wall bounce!
        let walkTick = brain.tick(now: 60.0, petID: "dsh-dafeiyu", period: .focusMorning, seed: 5)
        precondition(walkTick.action == .walkRight && walkTick.velocityX > 0 && walkTick.plusClipID == nil)

        let hopTick = brain.tick(now: 80.0, petID: "dsh-dafeiyu", period: .focusMorning, seed: 40)
        precondition(hopTick.plusClipID == "开合跳" && hopTick.velocityY > 0)
        brain.hitVerticalWall(topEdge: true, now: 81.0)
        let bouncedDown = brain.tick(now: 81.1, petID: "dsh-dafeiyu", period: .focusMorning)
        precondition(bouncedDown.plusClipID == "滑雪" && bouncedDown.velocityY < 0)

        // While docked on a window top bar, wandering must stay strictly horizontal (never roll 开合跳 / 滑雪)!
        brain.onDocked(ownerName: "Cursor", now: 100.0)
        for s in [5, 25, 40, 48] {
            let dt = brain.tick(now: 120.0 + Double(s) * 15.0, petID: "dsh-dafeiyu", period: .focusMorning, seed: s)
            precondition(dt.velocityY == 0 && dt.plusClipID != "开合跳" && dt.plusClipID != "滑雪")
        }
        brain.onUndocked(manual: false, now: 900.0)
        print("PASS: no-slide guard, directional drag, full-2D & docked wander, multi-zone touch & feeding")
    }

    static func testBioClockAndMusicParty() {
        precondition(BioPeriod.forTime(hour: 7, minute: 30) == .morning)
        precondition(BioPeriod.forTime(hour: 10, minute: 15) == .focusMorning)
        precondition(BioPeriod.forTime(hour: 12, minute: 10) == .lunch)
        precondition(BioPeriod.forTime(hour: 15, minute: 0) == .afternoon)
        precondition(BioPeriod.forTime(hour: 18, minute: 45) == .evening)
        precondition(BioPeriod.forTime(hour: 21, minute: 30) == .nightRelax)
        precondition(BioPeriod.forTime(hour: 23, minute: 30) == .lateNight)
        precondition(BioPeriod.forTime(hour: 2, minute: 0) == .lateNight)

        var brain = PetBrain(now: 0)
        brain.plusClips = testPlusClips()
        brain.bioClockEnabled = true
        brain.musicReactionEnabled = true
        brain.onLaunch(petID: "dsh-dafeiyu", now: 0, period: .focusMorning)
        _ = brain.tick(now: 0.1, petID: "dsh-dafeiyu", period: .focusMorning)

        // Transition into lunch period emits lunch greeting!
        let lunchTick = brain.tick(now: 5.0, petID: "dsh-dafeiyu", period: .lunch, seed: 62)
        precondition(lunchTick.bubble == BioPeriod.lunch.transitionBubble)
        precondition(lunchTick.plusClipID.map { BioPeriod.lunch.plusClipIDs.contains($0) } == true)

        // Music starts -> immediate music clip + isGrooving == true + velocityX == 0
        brain.onMusicStateChanged(playing: true, appName: "Apple Music", petID: "dsh-dafeiyu", now: 20.0)
        let grooveTick = brain.tick(now: 20.1, petID: "dsh-dafeiyu", period: .lunch)
        precondition(grooveTick.isGrooving && grooveTick.velocityX == 0)
        precondition(grooveTick.plusClipID.map { PetBrain.musicClipIDs.contains($0) } == true)
        precondition(grooveTick.bubble?.contains("Apple Music") == true)

        // Music stops -> exits groove mode cleanly
        brain.onMusicStateChanged(playing: false, appName: nil, petID: "dsh-dafeiyu", now: 45.0)
        let afterTick = brain.tick(now: 45.1, petID: "dsh-dafeiyu", period: .lunch)
        precondition(!afterTick.isGrooving && afterTick.plusClipID == nil)

        // Smart sleep policy: active daytime coding (20 min no pet click, user active) stays AWAKE!
        let activeDay = brain.tick(now: 1300.0, petID: "dsh-dafeiyu", period: .afternoon, userIdleSeconds: 2.0, seed: 50)
        precondition(!activeDay.isSleeping)
        // Step away for 10+ min -> falls asleep!
        let awaySleep = brain.tick(now: 1310.0, petID: "dsh-dafeiyu", period: .afternoon, userIdleSeconds: 615.0)
        precondition(awaySleep.isSleeping && awaySleep.plusClipID == "沙发打瞌睡")
        // Return to Mac -> auto wakes up with stretch!
        let wokeUp = brain.tick(now: 1320.0, petID: "dsh-dafeiyu", period: .afternoon, userIdleSeconds: 1.0)
        precondition(!wokeUp.isSleeping && wokeUp.action == .stretch && wokeUp.bubble?.contains("回来") == true)
        // Late night (23:00+) after 10 min without interacting -> drifts off to sleep!
        let nightSleep = brain.tick(now: 2000.0, petID: "dsh-dafeiyu", period: .lateNight, userIdleSeconds: 30.0)
        precondition(nightSleep.isSleeping && nightSleep.plusClipID == "沙发打瞌睡")
        print("PASS: biological clock periods + smart sleep/wake policy + music auto-party")
    }

    static func testMusicMonitorClassificationAndDebounce() {
        // WeCom alone must NOT trigger music!
        let wecomOnly = [AudioProcessSample(bundleID: "com.tencent.WeWorkMac", isOutputRunning: true, isInputRunning: false)]
        precondition(!MusicMonitor.classify(processes: wecomOnly).active)

        // Spotify + active microphone (user in a call) must NOT trigger music!
        let callAndMusic = [
            AudioProcessSample(bundleID: "com.spotify.client", isOutputRunning: true, isInputRunning: false),
            AudioProcessSample(bundleID: "us.zoom.xos", isOutputRunning: true, isInputRunning: true),
        ]
        precondition(!MusicMonitor.classify(processes: callAndMusic).active)

        // Debounce: 2s sustained to start, 3s silence to stop
        var mon = MusicMonitor()
        let spotify = [AudioProcessSample(bundleID: "com.spotify.client", isOutputRunning: true, isInputRunning: false)]
        precondition(!mon.update(processes: spotify, now: 10.0).isPlaying)
        precondition(!mon.update(processes: spotify, now: 11.5).isPlaying)
        let started = mon.update(processes: spotify, now: 12.1)
        precondition(started.isPlaying && started.appName == "Spotify")
        // Brief gap (1.5s) does NOT stop music
        precondition(mon.update(processes: [], now: 13.0).isPlaying)
        precondition(mon.update(processes: [], now: 14.5).isPlaying)
        // Sustained silence (>= 3s) stops music
        precondition(!mon.update(processes: [], now: 16.2).isPlaying)
        print("PASS: CoreAudio music classifier (excludes WeCom/calls/mic) & 2s/3s debounce")
    }

    static func testMacStatusEventsAndSedentaryReset() {
        var mon = MacStatusMonitor()
        // Initial baseline on battery at 50%
        _ = mon.update(sample: MacStatusSample(batteryPercent: 50, isOnAC: false, cpuPercent: 20, hidIdleSeconds: 1), now: 0)
        // Low battery triggers once
        let low1 = mon.update(sample: MacStatusSample(batteryPercent: 18, isOnAC: false, cpuPercent: 20, hidIdleSeconds: 1), now: 2)
        precondition(low1 == [.lowBattery(percent: 18)])
        let low2 = mon.update(sample: MacStatusSample(batteryPercent: 17, isOnAC: false, cpuPercent: 20, hidIdleSeconds: 1), now: 4)
        precondition(low2.isEmpty)
        // Plug in AC -> pluggedIn event
        let plug = mon.update(sample: MacStatusSample(batteryPercent: 17, isOnAC: true, cpuPercent: 20, hidIdleSeconds: 1), now: 6)
        precondition(plug == [.pluggedIn(percent: 17)])

        // Sustained high CPU >= 78% for 10s
        _ = mon.update(sample: MacStatusSample(batteryPercent: 80, isOnAC: true, cpuPercent: 85, hidIdleSeconds: 1), now: 10)
        precondition(mon.update(sample: MacStatusSample(batteryPercent: 80, isOnAC: true, cpuPercent: 88, hidIdleSeconds: 1), now: 15).isEmpty)
        let hot = mon.update(sample: MacStatusSample(batteryPercent: 80, isOnAC: true, cpuPercent: 90, hidIdleSeconds: 1), now: 21)
        precondition(hot == [.highCPU(percent: 90)])

        // 45 min continuous active work triggers sedentaryBreak; 5 min idle resets it
        var sed = MacStatusMonitor()
        var triggered = false
        for step in 0...280 {
            let t = Double(step) * 10.0
            let evs = sed.update(sample: MacStatusSample(batteryPercent: 100, isOnAC: true, cpuPercent: 10, hidIdleSeconds: 2), now: t)
            if evs.contains(where: { if case .sedentaryBreak = $0 { return true }; return false }) {
                triggered = true
            }
        }
        precondition(triggered, "Expected sedentary break after 45 min active work")
        _ = sed.update(sample: MacStatusSample(batteryPercent: 100, isOnAC: true, cpuPercent: 5, hidIdleSeconds: 310), now: 2820)
        precondition(sed.activeWorkSeconds == 0)
        print("PASS: Mac status monitor (battery plug-in, low battery, high CPU, 45-min sedentary break)")
    }

    static func testWindowDockingMultiMonitorMath() {
        // Real 3-monitor layout: primary (0,0,1728,1117), upper (-192,1117,1920,1080)
        let screens = [
            CGRect(x: 0, y: 95, width: 1728, height: 989),
            CGRect(x: -192, y: 1117, width: 1920, height: 1080),
        ]
        // Window on upper screen with 260px headroom above it: CG Y = -820, H = 820 -> AppKit minY = 1117, maxY = 1937
        let upperAppKit = WindowDockMonitor.cgToAppKit(CGRect(x: 100, y: -820, width: 1000, height: 820), primaryScreenHeight: 1117)
        precondition(abs(upperAppKit.minY - 1117) < 0.01 && abs(upperAppKit.maxY - 1937) < 0.01)

        let upperWin = DockedWindow(windowNumber: 101, ownerName: "Cursor", frame: upperAppKit)
        // Maximized window right against top edge of primary screen (maxY = 1080, visible maxY = 1084) -> no headroom!
        let maxWin = DockedWindow(windowNumber: 102, ownerName: "WeCom", frame: CGRect(x: 0, y: 100, width: 1728, height: 980))

        let petSize = CGSize(width: 252, height: 170)
        let droppedNearTop = CGRect(x: 400, y: upperWin.frame.maxY - 12, width: petSize.width, height: petSize.height)
        let snap = WindowDockMonitor.findSnapCandidate(petFrame: droppedNearTop, windows: [maxWin, upperWin], screenVisibleFrames: screens)
        precondition(snap?.windowNumber == 101 && snap?.ownerName == "Cursor")

        // Maximized window has no headroom -> refused
        let droppedOnMax = CGRect(x: 400, y: maxWin.frame.maxY - 10, width: petSize.width, height: petSize.height)
        precondition(WindowDockMonitor.findSnapCandidate(petFrame: droppedOnMax, windows: [maxWin], screenVisibleFrames: screens) == nil)

        // Occluded window behind front window -> refused
        let coverWin = DockedWindow(windowNumber: 103, ownerName: "Front", frame: CGRect(x: 200, y: 1500, width: 800, height: 600))
        precondition(WindowDockMonitor.findSnapCandidate(petFrame: droppedNearTop, windows: [coverWin, upperWin], screenVisibleFrames: screens) == nil)
        print("PASS: multi-monitor CG->AppKit window top-bar docking, headroom & occlusion checks")
    }

    static func testWeatherTeaserFileDropAndFlingPhysics() {
        var brain = PetBrain(now: 0)
        brain.plusClips = testPlusClips()
        brain.hasRealWalk = true

        // 1) Weather JSON parsing & classification
        let sampleJSON = #"{"current_condition":[{"weatherCode":"353","temp_C":"24","windspeedKmph":"12","weatherDesc":[{"value":"Light rain"}]}],"nearest_area":[{"areaName":[{"value":"Shenzhen"}]}]}"#
        let snap = WeatherMonitor.parseWttrJSON(sampleJSON.data(using: .utf8)!)!
        precondition(snap.city == "Shenzhen" && snap.kind == .rain && snap.tempC == 24)
        precondition(WeatherMonitor.requestURL(for: "") == nil)
        precondition(WeatherMonitor.requestURL(for: "   ") == nil)
        precondition(WeatherMonitor.requestURL(for: "深圳")?.absoluteString.contains("wttr.in/") == true)
        precondition(WeatherMonitor.classify(wwoCode: 338, windKmph: 10) == .snow)
        precondition(WeatherMonitor.classify(wwoCode: 116, windKmph: 35) == .wind)
        precondition(WeatherMonitor.classify(wwoCode: 113, windKmph: 8) == .clear)
        brain.onWeatherUpdated(snap, isNight: false, announce: true, now: 10)
        let wTick = brain.tick(now: 10.1, petID: "dsh-dafeiyu", period: .afternoon)
        precondition(wTick.plusClipID == "被雨淋" && wTick.bubble?.contains("下雨") == true)

        // 2) File drop classification & brain reaction
        precondition(DroppedItemInfo.classify(ext: "swift", sizeBytes: 1200) == .code)
        precondition(DroppedItemInfo.classify(ext: "png", sizeBytes: 50000) == .image)
        precondition(DroppedItemInfo.classify(ext: "mp3", sizeBytes: 5_000_000) == .media)
        precondition(DroppedItemInfo.classify(ext: "bin", sizeBytes: 50_000_000) == .bigOrDoc)
        brain.onFileDropped(DroppedItemInfo(displayName: "App.swift", kind: .code, sizeBytes: 2048), petID: "dsh-dafeiyu", now: 30)
        let fTick = brain.tick(now: 30.1, petID: "dsh-dafeiyu", period: .afternoon)
        precondition(fTick.bubble?.contains("App.swift") == true)
        precondition(fTick.plusClipID == "换装侦探服思考" || fTick.plusClipID == "工作加班")

        // 3) Teaser chase game: full 2D (right, left, straight UP with 开合跳, diagonal DOWN, and catch!)
        brain.setTeaserActive(true, now: 50)
        precondition(!brain.stepTeaser(dxToCursor: 200, dyToCursor: 10, now: 50.1))
        let chaseR = brain.tick(now: 50.1, petID: "dsh-dafeiyu", period: .afternoon)
        precondition(chaseR.action == .walkRight && chaseR.velocityX > 100)

        precondition(!brain.stepTeaser(dxToCursor: -180, dyToCursor: -100, now: 50.2))
        let chaseDownL = brain.tick(now: 50.2, petID: "dsh-dafeiyu", period: .afternoon)
        precondition(chaseDownL.action == .walkLeft && chaseDownL.velocityX < -80 && chaseDownL.velocityY < -50)

        // Straight above her head -> jumps UP with 开合跳 and positive velocityY!
        precondition(!brain.stepTeaser(dxToCursor: 10, dyToCursor: 180, now: 50.3))
        let chaseUp = brain.tick(now: 50.3, petID: "dsh-dafeiyu", period: .afternoon)
        precondition(chaseUp.plusClipID == "开合跳" && chaseUp.velocityY > 120)

        // Straight below her -> skis DOWN with 滑雪 and negative velocityY!
        precondition(!brain.stepTeaser(dxToCursor: -15, dyToCursor: -190, now: 50.4))
        let chaseDown = brain.tick(now: 50.4, petID: "dsh-dafeiyu", period: .afternoon)
        precondition(chaseDown.plusClipID == "滑雪" && chaseDown.velocityY < -120)

        let caught = brain.stepTeaser(dxToCursor: 20, dyToCursor: 30, now: 50.5)
        precondition(caught && !brain.teaserActive)
        let catchTick = brain.tick(now: 50.5, petID: "dsh-dafeiyu", period: .afternoon)
        precondition(catchTick.velocityX == 0 && catchTick.velocityY == 0 && (catchTick.plusClipID == "狂喜原地跳" || catchTick.plusClipID == "得意炫耀转圈"))

        // 4) Hourly & half-hourly chime monitor (:00 & :30, once per slot, no retroactive fire)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        func mkDate(_ h: Int, _ m: Int, _ s: Int) -> Date {
            cal.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: h, minute: m, second: s))!
        }
        var chime = ChimeMonitor(now: mkDate(11, 59, 50), calendar: cal)
        precondition(chime.poll(now: mkDate(11, 59, 58), calendar: cal) == nil)
        let ev1200 = chime.poll(now: mkDate(12, 0, 1), calendar: cal)
        precondition(ev1200 == ChimeEvent(hour: 12, minute: 0))
        precondition(ev1200!.bubbleText.contains("12:00"))
        // Same slot must NOT fire twice!
        precondition(chime.poll(now: mkDate(12, 0, 4), calendar: cal) == nil)
        // Non-slot minutes must NOT fire
        precondition(chime.poll(now: mkDate(12, 15, 0), calendar: cal) == nil)
        // 12:30 half-hour chime fires once!
        let ev1230 = chime.poll(now: mkDate(12, 30, 2), calendar: cal)
        precondition(ev1230 == ChimeEvent(hour: 12, minute: 30))
        precondition(ev1230!.bubbleText.contains("12:30"))
        precondition(chime.poll(now: mkDate(12, 30, 5), calendar: cal) == nil)
        // Late seconds (> 15s) do NOT fire retroactively
        precondition(chime.poll(now: mkDate(13, 0, 25), calendar: cal) == nil)

        brain.onChime(ev1200!, petID: "dsh-dafeiyu", now: 100)
        let cTick = brain.tick(now: 100.1, petID: "dsh-dafeiyu", period: .lunch)
        precondition(cTick.plusClipID == "摇铃铛报喜" && cTick.bubble == ev1200!.bubbleText)

        // 6) Multi-monitor outer-edge peeking dock
        let fullScreens = [
            CGRect(x: 0, y: 0, width: 1728, height: 1117),      // Screen[0]
            CGRect(x: 1728, y: 277, width: 1080, height: 1920), // Screen[2] to the right
        ]
        let visScreens = [
            CGRect(x: 0, y: 95, width: 1728, height: 989),
            CGRect(x: 1728, y: 277, width: 1080, height: 1920),
        ]
        // Dragged to outer LEFT edge of Screen[0] -> snaps .left!
        let nearLeft = CGRect(x: -20, y: 400, width: 252, height: 170)
        precondition(ScreenEdgeDock.detectCandidate(petFrame: nearLeft, screenFrames: fullScreens, visibleFrames: visScreens)?.edge == .left)
        // Dragged to SHARED seam between Screen[0] and Screen[2] (x = 1728, y = 500) -> must NOT edge-peek!
        let nearSeam = CGRect(x: 1490, y: 500, width: 252, height: 170)
        precondition(ScreenEdgeDock.detectCandidate(petFrame: nearSeam, screenFrames: fullScreens, visibleFrames: visScreens) == nil)
        // Dragged to outer RIGHT edge of Screen[2] (x = 2808) -> snaps .right!
        let nearRight = CGRect(x: 2590, y: 600, width: 252, height: 170)
        precondition(ScreenEdgeDock.detectCandidate(petFrame: nearRight, screenFrames: fullScreens, visibleFrames: visScreens)?.edge == .right)

        brain.onEdgePeek(.left, now: 120)
        let peekTick = brain.tick(now: 140, petID: "dsh-dafeiyu", period: .afternoon, seed: 5)
        precondition(peekTick.velocityX == 0 && peekTick.velocityY == 0 && brain.dockedEdge == .left)
        brain.onEdgePopOut(now: 150)
        precondition(brain.dockedEdge == nil)
        print("PASS: weather, file drop, teaser chase, :00/:30 chime & outer-edge peek")
    }

    static func testPreferencesRoundTripAndMigration() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("PawPet-\(UUID().uuidString)/state.json")
        defer { try? FileManager.default.removeItem(at: tmp.deletingLastPathComponent()) }
        let store = PreferencesStore(url: tmp)

        // Legacy state.json missing new keys must decode cleanly with defaults!
        try! FileManager.default.createDirectory(at: tmp.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacyJSON = #"{"selectedPetID":"dsh-dafeiyu","size":"medium","mode":"wander","totalPats":7}"#
        try! legacyJSON.data(using: .utf8)!.write(to: tmp)
        var migrated = store.load()
        precondition(migrated.totalPats == 7 && migrated.bioClockEnabled && migrated.musicReactionEnabled && migrated.windowDockingEnabled)

        migrated.size = .large
        migrated.recordPat()
        migrated.recordFeed()
        migrated.musicReactionEnabled = false
        store.save(migrated)
        precondition(store.load() == migrated)
        print("PASS: preferences legacy migration & round-trip")
    }
}
