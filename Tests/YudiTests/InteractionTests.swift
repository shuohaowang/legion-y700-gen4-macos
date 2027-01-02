import AppKit
import Carbon
import XCTest

@testable import Yudi

@MainActor private final class FakeTarget: Target {
    var recorded: [String] = []
    var sourceID = SystemAccess.doubaoID
    var fail: InputIssue?
    var selectError: InputIssue?
    var selected = 0
    func validate(editor: Bool) throws { if let fail { throw fail } }
    func selectVoice() throws {
        selected += 1
        if let selectError { throw selectError }
    }
    func output(_ chord: Chord) throws -> OutputPress { FakePress(self, chord) }

    final class FakePress: OutputPress {
        let target: FakeTarget
        let chord: Chord
        init(_ target: FakeTarget, _ chord: Chord) {
            self.target = target
            self.chord = chord
        }
        func start() { target.recorded.append("start") }
        func keyDown() { target.recorded.append(chord.display) }
        func release() { target.recorded.append("release") }
    }
}
@MainActor private final class Simulation {
    let state = Interaction(config: Configuration())
    let target = FakeTarget()
    let rect = CGRect(x: 0, y: 0, width: 50, height: 50)
    var issues: [InputIssue] = []
    init() { state.problem = { [weak self] in self?.issues.append($0) } }
    func down(_ id: Yudi.ControlID = .voice, _ now: Double = 0) {
        XCTAssertTrue(state.down(id, origin: .finger, point: rect.center, rect: rect, now: now, target: target))
    }
    func up(_ now: Double) { state.up(rect.center, origin: .finger, now: now) }
    func tick(_ times: Double...) { times.forEach { state.tick($0) } }
    func start() {
        down()
        tick(0.27, 0.31)
        XCTAssertEqual(state.voice, .pressed)
    }
}

