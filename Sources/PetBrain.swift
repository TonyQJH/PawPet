import Foundation
import CoreGraphics

struct SpinDetector {
    struct Sample {
        let x: Double
        let y: Double
        let time: TimeInterval
    }

    private var samples = [Sample]()

    mutating func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    mutating func push(x: Double, y: Double, time: TimeInterval) -> Bool {
        if let last = samples.last {
            let dist = hypot(x - last.x, y - last.y)
            if time < last.time || time - last.time > 0.42 || dist > 320 {
                reset()
            } else if dist < 5 {
                return false
            }
        }
        samples.append(Sample(x: x, y: y, time: time))
        while samples.count > 180 || (samples.first.map { time - $0.time > 3.6 } ?? false) {
            samples.removeFirst()
        }
        guard samples.count >= 12 else { return false }
        let strideStep = max(3, Int(ceil(Double(samples.count) / 8.0)))
        var start = 0
        while start <= samples.count - 12 {
            if circlesFrom(start) {
                reset()
                return true
            }
            start += strideStep
        }
        return false
    }

    private func circlesFrom(_ start: Int) -> Bool {
        var minX = Double.infinity, minY = Double.infinity
        var maxX = -Double.infinity, maxY = -Double.infinity
        for i in start..<samples.count {
            let s = samples[i]
            minX = min(minX, s.x); maxX = max(maxX, s.x)
            minY = min(minY, s.y); maxY = max(maxY, s.y)
        }
        let w = maxX - minX, h = maxY - minY
        let span = min(w, h)
        if span < 44 || span < max(w, h) / 3.0 { return false }

        let cx = (minX + maxX) / 2.0, cy = (minY + maxY) / 2.0
        var lastAngle: Double?
        var net = 0.0, total = 0.0
        for i in start..<samples.count {
            let dx = samples[i].x - cx, dy = samples[i].y - cy
            if hypot(dx, dy) < span * 0.12 { return false }
            let angle = atan2(dy, dx)
            if let prev = lastAngle {
                var delta = angle - prev
                if delta > .pi { delta -= 2 * .pi }
                if delta < -.pi { delta += 2 * .pi }
                if abs(delta) > .pi * 0.65 { return false }
                net += delta
                total += abs(delta)
            }
            lastAngle = angle
        }
        return abs(net) >= 3.5 * .pi && abs(net) >= 0.8 * total
    }
}

enum PetZone: String, Equatable {
    case head
    case face
    case tail
    case body
}

enum BioPeriod: String, CaseIterable, Equatable {
    case morning       // 06:00 - 09:59
    case focusMorning  // 10:00 - 11:29
    case lunch         // 11:30 - 13:29
    case afternoon     // 13:30 - 16:59
    case evening       // 17:00 - 20:29
    case nightRelax    // 20:30 - 22:59
    case lateNight     // 23:00 - 05:59

    static func current(date: Date = Date()) -> BioPeriod {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return forTime(hour: comps.hour ?? 12, minute: comps.minute ?? 0)
    }

    static func forTime(hour: Int, minute: Int = 0) -> BioPeriod {
        let mins = ((hour % 24) + 24) % 24 * 60 + max(0, min(59, minute))
        switch mins {
        case (6 * 60)..<(10 * 60):         return .morning
        case (10 * 60)..<(11 * 60 + 30):   return .focusMorning
        case (11 * 60 + 30)..<(13 * 60 + 30): return .lunch
        case (13 * 60 + 30)..<(17 * 60):   return .afternoon
        case (17 * 60)..<(20 * 60 + 30):   return .evening
        case (20 * 60 + 30)..<(23 * 60):   return .nightRelax
        default:                           return .lateNight
        }
    }

    var label: String {
        switch self {
        case .morning:      return "清晨洗漱 (06:00–10:00)"
        case .focusMorning: return "上午专注 (10:00–11:30)"
        case .lunch:        return "午饭干饭 (11:30–13:30)"
        case .afternoon:    return "午后茶歇 (13:30–17:00)"
        case .evening:      return "傍晚运动与晚饭 (17:00–20:30)"
        case .nightRelax:   return "晚间休闲 (20:30–23:00)"
        case .lateNight:    return "深夜护肝 (23:00–06:00)"
        }
    }

    var plusClipIDs: [String] {
        switch self {
        case .morning:
            return ["刷牙", "洗脸", "扎马尾", "手冲咖啡", "手摇磨咖啡", "铺床单", "压腿拉伸", "被阳光晃眼"]
        case .focusMorning:
            return ["收拾书桌", "换装侦探服思考", "转魔方", "滴眼药水", "工作加班", "打电话汇报"]
        case .lunch:
            return ["煮泡面", "冰箱翻吃的", "甩拉面", "包饺子", "擀饺子皮", "雪克杯摇奶茶", "厨师抛饼", "撒盐调味", "服务生托盘"]
        case .afternoon:
            return ["切蛋糕", "舔冰淇淋球", "烤饼干", "掰巧克力", "剥橘子", "蛋糕裱花", "举糖葫芦", "雪克杯摇奶茶", "手冲咖啡", "沙发打瞌睡", "站着晃神打瞌睡", "梳理鲸鱼尾巴"]
        case .evening:
            return ["煮泡面", "包饺子", "打太极拳", "跳绳-减肥", "中国功夫", "打乒乓球", "原地打羽毛球", "转呼啦圈", "瑜伽树式", "逗猫", "逗狗", "钓鱼", "打主机游戏"]
        case .nightRelax:
            return ["打主机游戏", "敷面膜", "换装浴袍", "织毛衣", "拼拼图", "看恐怖片捂眼", "观星指认", "弹钢琴", "弹尤克里里", "逗猫", "点许愿灯", "吹泡泡"]
        case .lateNight:
            return ["熬夜刷手机", "沙发打瞌睡", "站着晃神打瞌睡", "观星指认", "敷面膜", "换装浴袍", "敲木鱼祈福"]
        }
    }

    var coreActions: [(PetAction, TimeInterval)] {
        switch self {
        case .morning:      return [(.stretch, 10), (.idle, 8), (.bubbles, 10)]
        case .focusMorning: return [(.work, 10), (.thinking, 10), (.review, 10), (.eatToken, 10)]
        case .lunch:        return [(.eatToken, 10), (.celebrate, 10), (.idle, 8)]
        case .afternoon:    return [(.yawn, 10), (.thinking, 10), (.work, 10), (.bubbles, 10)]
        case .evening:      return [(.eatToken, 10), (.stretch, 10), (.celebrate, 10)]
        case .nightRelax:   return [(.bubbles, 10), (.idle, 8.5), (.thinking, 10)]
        case .lateNight:    return [(.yawn, 10), (.wait, 10)]
        }
    }

    var transitionBubble: String? {
        switch self {
        case .morning:   return "早安呀！先刷牙洗脸冲杯咖啡再开工~"
        case .lunch:     return "干饭时间到！今天中午吃什么好呢~"
        case .afternoon: return "下午茶时间~ 来点甜品或咖啡提提神！"
        case .evening:   return "傍晚啦，记得吃晚饭和活动活动筋骨~"
        case .lateNight: return "都这么晚啦，早点休息护肝哦…zZz"
        default:         return nil
        }
    }
}

struct PetDialogue {
    enum Event {
        case hello, patHead, patFace, patTail, patBody, patCombo, dizzy, sleep, work, thinking, eat, celebrate, playful
    }

