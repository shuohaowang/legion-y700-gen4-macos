import AppKit
import QuartzCore

@MainActor
final class Overlay: NSObject, PadEvents {
    private let model: Model
    let interaction: Interaction
    private(set) var layout: Layout
    private var area: CGRect
    private var preference: CGPoint
    private var dragStart = CGPoint.zero
    private var display: UInt32?
    private var dragging = false
    private var timer: Timer?
    private var timerInterval: Double = 0
    private var animation: (start: Double, frame: CGRect)?
    private var previousMode = Mode.compact
    private var isShowing = false
    private var sleeping = false
    var captureChanged: ((Bool) -> Void)?
    private var captureTask: Task<Void, Never>? {
        didSet {
            if (oldValue == nil) != (captureTask == nil) { captureChanged?(captureTask != nil) }
        }
    }
    private let clipboardGeneration: () -> Int
    private var makeTarget: () -> Target
    var openSettings: (() -> Void)?
    private let notice = HintWindow()
    private(set) lazy var bar = FloatingPanel([.grip, .voice, .delete, .enter], events: self)
    private(set) var radial = [ControlID: FloatingPanel]()
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var visible: Bool { isShowing && !sleeping && captureTask == nil }

    init(
        model: Model, clipboardGeneration: @escaping () -> Int = { NSPasteboard.general.changeCount },
        target: @escaping () -> Target
    ) {
        self.model = model
        self.clipboardGeneration = clipboardGeneration
        interaction = Interaction(config: model.value)
        makeTarget = target
        let screen = Self.current(model.value.screen)
        area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 640)
        display = screen?.yudiNumber
        preference = Layout.position(model.value, on: area)
        layout = Layout(.compact, preferred: preference, area: area, scale: model.value.scale)
        super.init()
        interaction.pin = { [weak self] in
            guard let self else { return }
            self.model.value.locked.toggle()
            self.hint(self.model.value.locked ? "位置已固定" : "可以拖动把手了")
        }
        interaction.drag = { [weak self] in self?.drag($0, finished: $1) }
        interaction.info = { [weak self] in self?.hint($0) }
        interaction.problem = { [weak self] error in self?.hint(error.message) }
        interaction.screenshot = { [weak self] in self?.capture($0, target: $1) }
        model.onChange = { [weak self] old, new in self?.change(old, new) }
    }
    private static func current(_ id: UInt32?) -> NSScreen? {
        NSScreen.screens.first(where: { $0.yudiNumber == id }) ?? NSScreen.main ?? NSScreen.screens.first
    }
    func observe() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            workspace.addObserver(self, selector: #selector(suspend), name: name, object: nil)
        }
        for name in [
            NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ] {
            workspace.addObserver(self, selector: #selector(resume), name: name, object: nil)
        }
        for (name, selector) in [
            ("com.apple.screenIsLocked", #selector(suspend)),
            ("com.apple.screenIsUnlocked", #selector(resume)),
        ] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: selector, name: Notification.Name(name), object: nil)
        }
        workspace.addObserver(
            self, selector: #selector(appChanged), name: NSWorkspace.didActivateApplicationNotification,
            object: nil)
        workspace.addObserver(
            self, selector: #selector(appChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    @objc private func appChanged() {
        if interaction.contact != nil || interaction.mode != .compact { interrupt() }
    }
    @objc private func screenChanged() {
        interrupt()
        restore()
        present()
    }
    @objc private func suspend() {
        sleeping = true
        interrupt()
        hideWindows()
    }
    @objc private func resume() {
        sleeping = false
        restore()
        present()
    }
    func show() {
        if captureTask != nil {
            captureTask?.cancel()
            captureTask = nil
        }
        isShowing = true
        restore()
        present()
    }
    func hide() {
        isShowing = false
        interrupt()
        hideWindows()
    }
    func interrupt() {
        captureTask?.cancel()
        captureTask = nil
        dragging = false
        animation = nil
        interaction.cancel(now: now, fold: true)
        notice.dismiss()
        present()
    }
    func toggleWheel() {
        guard interaction.contact == nil else { return }
        if !isShowing { show() }
        interaction.show(interaction.mode == .wheel ? .compact : .wheel, now: now)
        present()
    }
    private func hideWindows() {
        bar.orderOut(nil)
        for panel in radial.values where panel.isVisible { panel.orderOut(nil) }
        notice.dismiss()
        timer?.invalidate()
        timer = nil
        animation = nil
    }
    private func restore() {
        if let screen = Self.current(model.value.screen) {
            display = screen.yudiNumber
            area = screen.visibleFrame
        }
        preference = Layout.position(model.value, on: area)
    }
    private func change(_ old: Configuration, _ new: Configuration) {
        if interaction.contact != nil { interaction.cancel(now: now, fold: true) }
        interaction.config = new
        if old.sizePercent != new.sizePercent { animation = nil }
        if new.pos != old.pos || new.screen != old.screen { restore() }
        if old.delay != new.delay { interaction.show(interaction.mode, now: now) }
        present()
    }
    private func drag(_ delta: CGPoint, finished: Bool) {
        dragging = !finished
        if finished {
            var next = model.value
            next.pos = Layout.save(layout.anchor, on: area)
            next.screen = display
            model.value = next
        } else {
            preference = CGPoint(x: dragStart.x + delta.x, y: dragStart.y + delta.y)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(preference) }) {
                area = screen.visibleFrame
                display = screen.yudiNumber
            }
            present()
        }
    }
    func begin(_ key: ControlID, _ origin: Interaction.Origin, _ point: CGPoint) -> Bool {
        guard visible, let frame = layout.rect(key),
            interaction.down(key, origin: origin, point: point, rect: frame, now: now, target: makeTarget())
        else { return false }
        dragStart = layout.anchor
        notice.dismiss()
        paint()
        armTimer()
        return true
    }
    func move(_ origin: Interaction.Origin, _ point: CGPoint) {
        let wasActive = interaction.active
        interaction.move(point, origin: origin, now: now)
        if interaction.active != wasActive {
            paint()
            armTimer()
        }
    }
    func end(_ origin: Interaction.Origin, _ point: CGPoint?) {
        let owned = interaction.contact?.origin == origin
        interaction.up(point, origin: origin, now: now)
        if owned {
            dragging = false
            present()
        }
    }
    func settings() {
        interrupt()
        openSettings?()
    }
    func perform(_ key: ControlID) {
        // AXPress denotes one click. It has no matching "up" action, so it
        // must never leave the voice shortcut held after activation.
        if let center = layout.rect(key)?.center, begin(key, .accessibility, center) {
            end(.accessibility, center)
        }
    }

    private func armTimer() {
        let interval: Double
        if !visible || (!interaction.needsTicks && animation == nil) {
            timer?.invalidate()
            timer = nil
            return
        } else if animation != nil || interaction.contact != nil {
            interval = 1 / 60
        } else {
            interval = 1 / 20
        }
        if timer != nil && timerInterval == interval { return }
        timer?.invalidate()
        timerInterval = interval
        let next = Timer(
            timeInterval: interval, target: self, selector: #selector(step), userInfo: nil, repeats: true)
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }
    @objc func step() {
        let time = now
        if let contact = interaction.contact, contact.origin == .mouse, time - contact.started > 0.25,
            NSEvent.pressedMouseButtons & 1 == 0
        {
            // If the system dropped an up event, never invent a tap or Return.
            interaction.cancel(now: time)
        }
        interaction.tick(time)
        if interaction.mode != layout.mode || animation != nil {
            present()
        } else {
            paint()
            armTimer()
        }
    }

    private func present() {
        guard visible else {
            hideWindows()
            return
        }
        let m = interaction.mode
        layout = Layout(m, preferred: preference, area: area, scale: model.value.scale)
        if let destination = layout.backing {
            for panel in radial.values where panel.isVisible { panel.orderOut(nil) }
            if previousMode != m, previousMode != .wheel, bar.isVisible, !dragging,
                !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            {
                animation = (now, bar.frame)
            }
            if dragging { animation = nil }
            var frame = destination
            if let anim = animation {
                let t = min(1, max(0, (now - anim.start) / 0.18))
                if t >= 1 {
                    animation = nil
                } else {
                    let u = 1 - pow(1 - t, 3)
                    frame.origin.x = (anim.frame.minX + (destination.minX - anim.frame.minX) * u).rounded()
                    frame.size.width = (anim.frame.width + (destination.width - anim.frame.width) * u).rounded()
                }
            }
            bar.present(frame: frame, layout: layout, config: model.value, animating: animation != nil)
        } else {
            animation = nil
            if bar.isVisible { bar.orderOut(nil) }
            // One small panel per target. Empty space inside the ring continues
            // to belong to the user's application.
            for key in layout.keys {
                let panel = radial[key.id] ?? FloatingPanel([key.id], events: self)
                radial[key.id] = panel
                panel.present(frame: key.frame, layout: layout, config: model.value)
            }
        }
        previousMode = m
        paint()
        armTimer()
    }
    private func paint() {
        let t = now
        if layout.mode == .wheel {
            for (id, panel) in radial { panel.buttons[id]?.update(interaction, now: t) }
        } else {
            for button in bar.buttons.values where !button.isHidden { button.update(interaction, now: t) }
        }
    }
    func hint(_ text: String) {
        if visible { notice.present(text, anchor: layout.anchor, area: area, bounds: layout.footprint) }
    }

    // Let the system capture command own the clipboard. Do not query its bytes.
    private func capture(_ action: ActionInfo, target: Target) {
        guard captureTask == nil else { return }
        let currentGeneration = clipboardGeneration
        captureTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(140))
                let initial = currentGeneration()
                try target.tap(action)
                let iterations = action.id == "region" ? 300 : 25
                for _ in 0..<iterations {
                    try await Task.sleep(for: .milliseconds(100))
                    if currentGeneration() != initial { break }
                }
                try Task.checkCancellation()
                self?.finishScreenshot(nil)
                if action.id == "shot", currentGeneration() == initial {
                    self?.hint("剪贴板未更新，请检查系统截屏快捷键")
                }
            } catch is CancellationError { return } catch {
                self?.finishScreenshot(error as? InputIssue ?? .unavailable)
            }
        }
        hideWindows()
    }
    private func finishScreenshot(_ error: InputIssue?) {
        captureTask = nil
        present()
        if let error { hint(error.message) }
    }
}

