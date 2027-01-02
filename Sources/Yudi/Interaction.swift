import Foundation

// Monotonic time is supplied by the UI. All inputs, including direct touches,
// go through the same state machine. There is never a keyboard event on hover.
@MainActor
final class Interaction {
    enum Origin: Equatable {
        case mouse
        case direct(UUID)
        case accessibility
        var isTouch: Bool {
            if case .direct = self { return true }
            return false
        }
    }
    enum VoicePhase: Equatable { case idle, preparing, pressed }
    struct Contact {
        let id: ControlID
        let origin: Origin
        let started: TimeInterval
        let point: CGPoint
        let rect: CGRect
        let target: Target
        var moved = false
        var wasRepeat = false
        var nextDelete: TimeInterval
        var nextVoiceCheck: TimeInterval
        var previousSource: String?
        var readyAfter: TimeInterval?
    }

    static let voiceThreshold = 0.27
    static let deleteThreshold = 0.475
    static let maximumHold: TimeInterval = 120
    var config: Configuration
    var drag: ((CGPoint, Bool) -> Void)?
    var pin: (() -> Void)?
    var screenshot: ((ActionInfo, Target) -> Void)?
    var problem: ((InputIssue) -> Void)?
    var info: ((String) -> Void)?
    private(set) var contact: Contact?
    private(set) var voice = VoicePhase.idle
    private(set) var mode = Mode.compact
    private(set) var deadline: TimeInterval?
    private var press: OutputPress?
    private var lastTouch = -TimeInterval.infinity
    var needsTicks: Bool { contact != nil || deadline != nil }
    var active: ControlID? { contact?.id }
    init(config: Configuration) { self.config = config }

    func progress(_ now: TimeInterval) -> Double? {
        guard let deadline else { return nil }
        return min(1, max(0, (deadline - now) / config.delay))
    }

    func show(_ next: Mode, now: TimeInterval) {
        guard contact == nil else { return }
        mode = next
        deadline = next == .compact ? nil : now + config.delay
    }

    @discardableResult
    func down(
        _ id: ControlID, origin: Origin, point: CGPoint, rect: CGRect,
        now: TimeInterval, target: Target
    ) -> Bool {
        guard contact == nil, rect.contains(point) else { return false }
        if origin == .mouse, now - lastTouch < 0.35 { return false }
        switch id {
        case .pin, .collapse, .shortcut: guard mode == .wheel else { return false }
        case .delete, .enter: guard mode != .compact else { return false }
        default: break
        }
        contact = Contact(
            id: id, origin: origin, started: now, point: point, rect: rect,
            target: target, nextDelete: now + Self.deleteThreshold,
            nextVoiceCheck: now + Self.voiceThreshold)
        deadline = nil
        return true
    }

    func move(_ point: CGPoint, origin: Origin, now: TimeInterval) {
        guard var current = contact, current.origin == origin else { return }
        let dx = point.x - current.point.x
        let dy = point.y - current.point.y
        if current.id == .grip {
            if !current.moved, hypot(dx, dy) < 5 { return }
            if !current.moved && config.locked { info?("已固定位置") }
            current.moved = true
            contact = current
            if !config.locked { drag?(CGPoint(x: dx, y: dy), false) }
        } else if current.id == .voice {
            let margin: CGFloat = voice == .idle ? 7 : 36
            if !current.rect.insetBy(dx: -margin, dy: -margin).contains(point) { cancel(now: now) }
        } else if !current.rect.insetBy(dx: -3, dy: -3).contains(point) {
            cancel(now: now)
        }
    }

