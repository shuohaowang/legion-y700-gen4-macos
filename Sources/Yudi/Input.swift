import AppKit
import Carbon
import IOKit.hidsystem

enum InputIssue: Error, Equatable {
    case noAccess, retry, secure, focus, editor, held, unavailable, missing, switchFailed, sourceChanged, timeout
    var message: String {
        switch self {
        case .noAccess: return "请在「辅助功能」中允许语滴"
        case .retry: return "权限已更改，请重新打开语滴"
        case .secure: return "安全输入期间已停用快捷键"
        case .focus: return "输入位置已改变"
        case .editor: return "请先点一下可编辑的输入框"
        case .held: return "请先松开正在按下的键"
        case .unavailable: return "无法发送此快捷键"
        case .missing: return "请先启用豆包输入法"
        case .switchFailed: return "未能切到豆包输入法，请重试"
        case .sourceChanged: return "输入法已更改，已松开快捷键"
        case .timeout: return "已达到单次按住时限"
        }
    }
}

extension Chord {
    static let map: [String: CGKeyCode] = {
        let letters = [
            kVK_ANSI_A, kVK_ANSI_B, kVK_ANSI_C, kVK_ANSI_D, kVK_ANSI_E, kVK_ANSI_F,
            kVK_ANSI_G, kVK_ANSI_H, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L, kVK_ANSI_M,
            kVK_ANSI_N, kVK_ANSI_O, kVK_ANSI_P, kVK_ANSI_Q, kVK_ANSI_R, kVK_ANSI_S, kVK_ANSI_T,
            kVK_ANSI_U, kVK_ANSI_V, kVK_ANSI_W, kVK_ANSI_X, kVK_ANSI_Y, kVK_ANSI_Z,
        ]
        let digits = [
            kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
            kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
        ]
        let specials = [
            kVK_Space, kVK_Tab, kVK_Escape, kVK_Return, kVK_Delete,
            kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow,
        ]
        let functions = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
        ]
        let codes = letters + digits + specials + functions
        precondition(keys.count == codes.count)
        return Dictionary(uniqueKeysWithValues: zip(keys, codes.map(CGKeyCode.init)))
    }()
    var code: CGKeyCode? { Self.map[key] }
}

@MainActor protocol OutputPress: AnyObject {
    func start()
    func keyDown()
    func release()
}

// Construct both halves of every key before sending anything. An interruption
// between modifier-down and the primary key must only release the modifiers.
@MainActor final class EventPress: OutputPress {
    private var before: [CGEvent] = []
    private var after: [CGEvent] = []
    private let down: CGEvent
    private let up: CGEvent
    private let post: (CGEvent) -> Void
    private enum State { case ready, armed, holding, done }
    private var state = State.ready

    init(_ chord: Chord, post: @escaping (CGEvent) -> Void) throws {
        guard let code = chord.code, (0...15).contains(chord.mask),
            let source = CGEventSource(stateID: .privateState)
        else { throw InputIssue.unavailable }
        self.post = post
        var flags: CGEventFlags = []
        func make(_ key: CGKeyCode, _ isDown: Bool) throws -> CGEvent {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            else { throw InputIssue.unavailable }
            event.flags = flags
            event.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
            return event
        }
        let keys: [(Int, CGEventFlags, Int)] = [
            (kVK_Control, .maskControl, Int(NX_DEVICELCTLKEYMASK)),
            (kVK_Option, .maskAlternate, Int(NX_DEVICELALTKEYMASK)),
            (kVK_Shift, .maskShift, Int(NX_DEVICELSHIFTKEYMASK)),
            (kVK_Command, .maskCommand, Int(NX_DEVICELCMDKEYMASK)),
        ]
        for (index, info) in keys.enumerated() where chord.mask & (1 << index) != 0 {
            let (modifier, flag, side) = info
            after.insert(try make(CGKeyCode(modifier), false), at: 0)
            flags.formUnion(flag)
            flags.formUnion(CGEventFlags(rawValue: UInt64(side)))
            before.append(try make(CGKeyCode(modifier), true))
        }
        down = try make(code, true)
        up = try make(code, false)
    }

    private func send(_ event: CGEvent) {
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        post(event)
    }
    func start() {
        guard state == .ready else { return }
        state = .armed
        before.forEach(send)
    }
    func keyDown() {
        guard state == .armed else { return }
        state = .holding
        send(down)
    }
    func release() {
        let previous = state
        state = .done
        if previous == .holding { send(up) }
        if previous == .armed || previous == .holding { after.forEach(send) }
    }
}

