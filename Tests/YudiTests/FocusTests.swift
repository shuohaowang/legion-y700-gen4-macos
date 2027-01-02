import ApplicationServices
import XCTest

@testable import Yudi

private final class Field: FocusElement {
    var attributes: [String: Any]
    var failingKey: String?
    var writable: [String: Bool] = [:]
    private(set) var queries = [String]()
    init(_ role: String, _ properties: [String: Any] = [:]) {
        attributes = properties
        attributes[kAXRoleAttribute] = role
    }
    static func == (lhs: Field, rhs: Field) -> Bool { lhs === rhs }
    func metadata(_ key: String) throws -> Any? {
        queries.append(key)
        if key == failingKey { throw CocoaError(.fileReadUnknown) }
        return attributes[key]
    }
    func isSettable(_ key: String) throws -> Bool? { writable[key] }
}

final class FocusTests: XCTestCase {
    private func opaqueWindow() -> Field {
        let buttons = ["AXCloseButton", "AXFullScreenButton", "AXMinimizeButton"].map {
            Field("AXButton", [kAXSubroleAttribute: $0])
        }
        return Field(
            "AXWindow",
            [
                kAXSubroleAttribute: "AXStandardWindow", kAXMainAttribute: true,
                kAXModalAttribute: false, kAXMinimizedAttribute: false, kAXFocusedAttribute: false,
                kAXChildrenAttribute: buttons,
            ])
    }

    private func application(_ window: Field) -> Field {
        Field(
            "AXApplication",
            [
                kAXFrontmostAttribute: true, kAXFocusedWindowAttribute: window, kAXMainWindowAttribute: window,
            ])
    }

    func testWeChatMissingFocusAllowsOnlyTheSameOpaqueMainWindow() throws {
        let window = opaqueWindow()
        let app = application(window)
        var session = FocusSession(application: app, bundleID: "com.tencent.xinWeChat", allowWeChat: true)
        for editor in [true, false, true, true] {
            try session.validate(editor: editor, chromium: false)
        }
        let forbidden = [
            kAXTitleAttribute, kAXValueAttribute, kAXSelectedTextAttribute, kAXSelectedTextRangeAttribute,
        ]
        for item in [app, window] + (window.attributes[kAXChildrenAttribute] as! [Field]) {
            XCTAssertTrue(Set(item.queries).isDisjoint(with: forbidden))
        }
        let other = opaqueWindow()
        app.attributes[kAXMainWindowAttribute] = other
        app.attributes[kAXFocusedWindowAttribute] = other
        XCTAssertThrowsError(try session.validate(editor: false, chromium: false)) {
            XCTAssertEqual($0 as? InputIssue, .focus)
        }
    }

    func testWindowCompatibilityIsRestrictedToWeChatAndCanBeDisabled() throws {
        for (id, allow) in [
            ("com.tencent.xinWeChat.helper", true), ("com.apple.TextEdit", true),
            ("com.tencent.xinWeChat", false),
        ] {
            let app = application(opaqueWindow())
            var session = FocusSession(application: app, bundleID: id, allowWeChat: allow)
            XCTAssertThrowsError(try session.validate(editor: true, chromium: false)) {
                XCTAssertEqual($0 as? InputIssue, .editor)
            }
            try session.validate(editor: false, chromium: false)
            XCTAssertFalse(app.queries.contains(kAXFocusedWindowAttribute))
        }
    }

    func testWeChatNeverOverridesAReportedControl() throws {
        for field in [
            Field("AXButton"), Field("AXGroup"), Field("AXTextArea", ["AXReadOnly": true]),
            Field("AXTextField", [kAXEnabledAttribute: false]), Field("AXTextField", ["AXEditable": false]),
            Field("AXSecureTextField"), Field("AXTextField", [kAXSubroleAttribute: "AXSecureTextField"]),
        ] {
            for onWindow in [true, false] {
                let window = opaqueWindow()
                let app = application(window)
                (onWindow ? window : app).attributes[kAXFocusedUIElementAttribute] = field
                var session = FocusSession(application: app, bundleID: "com.tencent.xinWeChat", allowWeChat: true)
                XCTAssertThrowsError(try session.validate(editor: true, chromium: false))
            }
        }
    }

    func testWeChatRejectsDialogSheetUnknownControlsAndInactiveWindows() throws {
        let changes: [(String, Any)] = [
            (kAXModalAttribute, true), (kAXMainAttribute, false), (kAXMinimizedAttribute, true),
            (kAXSubroleAttribute, "AXDialog"), (kAXDefaultButtonAttribute, Field("AXButton")),
            (kAXChildrenAttribute, [Field("AXSheet")]), (kAXChildrenAttribute, [Field("AXButton")]),
            (kAXChildrenAttribute, [Field("AXGroup")]),
        ]
        for (key, value) in changes {
            let window = opaqueWindow()
            window.attributes[key] = value
            var session = FocusSession(
                application: application(window), bundleID: "com.tencent.xinWeChat", allowWeChat: true)
            XCTAssertThrowsError(try session.validate(editor: true, chromium: false), key)
        }
        for key in [kAXFrontmostAttribute, kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            let app = application(opaqueWindow())
            app.attributes.removeValue(forKey: key)
            var session = FocusSession(application: app, bundleID: "com.tencent.xinWeChat", allowWeChat: true)
            XCTAssertThrowsError(try session.validate(editor: true, chromium: false), key)
        }
    }