    func tick(_ now: TimeInterval) {
        guard var current = contact else {
            if let deadline, now >= deadline { show(.compact, now: now) }
            return
        }
        do {
            let duration = now - current.started
            if duration >= Self.maximumHold { throw InputIssue.timeout }
            switch current.id {
            case .voice where now >= current.nextVoiceCheck:
                try advanceVoice(&current, now: now)
            case .delete where now >= current.nextDelete:
                if duration > 12 { throw InputIssue.timeout }
                try current.target.tap(.resolve("del"))
                current.wasRepeat = true
                current.nextDelete = now + 0.11
            default: return
            }
            contact = current
        } catch {
            cancel(now: now)
            problem?(error as? InputIssue ?? .unavailable)
        }
    }

    private func advanceVoice(_ c: inout Contact, now: TimeInterval) throws {
        let target = c.target
        if voice == .pressed {
            guard target.sourceID == SystemAccess.doubaoID else { throw InputIssue.sourceChanged }
            // Do not trigger AX field changes every frame when the IME shows its own UI.
            try target.validate(editor: true)
            c.nextVoiceCheck = now + 0.32
            return
        }
        if voice == .idle {
            try target.validate(editor: true)
            voice = .preparing
            if target.sourceID != SystemAccess.doubaoID {
                c.previousSource = target.sourceID
                try target.selectVoice()
                c.nextVoiceCheck = now + 0.04
                return
            }
        }
        if let previous = c.previousSource {
            guard now - c.started < 2.4 else { throw InputIssue.switchFailed }
            let id = target.sourceID
            if id.isEmpty || id == previous {
                c.readyAfter = nil
                c.nextVoiceCheck = now + 0.04
                return
            }
            guard id == SystemAccess.doubaoID else { throw InputIssue.sourceChanged }
            if c.readyAfter == nil {
                c.readyAfter = now + 0.2
                c.nextVoiceCheck = now + 0.2
                return
            }
            try target.validate(editor: true)
            c.previousSource = nil
        }
        guard target.sourceID == SystemAccess.doubaoID else { throw InputIssue.sourceChanged }
        if let press {
            try target.validate(editor: false)
            press.keyDown()
            voice = .pressed
            c.nextVoiceCheck = now + 0.32
        } else {
            let output = try target.output(config.voice)
            press = output
            output.start()
            c.nextVoiceCheck = now + 0.024
        }
    }

    private func clear(_ now: TimeInterval) {
        if contact?.origin.isTouch == true { lastTouch = now }
        contact = nil
        let held = press
        press = nil
        voice = .idle
        held?.release()
    }
    func cancel(now: TimeInterval, fold: Bool = false) {
        clear(now)
        show(fold ? .compact : mode, now: now)
    }

    func up(_ point: CGPoint?, origin: Origin, now: TimeInterval) {
        if origin.isTouch { lastTouch = now }
        guard let c = contact, c.origin == origin else { return }
        let spoken = voice == .pressed
        clear(now)
        var next = mode
        defer { show(next, now: now) }
        guard let point else { return }
        if c.id == .grip, c.moved {
            if !config.locked { drag?(.zero, true) }
            return
        }
        if c.id == .voice && spoken {
            next = .edit
            return
        }
        guard c.rect.contains(point) else { return }
        do {
            switch c.id {
            case .voice:
                // Releasing while the IME is switching is not a tap and must never
                // schedule a delayed shortcut against another field.
                if now - c.started < Self.voiceThreshold {
                    next = mode == .wheel ? .compact : .wheel
                } else if !spoken {
                    info?("请按住，等豆包出现语音提示后再松手")
                }
            case .grip: next = mode == .compact ? .edit : .compact
            case .pin: pin?()
            case .collapse: next = .compact
            case .delete:
                if !c.wasRepeat { try c.target.tap(.resolve("del")) }
            case .enter: try c.target.tap(.resolve("ret"))
            case .shortcut(let index):
                guard config.slots.indices.contains(index) else { return }
                let action = config.slots[index].action
                if action.isCapture {
                    next = .compact
                    screenshot?(action, c.target)
                } else {
                    next = .edit
                    try c.target.tap(action)
                }
            }
        } catch {
            problem?(error as? InputIssue ?? .unavailable)
        }
    }
}