    static func lines(for petID: String, event: Event) -> [String] {
        let lower = petID.lowercased()
        let isFish = lower.contains("dafeiyu") || lower.contains("deepseek")
        let isChiikawa = lower.contains("chiikawa") || lower.contains("jiyi")
        let isHachiware = lower.contains("hachiware")
        let isPhrolovaViolin = lower.contains("phrolova-violin")
        let isPhrolovaNuonuo = lower.contains("phrolova-nuonuo") || lower.contains("nuonuo")
        let isPhrolova = isPhrolovaViolin || isPhrolovaNuonuo || lower.contains("phrolova") || lower.contains("弗洛洛") || lower.contains("糯糯")
        let isHunyuan = lower.contains("hunyuan")
        let isGPT = lower.contains("chatgpt") || lower.contains("gpt")
        let isClaude = lower.contains("claude")

        switch event {
        case .hello:
            if isFish { return ["大肥鱼报到！183 个动作全就位啦~", "呜哇，我游过来陪你啦~", "先声明，我才不胖！"] }
            if isChiikawa { return ["哇…哇啊！（吉伊报到啦~）", "呜呜，今天也要鼓起勇气一起加油！", "吉伊来桌面陪你啦~"] }
            if isHachiware { return ["竟然是小八来陪你干活吗？！太好了呢！", "小八报到~ 晚上要不要一起吃郎拉面？", "今天也一起努力吧！"] }
            if isPhrolovaViolin { return ["弗洛洛应邀而来…要听一曲小提琴吗？", "彼岸花开了，我会安静陪在你桌边。", "演出开始前，先陪你把眼前的工作做完吧。"] }
            if isPhrolova { return ["糯糯来啦…会安静陪着你干活的~", "抱好小电脑了，今天也一起慢慢来吧~", "（悄悄探头）糯糯报到…请多关照~"] }
            if isHunyuan { return ["混元娘来啦，今天算点什么呢？", "泡好茶了，随时可以开工~"] }
            if isGPT { return ["龙妈上线，今天也一起加油吧！", "有什么新想法吗？随时叫我~"] }
            if isClaude { return ["带着书本过来陪你写代码啦~", "慢慢来，我在旁边陪着你呢。"] }
            return ["你好呀，我来桌面陪你啦~", "今天也请多关照！"]

        case .patHead:
            if isFish { return ["嘿嘿，摸摸头最舒服啦~", "再摸呆毛要翘起来啦！", "嗯哼，算你识货！", "摸头可以，别捏脸~"] }
            if isChiikawa { return ["哇啊…摸摸小圆耳好开心！", "呜呜，谢谢摸摸~", "嘿嘿（吉伊害羞脸红）"] }
            if isHachiware { return ["好耶！被摸头了好开心呢！", "耳朵痒痒的哈哈~", "嗯！感觉充满力量了！"] }
            if isPhrolovaViolin { return ["嗯…难得有人敢这样摸我的头呢。", "稍微…让我靠一会儿也没关系。", "轻轻摸的话，我会替你拉一首安神的曲子。"] }
            if isPhrolova { return ["呜…被摸头了（糯糯悄悄开心）", "头发会揉乱的啦…不过挺舒服的~", "嗯嗯，谢谢你摸糯糯~"] }
            if isHunyuan { return ["嗯，今天表现不错呢~", "红围巾可别弄乱啦！"] }
            if isGPT { return ["龙角很敏感的，轻点摸~", "嘿嘿，被夸奖啦！"] }
            if isClaude { return ["谢谢摸摸，感觉更有灵感了！", "好温柔呀~"] }
            return ["嘿嘿，好舒服~", "贴贴！", "被摸头超开心~"]

        case .patFace:
            if isFish { return ["呜哇不许捏脸！才没有肉嘟嘟！", "戳、戳脸干嘛呀（害羞捂脸）", "哼！再戳本鱼要鼓腮帮子啦！", "脸颊会被戳圆的啦~"] }
            if isChiikawa { return ["呜哇…别戳吉伊的脸啦…", "哇啊！（吓一跳）", "脸颊软软的不能乱捏哦…"] }
            if isHachiware { return ["哎呀！戳脸会痒的啦~", "呜哇，吓我一跳！"] }
            if isPhrolovaViolin { return ["别碰绷带那边…会有点疼的。", "戳脸的话，今晚的乐章可要走音咯…"] }
            if isPhrolova { return ["呜哇…别捏糯糯的脸啦（红透了）", "戳、戳脸会害羞的啦…"] }
            return ["呜哇别戳脸啦~", "害羞了啦…", "再捏脸要生气咯！"]

        case .patTail:
            if isFish { return ["呀！鲸鱼尾巴很敏感的啦~", "再挠尾巴要甩你一脸泡泡哦！", "顺毛中…算你手法不错~", "尾巴才不是摆设呢！"] }
            if isChiikawa { return ["呀！圆尾巴好痒呀！", "呜哇别挠小尾巴~"] }
            if isHachiware { return ["蓝尾巴被发现了！好痒哈哈~", "轻轻挠的话很舒服呢~"] }
            if isPhrolova { return ["别拽大蝴蝶结呀，会散掉的…", "裙摆和长发都要好好整理哦~"] }
            return ["呀，那里好痒！", "别挠那边啦~"]

        case .patBody:
            if isFish { return ["戳我干嘛呀？陪我玩会儿！", "围裙上的小鲸鱼可爱吧~", "嘿嘿，要投喂的话可以双击我哦~"] }
            if isChiikawa { return ["哇啊！要一起玩吗？", "肚子软绵绵的~"] }
            if isHachiware { return ["嘿嘿，要一起拍张照吗？", "干劲满满！"] }
            if isPhrolovaViolin { return ["要听一段小提琴独奏吗？", "蝴蝶结系得很工整吧~"] }
            if isPhrolova { return ["戳糯糯干嘛呀…（害羞低头）", "红白蝴蝶结好看吗？"] }
            return ["戳戳~ 要一起玩吗？", "贴贴！"]

        case .patCombo:
            if isFish { return ["啊啊啊头发要炸毛啦！", "连摸这么多下，今天白饭管够吗？", "开心到起飞啦！！"] }
            if isChiikawa { return ["哇啊啊！！吉伊开心到蹦起来啦！！", "呜呜最喜欢你了！！"] }
            if isHachiware { return ["太棒啦！！今天一定是超幸运的一天！", "哈哈好痒啊停一下~"] }
            if isPhrolovaViolin { return ["真拿你没办法…这份偏爱我就收下了。", "好啦好啦，弗洛洛开心了~"] }
            if isPhrolova { return ["呜哇哇！！糯糯要害羞到冒烟啦！！", "连摸这么多下，最喜欢你了~"] }
            return ["连击摸头！好感度 UP！", "哈哈太痒啦停一下~", "超喜欢你的！！"]

        case .dizzy:
            if isFish { return ["转晕啦…全是小星星…", "呜哇别甩大肥鱼了！", "天旋地转…要吐泡泡了…"] }
            if isChiikawa { return ["呜哇哇转晕啦…吉伊眼冒金星…", "停、停下来哇啊…"] }
            if isHachiware { return ["呜哇！天旋地转啦！", "小八的蓝耳朵都要转飞啦…"] }
            if isPhrolovaViolin { return ["停下来…音符全在眼前打转了…", "呜…连琴弓都拿不稳啦…"] }
            if isPhrolova { return ["呜哇…糯糯转晕了…要哭出来了…", "停、停下啦，满眼都是星星…"] }
            return ["转晕啦…星星在转…", "停、停下来，头好晕…", "呜哇被甩成陀螺啦！"]

        case .sleep:
            if isFish { return ["哈欠…有点困了…", "DeepSleep 模式启动…zZz", "先打个盹，有事戳我哦…"] }
            if isChiikawa { return ["呜…吉伊有点困了…zZz", "先眯一会儿哦…"] }
            if isHachiware { return ["稍微休息一下吧…zZz", "困困的，安静陪着你…"] }
            if isPhrolovaViolin { return ["乐章暂歇…我也小憩片刻吧…zZz", "安静守在你身边打个盹…"] }
            if isPhrolova { return ["糯糯有点困了…先眯一会儿哦…zZz", "安静团在桌角打盹…"] }
            return ["有点困了…眯一会儿…", "zZz…安静陪着你…"]

        case .work:
            if isFish { return ["全息键盘就位，本大肥鱼开工啦~", "敲敲敲，今天也在努力干活！"] }
            if isChiikawa { return ["吉伊也在努力拔草挣钱中！", "加油加油，一定可以的！"] }
            if isHachiware { return ["小八陪你一起努力！一定能顺利搞定！", "干劲满满，冲呀！"] }
            if isPhrolovaViolin { return ["指挥彼岸花与代码一起奏响节拍~", "专注当下，这一节不会出错的。"] }
            if isPhrolova { return ["糯糯抱好小电脑，陪你一起敲代码~", "哒哒哒…认真干活中，不许偷懒哦~"] }
            if isHunyuan { return ["拨拨算盘，正在认真推演~"] }
            return ["认真工作中…", "加油写代码，我替你看着！"]

        case .thinking:
            if isFish { return ["嗯…容本大肥鱼好好想想…", "思考冒泡中…（也在想晚饭吃啥）"] }
            if isChiikawa { return ["嗯…（吉伊认真思考中…）", "这个该怎么办呢…"] }
            if isHachiware { return ["我想想看…说不定有好办法呢！", "嗯哼，原来是这样吗？"] }
            if isPhrolovaViolin { return ["🎻 弦声响起…听一曲找找灵感吧~", "（闭眼拉起小提琴，彼岸花静静摇曳…）"] }
            if isPhrolova { return ["嗯…糯糯帮你仔细检查一下~", "让我想想看这里有没有小 bug…"] }
            return ["思考中…", "让我想想看…"]

        case .eat:
            if isFish { return ["咔嚓咔嚓~ Token 真香！", "炫一点 Token 补充算力！"] }
            return ["干饭时间到！", "补充能量~"]

        case .celebrate:
            if isFish { return ["好耶！大成功！！", "大肥鱼欢呼！"] }
            if isChiikawa { return ["哇啊！！吉伊开心蹦高高！", "太好啦！！"] }
            if isHachiware { return ["竟然成功了？！太好了呢！！", "好耶！小八欢呼！"] }
            if isPhrolovaViolin { return ["完美谢幕~ 今晚的乐章献给你。", "做得很好呢，弗洛洛为你鼓掌。"] }
            if isPhrolova { return ["太好啦！糯糯也跟着开心起来了~", "嘿嘿，顺利完成啦！"] }
            return ["好耶！太棒啦！", "庆祝一下！"]

        case .playful:
            if isFish { return ["伸个大懒腰~", "吐泡泡玩~", "摸鱼时刻最舒服啦~"] }
            if isChiikawa { return ["蹦蹦跳跳~", "和大家在一起最开心了~"] }
            if isHachiware { return ["活动一下筋骨~", "今天天气真不错呢！"] }
            if isPhrolovaViolin { return ["🎻 轻轻拉一段旋律放松一下吧~", "偶尔也要从忙碌里抽身喘口气哦。"] }
            if isPhrolova { return ["糯糯伸个小懒腰~", "摸鱼的时候也别忘了喝水哦~"] }
            return ["活动一下筋骨~", "摸鱼时刻~"]
        }
    }