extension NSScreen {
    var yudiNumber: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

@MainActor private final class HintWindow: NSPanel {
    private let text = NSTextField(labelWithString: "")
    private var expiry: Timer?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    init() {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        text.font = .systemFont(ofSize: 14, weight: .medium)
        let material = NSVisualEffectView(frame: .zero)
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 16
        material.layer?.masksToBounds = true
        material.addSubview(text)
        contentView = material
    }
    func present(_ message: String, anchor: CGPoint, area: CGRect, bounds: CGRect) {
        text.stringValue = message
        text.sizeToFit()
        let width = text.frame.width + 30
        let height: CGFloat = 36
        let x = min(area.maxX - width - 5, max(area.minX + 5, anchor.x - width / 2))
        let above = bounds.maxY + 13
        let y = above + height <= area.maxY ? above : max(area.minY + 5, bounds.minY - height - 13)
        setFrame(CGRect(x: x, y: y, width: width, height: height), display: true)
        text.setFrameOrigin(CGPoint(x: 15, y: (height - text.frame.height) / 2))
        orderFrontRegardless()
        expiry?.invalidate()
        let t = Timer(timeInterval: 2.1, target: self, selector: #selector(dismiss), userInfo: nil, repeats: false)
        expiry = t
        RunLoop.main.add(t, forMode: .common)
    }
    @objc func dismiss() {
        expiry?.invalidate()
        expiry = nil
        if isVisible { orderOut(nil) }
    }
}
