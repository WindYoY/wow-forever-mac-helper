import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Vision

// MARK: - User Configuration (stored locally in config.json, gitignored)

struct UserConfig: Codable {
    var ruleset: String       // "PvP" | "普通" | "角色扮演" | "角色扮演PvP"
    var faction: String       // "部落" | "联盟"
    var raceIndex: Int        // 1..5 top-to-bottom on the faction banner
    var gender: String        // "男" | "女"
    var classIndex: Int       // 1..9 left-to-right on the bottom class bar
    var firstName: String
    var lastName: String
    var retryInterval: Double
}

func configFileURL() -> URL {
    let exeURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
    return exeURL.deletingLastPathComponent().appendingPathComponent("config.json")
}

func loadUserConfig() -> UserConfig? {
    guard let data = try? Data(contentsOf: configFileURL()) else { return nil }
    return try? JSONDecoder().decode(UserConfig.self, from: data)
}

func saveUserConfig(_ cfg: UserConfig) {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? enc.encode(cfg) {
        try? data.write(to: configFileURL())
        print("💾 配置已保存到本地 config.json（已加入 .gitignore，不会上传）。")
    }
}

// MARK: - Terminal Stop Controller

final class StopController: @unchecked Sendable {
    private let lock = NSLock()
    private var _stopped = false

    var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _stopped
    }

    func stop() {
        lock.lock()
        _stopped = true
        lock.unlock()
    }

    func startListeningTerminal() {
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            if readLine() != nil {
                self?.stop()
            } else {
                self?.stop()
            }
        }
    }
}

let stopController = StopController()

// MARK: - Window Detection

struct WoWWindow {
    let pid: pid_t
    let bounds: CGRect
    let ownerName: String
}

func findWoWWindow() -> WoWWindow? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
        return nil
    }
    var best: WoWWindow? = nil
    var bestArea: CGFloat = 0

    for info in list {
        let layer = (info[kCGWindowLayer as String] as? Int) ?? -1
        guard layer == 0 else { continue }

        let owner = (info[kCGWindowOwnerName as String] as? String) ?? ""
        let title = (info[kCGWindowName as String] as? String) ?? ""
        let ownerLower = owner.lowercased()
        let titleLower = title.lowercased()

        let matched = ownerLower.contains("warcraft")
            || ownerLower.contains("wow")
            || ownerLower.contains("魔兽")
            || titleLower.contains("warcraft")
            || titleLower.contains("魔兽")

        guard matched,
              let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: boundsDict),
              rect.width > 400, rect.height > 300 else {
            continue
        }

        let area = rect.width * rect.height
        if area > bestArea {
            bestArea = area
            best = WoWWindow(pid: pid, bounds: rect, ownerName: owner)
        }
    }
    return best
}

func pointInWindow(_ bounds: CGRect, rx: Double, ry: Double) -> CGPoint {
    CGPoint(
        x: bounds.origin.x + bounds.size.width * rx,
        y: bounds.origin.y + bounds.size.height * ry
    )
}

func ensureWoWFocused(pid: pid_t) {
    if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid {
        NSRunningApplication(processIdentifier: pid)?.activate()
        usleep(300_000)
    }
}

// MARK: - Screen Capture & Apple Vision OCR

let tempScreenshotPath = "/tmp/wow_helper_state.png"

struct OCRItem {
    let text: String
    let center: CGPoint
    let rx: Double
    let ry: Double
}

func captureAndReadOCR(bounds: CGRect) -> [OCRItem] {
    let capX = max(0, Int(bounds.origin.x.rounded()))
    let capY = max(0, Int(bounds.origin.y.rounded()))
    let capRight = Int((bounds.origin.x + bounds.size.width).rounded())
    let capBottom = Int((bounds.origin.y + bounds.size.height).rounded())
    let capW = max(1, capRight - capX)
    let capH = max(1, capBottom - capY)

    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    proc.arguments = ["-x", "-R", "\(capX),\(capY),\(capW),\(capH)", tempScreenshotPath]
    proc.standardOutput = Pipe()
    proc.standardError = Pipe()

    do {
        try proc.run()
        proc.waitUntilExit()
    } catch {
        return []
    }
    guard proc.terminationStatus == 0 else { return [] }

    let imgURL = URL(fileURLWithPath: tempScreenshotPath)
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "en-US"]
    request.usesLanguageCorrection = false

    let handler = VNImageRequestHandler(url: imgURL, options: [:])
    do {
        try handler.perform([request])
    } catch {
        return []
    }

    let results = request.results ?? []
    return results.compactMap { obs in
        guard let cand = obs.topCandidates(1).first else { return nil }
        let box = obs.boundingBox
        let sx = Double(capX) + Double(box.midX) * Double(capW)
        let sy = Double(capY) + (1.0 - Double(box.midY)) * Double(capH)
        let rx = (sx - Double(bounds.origin.x)) / max(1.0, Double(bounds.size.width))
        let ry = (sy - Double(bounds.origin.y)) / max(1.0, Double(bounds.size.height))
        return OCRItem(text: cand.string, center: CGPoint(x: sx, y: sy), rx: rx, ry: ry)
    }
}

