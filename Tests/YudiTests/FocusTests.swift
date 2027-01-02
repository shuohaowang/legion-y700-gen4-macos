import ApplicationServices
import XCTest

@testable import Yudi

private final class Field: FocusElement {
    private var attributes: [String: Any]
    var writable: [String: Bool] = [:]
    private(set) var queries = [String]()
    init(_ role: String, _ properties: [String: Any] = [:]) {
        attributes = properties
        attributes[kAXRoleAttribute] = role
    }
    static func == (lhs: Field, rhs: Field) -> Bool { lhs === rhs }
    func metadata(_ key: String) throws -> Any? {
        queries.append(key)
        return attributes[key]
    }
    func isSettable(_ key: String) throws -> Bool? { writable[key] }
}

final class FocusTests: XCTestCase {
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