    static func pick(for petID: String, event: Event) -> String {
        lines(for: petID, event: event).randomElement() ?? "你好呀~"
    }
}

struct PatResult: Equatable {
    let hearts: Int
    let isFeed: Bool
}

struct BrainTick {
    let action: PetAction
    let plusClipID: String?
    let velocityX: CGFloat
    let velocityY: CGFloat
    let facingLeft: Bool
    let isDizzy: Bool
    let isSleeping: Bool
    let isGrooving: Bool
    let bubble: String?
}

// Autonomous behavior:
// - Strictly never slides horizontally without a real walking animation
// - Biological clock (time-of-day activities + gentle greetings)
// - Music auto-party (16 original dance & instrument clips + floating notes)
// - Multi-zone touch reactions (head/face/tail/body) & double-click snack feeding
// - Mac status reactions (charging, low battery, high CPU, 45-min sedentary break)
struct PetBrain {
    static let musicClipIDs: [String] = [
        "蹦迪-戴墨镜", "跳街舞", "举荧光棒应援",
        "弹钢琴", "拉小提琴", "弹尤克里里", "吹长笛",
        "唱歌-清唱", "拍手鼓", "摇沙锤", "敲木琴",
        "交响乐指挥", "指挥合唱", "踢踏舞", "跳芭蕾", "绸带舞",
    ]

    static let snackClips: [(id: String, bubble: String)] = [
        ("雪克杯摇奶茶", "投喂成功！现摇一杯大肥鱼特调奶茶~"),
        ("切蛋糕", "投喂小蛋糕！甜滋滋超幸福~"),
        ("舔冰淇淋球", "投喂冰淇淋！冰冰凉凉好好吃~"),
        ("举糖葫芦", "投喂冰糖葫芦！酸酸甜甜的~"),
        ("掰巧克力", "投喂巧克力！补充多巴胺和算力~"),
        ("剥橘子", "投喂大橘子！维 C 满满~"),
        ("煮泡面", "投喂热腾腾泡面！深夜最香的美食~"),
        ("烤饼干", "投喂刚出炉的小饼干！咔嚓咔嚓~"),
        ("手冲咖啡", "投喂手冲咖啡！瞬间清醒啦~"),
        ("蛋糕裱花", "投喂奶油小蛋糕！本鱼最爱吃甜食啦~"),
    ]

    var mode: PetPreferences.Mode = .wander
    var hasRealWalk: Bool = true
    var isDocked: Bool = false
    var dockedEdge: ScreenEdge? = nil
    var plusClips: [PlusClip] = []
    var bioClockEnabled: Bool = true
    var musicReactionEnabled: Bool = true
    var sedentaryReminderEnabled: Bool = true
    var weatherReactionEnabled: Bool = true

    var action: PetAction = .idle
    var activePlusClipID: String? = nil
    var velocityX: CGFloat = 0
    var velocityY: CGFloat = 0
    var facingLeft = false
    var isDragging = false
    var dizzyUntil: TimeInterval = 0

    private(set) var musicActive = false
    private(set) var teaserActive = false
    private(set) var currentWeather: WeatherSnapshot?
    private var musicAppName: String?
    private var manualOverrideUntil: TimeInterval = 0
    private var lastAnnouncedPeriod: BioPeriod?
    private var teaserCatchEnabledAt: TimeInterval = 0
    private var teaserArmed = false