func findButtonPoint(
    in items: [OCRItem],
    matching keyword: String,
    exact: Bool = false,
    rxRange: ClosedRange<Double>,
    ryRange: ClosedRange<Double>,
    fallback: CGPoint
) -> CGPoint {
    for item in items {
        guard rxRange.contains(item.rx), ryRange.contains(item.ry) else { continue }
        let clean = item.text.replacingOccurrences(of: " ", with: "")
        if exact ? (clean == keyword) : clean.contains(keyword) {
            return item.center
        }
    }
    return fallback
}

func playSound(name: String, times: Int = 1) {
    let path = "/System/Library/Sounds/\(name).aiff"
    for _ in 0..<times {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        p.arguments = [path]
        try? p.run()
        p.waitUntilExit()
    }
}

// MARK: - Relative Coordinate Maps (16:9 Window Layout)

func rulesetRelativePoint(for ruleset: String) -> (Double, Double) {
    switch ruleset {
    case "普通": return (0.280, 0.520)
    case "PvP": return (0.425, 0.520)
    case "角色扮演": return (0.570, 0.520)
    case "角色扮演PvP": return (0.715, 0.520)
    default: return (0.425, 0.520)
    }
}

func raceRelativePoint(faction: String, raceIndex: Int) -> (Double, Double) {
    let rx = (faction == "联盟") ? 0.048 : 0.145
    let ys = [0.165, 0.252, 0.340, 0.428, 0.515]
    let idx = max(0, min(ys.count - 1, raceIndex - 1))
    return (rx, ys[idx])
}

func genderRelativePoint(gender: String) -> (Double, Double) {
    return (gender == "男") ? (0.478, 0.068) : (0.520, 0.068)
}

func classRelativePoint(classIndex: Int) -> (Double, Double) {
    // 9 class icons horizontally centered along bottom bar (rx ~0.300 to ~0.700)
    let xs = [0.300, 0.350, 0.400, 0.450, 0.500, 0.550, 0.600, 0.650, 0.700]
    let idx = max(0, min(xs.count - 1, classIndex - 1))
    return (xs[idx], 0.920)
}

// MARK: - Screen State Recognition

enum ScreenState: CustomStringConvertible {
    case rateLimited
    case nameUnavailable
    case disconnectedPopup(hasHelpButton: Bool)
    case loading
    case reconnect
    case ruleset
    case charList(hasCharacter: Bool)
    case raceClass
    case popupImbalance
    case customize(hasFirstName: Bool, hasLastName: Bool)
    case unknown

    var description: String {
        switch self {
        case .rateLimited: return "官方频控限制提示"
        case .nameUnavailable: return "角色名不可用提示"
        case .disconnectedPopup(let hasHelp): return hasHelp ? "断线双按钮弹窗(帮助/确定)" : "断线单按钮弹窗(确定)"
        case .loading: return "正在连接/加载中"
        case .reconnect: return "断线重连页"
        case .ruleset: return "规则集选择页"
        case .charList(let hasChar): return hasChar ? "角色列表页（已有角色）" : "角色列表页（空）"
        case .raceClass: return "选种族/性别/职业页"
        case .popupImbalance: return "阵营人口不平衡弹窗"
        case .customize(let f, let l): return "自定外观页(左名:\(f ? "有" : "无"), 右名:\(l ? "有" : "无"))"
        case .unknown: return "未知/切换过渡页"
        }
    }
}

func containsAnyChar(of word: String, in text: String) -> Bool {
    guard !word.isEmpty else { return true }
    if text.contains(word) { return true }
    for ch in word {
        if text.contains(ch) { return true }
    }
    return false
}

