#if DEBUG
    import AppKit
    import SwiftUI

    extension Interaction.Origin {
        static let finger = Self.direct(UUID())
    }

    /// Runs in the debug bundle only. No global event posting, real IME changes,
    /// microphone access or clipboard writes. Exercise the actual AppKit windows.
    @MainActor enum NativeCheck {
        final class LocalOutput: OutputPress {
            let chord: Chord
            let target: LocalTarget
            init(chord: Chord, target: LocalTarget) {
                self.chord = chord
                self.target = target
            }
            func start() { target.events.append("start") }
            func keyDown() {
                target.events.append(chord.display)
                if chord == Chord(mask: 0, key: "⌫") { target.editor.deleteBackward(nil) }
                if chord == Chord(mask: 0, key: "↩") { target.editor.insertNewline(nil) }
            }
            func release() { target.events.append("release") }
        }
        final class LocalTarget: Target {
            var events: [String] = []
            let editor: NSTextView
            var sourceID = SystemAccess.doubaoID
            init(editor: NSTextView) { self.editor = editor }
            func selectVoice() throws { throw InputIssue.unavailable }
            func validate(editor: Bool) throws {
                if self.editor.window?.firstResponder !== self.editor { throw InputIssue.focus }
            }
            func output(_ chord: Chord) throws -> OutputPress { LocalOutput(chord: chord, target: self) }
        }
        static func rest(_ seconds: Double = 0.32) async { try? await Task.sleep(for: .seconds(seconds)) }
        static func require(_ condition: Bool, _ name: String) {
            print(condition ? "PASS \(name)" : "FAIL \(name)")
            if !condition {
                fflush(stdout)
                exit(2)
            }
        }
        static func snap(_ window: NSWindow, _ filename: String) {
            guard let path = ProcessInfo.processInfo.environment["YUDI_CHECK_DIR"],
                let view = window.contentView?.superview
            else { return }
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: image)
            try? image.representation(using: .png, properties: [:])?.write(
                to:
                    URL(fileURLWithPath: path).appendingPathComponent(filename + ".png"))
        }
        /// Render only the app's views. No WindowServer capture or other windows
        /// are needed to check the spacing and contrast of the individual targets.
        static func snapWheel(_ overlay: Overlay, _ name: String) {
            guard let path = ProcessInfo.processInfo.environment["YUDI_CHECK_DIR"] else { return }
            let panels = Array(overlay.radial.values)
            let area = panels.reduce(CGRect.null) { $0.union($1.frame) }.insetBy(dx: -24, dy: -24)
            let dark = overlay.bar.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let parts = panels.map { panel -> (NSBitmapImageRep, CGRect) in
                let view = panel.pad
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
                return (rep, panel.frame.offsetBy(dx: -area.minX, dy: -area.minY))
            }
            guard
                let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(area.width * 2),
                    pixelsHigh: Int(area.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { return }
            bitmap.size = area.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSColor(white: dark ? 0.21 : 0.87, alpha: 1).setFill()
            NSBezierPath(rect: CGRect(origin: .zero, size: area.size)).fill()
            for (image, rect) in parts {
                _ = image.draw(
                    in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                    respectFlipped: false, hints: nil)
            }
            NSGraphicsContext.restoreGraphicsState()
            try? bitmap.representation(using: .png, properties: [:])?.write(
                to:
                    URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
        }
        // Validate cross-process AX focus with a dedicated helper. Even if focus
        // changes unexpectedly, key events can only reach the known helper PID.
        static func verifyExternalEditing() async {
            guard SystemAccess.allowed, SystemAccess.unlocked,
                let dir = ProcessInfo.processInfo.environment["YUDI_CHECK_DIR"]
            else {
                print("SKIP cross-app check: no permission or interactive session")
                return
            }
            let root = URL(fileURLWithPath: dir)
            let result = root.appendingPathComponent(UUID().uuidString)
            let host = Process()
            host.executableURL = root.appendingPathComponent("YudiTestHost")
            host.arguments = [result.path]
            do { try host.run() } catch {
                require(false, "launch local host \(error)")
                return
            }
            let pid = host.processIdentifier
            defer {
                if host.isRunning { host.terminate() }
                try? FileManager.default.removeItem(at: result)
            }
            func ready(_ value: String) async -> Bool {
                for _ in 0..<50 {
                    await rest(0.05)
                    if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                        (try? String(contentsOf: result, encoding: .utf8)) == value
                    {
                        return true
                    }
                }
                return false
            }
            require(await ready("ready"), "local second editor frontmost")
            await rest(0.25)
            let client = MacTarget { false }
            client.deliveryForTest = { event in if host.isRunning { event.postToPid(pid) } }
            do {
                try client.tap(.resolve("del"))
                require(await ready("deleted"), "cross-app AX and scoped CGEvent delete")
                try client.tap(.resolve("ret"))
                require(await ready("moved"), "cross-app AX and scoped CGEvent return")
                do {
                    try client.validate(editor: true)
                    require(false, "cross-app switched field should not pass")
                } catch InputIssue.focus {
                    require(true, "cross-app switched field stops held key")
                }
            } catch { require(false, "external editor \(error)") }
        }
        static func run(_ runtime: AppDelegate) async {
            await rest()
            print(
                "AX granted:", SystemAccess.allowed, "Doubao enabled:", SystemAccess.doubao != nil,
                "unlocked:", SystemAccess.unlocked)
            let known = ActionInfo.all.map(\.symbol) + ["pin", "return", "waveform", "lock", "chevron.down"]
            for symbol in known where NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil {
                require(false, "Unsupported SF Symbol: \(symbol)")
            }
            runtime.trial()
            await rest(0.6)
            guard let trial = runtime.setup else { exit(3) }
            let editor = trial.testEditor
            snap(trial.testWindow, "trial")
            if SystemAccess.allowed {
                // Exercise the actual CGEvent path, strictly addressed to this app's
                // own blank trial editor, with no global keyboard or voice commands.
                func localKey(_ key: String) async {
                    guard trial.focused else { return }
                    guard let press = try? EventPress(Chord(mask: 0, key: key), post: { $0.postToPid(getpid()) })
                    else { return }
                    press.start()
                    press.keyDown()
                    press.release()
                    await rest(0.2)
                }
                editor.string = "测试输入"
                editor.setSelectedRange(NSRange(location: 4, length: 0))
                await localKey("⌫")
                require(editor.string == "测试输", "CGEvent to test process only: delete")
                await localKey("↩")
                require(editor.string == "测试输\n", "CGEvent to test process only: return")
                editor.string = ""
            }
            let target = LocalTarget(editor: editor)
            var clipboardGeneration = 5
            let overlay = Overlay(
                model: runtime.model, clipboardGeneration: { clipboardGeneration }, target: { target })
            overlay.show()
            await rest()
            let machine = overlay.interaction
            func touch(_ id: ControlID, wait: Double = 0.05) async {
                guard let rect = overlay.layout.rect(id) else {
                    require(false, "missing target")
                    return
                }
                require(overlay.begin(id, .finger, rect.center), "finger-down \(id)")
                await rest(wait)
                overlay.end(.finger, rect.center)
            }
            require(
                overlay.bar.isVisible && !overlay.bar.canBecomeKey && trial.focused,
                "nonactivating window, trial first responder")
            let originalAnchor = overlay.layout.anchor
            for percent in Configuration.sizes {
                runtime.model.value.sizePercent = percent
                await rest(0.16)
                let s = CGFloat(percent) / 100
                require(
                    overlay.bar.frame.size == CGSize(width: (102 * s).rounded(), height: (56 * s).rounded()),
                    "live resize to \(percent)%")
                require(
                    overlay.layout.anchor == originalAnchor && trial.focused,
                    "anchor and focus at \(percent)%")
                for id in [ControlID.grip, .voice] {
                    let key = overlay.layout.rect(id)!
                    let point = CGPoint(x: key.midX, y: key.maxY - 4)
                    let local = overlay.bar.convertPoint(fromScreen: point)
                    require(
                        overlay.bar.pad.hitTest(local) === overlay.bar.buttons[id]
                            && NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
                                == overlay.bar.windowNumber,
                        "touch padding at \(percent)% \(id)")
                }
                snap(overlay.bar, "compact-\(percent)")
            }
            runtime.model.value.sizePercent = Configuration.defaultSize
            await rest(0.16)
            snap(overlay.bar, "compact")
            func mouseClick(_ key: ControlID) {
                let window = overlay.bar
                let local = window.convertPoint(fromScreen: overlay.layout.rect(key)!.center)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = NSEvent.mouseEvent(
                        with: type, location: local, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil,
                        eventNumber: 1, clickCount: 1, pressure: 1)!
                    window.sendEvent(event)
                }
            }
            mouseClick(.grip)
            await rest()
            require(machine.mode == .edit && trial.focused, "native mouse routing, no focus theft")
            mouseClick(.grip)
            await rest()
            require(machine.mode == .compact, "mouse re-fold")

            for v in [0.0, 30, 100] {
                runtime.model.value.transparency = v
                await rest(0.21)
                for id in [ControlID.voice, .grip] {
                    let pt = overlay.layout.rect(id)!.center
                    let local = overlay.bar.convertPoint(fromScreen: pt)
                    let scale = runtime.model.value.scale
                    let edge = CGPoint(x: pt.x + 17 * scale, y: pt.y + 14 * scale)
                    let windowNumber = NSWindow.windowNumber(at: edge, belowWindowWithWindowNumber: 0)
                    require(windowNumber == overlay.bar.windowNumber, "WindowServer hit at \(Int(v))% \(id)")
                    require(overlay.bar.pad.hitTest(local) === overlay.bar.buttons[id], "hit at \(Int(v))% \(id)")
                }
            }
            runtime.model.value.transparency = 30
            let anchor = overlay.layout.anchor
            await touch(.voice, wait: 0.62)
            await rest()
            require(target.events == ["start", "⌃Z", "release"], "single down/up for voice")
            require(machine.mode == .edit && overlay.layout.anchor == anchor, "edit controls after release")
            require(overlay.bar.frame.size == CGSize(width: 103, height: 28), "50% editor size")
            snap(overlay.bar, "expanded")
            editor.string = "测试文稿"
            editor.setSelectedRange(NSRange(location: 4, length: 0))
            await touch(.delete)
            require(editor.string == "测试文", "deletion in local editor")
            await touch(.enter)
            require(editor.string == "测试文\n", "return in local editor")
            await touch(.voice)
            await rest()
            require(machine.mode == .wheel && overlay.radial.count == 14, "wheel and actions")
            snapWheel(overlay, "wheel")
            runtime.model.value.transparency = 100
            await rest(0.2)
            for (id, panel) in overlay.radial {
                require(
                    panel.isVisible && !panel.canBecomeKey && panel.buttons[id]?.isHidden == false,
                    "visible \(id)")
                let offset = panel.frame.width * 0.28
                let testPoint = CGPoint(x: panel.frame.midX + offset, y: panel.frame.midY + offset)
                require(
                    NSWindow.windowNumber(at: testPoint, belowWindowWithWindowNumber: 0) == panel.windowNumber,
                    "transparent wheel hit \(id)")
            }
            let gap = CGPoint(
                x: overlay.layout.anchor.x, y: overlay.layout.anchor.y + 50 * runtime.model.value.scale)
            let hit = NSWindow.windowNumber(at: gap, belowWindowWithWindowNumber: 0)
            require(overlay.radial.values.allSatisfy { $0.windowNumber != hit }, "gap hits underlying window")
            runtime.model.value.transparency = 30
            require(trial.focused, "editor focus survives expansion")
            await touch(.shortcut(0))
            await rest()
            require(
                machine.mode == .edit && target.events.suffix(3) == ["start", "⌘A", "release"], "selection command"
            )
            let start = ProcessInfo.processInfo.systemUptime
            while machine.mode != .compact && ProcessInfo.processInfo.systemUptime - start < 5 { await rest(0.1) }
            await rest()
            require(
                machine.mode == .compact && !overlay.bar.buttons[.grip]!.isHidden
                    && overlay.bar.buttons[.enter]!.isHidden, "real idle timer")
            let grip = overlay.layout.rect(.grip)!.center
            _ = overlay.begin(.grip, .finger, grip)
            let dragged = CGPoint(x: grip.x - 70, y: grip.y + 33)
            overlay.move(.finger, dragged)
            overlay.end(.finger, dragged)
            require(overlay.layout.anchor.x == anchor.x - 70 && runtime.model.value.pos != nil, "drag and save")
            overlay.perform(.voice)
            require(machine.mode == .wheel && machine.contact == nil, "accessibility activation is a single tap")
            await touch(.pin)
            require(runtime.model.value.locked, "pin position")
            await touch(.pin)
            require(!runtime.model.value.locked, "unlock position")
            let oldCount = target.events.count
            await touch(.shortcut(3))
            require(
                !overlay.bar.isVisible && overlay.radial.values.allSatisfy { !$0.isVisible }
                    && oldCount == target.events.count, "hide before screenshot shortcut")
            await rest()
            require(
                target.events.suffix(3) == ["start", "⌃⇧⌘3", "release"], "screenshot sent to fake target only")
            clipboardGeneration += 1
            await rest(0.25)
            require(overlay.bar.isVisible && machine.mode == .compact, "restore after clipboard change")
            runtime.model.value.slots[3].type = "region"
            overlay.perform(.voice)
            await touch(.shortcut(3))
            await rest()
            require(
                !overlay.bar.isVisible && target.events.suffix(3) == ["start", "⌃⇧⌘4", "release"],
                "region screenshot waits for a result")
            overlay.show()
            await rest(0.22)
            require(overlay.bar.isVisible, "reopening restores a cancelled region selection")
            runtime.model.value.slots = Configuration().slots
            overlay.perform(.voice)
            await rest()
            overlay.hide()
            require(
                !overlay.bar.isVisible && overlay.radial.values.allSatisfy { !$0.isVisible }, "hide entire wheel")
            print("Settings bridge:", runtime.preferences != nil)
            runtime.openPreferences()
            await rest(0.9)
            guard let preferences = NSApp.windows.first(where: { $0.isVisible && $0.toolbar?.items.count == 3 })
            else {
                require(false, "native settings window")
                return
            }
            for i in 0..<3 {
                runtime.model.pane = i
                await rest(0.48)
                snap(preferences, "settings-\(i)")
                print("pane \(i)", preferences.title)
            }
            preferences.close()
            await rest()
            runtime.openPreferences()
            await rest(0.5)
            require(runtime.model.pane == 2 && preferences.isVisible, "restore last settings pane")
            preferences.close()
            await verifyExternalEditing()
            print("PASS native interaction verification complete")
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
#endif