    private var stateUntil: TimeInterval = 0
    private var lastInteraction: TimeInterval = 0
    private var recentPats: [TimeInterval] = []
    private var sleeping = false
    private var sleptFromUserIdle = false
    private var pendingBubble: String?
    private var lastIdleKey: String?
    private var idleStreak: Int = 0

    private var dragAction: PetAction = .idle
    private var dragSmoothVX: CGFloat = 0
    private var lastHorizMoveTime: TimeInterval = 0

    init(now: TimeInterval) {
        lastInteraction = now
        stateUntil = now + 5.0
    }

    private func plusClip(id: String) -> PlusClip? {
        plusClips.first(where: { $0.id == id })
    }

    private func availablePlus(from ids: [String]) -> [PlusClip] {
        let map = Dictionary(uniqueKeysWithValues: plusClips.map { ($0.id, $0) })
        return ids.compactMap { map[$0] }
    }

    private mutating func stopMotionAndWake() {
        sleeping = false
        sleptFromUserIdle = false
        velocityX = 0
        velocityY = 0
    }

    mutating func onLaunch(petID: String, now: TimeInterval, period: BioPeriod = .current()) {
        lastInteraction = now
        lastAnnouncedPeriod = period
        stopMotionAndWake()
        activePlusClipID = nil
        action = .wave
        stateUntil = now + 4.0
        pendingBubble = PetDialogue.pick(for: petID, event: .hello)
    }

    mutating func onPat(petID: String, now: TimeInterval, zone: PetZone = .head, doubleClick: Bool = false) -> PatResult {
        lastInteraction = now
        stopMotionAndWake()
        dizzyUntil = 0

        // Double-click = feed snack for pets with snack clips (大肥鱼), or joyful jump cheer for sprite pets (吉伊/小八)!
        if doubleClick {
            recentPats.removeAll()
            let availableSnacks = Self.snackClips.compactMap { item -> (PlusClip, String)? in
                guard let clip = plusClip(id: item.id) else { return nil }
                return (clip, item.bubble)
            }
            if !availableSnacks.isEmpty {
                let pool = availableSnacks.filter { $0.0.id != activePlusClipID }
                let chosen = (pool.isEmpty ? availableSnacks : pool).randomElement()!
                action = .idle
                activePlusClipID = chosen.0.id
                let dur = min(chosen.0.duration, 12.0)
                stateUntil = now + dur
                manualOverrideUntil = stateUntil
                pendingBubble = chosen.1
                return PatResult(hearts: 4, isFeed: true)
            } else {
                activePlusClipID = nil
                action = .jump
                stateUntil = now + 5.5
                manualOverrideUntil = stateUntil
                pendingBubble = PetDialogue.pick(for: petID, event: .celebrate)
                return PatResult(hearts: 4, isFeed: false)
            }
        }

        recentPats = recentPats.filter { now - $0 < 2.4 }
        recentPats.append(now)
        let isCombo = recentPats.count >= 3
        if isCombo {
            recentPats.removeAll()
            let comboPlus = availablePlus(from: ["狂喜原地跳", "得意炫耀转圈", "放礼花筒"])
            if let chosen = comboPlus.randomElement() {
                action = .idle
                activePlusClipID = chosen.id
                stateUntil = now + min(chosen.duration, 8.0)
            } else {
                activePlusClipID = nil
                action = .celebrate
                stateUntil = now + 5.0
            }
            manualOverrideUntil = stateUntil
            pendingBubble = PetDialogue.pick(for: petID, event: .patCombo)
            return PatResult(hearts: 5, isFeed: false)
        }

        // Zone-specific single click reactions!
        switch zone {
        case .head:
            activePlusClipID = nil
            action = .wave
            stateUntil = now + 4.5
            manualOverrideUntil = stateUntil
            pendingBubble = PetDialogue.pick(for: petID, event: .patHead)
            return PatResult(hearts: 3, isFeed: false)

        case .face:
            let facePlus = availablePlus(from: ["害羞捂脸偷看", "生气鼓腮跺脚", "尴尬抠手指", "打滚-原地"])
            let pool = facePlus.filter { $0.id != activePlusClipID }
            if let chosen = (pool.isEmpty ? facePlus : pool).randomElement() {
                action = .idle
                activePlusClipID = chosen.id
                stateUntil = now + min(chosen.duration, 9.0)
            } else {
                activePlusClipID = nil
                action = .fail
                stateUntil = now + 4.5
            }
            manualOverrideUntil = stateUntil
            pendingBubble = PetDialogue.pick(for: petID, event: .patFace)
            return PatResult(hearts: 2, isFeed: false)

        case .tail:
            let tailPlus = availablePlus(from: ["梳理鲸鱼尾巴", "得意炫耀转圈"])
            if activePlusClipID == nil, let chosen = tailPlus.randomElement() {
                action = .idle
                activePlusClipID = chosen.id
                stateUntil = now + min(chosen.duration, 9.0)
            } else {
                activePlusClipID = nil
                action = .bubbles
                stateUntil = now + 5.0
            }
            manualOverrideUntil = stateUntil
            pendingBubble = PetDialogue.pick(for: petID, event: .patTail)
            return PatResult(hearts: 2, isFeed: false)

        case .body:
            let bodyPlus = availablePlus(from: ["吹泡泡", "衣服标签刺痒", "惊讶下巴掉"])
            if activePlusClipID == nil, let chosen = bodyPlus.randomElement() {
                action = .idle
                activePlusClipID = chosen.id
                stateUntil = now + min(chosen.duration, 8.0)
            } else {
                activePlusClipID = nil
                action = .jump
                stateUntil = now + 4.5
            }
            manualOverrideUntil = stateUntil
            pendingBubble = PetDialogue.pick(for: petID, event: .patBody)
            return PatResult(hearts: 2, isFeed: false)
        }
    }

    mutating func onMusicStateChanged(playing: Bool, appName: String?, petID: String, now: TimeInterval) {
        let shouldGroove = playing && musicReactionEnabled
        if shouldGroove == musicActive { return }
        musicActive = shouldGroove
        musicAppName = shouldGroove ? appName : nil

        if shouldGroove {
            guard !isDragging, now >= dizzyUntil else { return }
            stopMotionAndWake()
            pickMusicClip(now: now, roll: Int.random(in: 0..<1000), petID: petID)
            let src = appName.map { "「\($0)」" } ?? "音乐"
            if petID.lowercased().contains("violin") {
                pendingBubble = "🎻 听到\(src)啦！弗洛洛为你拉一曲小提琴~"
            } else {
                pendingBubble = "♪ 听到\(src)啦！开启蹦迪演奏模式~"
            }
        } else {
            // If currently playing a music groove clip (not user-triggered), gently settle back
            if now >= manualOverrideUntil, !isDragging, now >= dizzyUntil {
                activePlusClipID = nil
                action = .idle
                velocityX = 0
                velocityY = 0
                stateUntil = now + 4.5
                pendingBubble = "音乐停啦，歇口气~"
            }
        }
    }