func hasNameParts(in joined: String, cfg: UserConfig) -> (Bool, Bool) {
    let hasFirst = containsAnyChar(of: cfg.firstName, in: joined)
    let hasLast = cfg.lastName.isEmpty ? true : containsAnyChar(of: cfg.lastName, in: joined)
    return (hasFirst, hasLast)
}

func detectScreenState(from items: [OCRItem], cfg: UserConfig) -> ScreenState {
    let joined = items.map { $0.text }.joined(separator: " ")
    let upper = joined.uppercased()

    // 1. Disconnected modal popup (WOW51900319 / WOW51900328 / etc.)
    if joined.contains("从服务器断开")
        || joined.contains("服务器断开")
        || joined.contains("已断开")
        || joined.contains("断开连接")
        || joined.contains("断开与服务器")
        || upper.contains("WOW519")
        || upper.contains("BLZ519") {
        let hasHelp = joined.contains("帮助")
        return .disconnectedPopup(hasHelpButton: hasHelp)
    }

    // 2. Loading overlay
    if joined.contains("正在登录") || joined.contains("正在连接") || joined.contains("正在获取") {
        return .loading
    }

    // 3. Official rate-limit popup
    if joined.contains("暂时受到限制") || joined.contains("此类角色的创建") {
        let isAnnouncementPage = joined.contains("系统公告")
            || joined.contains("统公告")
            || joined.contains("典藏年卡")
            || joined.contains("阵营强制平衡")
            || joined.contains("重新连接")
            || joined.contains("进入魔兽世界")
            || joined.contains("登出")
        if !isAnnouncementPage {
            return .rateLimited
        }
    }

    // 4. Reconnect screen
    if joined.contains("重新连接") {
        return .reconnect
    }

    // 5. Ruleset selection screen
    if joined.contains("选择你的游戏规则集") || joined.contains("游戏规则集") || (joined.contains("角色扮演") && joined.contains("取消")) {
        return .ruleset
    }

    // 6. Character list screen
    if joined.contains("进入魔兽世界") || joined.contains("账号角色列表") || joined.contains("创建角色") {
        let hasChar = (!cfg.firstName.isEmpty && joined.contains(cfg.firstName))
            || (!cfg.lastName.isEmpty && joined.contains(cfg.lastName))
            || joined.contains("1级")
            || joined.contains("等级")
        return .charList(hasCharacter: hasChar)
    }

    // 7. Race & class selection screen
    if joined.contains("自定外观") || (joined.contains("联盟") && joined.contains("部落") && joined.contains("战士")) {
        return .raceClass
    }

    // 8. Name unavailable popup
    if joined.contains("名称不可用") || joined.contains("已被使用") || joined.contains("名字已被") {
        return .nameUnavailable
    }

    // 9. Imbalance popup on customization screen
    if joined.contains("人口不平衡") || joined.contains("无法在此规则集") {
        return .popupImbalance
    }

    // 10. Customization / Name entry screen
    if joined.contains("肤色") || joined.contains("脸型") || joined.contains("发型") || joined.contains("完成") || joined.contains("姓名") {
        let (f, l) = hasNameParts(in: joined, cfg: cfg)
        return .customize(hasFirstName: f, hasLastName: l)
    }

    return .unknown
}

func cleanExit(_ code: Int32) -> Never {
    try? FileManager.default.removeItem(atPath: tempScreenshotPath)
    exit(code)
}

// MARK: - Input Helpers

let eventSource = CGEventSource(stateID: .hidSystemState)
var nextMouseEventNumber: Int64 = 1