    func testWeChatDoesNotRetargetBeforeFirstUseOrAcrossFocusChanges() throws {
        let window = opaqueWindow()
        let app = application(window)
        var session = FocusSession(application: app, bundleID: "com.tencent.xinWeChat", allowWeChat: true)
        let other = opaqueWindow()
        app.attributes[kAXMainWindowAttribute] = other
        app.attributes[kAXFocusedWindowAttribute] = other
        XCTAssertThrowsError(try session.validate(editor: true, chromium: false))
        app.attributes[kAXFocusedUIElementAttribute] = Field("AXTextArea")
        XCTAssertThrowsError(try session.validate(editor: true, chromium: false))
        XCTAssertThrowsError(try session.validate(editor: false, chromium: false))
        for startWithField in [true, false] {
            let app = application(window)
            let editable = Field("AXTextArea")
            if startWithField { app.attributes[kAXFocusedUIElementAttribute] = editable }
            var sequence = FocusSession(application: app, bundleID: "com.tencent.xinWeChat", allowWeChat: true)
            try sequence.validate(editor: true, chromium: false)
            app.attributes[kAXFocusedUIElementAttribute] = startWithField ? nil : editable
            XCTAssertThrowsError(try sequence.validate(editor: true, chromium: false)) {
                XCTAssertEqual($0 as? InputIssue, .focus)
            }
        }
    }

    func testWeChatDoesNotTreatAccessibilityFailureAsMissingFocus() throws {
        let app = application(opaqueWindow())
        var session = FocusSession(application: app, bundleID: "com.tencent.xinWeChat", allowWeChat: true)
        app.failingKey = kAXFocusedUIElementAttribute
        XCTAssertThrowsError(try session.validate(editor: true, chromium: false))
    }

    func testReportedWeChatEditorUsesNormalRulesAndSecureFieldsBlockShortcuts() throws {
        let window = opaqueWindow()
        let app = application(window)
        let text = Field("AXTextArea")
        window.attributes[kAXChildrenAttribute] = [text]
        app.attributes[kAXFocusedUIElementAttribute] = text
        var session = FocusSession(application: app, bundleID: "com.tencent.xinWeChat", allowWeChat: true)
        try session.validate(editor: true, chromium: false)
        app.attributes[kAXFocusedUIElementAttribute] = Field("AXTextArea")
        XCTAssertThrowsError(try session.validate(editor: false, chromium: false)) {
            XCTAssertEqual($0 as? InputIssue, .focus)
        }
        app.attributes.removeValue(forKey: kAXFocusedUIElementAttribute)
        window.attributes[kAXFocusedUIElementAttribute] = Field("AXSecureTextField")
        var shortcut = FocusSession(application: app, bundleID: "com.tencent.xinWeChat", allowWeChat: true)
        XCTAssertThrowsError(try shortcut.validate(editor: false, chromium: false)) {
            XCTAssertEqual($0 as? InputIssue, .secure)
        }
    }

    func testSecureFieldsIdentifiedEvenWhenWrapped() throws {
        let password = Field("AXTextField", [kAXSubroleAttribute: "AXSecureTextField"])
        let wrapper = Field("AXWebArea", [kAXFocusedUIElementAttribute: password])
        guard case .editor(let found, true) = try wrapper.resolveFocus(chromium: true) else {
            return XCTFail("Password field must be flagged")
        }
        XCTAssertTrue(found === password)
        XCTAssertFalse(password.queries.contains(kAXValueAttribute))
        XCTAssertFalse(password.queries.contains(kAXSelectedTextAttribute))
        XCTAssertFalse(password.queries.contains(kAXSelectedTextRangeAttribute))
    }

    func testDisabledAndReadonlyEditorsAreNotEditTargets() throws {
        let web = Field("AXTextField")
        web.writable[kAXValueAttribute] = false
        web.writable[kAXSelectedTextRangeAttribute] = true
        for field in [
            Field("AXTextArea", ["AXReadOnly": true]),
            Field("AXTextArea", ["AXEditable": false]),
            Field("AXTextField", [kAXEnabledAttribute: false]),
            Field("AXButton"), Field("AXWebArea"), web,
        ] {
            guard case .outside = try field.resolveFocus(chromium: true) else {
                return XCTFail("Invalid editor accepted")
            }
            XCTAssertFalse(field.queries.contains(kAXValueAttribute))
        }
    }

    func testContentEditableAndChromiumGroup() throws {
        let field = Field("AXGroup", ["AXContentEditable": true])
        let leaf = Field("AXStaticText", ["AXEditableAncestor": field])
        guard case .editor(let found, false) = try leaf.resolveFocus(chromium: false) else {
            return XCTFail("Editable ancestor expected")
        }
        XCTAssertTrue(field === found)
        let group = Field("AXGroup")
        group.writable[kAXSelectedTextRangeAttribute] = true
        guard case .outside = try group.resolveFocus(chromium: false),
            case .editor(_, false) = try group.resolveFocus(chromium: true)
        else { return XCTFail("Group handling must be specific to Chromium") }
    }

    func testElectronPreparationBacksOffAndStopsAfterSuccess() {
        var probe = WebAccessibility()
        var activations = [String]()
        func step(_ time: Double) {
            probe.prepare(
                bundle: nil, now: time,
                read: { key in
                    key == "AXManualAccessibility" ? false : nil
                },
                enable: { key in
                    activations.append(key)
                    return activations.count == 1 ? .cannotComplete : .success
                })
        }
        step(0)
        step(1)
        step(2.9)
        XCTAssertEqual(activations.count, 1)
        step(3.1)
        step(7)
        XCTAssertTrue(probe.chromium)
        XCTAssertEqual(activations, ["AXManualAccessibility", "AXManualAccessibility"])
    }
}