    mutating func onMacStatusEvent(_ event: MacStatusEvent, petID: String, now: TimeInterval) {
        guard !isDragging, now >= dizzyUntil else { return }
        switch event {
        case .pluggedIn(let pct):
            guard bioClockEnabled else { return }
            stopMotionAndWake()
            if let clip = plusClip(id: "放礼花筒") {
                action = .idle
                activePlusClipID = clip.id
                stateUntil = now + min(clip.duration, 9.0)
            } else {
                activePlusClipID = nil
                action = .eatToken
                stateUntil = now + 8.0
            }
            manualOverrideUntil = stateUntil
            pendingBubble = "插上电源啦 (\(pct)%)！能量满格复活~"

        case .lowBattery(let pct):
            guard bioClockEnabled else { return }
            stopMotionAndWake()
            if let clip = plusClip(id: "冰箱翻吃的") {
                action = .idle
                activePlusClipID = clip.id
                stateUntil = now + min(clip.duration, 10.0)
            } else {
                activePlusClipID = nil
                action = .fail
                stateUntil = now + 7.0
            }
            manualOverrideUntil = stateUntil
            pendingBubble = "电量只剩 \(pct)% 啦，本鱼也快饿扁了…"

        case .highCPU(let pct):
            guard bioClockEnabled else { return }
            stopMotionAndWake()
            if let clip = plusClip(id: "风扇前啊啊叫") {
                action = .idle
                activePlusClipID = clip.id
                stateUntil = now + min(clip.duration, 12.0)
            } else {
                activePlusClipID = nil
                action = .work
                stateUntil = now + 8.0
            }
            manualOverrideUntil = stateUntil
            pendingBubble = "CPU 飙到 \(pct)% 啦！风扇前啊啊啊降温中~"

        case .sedentaryBreak(let mins):
            guard sedentaryReminderEnabled else { return }
            stopMotionAndWake()
            let stretchPool = availablePlus(from: ["打太极拳", "压腿拉伸", "瑜伽树式", "开合跳"])
            if let chosen = stretchPool.randomElement() {
                action = .idle
                activePlusClipID = chosen.id
                stateUntil = now + min(chosen.duration, 14.0)
            } else {
                activePlusClipID = nil
                action = .stretch
                stateUntil = now + 10.0
            }
            manualOverrideUntil = stateUntil
            pendingBubble = "已经连续专注 \(mins) 分钟啦，起来喝口水伸个懒腰吧~"
        }
    }

    mutating func onDocked(ownerName: String, now: TimeInterval) {
        lastInteraction = now
        isDocked = true
        sleeping = false
        sleptFromUserIdle = false
        velocityY = 0
        pendingBubble = "趴到「\(ownerName)」顶栏上陪你啦~"
    }

    mutating func onUndocked(manual: Bool, now: TimeInterval) {
        isDocked = false
        if manual {
            lastInteraction = now
            pendingBubble = "跳回桌面啦~"
        }
    }

    mutating func onEdgePeek(_ edge: ScreenEdge, now: TimeInterval) {
        lastInteraction = now
        stopMotionAndWake()
        isDocked = false
        dockedEdge = edge
        if let clip = plusClip(id: "害羞捂脸偷看") {
            action = .idle
            activePlusClipID = clip.id
            stateUntil = now + min(clip.duration, 10.0)
        } else {
            activePlusClipID = nil
            action = .idle
            stateUntil = now + 8.0
        }
        manualOverrideUntil = stateUntil
        pendingBubble = "我躲在屏幕边边偷看你哦~"
    }

    mutating func onEdgePopOut(now: TimeInterval) {
        lastInteraction = now
        stopMotionAndWake()
        dockedEdge = nil
        if let clip = plusClip(id: "得意炫耀转圈") {
            action = .idle
            activePlusClipID = clip.id
            stateUntil = now + min(clip.duration, 5.5)
        } else {
            activePlusClipID = nil
            action = .wave
            stateUntil = now + 4.0
        }
        manualOverrideUntil = stateUntil
        pendingBubble = "被你发现啦！出来陪你玩~"
    }

    mutating func setTeaserActive(_ active: Bool, now: TimeInterval) {
        guard teaserActive != active else { return }
        teaserActive = active
        lastInteraction = now
        sleeping = false
        teaserCatchEnabledAt = now + 1.2
        teaserArmed = false
        velocityX = 0
        velocityY = 0
        if active {
            activePlusClipID = nil
            action = .idle
            pendingBubble = "🐟 发现小鱼干！满屏都能追着跑啦~"
        } else {
            activePlusClipID = nil
            action = .idle
            stateUntil = now + 3.5
            pendingBubble = "玩累啦，休息一下~"
        }
    }

    // Full 2D chasing! Moves left/right/up/down/diagonally toward the fish toy.
    // Returns true on the exact tick she catches it (and automatically ends teaser mode)!
    mutating func stepTeaser(dxToCursor: CGFloat, dyToCursor: CGFloat, now: TimeInterval) -> Bool {
        guard teaserActive, !isDragging, now >= dizzyUntil else {
            velocityX = 0; velocityY = 0
            return false
        }
        lastInteraction = now
        sleeping = false

        let distance = hypot(dxToCursor, dyToCursor)
        if distance > 110 || now >= teaserCatchEnabledAt {
            teaserArmed = true
        }
        if teaserArmed && distance <= 78 {
            // Caught the fish snack -> eat & celebrate, and automatically end teaser mode!
            teaserActive = false
            velocityX = 0
            velocityY = 0
            let winClips = availablePlus(from: ["狂喜原地跳", "得意炫耀转圈"])
            if let clip = winClips.randomElement() {
                action = .idle
                activePlusClipID = clip.id
                stateUntil = now + min(clip.duration, 6.0)
            } else {
                activePlusClipID = nil
                action = .eatToken
                stateUntil = now + 5.5
            }
            manualOverrideUntil = stateUntil
            let lines = [
                "抓到小鱼干啦！咔嚓咔嚓真香~",
                "哼哼，上天入地都能抓到！吃掉啦~",
                "到手啦！今天加餐小鱼干，任务完成~",
            ]
            pendingBubble = lines.randomElement()
            return true
        }

        guard distance > 42 else {
            activePlusClipID = nil
            action = .idle
            velocityX = 0
            velocityY = 0
            return false
        }

        let speed: CGFloat = 165.0
        let ux = dxToCursor / distance
        let uy = dyToCursor / distance
        velocityX = ux * speed
        velocityY = uy * speed

        if abs(dxToCursor) > 14 {
            facingLeft = (dxToCursor < 0)
        }

        // Hysteresis between upward jump ("开合跳"), downhill glide ("滑雪"), and 2D walking ("走路")!
        let currentlyJumpingUp = (activePlusClipID == "开合跳") || (!hasRealWalk && action == .jump)
        let currentlySkiingDown = (activePlusClipID == "滑雪")

        let steepUp = currentlyJumpingUp
            ? (dyToCursor > 18 && abs(dxToCursor) < dyToCursor * 0.78)
            : (dyToCursor > 36 && abs(dxToCursor) < dyToCursor * 0.52)

        let steepDown = currentlySkiingDown
            ? (dyToCursor < -18 && abs(dxToCursor) < (-dyToCursor) * 0.85)
            : (dyToCursor < -36 && abs(dxToCursor) < (-dyToCursor) * 0.58)

        if steepUp {
            if let jumpClip = plusClip(id: "开合跳") {
                action = .idle
                activePlusClipID = jumpClip.id
            } else {
                activePlusClipID = nil
                action = .jump
            }
        } else if steepDown {
            if let skiClip = plusClip(id: "滑雪") {
                action = .idle
                activePlusClipID = skiClip.id
            } else if hasRealWalk {
                activePlusClipID = nil
                action = facingLeft ? .walkLeft : .walkRight
            } else {
                activePlusClipID = nil
                action = .jump
            }
        } else if hasRealWalk {
            activePlusClipID = nil
            action = facingLeft ? .walkLeft : .walkRight
        } else {
            activePlusClipID = nil
            action = .jump
        }
        return false
    }