@MainActor enum SystemAccess {
    static let doubaoID = "com.bytedance.inputmethod.doubaoime.pinyin"
    static var allowed: Bool { AXIsProcessTrusted() && CGPreflightPostEventAccess() }
    static var unlocked: Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict[kCGSessionOnConsoleKey as String] as? Bool) == true
            && (dict[kCGSessionLoginDoneKey as String] as? Bool) == true
            && (dict["CGSSessionScreenIsLocked"] as? Bool) != true
    }
    static var doubao: TISInputSource? {
        let filter =
            [
                kTISPropertyInputSourceID as String: doubaoID as Any,
                kTISPropertyInputSourceIsSelectCapable as String: true,
            ] as CFDictionary
        return (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource])?.first
    }
    static var currentSource: String {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
            let ptr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID)
        else { return "" }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }
    static func openAccess() {
        // Ask only in direct response to “前往设置…”, so macOS can list this
        // exact signed bundle even when the user hasn't added it manually.
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
    static func openKeyboard() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

@MainActor protocol Target: AnyObject {
    var sourceID: String { get }
    func selectVoice() throws
    func validate(editor: Bool) throws
    func output(_ chord: Chord) throws -> OutputPress
}
extension Target {
    func tap(_ action: ActionInfo) throws {
        guard let chord = action.binding else { throw InputIssue.unavailable }
        try validate(editor: action.needsEditor)
        let press = try output(chord)
        press.start()
        press.keyDown()
        press.release()
    }
}

// Resolve the foreground process at finger-down. Never query field contents,
// selected text or what was on the pasteboard.
@MainActor final class MacTarget: Target {
    #if DEBUG
        var deliveryForTest: ((CGEvent) -> Void)?
    #endif
    private let app = NSWorkspace.shared.frontmostApplication
    private let inScratch: () -> Bool
    private var original: AXUIElement?
    private var web = WebAccessibility()
    init(inScratch: @escaping () -> Bool) { self.inScratch = inScratch }

    var sourceID: String { SystemAccess.currentSource }
    func selectVoice() throws {
        try check()
        guard let source = SystemAccess.doubao else { throw InputIssue.missing }
        guard TISSelectInputSource(source) == noErr else { throw InputIssue.switchFailed }
    }
    private func check() throws {
        guard AXIsProcessTrusted() else { throw InputIssue.noAccess }
        guard CGPreflightPostEventAccess() else { throw InputIssue.retry }
        guard !IsSecureEventInputEnabled(), SystemAccess.unlocked else { throw InputIssue.secure }
        guard let app, !app.isTerminated, app == NSWorkspace.shared.frontmostApplication else {
            throw InputIssue.focus
        }
        if app.processIdentifier == getpid(), !inScratch() { throw InputIssue.editor }
    }
    func validate(editor: Bool) throws {
        try check()
        guard let app, app.processIdentifier != getpid() else { return }
        let target = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(target, 0.085)
        if editor {
            web.prepare(
                bundle: app.bundleURL, now: ProcessInfo.processInfo.systemUptime,
                read: target.metadata,
                enable: { key in AXUIElementSetAttributeValue(target, key as CFString, kCFBooleanTrue) })
        }
        do {
            guard let raw = try target.metadata(kAXFocusedUIElementAttribute) else {
                if editor { throw InputIssue.editor }
                return
            }
            let focused = raw as! AXUIElement
            guard try focused.metadata(kAXSubroleAttribute) as? String != "AXSecureTextField",
                try focused.metadata(kAXRoleAttribute) as? String != "AXSecureTextField"
            else { throw InputIssue.secure }
            if editor {
                guard case .editor(let field, let secure) = try focused.resolveFocus(chromium: web.chromium)
                else { throw InputIssue.editor }
                guard !secure else { throw InputIssue.secure }
                if let original, !CFEqual(original, field) { throw InputIssue.focus }
                original = field
            }
        } catch let error as InputIssue { throw error } catch { throw InputIssue.focus }
        try check()
    }
    func output(_ chord: Chord) throws -> OutputPress {
        try check()
        guard let code = chord.code else { throw InputIssue.unavailable }
        let flags = CGEventSource.flagsState(.combinedSessionState)
        let held: CGEventFlags = [.maskControl, .maskShift, .maskAlternate, .maskCommand, .maskSecondaryFn]
        guard flags.intersection(held).isEmpty, !CGEventSource.keyState(.combinedSessionState, key: code)
        else { throw InputIssue.held }
        #if DEBUG
            if let deliveryForTest { return try EventPress(chord, post: deliveryForTest) }
        #endif
        return try EventPress(chord) { $0.post(tap: .cghidEventTap) }
    }
}