func click(at point: CGPoint, holdMs: UInt32 = 200) {
    let prePoint = CGPoint(x: point.x - 6, y: point.y - 2)
    CGWarpMouseCursorPosition(prePoint)
    CGAssociateMouseAndMouseCursorPosition(1)
    let preMove = CGEvent(
        mouseEventSource: eventSource,
        mouseType: .mouseMoved,
        mouseCursorPosition: prePoint,
        mouseButton: .left
    )
    preMove?.post(tap: .cghidEventTap)
    usleep(60_000)

    CGWarpMouseCursorPosition(point)
    CGAssociateMouseAndMouseCursorPosition(1)
    let move = CGEvent(
        mouseEventSource: eventSource,
        mouseType: .mouseMoved,
        mouseCursorPosition: point,
        mouseButton: .left
    )
    move?.post(tap: .cghidEventTap)
    usleep(150_000)

    let eventNum = nextMouseEventNumber
    nextMouseEventNumber += 1

    let down = CGEvent(
        mouseEventSource: eventSource,
        mouseType: .leftMouseDown,
        mouseCursorPosition: point,
        mouseButton: .left
    )
    down?.setIntegerValueField(.mouseEventClickState, value: 1)
    down?.setIntegerValueField(.mouseEventNumber, value: eventNum)
    down?.setDoubleValueField(.mouseEventPressure, value: 1.0)
    down?.post(tap: .cghidEventTap)

    usleep(holdMs * 1000)

    let up = CGEvent(
        mouseEventSource: eventSource,
        mouseType: .leftMouseUp,
        mouseCursorPosition: point,
        mouseButton: .left
    )
    up?.setIntegerValueField(.mouseEventClickState, value: 1)
    up?.setIntegerValueField(.mouseEventNumber, value: eventNum)
    up?.setDoubleValueField(.mouseEventPressure, value: 0.0)
    up?.post(tap: .cghidEventTap)

    usleep(120_000)
}

func setClipboard(_ text: String) {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
    usleep(60_000)
}

func sendCommandKeyFull(keyCode: CGKeyCode) {
    let cmdKey: CGKeyCode = 55

    let cmdDown = CGEvent(keyboardEventSource: eventSource, virtualKey: cmdKey, keyDown: true)
    cmdDown?.flags = .maskCommand
    cmdDown?.post(tap: .cghidEventTap)
    usleep(40_000)

    let keyDown = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: true)
    keyDown?.flags = .maskCommand
    keyDown?.post(tap: .cghidEventTap)
    usleep(50_000)

    let keyUp = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: false)
    keyUp?.flags = .maskCommand
    keyUp?.post(tap: .cghidEventTap)
    usleep(40_000)

    let cmdUp = CGEvent(keyboardEventSource: eventSource, virtualKey: cmdKey, keyDown: false)
    cmdUp?.flags = []
    cmdUp?.post(tap: .cghidEventTap)
}

func pasteViaAppleScript() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = [
        "-e", "tell application \"System Events\" to keystroke \"a\" using command down",
        "-e", "delay 0.08",
        "-e", "tell application \"System Events\" to keystroke \"v\" using command down"
    ]
    p.standardOutput = Pipe()
    p.standardError = Pipe()
    try? p.run()
    p.waitUntilExit()
}

func typeUnicodeDirect(_ text: String) {
    let utf16 = Array(text.utf16)
    for var unit in utf16 {
        let down = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: true)
        down?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
        down?.post(tap: .cghidEventTap)
        usleep(40_000)

        let up = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: false)
        up?.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
        up?.post(tap: .cghidEventTap)
        usleep(50_000)
    }
}

func fillNameBox(_ text: String, at point: CGPoint, method: Int) {
    click(at: point)
    usleep(220_000)
    setClipboard(text)

    switch method {
    case 1:
        sendCommandKeyFull(keyCode: 0) // Cmd+A
        usleep(80_000)
        sendCommandKeyFull(keyCode: 9) // Cmd+V
    case 2:
        pasteViaAppleScript()
    default:
        sendCommandKeyFull(keyCode: 0)
        usleep(80_000)
        let delDown = CGEvent(keyboardEventSource: eventSource, virtualKey: 51, keyDown: true)
        delDown?.post(tap: .cghidEventTap)
        usleep(40_000)
        let delUp = CGEvent(keyboardEventSource: eventSource, virtualKey: 51, keyDown: false)
        delUp?.post(tap: .cghidEventTap)
        usleep(80_000)
        typeUnicodeDirect(text)
    }
    usleep(180_000)
}