    mutating func onWeatherUpdated(_ snapshot: WeatherSnapshot, isNight: Bool, announce: Bool, now: TimeInterval) {
        let changed = (currentWeather?.kind != snapshot.kind || currentWeather?.city != snapshot.city)
        currentWeather = snapshot
        guard weatherReactionEnabled, (announce || changed), !isDragging, now >= dizzyUntil, !musicActive, !teaserActive else {
            return
        }
        let ids = snapshot.kind.plusClipIDs(isNight: isNight)
        let pool = availablePlus(from: ids)
        if let chosen = pool.randomElement() {
            stopMotionAndWake()
            action = .idle
            activePlusClipID = chosen.id
            stateUntil = now + min(chosen.duration, 12.0)
            manualOverrideUntil = stateUntil
        }
        pendingBubble = snapshot.bubbleText(isNight: isNight)
    }

    mutating func onFileDropped(_ item: DroppedItemInfo, petID: String, now: TimeInterval) {
        lastInteraction = now
        stopMotionAndWake()
        dizzyUntil = 0

        let name = item.displayName
        let candidateIDs: [String]
        let fallbackAction: PetAction
        let bubbleText: String

        switch item.kind {
        case .code:
            candidateIDs = ["换装侦探服思考", "工作加班"]
            fallbackAction = .work
            bubbleText = "侦探大肥鱼来审审「\(name)」的代码~"
        case .image:
            candidateIDs = ["侧身举相机拍别人", "水彩作画"]
            fallbackAction = .celebrate
            bubbleText = "咔嚓！把「\(name)」画进大肥鱼画册啦~"
        case .media:
            candidateIDs = ["举荧光棒应援", "蹦迪-戴墨镜"]
            fallbackAction = .jump
            bubbleText = "哇，「\(name)」看起来超带感！举荧光棒打 call~"
        case .bigOrDoc:
            candidateIDs = ["惊讶下巴掉", "拆礼物"]
            fallbackAction = .eatToken
            bubbleText = "「\(name)」(\(item.formattedSize)) 好大一份大餐！炫完啦（原文件完好无损~）"
        case .other:
            candidateIDs = ["拆礼物", "吹泡泡"]
            fallbackAction = .eatToken
            bubbleText = "收到「\(name)」啦！拆开看看是啥好东西~"
        }

        let pool = availablePlus(from: candidateIDs)
        if let chosen = pool.randomElement() {
            action = .idle
            activePlusClipID = chosen.id
            stateUntil = now + min(chosen.duration, 11.0)
        } else {
            activePlusClipID = nil
            action = fallbackAction
            stateUntil = now + 7.5
        }
        manualOverrideUntil = stateUntil
        pendingBubble = bubbleText
    }

    mutating func onChime(_ event: ChimeEvent, petID: String, now: TimeInterval) {
        // Stay polite while user is dragging, dizzy, chasing teaser, or away (sleeping)
        guard !isDragging, now >= dizzyUntil, !teaserActive, !sleeping else { return }
        velocityX = 0
        velocityY = 0
        let preferredID = event.isOnTheHour ? "摇铃铛报喜" : (event.hour % 2 == 0 ? "摇铃铛报喜" : "敲木鱼祈福")
        if let clip = plusClip(id: preferredID) ?? plusClip(id: "摇铃铛报喜") {
            action = .idle
            activePlusClipID = clip.id
            stateUntil = now + min(clip.duration, 8.5)
        } else {
            activePlusClipID = nil
            action = event.isOnTheHour ? .celebrate : .wave
            stateUntil = now + 6.0
        }
        manualOverrideUntil = stateUntil
        pendingBubble = event.bubbleText
    }

    mutating func onDragStart(now: TimeInterval) {
        lastInteraction = now
        stopMotionAndWake()
        isDocked = false
        dockedEdge = nil
        activePlusClipID = nil
        isDragging = true
        dragSmoothVX = 0
        dragAction = .idle
        lastHorizMoveTime = now
        action = .idle
    }

    mutating func onDragVelocity(dx: CGFloat, dy: CGFloat, now: TimeInterval) {
        guard isDragging else { return }
        dragSmoothVX = dragSmoothVX * 0.45 + dx * 0.55
        if dragSmoothVX > 1.2 {
            dragAction = hasRealWalk ? .walkRight : .idle
            facingLeft = false
            lastHorizMoveTime = now
        } else if dragSmoothVX < -1.2 {
            dragAction = hasRealWalk ? .walkLeft : .idle
            facingLeft = true
            lastHorizMoveTime = now
        } else if now - lastHorizMoveTime > 0.22 {
            dragAction = .idle
        }
    }

    mutating func onDizzy(petID: String, now: TimeInterval) {
        lastInteraction = now
        activePlusClipID = nil
        dizzyUntil = now + 3.2
        pendingBubble = PetDialogue.pick(for: petID, event: .dizzy)
    }

    mutating func onDragEnd(now: TimeInterval, petID: String = "") {
        lastInteraction = now
        isDragging = false
        velocityX = 0
        velocityY = 0
        dragSmoothVX = 0
        activePlusClipID = nil
        if now < dizzyUntil {
            action = .fail
            dizzyUntil = max(dizzyUntil, now + 3.0)
            stateUntil = dizzyUntil
        } else if musicActive && musicReactionEnabled {
            pickMusicClip(now: now, roll: Int.random(in: 0..<1000), petID: petID)
        } else {
            action = .idle
            stateUntil = now + 4.5
        }
    }

    mutating func triggerManual(_ target: PetAction, petID: String, now: TimeInterval) {
        lastInteraction = now
        sleeping = (target == .yawn || target == .wait)
        sleptFromUserIdle = false
        dizzyUntil = 0
        velocityX = 0
        velocityY = 0
        activePlusClipID = nil
        action = target
        stateUntil = now + 10.0
        manualOverrideUntil = stateUntil

        switch target {
        case .thinking, .review: pendingBubble = PetDialogue.pick(for: petID, event: .thinking)
        case .work: pendingBubble = PetDialogue.pick(for: petID, event: .work)
        case .eatToken: pendingBubble = PetDialogue.pick(for: petID, event: .eat)
        case .celebrate: pendingBubble = PetDialogue.pick(for: petID, event: .celebrate)
        case .wave, .jump: pendingBubble = PetDialogue.pick(for: petID, event: .patHead)
        case .yawn, .wait: pendingBubble = PetDialogue.pick(for: petID, event: .sleep)
        case .stretch, .bubbles: pendingBubble = PetDialogue.pick(for: petID, event: .playful)
        case .fail: pendingBubble = PetDialogue.pick(for: petID, event: .patFace)
        default: break
        }
    }