final class InteractionTests: XCTestCase {
    @MainActor func testQuickTapNeverSwitchesOrTypes() async {
        let s = Simulation()
        s.target.sourceID = "other"
        s.down()
        s.tick(0.26)
        s.up(0.269)
        XCTAssertEqual(s.state.mode, .wheel)
        XCTAssertTrue(s.target.recorded.isEmpty)
        XCTAssertEqual(s.target.selected, 0)
        s.down(.voice, 1)
        s.up(1.10)
        XCTAssertEqual(s.state.mode, .compact)
    }
    @MainActor func testDoubleDeliveryAndFingerOwnership() async {
        let s = Simulation()
        s.start()
        XCTAssertFalse(
            s.state.down(.voice, origin: .mouse, point: s.rect.center, rect: s.rect, now: 1, target: s.target))
        s.state.up(s.rect.center, origin: .mouse, now: 1.1)
        XCTAssertEqual(s.state.voice, .pressed)
        s.up(1.20)
        XCTAssertFalse(
            s.state.down(.enter, origin: .mouse, point: s.rect.center, rect: s.rect, now: 1.25, target: s.target))
        XCTAssertEqual(s.target.recorded, ["start", "⌃Z", "release"])
        XCTAssertEqual(s.state.mode, .edit)
        XCTAssertTrue(
            s.state.down(.enter, origin: .mouse, point: s.rect.center, rect: s.rect, now: 2, target: s.target))
        s.state.up(s.rect.center, origin: .finger, now: 2.05)
        XCTAssertEqual(s.state.active, .enter)
        s.state.up(s.rect.center, origin: .mouse, now: 2.1)
        XCTAssertEqual(s.target.recorded.suffix(3), ["start", "↩", "release"])
    }
    @MainActor func testStaleDirectTouchCannotFinishNewHold() async {
        let s = Simulation()
        let a = Interaction.Origin.direct(UUID())
        let b = Interaction.Origin.direct(UUID())
        XCTAssertTrue(
            s.state.down(.voice, origin: a, point: s.rect.center, rect: s.rect, now: 0, target: s.target))
        s.state.cancel(now: 0.1)
        XCTAssertTrue(
            s.state.down(.voice, origin: b, point: s.rect.center, rect: s.rect, now: 0.3, target: s.target))
        s.tick(0.6, 0.65)
        s.state.up(s.rect.center, origin: a, now: 0.7)
        XCTAssertEqual(s.state.voice, .pressed)
        s.state.up(s.rect.center, origin: b, now: 1.1)
        XCTAssertEqual(s.state.voice, .idle)
        XCTAssertEqual(s.target.recorded, ["start", "⌃Z", "release"])
    }
    @MainActor func testAllIdleDelaysAndResetOnLift() async {
        for duration in [3.0, 3.5, 4, 4.5, 5] {
            let s = Simulation()
            s.state.config.delay = duration
            s.down(.grip)
            s.up(0.1)
            XCTAssertEqual(s.state.mode, .edit)
            XCTAssertEqual(s.state.progress(0.1 + duration / 2)!, 0.5, accuracy: 0.0001)
            s.down(.enter, 2)
            s.tick(6, 7, 9)
            XCTAssertNil(s.state.deadline)
            s.up(10)
            XCTAssertEqual(s.target.recorded, ["start", "↩", "release"])
            s.tick(10 + duration - 0.01)
            XCTAssertEqual(s.state.mode, .edit)
            s.tick(10 + duration)
            XCTAssertEqual(s.state.mode, .compact)
            XCTAssertFalse(s.state.needsTicks)
        }
    }
    @MainActor func testLongHoldSingleKeyAndEarlyRelease() async {
        let s = Simulation()
        s.start()
        s.tick(1, 17, 50, 63, 70, 92)
        XCTAssertEqual(s.target.recorded, ["start", "⌃Z"])
        s.up(95)
        s.up(95)
        XCTAssertEqual(s.target.recorded, ["start", "⌃Z", "release"])
        XCTAssertEqual(s.state.mode, .edit)
        s.down(.voice, 100)
        s.tick(100.28)
        s.up(100.29)
        s.tick(140)
        XCTAssertEqual(s.target.recorded.suffix(2), ["start", "release"])
        XCTAssertEqual(s.state.mode, .compact)
    }
    @MainActor func testSwitchRequiresStabilityAndChangesAbort() async {
        let s = Simulation()
        s.target.sourceID = "ABC"
        s.down()
        s.tick(0.27, 0.4)
        XCTAssertEqual(s.target.selected, 1)
        s.target.sourceID = SystemAccess.doubaoID
        s.tick(0.5, 0.66)
        XCTAssertTrue(s.target.recorded.isEmpty)
        s.tick(0.72, 0.76)
        XCTAssertEqual(s.target.recorded, ["start", "⌃Z"])
        s.target.sourceID = "different"
        s.tick(1.2)
        XCTAssertEqual(s.target.recorded, ["start", "⌃Z", "release"])
        XCTAssertEqual(s.issues, [.sourceChanged])
        XCTAssertNil(s.state.active)
    }
    @MainActor func testSwitchAndPermissionFailures() async {
        let s = Simulation()
        s.target.sourceID = "ABC"
        s.down()
        s.tick(0.3)
        s.up(0.4)
        s.target.sourceID = SystemAccess.doubaoID
        s.tick(1, 2, 3)
        XCTAssertTrue(s.target.recorded.isEmpty)
        s.target.sourceID = "ABC"
        s.down(.voice, 4)
        s.tick(4.3, 7)
        XCTAssertEqual(s.issues, [.switchFailed])
        s.target.selectError = .missing
        s.down(.voice, 8)
        s.tick(8.4)
        XCTAssertEqual(s.issues.last, .missing)
        for issue in [InputIssue.focus, .secure, .editor, .noAccess, .retry, .held] {
            s.target.fail = issue
            s.down(.voice, 9)
            s.tick(9.3)
            XCTAssertEqual(s.issues.last, issue)
        }
        XCTAssertEqual(s.target.recorded, [])
    }
    @MainActor func testLostFocusTimeoutAndCancelReleaseKeys() async {
        for cause in ["focus", "timeout", "cancel", "slide", "missing-location"] {
            let s = Simulation()
            s.start()
            switch cause {
            case "focus":
                s.target.fail = .focus
                s.tick(1)
            case "timeout": s.tick(125)
            case "cancel": s.state.cancel(now: 1, fold: true)
            case "slide": s.state.move(CGPoint(x: -60, y: 0), origin: .finger, now: 1)
            default: s.state.up(nil, origin: .finger, now: 1)
            }
            s.up(126)
            XCTAssertEqual(s.target.recorded, ["start", "⌃Z", "release"])
            XCTAssertEqual(s.state.voice, .idle)
            XCTAssertNil(s.state.active)
        }
    }
    @MainActor func testEditedVoiceAndCustomShortcut() async {
        let s = Simulation()
        s.state.config.voice = .init(mask: 3, key: "V")
        s.start()
        s.up(1)
        XCTAssertEqual(s.target.recorded, ["start", "⌃⌥V", "release"])
        s.down(.voice, 2)
        s.up(2.1)
        s.state.config.slots[0] = Slot(type: "custom", mask: 10, key: "F3")
        s.down(.shortcut(0), 3)
        s.up(3.1)
        XCTAssertEqual(s.target.recorded.suffix(3), ["start", "⌥⌘F3", "release"])
        XCTAssertEqual(s.state.mode, .edit)
    }
    @MainActor func testSelectionThenDeleteRepeatAndReleaseOutside() async {
        let s = Simulation()
        s.down()
        s.up(0.1)
        s.down(.shortcut(0), 0.3)
        s.up(0.42)
        XCTAssertEqual(s.state.mode, .edit)
        s.down(.delete, 0.6)
        s.up(0.7)
        XCTAssertEqual(s.target.recorded, ["start", "⌘A", "release", "start", "⌫", "release"])
        s.down(.delete, 1)
        s.tick(1.1, 1.48, 1.60, 1.72)
        s.up(1.76)
        XCTAssertEqual(s.target.recorded.filter { $0 == "⌫" }.count, 4)
        s.down(.enter, 2)
        s.state.up(nil, origin: .finger, now: 2.1)
        s.down(.enter, 3)
        s.state.move(CGPoint(x: 60, y: 15), origin: .finger, now: 3.1)
        s.up(3.2)
        XCTAssertFalse(s.target.recorded.contains("↩"))
    }
    @MainActor func testGripLockAndTap() async {
        let s = Simulation()
        var moves = 0
        s.state.drag = { _, _ in moves += 1 }
        s.down(.grip)
        s.state.move(CGPoint(x: 35, y: 30), origin: .finger, now: 0.1)
        s.up(0.2)
        XCTAssertEqual(moves, 2)
        XCTAssertEqual(s.state.mode, .compact)
        s.state.config.locked = true
        s.down(.grip, 1)
        s.state.move(CGPoint(x: 35, y: 30), origin: .finger, now: 1.1)
        s.up(1.2)
        XCTAssertEqual(moves, 2)
        XCTAssertEqual(s.state.mode, .compact)
        s.down(.grip, 2)
        s.up(2.03)
        XCTAssertEqual(s.state.mode, .edit)
    }
    @MainActor func testScreenshotUsesDedicatedRoute() async {
        let s = Simulation()
        var shots: [String] = []
        s.state.screenshot = { a, _ in shots.append(a.command) }
        for id in ["shot", "region"] {
            s.down()
            s.up(0.1)
            s.state.config.slots[3].type = id
            s.down(.shortcut(3), 1)
            s.up(1.05)
            XCTAssertEqual(s.state.mode, .compact)
        }
        XCTAssertEqual(shots, ["⌃⇧⌘3", "⌃⇧⌘4"])
        XCTAssertTrue(s.target.recorded.isEmpty)
    }
    @MainActor func testEveryKeyBuildsBalancedRealCGEvents() async throws {
        for mask in 0...15 {
            for key in Chord.keys {
                let chord = Chord(mask: mask, key: key)
                var result: [CGEvent] = []
                let press = try EventPress(chord) { result.append($0) }
                press.start()
                press.keyDown()
                press.keyDown()
                press.release()
                press.release()
                let n = mask.nonzeroBitCount
                XCTAssertEqual(result.count, 2 * n + 2)
                let keys = result.map { Int($0.getIntegerValueField(.keyboardEventKeycode)) }
                XCTAssertEqual(keys, Array(keys.reversed()))
                XCTAssertEqual(keys[n], Int(chord.code!))
                XCTAssertEqual(result[n].type, .keyDown)
                XCTAssertEqual(result[n + 1].type, .keyUp)
                XCTAssertEqual(result.last?.flags, [])
                XCTAssertTrue(result.allSatisfy { $0.getIntegerValueField(.keyboardEventAutorepeat) == 0 })
            }
        }
    }
    @MainActor func testCancelledChordNeverPressesPrimaryKey() async throws {
        var result = [CGEvent]()
        let output = try EventPress(Chord()) { result.append($0) }
        output.start()
        output.release()
        output.keyDown()
        output.release()
        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result.allSatisfy { $0.getIntegerValueField(.keyboardEventKeycode) == Int64(kVK_Control) })
        XCTAssertTrue(result[0].flags.contains(.maskControl))
        XCTAssertTrue(result[1].flags.isEmpty)
    }
}
