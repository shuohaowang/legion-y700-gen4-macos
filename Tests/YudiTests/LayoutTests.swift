import Carbon
import XCTest

@testable import Yudi

final class LayoutTests: XCTestCase {
    func testScaledTargetsAtAllSizesAndScreenEdges() throws {
        let area = CGRect(x: -800, y: 24, width: 800, height: 1232)
        for percent in Configuration.sizes {
            let scale = CGFloat(percent) / 100
            for x in [area.minX - 100, area.minX, area.midX, area.maxX - 93, area.maxX + 100] {
                for y in [area.minY, area.midY, area.maxY] {
                    let point = CGPoint(x: x, y: y)
                    let bar = Layout(.compact, preferred: point, area: area, scale: scale)
                    let edit = Layout(.edit, preferred: point, area: area, scale: scale)
                    let wheel = Layout(.wheel, preferred: point, area: area, scale: scale)
                    XCTAssertEqual(bar.anchor, edit.anchor)
                    XCTAssertEqual(bar.rect(.voice), edit.rect(.voice))
                    XCTAssertEqual(bar.rect(.grip), edit.rect(.grip))
                    XCTAssertEqual(
                        bar.footprint.size, CGSize(width: (102 * scale).rounded(), height: (56 * scale).rounded()))
                    for layout in [bar, edit, wheel] {
                        XCTAssertTrue(area.insetBy(dx: 8, dy: 8).contains(layout.footprint))
                        for key in layout.keys {
                            XCTAssertTrue(layout.footprint.contains(key.frame))
                            XCTAssertGreaterThanOrEqual(min(key.frame.width, key.frame.height), 50 * scale - 0.01)
                            XCTAssertTrue(
                                key.frame.contains(CGPoint(x: key.frame.midX + key.offsetX, y: key.frame.midY)))
                            for other in layout.keys where other.id != key.id {
                                XCTAssertFalse(other.frame.intersects(key.frame))
                            }
                        }
                    }
                    let voice = try XCTUnwrap(edit.keys.first { $0.id == .voice })
                    XCTAssertEqual(voice.frame.midX + voice.offsetX, edit.anchor.x, accuracy: 0.001)
                    for i in 0..<8 {
                        let center = try XCTUnwrap(wheel.rect(.shortcut(i))).center
                        XCTAssertEqual(
                            hypot(center.x - wheel.anchor.x, center.y - wheel.anchor.y), 100 * scale, accuracy: 1)
                    }
                }
            }
        }
    }
    @MainActor func testOldSettingsAndResizePersistence() async throws {
        let domain = "app.yudi.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        var legacy = Configuration()
        legacy.delay = 3.5
        legacy.transparency = 83
        legacy.locked = true
        legacy.pos = [0.96, 0.17]
        legacy.voice = Chord(mask: 3, key: "V")
        legacy.slots[4] = Slot(type: "custom", mask: 12, key: "F5")
        let data = try JSONEncoder().encode(legacy)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("savedSize"))
        defaults.set(data, forKey: "settings.v1")
        let model = Model(defaults: defaults)
        XCTAssertEqual(model.value, legacy)
        XCTAssertEqual(model.value.sizePercent, 50)
        XCTAssertTrue(model.value.weChatCompatibility)
        model.value.weChatCompatibility = false
        let optedOut = Model(defaults: defaults)
        XCTAssertFalse(optedOut.value.weChatCompatibility)
        XCTAssertEqual(optedOut.value.voice, legacy.voice)
        XCTAssertEqual(optedOut.value.slots, legacy.slots)
        model.value.weChatCompatibility = true
        XCTAssertEqual(Model(defaults: defaults).value, legacy)
        for percent in Configuration.sizes {
            model.value.sizePercent = percent
            var restored = Model(defaults: defaults).value
            XCTAssertEqual(restored.sizePercent, percent)
            restored.sizePercent = Configuration.defaultSize
            XCTAssertEqual(restored, legacy)
        }
        legacy.sizePercent = 0
        XCTAssertFalse(legacy.isValid)
    }
    func testFitsRotationsAndSecondaryDisplays() {
        for area in [
            CGRect(x: 0, y: 28, width: 1512, height: 910),
            CGRect(x: -800, y: -100, width: 800, height: 1280),
            CGRect(x: 0, y: 0, width: 1280, height: 800),
            CGRect(x: 2500, y: 12, width: 360, height: 395),
        ] {
            for x in [area.minX - 800, area.minX, area.midX, area.maxX, area.maxX + 400] {
                for y in [area.minY - 25, area.midY, area.maxY + 30] {
                    for mode in [Mode.compact, .edit, .wheel] {
                        let l = Layout(mode, preferred: CGPoint(x: x, y: y), area: area)
                        XCTAssertEqual(l.keys.count, mode == .compact ? 2 : mode == .edit ? 4 : 14)
                        for key in l.keys {
                            XCTAssertTrue(area.contains(key.frame))
                            XCTAssertGreaterThanOrEqual(min(key.frame.width, key.frame.height), 44)
                            if let rect = l.backing { XCTAssertTrue(rect.contains(key.frame)) }
                            for other in l.keys where other.id != key.id {
                                XCTAssertFalse(other.frame.intersects(key.frame))
                            }
                        }
                    }
                }
            }
        }
    }
    func testRightEdgeAndVoiceAnchor() {
        let area = CGRect(x: 0, y: 0, width: 1280, height: 800)
        for point in [CGPoint.zero, CGPoint(x: 1280, y: 800), area.center] {
            let s = Layout(.compact, preferred: point, area: area)
            let e = Layout(.edit, preferred: point, area: area)
            XCTAssertEqual(s.rect(.voice), e.rect(.voice))
            XCTAssertEqual(s.rect(.grip), e.rect(.grip))
            XCTAssertEqual(e.rect(.delete)!.minX < e.anchor.x, point.x == 1280)
        }
    }
    func testWheelPositionsAndRatio() {
        let a = CGRect(x: 25, y: -600, width: 800, height: 1280)
        var cfg = Configuration()
        cfg.pos = Layout.save(a.center, on: a)
        XCTAssertEqual(Layout.position(cfg, on: a), a.center)
        let l = Layout(.wheel, preferred: a.center, area: a)
        XCTAssertGreaterThan(l.rect(.shortcut(0))!.midY, a.midY)
        XCTAssertEqual(l.rect(.shortcut(0))!.midX, a.midX)
        XCTAssertEqual(l.rect(.shortcut(2))!.midX, a.midX + 100)
        XCTAssertEqual(l.rect(.shortcut(6))!.midX, a.midX - 100)
    }
    func testDefaultsAndMappings() {
        let config = Configuration()
        XCTAssertEqual(config.voice.display, "⌃Z")
        XCTAssertEqual(config.slots.map(\.type), ["all", "copy", "paste", "shot", "undo", "redo", "cut", "line"])
        XCTAssertEqual(config.slots[3].shortcut, "⌃⇧⌘3")
        XCTAssertEqual(ActionInfo.resolve("region").command, "⌃⇧⌘4")
        XCTAssertEqual(Chord.keys.count, Chord.map.count)
        XCTAssertEqual(Set(Chord.map.values).count, Chord.map.count)
        XCTAssertEqual(Chord.map["Z"], CGKeyCode(kVK_ANSI_Z))
        XCTAssertEqual(Chord.map["F10"], CGKeyCode(kVK_F10))
        XCTAssertEqual(Chord.map["↓"], CGKeyCode(kVK_DownArrow))
        XCTAssertEqual(Chord.map["⌫"], CGKeyCode(kVK_Delete))
    }
    @MainActor func testStoreAndRestore() async {
        let domain = "app.yudi.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let first = Model(defaults: defaults)
        first.pane = 2
        first.value.pos = [0.42, 0.11]
        first.value.screen = 1
        first.value.locked = true
        first.value.voice = Chord(mask: 10, key: "C")
        first.value.slots[4] = Slot(type: "custom", mask: 3, key: "F2")
        for i in 0...100 {
            first.value.transparency = Double(i)
            XCTAssertEqual(Model(defaults: defaults).value.transparency, Double(i))
        }
        let second = Model(defaults: defaults)
        XCTAssertEqual(first.value, second.value)
        XCTAssertEqual(second.pane, 2)
        second.resetPosition()
        XCTAssertNil(second.value.pos)
        XCTAssertNil(second.value.screen)
        defaults.set(Data("bad data".utf8), forKey: "settings.v1")
        XCTAssertEqual(Model(defaults: defaults).value, Configuration())
    }
    func testRejectInvalidPreferences() {
        var c = Configuration()
        c.voice.key = "INVALID"
        XCTAssertFalse(c.isValid)
        c = Configuration()
        c.delay = 0
        XCTAssertFalse(c.isValid)
        c = Configuration()
        c.pos = [0.8]
        XCTAssertFalse(c.isValid)
        c = Configuration()
        c.slots.removeLast()
        XCTAssertFalse(c.isValid)
        c = Configuration()
        c.slots[3].type = "not a shortcut"
        XCTAssertFalse(c.isValid)
        c = Configuration()
        c.transparency = 101
        XCTAssertFalse(c.isValid)
    }
}