    mutating func triggerPlusClip(_ clip: PlusClip, now: TimeInterval, customBubble: String? = nil) {
        lastInteraction = now
        stopMotionAndWake()
        dizzyUntil = 0
        action = .idle
        activePlusClipID = clip.id
        stateUntil = now + clip.duration
        manualOverrideUntil = stateUntil
        pendingBubble = customBubble ?? "正在「\(clip.id)」~"
    }

    mutating func hitWall(leftEdge: Bool, now: TimeInterval) {
        guard !isDragging, hasRealWalk else { return }
        if leftEdge && velocityX < 0 {
            velocityX = abs(velocityX)
            facingLeft = false
            if activePlusClipID == nil { action = .walkRight }
            stateUntil = max(stateUntil, now + 2.4)
        } else if !leftEdge && velocityX > 0 {
            velocityX = -abs(velocityX)
            facingLeft = true
            if activePlusClipID == nil { action = .walkLeft }
            stateUntil = max(stateUntil, now + 2.4)
        }
    }

    mutating func hitVerticalWall(topEdge: Bool, now: TimeInterval) {
        guard !isDragging, hasRealWalk else { return }
        if topEdge && velocityY > 0 {
            velocityY = -abs(velocityY)
            if activePlusClipID == "开合跳" {
                if let ski = plusClip(id: "滑雪") {
                    activePlusClipID = ski.id
                    action = .idle
                } else {
                    activePlusClipID = nil
                    action = facingLeft ? .walkLeft : .walkRight
                }
            }
            stateUntil = max(stateUntil, now + 2.2)
        } else if !topEdge && velocityY < 0 {
            velocityY = abs(velocityY)
            if activePlusClipID == "滑雪" {
                if let jump = plusClip(id: "开合跳") {
                    activePlusClipID = jump.id
                    action = .idle
                } else {
                    activePlusClipID = nil
                    action = facingLeft ? .walkLeft : .walkRight
                }
            }
            stateUntil = max(stateUntil, now + 2.2)
        }
    }

    mutating func tick(
        now: TimeInterval,
        petID: String,
        period: BioPeriod = .current(),
        userIdleSeconds: TimeInterval = 0,
        seed: Int? = nil
    ) -> BrainTick {
        let dizzy = now < dizzyUntil
        if isDragging {
            if !dizzy && (dragAction == .walkLeft || dragAction == .walkRight) && now - lastHorizMoveTime > 0.22 {
                dragAction = .idle
            }
            let current = dizzy ? PetAction.fail : dragAction
            action = current
            let msg = pendingBubble; pendingBubble = nil
            return BrainTick(action: current, plusClipID: nil, velocityX: 0, velocityY: 0,
                             facingLeft: facingLeft, isDizzy: dizzy, isSleeping: false, isGrooving: false, bubble: msg)
        }

        if dizzy {
            let msg = pendingBubble; pendingBubble = nil
            return BrainTick(action: .fail, plusClipID: nil, velocityX: 0, velocityY: 0,
                             facingLeft: false, isDizzy: true, isSleeping: false, isGrooving: false, bubble: msg)
        }

        // Gentle biological-clock transition greeting when entering a new meal/morning/late-night period
        if bioClockEnabled && lastAnnouncedPeriod != period {
            let prev = lastAnnouncedPeriod
            lastAnnouncedPeriod = period
            if prev != nil, pendingBubble == nil, !musicActive, let greet = period.transitionBubble {
                pendingBubble = greet
            }
        }

        let groovingNow = musicActive && musicReactionEnabled && now >= manualOverrideUntil && !teaserActive

        if teaserActive {
            // Only move while playing a real chase animation (walkLeft/walkRight, upward jump "开合跳", or downhill "滑雪")!
            let isWalking = hasRealWalk && (action == .walkLeft || action == .walkRight) && activePlusClipID == nil
            let isVerticalMove = (activePlusClipID == "开合跳" || activePlusClipID == "滑雪") || (action == .jump && activePlusClipID == nil)
            let canMove = isWalking || isVerticalMove
            let msg = pendingBubble; pendingBubble = nil
            return BrainTick(action: action, plusClipID: activePlusClipID,
                             velocityX: canMove ? velocityX : 0,
                             velocityY: canMove ? velocityY : 0,
                             facingLeft: facingLeft, isDizzy: false, isSleeping: false, isGrooving: false, bubble: msg)
        }

        if groovingNow {
            sleeping = false
            sleptFromUserIdle = false
            velocityX = 0
            velocityY = 0
            if now >= stateUntil {
                pickMusicClip(now: now, roll: seed ?? Int.random(in: 0..<1000), petID: petID)
            }
        } else if sleeping && sleptFromUserIdle && userIdleSeconds < 5 && period != .lateNight {
            // User returned to the Mac -> wake up happily with a stretch!
            sleeping = false
            sleptFromUserIdle = false
            lastInteraction = now
            activePlusClipID = nil
            action = .stretch
            velocityX = 0
            velocityY = 0
            stateUntil = now + 8.0
            pendingBubble = "你回来啦！伸个懒腰继续陪你~"
        } else if !sleeping && !musicActive && (
            userIdleSeconds >= 600 ||
            (period == .lateNight && (userIdleSeconds >= 300 || now - lastInteraction >= 600))
        ) {
            sleeping = true
            sleptFromUserIdle = (userIdleSeconds >= 600)
            velocityX = 0
            velocityY = 0
            if bioClockEnabled, period == .lateNight || period == .afternoon,
               let doze = plusClip(id: "沙发打瞌睡") {
                action = .idle
                activePlusClipID = doze.id
                stateUntil = now + 24
            } else {
                activePlusClipID = nil
                action = .yawn
                stateUntil = now + 25
            }
            pendingBubble = PetDialogue.pick(for: petID, event: .sleep)
        } else if now >= stateUntil {
            chooseNext(now: now, petID: petID, period: period, roll: seed ?? Int.random(in: 0..<100))
        }

        // Strict guarantee: NEVER slide unless playing a real locomotion animation (走路 / 开合跳 / 滑雪)!
        let isWalking = hasRealWalk && (action == .walkLeft || action == .walkRight) && activePlusClipID == nil
        let isVerticalRoam = hasRealWalk && (activePlusClipID == "开合跳" || activePlusClipID == "滑雪") && mode == .wander && now >= manualOverrideUntil
        let canRoam = (dockedEdge == nil) && (isWalking || isVerticalRoam)
        let safeVX = canRoam ? velocityX : 0
        let safeVY = canRoam ? velocityY : 0
        let msg = pendingBubble
        pendingBubble = nil
        return BrainTick(action: action, plusClipID: activePlusClipID, velocityX: safeVX, velocityY: safeVY,
                         facingLeft: facingLeft, isDizzy: false, isSleeping: sleeping,
                         isGrooving: groovingNow, bubble: msg)
    }

    private mutating func pickMusicClip(now: TimeInterval, roll: Int, petID: String = "") {
        velocityX = 0
        velocityY = 0
        let clips = availablePlus(from: Self.musicClipIDs)
        if !clips.isEmpty {
            var idx = abs(roll) % clips.count
            if clips[idx].id == lastIdleKey {
                idx = (idx + 1) % clips.count
            }
            let chosen = clips[idx]
            lastIdleKey = chosen.id
            action = .idle
            activePlusClipID = chosen.id
            stateUntil = now + min(chosen.duration, 18.0)
        } else {
            activePlusClipID = nil
            if petID.lowercased().contains("violin") {
                action = .review // Row 8: Phrolova playing violin!
            } else {
                action = (roll % 2 == 0) ? .jump : .wave
            }
            stateUntil = now + 6.0
        }
    }