func ensureNameFilled(bounds b: CGRect, pid: pid_t, cfg: UserConfig) -> Bool {
    let leftPt = pointInWindow(b, rx: 0.410, ry: 0.072)
    let rightPt = pointInWindow(b, rx: 0.585, ry: 0.072)
    let commitPt = pointInWindow(b, rx: 0.500, ry: 0.200)

    let methodNames = [1: "硬件级 Cmd+V", 2: "System Events 粘贴", 3: "Unicode 直接键入"]
    for method in 1...3 {
        ensureWoWFocused(pid: pid)
        print("[\(nowTimeString())] ✍️ 尝试填入姓名（方式 \(method): \(methodNames[method] ?? "")）...")
        if !cfg.firstName.isEmpty {
            fillNameBox(cfg.firstName, at: leftPt, method: method)
            if !sleepCheckingTerminal(0.4) { cleanExit(0) }
        }
        if !cfg.lastName.isEmpty {
            fillNameBox(cfg.lastName, at: rightPt, method: method)
            if !sleepCheckingTerminal(0.4) { cleanExit(0) }
        }

        click(at: commitPt)
        if !sleepCheckingTerminal(1.8) { cleanExit(0) }

        let verifyItems = captureAndReadOCR(bounds: b)
        let joined = verifyItems.map { $0.text }.joined(separator: " ")
        let (hasF, hasL) = hasNameParts(in: joined, cfg: cfg)
        if hasF && hasL {
            print("[\(nowTimeString())] ✅ 姓名已确认填入！")
            return true
        } else {
            print("[\(nowTimeString())] ⚠️ 方式 \(method) 后暂未识别到完整姓名（左名:\(hasF ? "有" : "无"), 右名:\(hasL ? "有" : "无")），尝试下一种方式...")
        }
    }
    return false
}

func sleepCheckingTerminal(_ seconds: Double) -> Bool {
    guard seconds > 0 else { return !stopController.isStopped }
    let steps = max(1, Int(seconds / 0.1))
    for _ in 0..<steps {
        if stopController.isStopped {
            return false
        }
        usleep(100_000)
    }
    return !stopController.isStopped
}

func readString(prompt: String, defaultValue: String) -> String {
    print(prompt, terminator: "")
    fflush(stdout)
    guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines),
          !line.isEmpty else {
        return defaultValue
    }
    return line
}

func readInt(prompt: String, defaultValue: Int, range: ClosedRange<Int>) -> Int {
    print(prompt, terminator: "")
    fflush(stdout)
    guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines),
          let val = Int(line),
          range.contains(val) else {
        return defaultValue
    }
    return val
}

func readDouble(prompt: String, defaultValue: Double, minValue: Double) -> Double {
    print(prompt, terminator: "")
    fflush(stdout)
    guard let line = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines),
          !line.isEmpty,
          let val = Double(line) else {
        return defaultValue
    }
    return max(minValue, val)
}

func nowTimeString() -> String {
    DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
}

func promptNewConfig() -> UserConfig {
    print("\n--- 配置目标角色信息（仅保存在本地 config.json）---")
    let rulesetChoice = readInt(
        prompt: "规则集（1=普通, 2=PvP, 3=角色扮演, 4=角色扮演PvP，默认 2）: ",
        defaultValue: 2,
        range: 1...4
    )
    let rulesets = ["普通", "PvP", "角色扮演", "角色扮演PvP"]
    let ruleset = rulesets[rulesetChoice - 1]

    let factionChoice = readInt(
        prompt: "阵营（1=部落, 2=联盟，默认 1）: ",
        defaultValue: 1,
        range: 1...2
    )
    let faction = (factionChoice == 2) ? "联盟" : "部落"

    let raceIndex = readInt(
        prompt: "种族图标序号（从上到下 1~5，例如天裔精灵为 5，默认 5）: ",
        defaultValue: 5,
        range: 1...5
    )

    let genderChoice = readInt(
        prompt: "性别（1=男, 2=女，默认 2）: ",
        defaultValue: 2,
        range: 1...2
    )
    let gender = (genderChoice == 1) ? "男" : "女"

    let classIndex = readInt(
        prompt: "职业图标序号（底部从左到右 1~9：1战士 2猎人 3法师 4潜行者 5牧师 6术士 7圣骑士 8德鲁伊 9萨满，默认 1）: ",
        defaultValue: 1,
        range: 1...9
    )

    let firstName = readString(prompt: "角色名左框（名，必填）: ", defaultValue: "")
    let lastName = readString(prompt: "角色名右框（姓，可回车留空）: ", defaultValue: "")
    let retryInterval = readDouble(
        prompt: "每轮点完「完成 → 确定」后等待几秒？（建议 20~30，默认 20，最小 5）: ",
        defaultValue: 20.0,
        minValue: 5.0
    )

    let cfg = UserConfig(
        ruleset: ruleset,
        faction: faction,
        raceIndex: raceIndex,
        gender: gender,
        classIndex: classIndex,
        firstName: firstName,
        lastName: lastName,
        retryInterval: retryInterval
    )
    saveUserConfig(cfg)
    return cfg
}

// MARK: - Main

