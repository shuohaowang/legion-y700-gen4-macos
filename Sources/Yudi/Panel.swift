import AppKit
import QuartzCore

// A single owner for both pointer streams prevents macOS's synthesized mouse
// event from executing a second shortcut after the corresponding finger-up.
@MainActor protocol PadEvents: AnyObject {
    func begin(_ key: ControlID, _ origin: Interaction.Origin, _ point: CGPoint) -> Bool
    func move(_ origin: Interaction.Origin, _ point: CGPoint)
    func end(_ origin: Interaction.Origin, _ point: CGPoint?)
    func settings()
    func perform(_ key: ControlID)
}

@MainActor private final class DirectTouch: NSGestureRecognizer {
    private var identity: NSObjectProtocol?
    private var origin: Interaction.Origin = .direct(UUID())
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        allowedTouchTypes = [.direct]
        delaysPrimaryMouseButtonEvents = false
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }
    override func touchesBegan(with event: NSEvent) {
        let incoming = Interaction.Origin.direct(UUID())
        guard identity == nil, let view = view as? KeyView,
            let touch = event.touches(matching: .began, in: view).first,
            view.down(incoming, touch.location(in: view))
        else { return }
        origin = incoming
        identity = touch.identity
        state = .began
    }
    override func touchesMoved(with event: NSEvent) {
        guard let view = view as? KeyView, let identity,
            let touch = event.touches(matching: .moved, in: view).first(where: { identity.isEqual($0.identity) })
        else { return }
        view.events?.move(origin, view.screen(touch.location(in: view)))
        state = .changed
    }
    override func touchesEnded(with event: NSEvent) { lift(event, cancelled: false) }
    override func touchesCancelled(with event: NSEvent) { lift(event, cancelled: true) }
    private func lift(_ event: NSEvent, cancelled: Bool) {
        guard let view = view as? KeyView, let identity else { return }
        let touches = event.touches(matching: cancelled ? .cancelled : .ended, in: view)
        let touch = touches.first { identity.isEqual($0.identity) }
        guard touch != nil || event.touches(matching: .touching, in: view).isEmpty else { return }
        self.identity = nil
        let location = touch.map { view.screen($0.location(in: view)) }
        view.events?.end(origin, cancelled ? nil : location)
        state = cancelled ? .cancelled : .ended
    }
    override func reset() {
        if identity != nil {
            identity = nil
            (view as? KeyView)?.events?.end(origin, nil)
        }
        super.reset()
    }
}

@MainActor final class KeyView: NSView {
    let id: ControlID
    weak var events: PadEvents?
    private var trackingMouse = false
    private var config = Configuration()
    private var symbolOffset: CGFloat = 0
    private var active = false
    private var voicePhase = Interaction.VoicePhase.idle
    private var progress: Double?
    private var time: TimeInterval = 0
    private var symbolCache: (String, NSImage)?