    private mutating func pickVariedIdle(now: TimeInterval, period: BioPeriod, roll: Int) {
        velocityX = 0
        velocityY = 0
        let playablePlus = plusClips.filter { $0.id != "走路" }

        // Weather sprinkle: ~22% chance to perform a clip matching real local weather outside!
        if weatherReactionEnabled, let weather = currentWeather, (roll % 100) < 22 {
            let isNight = (period == .nightRelax || period == .lateNight)
            let weatherPool = availablePlus(from: weather.kind.plusClipIDs(isNight: isNight))
            if !weatherPool.isEmpty {
                var idx = abs(roll * 3 + Int(now)) % weatherPool.count
                if weatherPool[idx].id == lastIdleKey {
                    idx = (idx + 1) % weatherPool.count
                }
                let chosen = weatherPool[idx]
                lastIdleKey = chosen.id
                action = .idle
                activePlusClipID = chosen.id
                stateUntil = now + min(chosen.duration, mode == .wander ? 11.0 : chosen.duration)
                return
            }
        }

        // Biological clock mode: 70% curated for current time-of-day, 30% surprise from all 183 actions!
        if bioClockEnabled && (roll % 100) < 70 {
            let periodPlus = availablePlus(from: period.plusClipIDs)
            if !periodPlus.isEmpty && (roll % 10) < 7 {
                var idx = abs(roll * 5 + Int(now)) % periodPlus.count
                if periodPlus[idx].id == lastIdleKey {
                    idx = (idx + 1) % periodPlus.count
                }
                let chosen = periodPlus[idx]
                lastIdleKey = chosen.id
                action = .idle
                activePlusClipID = chosen.id
                stateUntil = now + min(chosen.duration, mode == .wander ? 11.0 : chosen.duration)
                return
            }
            let corePool = period.coreActions
            if !corePool.isEmpty {
                activePlusClipID = nil
                var idx = abs(roll) % corePool.count
                if corePool[idx].0.rawValue == lastIdleKey {
                    idx = (idx + 1) % corePool.count
                }
                let chosen = corePool[idx]
                lastIdleKey = chosen.0.rawValue
                action = chosen.0
                stateUntil = now + min(chosen.1, mode == .wander ? 9.0 : chosen.1)
                return
            }
        }

        // Full 183-action library variety
        if !playablePlus.isEmpty && (roll % 100) < 55 {
            var idx = abs(roll * 7 + Int(now)) % playablePlus.count
            if playablePlus[idx].id == lastIdleKey {
                idx = (idx + 1) % playablePlus.count
            }
            let chosen = playablePlus[idx]
            lastIdleKey = chosen.id
            action = .idle
            activePlusClipID = chosen.id
            stateUntil = now + min(chosen.duration, mode == .wander ? 11.0 : chosen.duration)
            return
        }

        activePlusClipID = nil
        let pool: [(PetAction, TimeInterval)] = [
            (.idle,      8.5),
            (.thinking,  10.0),
            (.work,      10.0),
            (.eatToken,  10.0),
            (.bubbles,   10.0),
            (.stretch,   10.0),
            (.review,    10.0),
            (.celebrate, 10.0),
            (.yawn,      10.0),
            (.wait,      10.0),
        ]
        var idx = abs(roll) % pool.count
        if pool[idx].0.rawValue == lastIdleKey {
            idx = (idx + 1) % pool.count
        }
        let chosen = pool[idx]
        lastIdleKey = chosen.0.rawValue
        action = chosen.0
        stateUntil = now + chosen.1
    }

    private mutating func chooseNext(now: TimeInterval, petID: String, period: BioPeriod, roll: Int) {
        if sleeping {
            velocityX = 0
            velocityY = 0
            if bioClockEnabled, period == .lateNight || period == .afternoon,
               let doze = plusClip(id: "沙发打瞌睡") {
                action = .idle
                activePlusClipID = doze.id
                stateUntil = now + 22
            } else {
                activePlusClipID = nil
                action = .yawn
                stateUntil = now + 20
            }
            return
        }

        // While tucked at screen edge, stay put and alternate cute peeking / idle!
        if dockedEdge != nil {
            velocityX = 0
            velocityY = 0
            if (roll % 100) < 38, let peekClip = plusClip(id: "害羞捂脸偷看") {
                action = .idle
                activePlusClipID = peekClip.id
                stateUntil = now + min(peekClip.duration, 10.0)
            } else {
                activePlusClipID = nil
                action = (roll % 3 == 0) ? .thinking : .idle
                stateUntil = now + 9.0
            }
            return
        }

        // Lively wandering: horizontal patrol when docked on a window top bar, or full 2D roaming on desktop!
        let roamBand = (bioClockEnabled && period == .lateNight) ? 28 : 52
        let mustRoam = (mode == .wander && hasRealWalk && idleStreak >= 2)
        if mode == .wander && hasRealWalk && ((roll >= 0 && roll < roamBand) || mustRoam) {
            idleStreak = 0
            let dur = Double(4.0 + Double(abs(roll) % 5) * 0.85)
            if isDocked {
                // Strictly horizontal patrol along the docked window title bar!
                activePlusClipID = nil
                let goRight = (roll % 2 == 0)
                action = goRight ? .walkRight : .walkLeft
                facingLeft = !goRight
                velocityX = goRight ? 76 : -76
                velocityY = 0
                stateUntil = now + dur
                return
            }

            let sub = abs(roll) % 52
            // Vertical diagonal slopes for strolling: -48, -24, 0, +24, +48 px/s
            let diagVYs: [CGFloat] = [-48, -24, 0, 24, 48]
            let diagVY = diagVYs[abs(roll * 3 + Int(now)) % diagVYs.count]

            if sub < 18 {
                // Stroll right / diagonal-right
                activePlusClipID = nil
                action = .walkRight
                facingLeft = false
                velocityX = 88
                velocityY = diagVY
                stateUntil = now + dur
                return
            } else if sub < 36 {
                // Stroll left / diagonal-left
                activePlusClipID = nil
                action = .walkLeft
                facingLeft = true
                velocityX = -88
                velocityY = diagVY
                stateUntil = now + dur
                return
            } else if sub < 44, let jumpClip = plusClip(id: "开合跳") {
                // Playful hop upward!
                action = .idle
                activePlusClipID = jumpClip.id
                facingLeft = (roll % 2 != 0)
                velocityX = facingLeft ? -26 : 26
                velocityY = 78
                stateUntil = now + min(dur, 5.0)
                return
            } else if let skiClip = plusClip(id: "滑雪") {
                // Playful ski glide downward!
                action = .idle
                activePlusClipID = skiClip.id
                facingLeft = (roll % 2 != 0)
                velocityX = facingLeft ? -40 : 40
                velocityY = -82
                stateUntil = now + min(dur, 5.0)
                return
            } else {
                activePlusClipID = nil
                let goRight = (roll % 2 == 0)
                action = goRight ? .walkRight : .walkLeft
                facingLeft = !goRight
                velocityX = goRight ? 88 : -88
                velocityY = diagVY
                stateUntil = now + dur
                return
            }
        }
        idleStreak += 1
        pickVariedIdle(now: now, period: period, roll: roll)
    }
}