print("=== WoW Forever macOS 智能建角助手（Vision OCR + 终端控制停止）===")

if !AXIsProcessTrusted() {
    print("""
    ⚠️  尚未授予「辅助功能」权限，无法模拟鼠标和键盘操作。
    请前往：系统设置 → 隐私与安全性 → 辅助功能
    勾选「终端（Terminal）」，然后重新运行。
    """)
    exit(1)
}

if !CGPreflightScreenCaptureAccess() {
    CGRequestScreenCaptureAccess()
    print("""
    ⚠️  需要授予「录屏与系统录音」权限，程序才能自动识别画面状态！
    请前往：系统设置 → 隐私与安全性 → 录屏与系统录音
    勾选「终端（Terminal）」，然后【完全退出并重新打开终端】再运行本程序。
    """)
    exit(1)
}

guard let initialWoW = findWoWWindow() else {
    print("❌ 未检测到正在显示的「魔兽世界」窗口！请先打开魔兽世界（不要最小化）再运行。")
    exit(1)
}
print("✅ 已自动识别魔兽世界窗口：(\(Int(initialWoW.bounds.origin.x)), \(Int(initialWoW.bounds.origin.y))) \(Int(initialWoW.bounds.width))x\(Int(initialWoW.bounds.height))")

let cfg: UserConfig
if let saved = loadUserConfig(), !saved.firstName.isEmpty {
    print("""

    发现本地已保存配置（config.json）：
      规则集: \(saved.ruleset) | 阵营: \(saved.faction) | 种族序号: \(saved.raceIndex) | 性别: \(saved.gender) | 职业序号: \(saved.classIndex)
      角色名: \(saved.firstName) \(saved.lastName) | 重试间隔: \(saved.retryInterval)s
    """)
    let ans = readString(prompt: "是否直接使用？（直接回车=使用，输入 n=重新配置）: ", defaultValue: "y").lowercased()
    cfg = (ans == "n" || ans == "no") ? promptNewConfig() : saved
} else {
    cfg = promptNewConfig()
}

if cfg.firstName.isEmpty {
    print("❌ 角色名左框不能为空，请重新运行并填写。")
    exit(1)
}

print("""

🛑 停止方法（仅在终端控制，移动鼠标不会停止）：
   切回终端窗口按【回车】或【Ctrl+C】即可立即停止。
2 秒后自动切到魔兽世界窗口并开始运行...
""")
sleep(2)

stopController.startListeningTerminal()

signal(SIGINT) { _ in
    try? FileManager.default.removeItem(atPath: tempScreenshotPath)
    print("\n🛑 已在终端按 Ctrl+C，程序安全停止。")
    exit(0)
}

ensureWoWFocused(pid: initialWoW.pid)
usleep(500_000)

var hasClickedFinish = false
var finishAttemptCount = 0
var consecutiveNoPopupClicks = 0
var consecutiveUnknown = 0
var consecutiveLoading = 0