    init(_ id: ControlID, events: PadEvents) {
        self.id = id
        self.events = events
        super.init(frame: .zero)
        allowedTouchTypes = [.direct]
        addGestureRecognizer(DirectTouch())
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(id.caption(config))
        toolTip = id.caption(config)
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func accessibilityPerformPress() -> Bool {
        events?.perform(id)
        return true
    }
    override func rightMouseDown(with event: NSEvent) { events?.settings() }

    func screen(_ point: CGPoint) -> CGPoint {
        window?.convertPoint(toScreen: convert(point, to: nil)) ?? point
    }
    func down(_ origin: Interaction.Origin, _ point: CGPoint) -> Bool {
        guard bounds.contains(point), !isHidden else { return false }
        return events?.begin(id, origin, screen(point)) ?? false
    }
    override func mouseDown(with event: NSEvent) {
        trackingMouse = down(.mouse, convert(event.locationInWindow, from: nil))
    }
    override func mouseDragged(with event: NSEvent) {
        if trackingMouse { events?.move(.mouse, screen(convert(event.locationInWindow, from: nil))) }
    }
    override func mouseUp(with event: NSEvent) {
        guard trackingMouse else { return }
        trackingMouse = false
        events?.end(.mouse, screen(convert(event.locationInWindow, from: nil)))
    }
    override func resetCursorRects() {
        if id == .grip && !config.locked { addCursorRect(bounds, cursor: active ? .closedHand : .openHand) }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        symbolCache = nil
        needsDisplay = true
    }
    func configure(_ newValue: Configuration, offsetX: CGFloat) {
        guard newValue != config || offsetX != symbolOffset else { return }
        symbolOffset = offsetX
        if config.sizePercent != newValue.sizePercent { symbolCache = nil }
        config = newValue
        toolTip = id.caption(newValue)
        setAccessibilityLabel(id.caption(newValue))
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }
    func update(_ interaction: Interaction, now: Double) {
        let selected = interaction.active == id
        if selected != active {
            active = selected
            needsDisplay = true
            if id == .grip { window?.invalidateCursorRects(for: self) }
        }
        guard id == .voice else { return }
        let next = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : interaction.progress(now)
        if next != progress || voicePhase != interaction.voice || interaction.voice != .idle {
            time = now
            progress = next
            voicePhase = interaction.voice
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let ink = NSColor(white: dark ? 0.98 : 0.09, alpha: 1)
        let c = bounds.center
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        // Scale all vector artwork about its design center, independently
        // from the finger target. This includes custom labels and the timer.
        let scale = config.scale
        let context = NSGraphicsContext.current?.cgContext
        context?.translateBy(x: c.x + symbolOffset, y: c.y)
        context?.scaleBy(x: scale, y: scale)
        context?.translateBy(x: -c.x, y: -c.y)
        if active {
            ink.withAlphaComponent(0.07).setFill()
            let diameter = min(bounds.width, bounds.height) / scale - 6
            NSBezierPath(ovalIn: CGRect(center: c, width: diameter, height: diameter)).fill()
        }
        if config.transparency > 55 {
            let shadow = NSShadow()
            shadow.shadowBlurRadius = 2
            shadow.shadowOffset = .zero
            shadow.shadowColor = NSColor(white: dark ? 0 : 1, alpha: 0.92)
            shadow.set()
        }
        ink.setFill()
        switch id {
        case .voice:
            let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            for index in 0..<5 {
                let base = [8.0, 16, 23, 16, 8][index]
                let factor =
                    voicePhase == .pressed && motion ? 0.85 + 0.36 * sin(time * 13 + Double(index) * 2.25) : 1
                let center = CGPoint(x: c.x + CGFloat(index - 2) * 4.7, y: c.y)
                let r = CGRect(center: center, width: 2.3, height: base * factor)
                NSBezierPath(roundedRect: r, xRadius: 1.15, yRadius: 1.15).fill()
            }
            if let progress {
                let arc = NSBezierPath()
                arc.lineWidth = 1
                arc.lineCapStyle = .round
                arc.appendArc(
                    withCenter: c, radius: 20, startAngle: 90 - 360 * progress,
                    endAngle: 90)
                ink.withAlphaComponent(0.47).setStroke()
                arc.stroke()
            } else if voicePhase != .idle {
                let phase = voicePhase == .pressed ? 1.0 : 0.4
                let ring = NSBezierPath(ovalIn: CGRect(center: c, width: 41, height: 41))
                ink.withAlphaComponent(phase * 0.58).setStroke()
                ring.lineWidth = 1.35
                ring.stroke()
            }
        case .grip where !config.locked:
            ink.withAlphaComponent(0.68).setFill()
            for dx in [-3, 3] {
                for dy in [-6, 0, 6] {
                    let center = CGPoint(x: c.x + CGFloat(dx), y: c.y + CGFloat(dy))
                    NSBezierPath(ovalIn: CGRect(center: center, width: 3, height: 3)).fill()
                }
            }
        case .grip: drawIcon("lock", pointSize: 16)
        case .delete: drawIcon("delete.left", pointSize: 18.5)
        case .enter: drawIcon("return", pointSize: 19)
        case .pin: drawIcon(config.locked ? "pin.fill" : "pin", pointSize: 17)
        case .collapse: drawIcon("chevron.down", pointSize: 16)
        case .shortcut(let i):
            let action = config.slots[i].action
            if action.id == "custom" {
                let text = action.title as NSString
                var size: CGFloat = 16
                func attributes() -> [NSAttributedString.Key: Any] {
                    [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: ink]
                }
                while size > 9 && text.size(withAttributes: attributes()).width > bounds.width / scale - 6 {
                    size -= 0.5
                }
                let measured = text.size(withAttributes: attributes())
                text.draw(
                    at: CGPoint(x: c.x - measured.width / 2, y: c.y - measured.height / 2),
                    withAttributes: attributes())
            } else {
                drawIcon(action.symbol, pointSize: 21)
            }
        }
    }

    private func drawIcon(_ symbol: String, pointSize: CGFloat) {
        let scale = config.scale
        if symbolCache?.0 != symbol {
            let config = NSImage.SymbolConfiguration(pointSize: pointSize * scale, weight: .regular)
                .applying(.init(paletteColors: [NSColor.labelColor]))
            if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(config)
            {
                symbolCache = (symbol, icon)
            } else {
                symbolCache = nil
            }
        }
        guard let icon = symbolCache?.1 else { return }
        // Let AppKit rasterize SF Symbols at the final size, avoiding a
        // second resampling pass at fractional display sizes.
        let context = NSGraphicsContext.current?.cgContext
        context?.translateBy(x: bounds.midX, y: bounds.midY)
        context?.scaleBy(x: 1 / scale, y: 1 / scale)
        let rect = CGRect(center: .zero, width: icon.size.width, height: icon.size.height)
        icon.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    }
}

@MainActor final class FloatingPanel: NSPanel {
    override var canBecomeMain: Bool { false }
    override var canBecomeKey: Bool { false }
    let pad: PadBackground
    private(set) var buttons: [ControlID: KeyView] = [:]
    init(_ ids: [ControlID], events: PadEvents) {
        pad = PadBackground(frame: NSRect(x: 0, y: 0, width: 54, height: 54))
        super.init(
            contentRect: pad.bounds, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        isFloatingPanel = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        canBecomeVisibleWithoutLogin = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentView = pad
        for id in ids {
            let button = KeyView(id, events: events)
            buttons[id] = button
            pad.addSubview(button)
        }
    }

    func present(frame: CGRect, layout: Layout, config: Configuration, animating: Bool = false) {
        if self.frame != frame { setFrame(frame, display: false, animate: false) }
        let noBackdrop = layout.mode == .wheel && buttons[.voice] != nil
        let opacity = noBackdrop ? 0.0 : (100 - config.transparency) / 100
        if hasShadow != (opacity > 0.05) { hasShadow = opacity > 0.05 }
        pad.setOpacity(opacity)
        for (id, view) in buttons {
            guard let key = layout.keys.first(where: { $0.id == id }), frame.contains(key.frame) else {
                view.isHidden = true
                continue
            }
            view.isHidden = false
            view.frame = key.frame.offsetBy(dx: -frame.minX, dy: -frame.minY)
            view.configure(config, offsetX: key.offsetX)
        }
        if !isVisible { orderFrontRegardless() }
        if !animating { invalidateShadow() }
    }
}

@MainActor final class PadBackground: NSView {
    private let material: NSView
    private var opacity = -1.0
    override init(frame frameRect: NSRect) {
        #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                let glass = NSGlassEffectView(frame: frameRect)
                glass.style = .regular
                glass.cornerRadius = frameRect.height / 2
                #if compiler(>=6.4)
                    if #available(macOS 27.0, *) { glass.effectIsInteractive = false }
                #endif
                material = glass
            } else {
                material = Self.frostedView()
            }
        #else
            material = Self.frostedView()
        #endif
        super.init(frame: frameRect)
        wantsLayer = true
        addSubview(material)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(refreshMaterial),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    private static func frostedView() -> NSView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.state = .active
        view.blendingMode = .behindWindow
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        return view
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }
    override func layout() {
        super.layout()
        material.frame = bounds
        #if compiler(>=6.2)
            if #available(macOS 26.0, *), let glass = material as? NSGlassEffectView {
                glass.cornerRadius = bounds.height / 2
                return
            }
        #endif
        material.layer?.cornerRadius = bounds.height / 2
    }
    func setOpacity(_ value: Double) {
        guard value != opacity else { return }
        opacity = value
        refreshMaterial()
    }
    @objc private func refreshMaterial() {
        guard opacity >= 0 else { return }
        // Keep icons as siblings, so neither blur nor alpha can dim them.
        material.alphaValue = 2 * opacity * (1 - opacity)
        material.isHidden =
            opacity == 0 || opacity == 1 || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        // WindowServer passes truly empty pixels through to other apps. Keep
        // one alpha step in the hit shape even at full transparency. This
        // never covers the spaces between the individual wheel windows.
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSColor(white: dark ? 0.12 : 1, alpha: max(1.0 / 255.0, opacity)).setFill()
        path.fill()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