while true {
    if stopController.isStopped {
        print("\n🛑 收到终端停止指令，程序已安全停止。")
        cleanExit(0)
    }

    guard let wow = findWoWWindow() else {
        print("[\(nowTimeString())] ❌ 未找到魔兽世界窗口，程序退出。")
        cleanExit(1)
    }
    let b = wow.bounds

    let items = captureAndReadOCR(bounds: b)
    let state = detectScreenState(from: items, cfg: cfg)

    switch state {
    case .rateLimited:
        print("\n[\(nowTimeString())] ⚠️ 检测到官方提示「此类角色的创建暂时受到限制」！")
        print("请手动重启魔兽世界客户端后再试。程序已自动停止。")
        playSound(name: "Basso", times: 2)
        cleanExit(0)

    case .nameUnavailable:
        print("\n[\(nowTimeString())] ⚠️ 检测到角色名称不可用或已被使用！请修改名字后再试，程序已自动停止。")
        playSound(name: "Basso", times: 2)
        cleanExit(0)

    case .disconnectedPopup(let hasHelpButton):
        consecutiveUnknown = 0
        consecutiveLoading = 0
        consecutiveNoPopupClicks = 0
        hasClickedFinish = false
        ensureWoWFocused(pid: wow.pid)
        let fallbackPt = hasHelpButton
            ? pointInWindow(b, rx: 0.565, ry: 0.515)
            : pointInWindow(b, rx: 0.498, ry: 0.525)
        let okPt = findButtonPoint(
            in: items,
            matching: "确定",
            exact: true,
            rxRange: 0.35...0.70,
            ryRange: 0.42...0.62,
            fallback: fallbackPt
        )
        print("[\(nowTimeString())] 🔌 检测到断线弹窗（\(hasHelpButton ? "帮助/确定双按钮" : "单确定按钮")），精准点击【确定】准备重连...")
        click(at: okPt)
        if !sleepCheckingTerminal(3.0) { cleanExit(0) }

    case .loading:
        consecutiveUnknown = 0
        consecutiveLoading += 1
        if consecutiveLoading >= 15 {
            print("[\(nowTimeString())] ⚠️ 正在登录卡住超过 45 秒，点击【取消】后重新尝试连接...")
            consecutiveLoading = 0
            ensureWoWFocused(pid: wow.pid)
            let cancelPt = findButtonPoint(
                in: items,
                matching: "取消",
                exact: true,
                rxRange: 0.35...0.65,
                ryRange: 0.42...0.62,
                fallback: pointInWindow(b, rx: 0.498, ry: 0.525)
            )
            click(at: cancelPt)
            if !sleepCheckingTerminal(3.0) { cleanExit(0) }
        } else {
            print("[\(nowTimeString())] ⏳ 页面正在登录/加载中（第 \(consecutiveLoading) 次等待），等待 3 秒...")
            if !sleepCheckingTerminal(3.0) { cleanExit(0) }
        }

    case .reconnect:
        consecutiveUnknown = 0
        consecutiveLoading = 0
        consecutiveNoPopupClicks = 0
        hasClickedFinish = false
        ensureWoWFocused(pid: wow.pid)
        let pt = findButtonPoint(
            in: items,
            matching: "重新连接",
            rxRange: 0.35...0.65,
            ryRange: 0.40...0.62,
            fallback: pointInWindow(b, rx: 0.498, ry: 0.508)
        )
        print("[\(nowTimeString())] 🔄 检测到断线重连页，点击【重新连接】...")
        click(at: pt)
        if !sleepCheckingTerminal(4.0) { cleanExit(0) }

    case .ruleset:
        consecutiveUnknown = 0
        consecutiveLoading = 0
        consecutiveNoPopupClicks = 0
        hasClickedFinish = false
        ensureWoWFocused(pid: wow.pid)
        let (rrx, rry) = rulesetRelativePoint(for: cfg.ruleset)
        let rulesetPt = findButtonPoint(
            in: items,
            matching: cfg.ruleset,
            exact: true,
            rxRange: 0.20...0.80,
            ryRange: 0.30...0.60,
            fallback: pointInWindow(b, rx: rrx, ry: rry)
        )
        let selectPt = findButtonPoint(
            in: items,
            matching: "选择",
            exact: true,
            rxRange: 0.80...0.99,
            ryRange: 0.85...0.99,
            fallback: pointInWindow(b, rx: 0.925, ry: 0.955)
        )
        print("[\(nowTimeString())] 🧭 检测到规则集选择页：选择【\(cfg.ruleset)】并点击【选择】...")
        click(at: rulesetPt)
        if !sleepCheckingTerminal(1.0) { cleanExit(0) }
        click(at: selectPt)
        if !sleepCheckingTerminal(4.0) { cleanExit(0) }

    case .charList(let hasCharacter):
        consecutiveUnknown = 0
        consecutiveLoading = 0
        if hasCharacter || hasClickedFinish {
            print("\n[\(nowTimeString())] 🎉 恭喜！检测到角色已创建成功，程序自动退出！")
            playSound(name: "Glass", times: 3)
            cleanExit(0)
        } else {
            ensureWoWFocused(pid: wow.pid)
            let createPt = findButtonPoint(
                in: items,
                matching: "创建角色",
                rxRange: 0.70...0.98,
                ryRange: 0.78...0.96,
                fallback: pointInWindow(b, rx: 0.860, ry: 0.892)
            )
            print("[\(nowTimeString())] 📋 检测到空角色列表页，点击【创建角色】...")
            click(at: createPt)
            if !sleepCheckingTerminal(3.0) { cleanExit(0) }
        }

    case .raceClass:
        consecutiveUnknown = 0
        consecutiveLoading = 0
        consecutiveNoPopupClicks = 0
        hasClickedFinish = false
        ensureWoWFocused(pid: wow.pid)
        print("[\(nowTimeString())] 🧝 检测到选种族/职业页：选择 \(cfg.faction) 种族#\(cfg.raceIndex) → \(cfg.gender) → 职业#\(cfg.classIndex) → 自定外观...")
        let (raceX, raceY) = raceRelativePoint(faction: cfg.faction, raceIndex: cfg.raceIndex)
        let (genX, genY) = genderRelativePoint(gender: cfg.gender)
        let (clsX, clsY) = classRelativePoint(classIndex: cfg.classIndex)
        let customizePt = findButtonPoint(
            in: items,
            matching: "自定外观",
            rxRange: 0.75...0.99,
            ryRange: 0.82...0.99,
            fallback: pointInWindow(b, rx: 0.905, ry: 0.935)
        )
        let seq: [(String, CGPoint, Double)] = [
            ("\(cfg.faction)种族#\(cfg.raceIndex)", pointInWindow(b, rx: raceX, ry: raceY), 1.2),
            ("性别(\(cfg.gender))", pointInWindow(b, rx: genX, ry: genY), 0.8),
            ("职业#\(cfg.classIndex)", pointInWindow(b, rx: clsX, ry: clsY), 0.8),
            ("自定外观", customizePt, 2.5)
        ]
        for (label, pt, wait) in seq {
            print("  -> 点击【\(label)】")
            click(at: pt)
            if !sleepCheckingTerminal(wait) { cleanExit(0) }
        }

    case .popupImbalance:
        consecutiveUnknown = 0
        consecutiveLoading = 0
        consecutiveNoPopupClicks = 0
        ensureWoWFocused(pid: wow.pid)
        let okPt = findButtonPoint(
            in: items,
            matching: "确定",
            exact: true,
            rxRange: 0.35...0.65,
            ryRange: 0.44...0.64,
            fallback: pointInWindow(b, rx: 0.498, ry: 0.538)
        )
        print("[\(nowTimeString())] 🚧 检测到人口不平衡弹窗，精准点击【确定】，等待 \(cfg.retryInterval) 秒后重试...")
        click(at: okPt)
        if !sleepCheckingTerminal(cfg.retryInterval) { cleanExit(0) }

    case .customize(let hasFirstName, let hasLastName):
        consecutiveUnknown = 0
        consecutiveLoading = 0

        if !(hasFirstName && hasLastName) {
            let ok = ensureNameFilled(bounds: b, pid: wow.pid, cfg: cfg)
            if !ok {
                print("[\(nowTimeString())] ⚠️ 三种填名方式均未在画面中检测到目标姓名，等待 5 秒后重试...")
                if !sleepCheckingTerminal(5.0) { cleanExit(0) }
                continue
            }
        }

        ensureWoWFocused(pid: wow.pid)
        finishAttemptCount += 1
        consecutiveNoPopupClicks += 1
        hasClickedFinish = true
        let finishPt = findButtonPoint(
            in: items,
            matching: "完成",
            exact: true,
            rxRange: 0.78...0.99,
            ryRange: 0.82...0.99,
            fallback: pointInWindow(b, rx: 0.905, ry: 0.935)
        )
        print("[\(nowTimeString())] 🎯 第 \(finishAttemptCount) 次尝试：重按点击【完成】...")
        click(at: finishPt, holdMs: 250)

        if consecutiveNoPopupClicks >= 3 {
            let sample = items.prefix(6).map { $0.text }.joined(separator: " | ")
            print("[\(nowTimeString())] ℹ️ 连续 \(consecutiveNoPopupClicks) 次点完成未见弹窗，当前画面文字：\(sample)")
            if !sleepCheckingTerminal(5.0) { cleanExit(0) }
        } else {
            if !sleepCheckingTerminal(2.5) { cleanExit(0) }
        }

    case .unknown:
        consecutiveUnknown += 1
        let sample = items.prefix(5).map { $0.text }.joined(separator: " | ")
        print("[\(nowTimeString())] 🔍 页面过渡/识别中（第 \(consecutiveUnknown) 次）：\(sample.isEmpty ? "未识别到文字" : sample)")
        if consecutiveUnknown >= 10 && items.isEmpty {
            print("⚠️ 连续多次无法读取窗口画面，请确认已在「系统设置 → 隐私与安全性 → 录屏与系统录音」中勾选终端，并完全重启终端后再运行。")
            cleanExit(1)
        }
        if !sleepCheckingTerminal(3.0) { cleanExit(0) }
    }
}
