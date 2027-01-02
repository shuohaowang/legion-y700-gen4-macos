import AppKit
// SPDX-License-Identifier: BSD-2-Clause-Patent
// Adapted from tools/EldenKeyboard/FocusProbe.swift. See THIRD-PARTY-NOTICES.txt.
import ApplicationServices
import Carbon
import Foundation

// Chromium delays accessibility activation. Repeating the request on every
// focus check can restart that delay indefinitely.
struct WebAccessibility {
    private(set) var chromium = false
    private var prepared = false
    private var retryAfter: TimeInterval = 0

    static func hasChromiumFramework(_ bundle: URL?) -> Bool {
        guard let root = bundle?.appendingPathComponent("Contents/Frameworks"),
            let entries = try? FileManager.default.contentsOfDirectory(atPath: root.path)
        else { return false }
        // Also covers branded Electron frameworks and Chromium forks.
        return entries.contains { name in
            guard name.hasSuffix(".framework") else { return false }
            let resources = root.appendingPathComponent(name).appendingPathComponent("Resources")
            return ["icudtl.dat", "resources.pak"].allSatisfy {
                FileManager.default.fileExists(atPath: resources.appendingPathComponent($0).path)
            }
        }
    }

    mutating func prepare(
        bundle: URL?, now: TimeInterval,
        read: (String) throws -> Any?, enable: (String) -> AXError
    ) {
        guard !prepared, now >= retryAfter else { return }
        retryAfter = now + 3
        do {
            let manual = "AXManualAccessibility"
            let enhanced = "AXEnhancedUserInterface"
            // Electron advertises this attribute even under a custom app name.
            let electron = try read(manual) as? Bool
            chromium = electron != nil || Self.hasChromiumFramework(bundle)
            if chromium {
                // Reading the application role also activates basic Chromium AX.
                _ = try read(kAXRoleAttribute)
                let key = electron != nil ? manual : enhanced
                let active = try electron ?? (read(enhanced) as? Bool)
                if active != true && enable(key) == .cannotComplete { return }
            }
            prepared = true
        } catch {
            // App still starting or temporarily unresponsive. Retry off the hot path.
        }
    }
}

enum InputFocus<Element> {
    case unavailable, outside
    case editor(Element, Bool)
}

// Only query focus and capabilities. Never read text, selection or clipboard.
protocol FocusElement: Equatable {
    func metadata(_ key: String) throws -> Any?
    func isSettable(_ key: String) throws -> Bool?
}

extension FocusElement {
    func resolveFocus(chromium: Bool) throws -> InputFocus<Self> {
        var item = self
        // Some web views return a wrapper or a leaf inside a rich text editor.
        // Follow explicit focus links only, never search unrelated descendants.
        for _ in 0..<4 {
            guard let role = try item.metadata(kAXRoleAttribute) as? String else { return .unavailable }
            let editable = try item.metadata("AXEditable") as? Bool
            let text = ["AXTextField", "AXTextArea", "AXSearchField", "AXSecureTextField", "AXComboBox"].contains(
                role)
            if !text && editable != true {
                guard
                    ["AXGroup", "AXWebArea", "AXScrollArea", "AXStaticText", "AXWindow", "AXUnknown"].contains(
                        role)
                else { return .outside }
                let nested = try item.metadata(kAXFocusedUIElementAttribute) as? Self
                if let nested, nested != item {
                    item = nested
                    continue
                }
                if let ancestor = try item.metadata("AXEditableAncestor") as? Self, ancestor != item {
                    item = ancestor
                    continue
                }
                if try item.metadata("AXContentEditable") as? Bool != true {
                    // Some Chromium versions represent contenteditable as a group.
                    // Check the capability only. Page-wide selection is not an editor.
                    guard chromium, role == "AXGroup",
                        try item.isSettable(kAXSelectedTextRangeAttribute) == true
                    else { return .outside }
                }
            }
            guard editable != false, try item.metadata(kAXEnabledAttribute) as? Bool != false,
                try item.metadata("AXReadOnly") as? Bool != true
            else { return .outside }
            let subrole = try item.metadata(kAXSubroleAttribute) as? String
            let secure = role == "AXSecureTextField" || subrole == "AXSecureTextField"
            // Readonly inputs also allow changing the selection. Never use that
            // capability to override a non-writable AXValue on a text control.
            // Password fields can prohibit AXValue writes even when typable.
            if chromium, text, !secure, editable == nil,
                try item.isSettable(kAXValueAttribute) == false
            {
                return .outside
            }
            return .editor(item, secure)
        }
        return .outside
    }
}

// A contact keeps one destination, including while the IME switches and while
// holding delete. Never downgrade a known field to a window during a press.
struct FocusSession<Element: FocusElement> {
    private enum Destination: Equatable {
        case field(Element)
        case weChatWindow(Element)
    }

    let application: Element
    private let initialWindow: Element?
    private var original: Destination?

    init(application: Element, bundleID: String?, allowWeChat: @autoclosure () -> Bool) {
        self.application = application
        if bundleID == "com.tencent.xinWeChat", allowWeChat() {
            initialWindow = try? application.metadata(kAXFocusedWindowAttribute) as? Element
        } else {
            initialWindow = nil
        }
    }

    mutating func validate(editor: Bool, chromium: Bool) throws {
        // The primary voice key follows the modifier with editor=false. Keep
        // checking the WeChat destination even in that gap.
        let needsEditor = editor || (initialWindow != nil && original != nil)
        var focused = try application.metadata(kAXFocusedUIElementAttribute) as? Element
        if let window = initialWindow {
            guard try application.metadata(kAXFocusedWindowAttribute) as? Element == window else {
                throw InputIssue.focus
            }
            if focused == nil {
                focused = try window.metadata(kAXFocusedUIElementAttribute) as? Element
            }
            if focused == nil, needsEditor {
                try checkWeChatWindow(window)
                try bind(.weChatWindow(window))
                return
            }
        }
        guard let focused else {
            if needsEditor { throw InputIssue.editor }
            return
        }
        guard try focused.metadata(kAXSubroleAttribute) as? String != "AXSecureTextField",
            try focused.metadata(kAXRoleAttribute) as? String != "AXSecureTextField"
        else { throw InputIssue.secure }
        guard needsEditor else { return }
        guard case .editor(let field, let secure) = try focused.resolveFocus(chromium: chromium)
        else { throw InputIssue.editor }
        guard !secure else { throw InputIssue.secure }
        try bind(.field(field))
    }

    private mutating func bind(_ destination: Destination) throws {
        if let original, original != destination { throw InputIssue.focus }
        original = destination
    }

    // WeChat 4 can report AXNoValue for a live editor. Its AXFocusedWindow is
    // also AXMainWindow, but AXFocused on that window itself is false. Only use
    // this opaque main surface, never a dialog, sheet or exposed control tree.
    private func checkWeChatWindow(_ window: Element) throws {
        guard try application.metadata(kAXFrontmostAttribute) as? Bool == true,
            try application.metadata(kAXMainWindowAttribute) as? Element == window,
            try window.metadata(kAXRoleAttribute) as? String == "AXWindow",
            try window.metadata(kAXSubroleAttribute) as? String == "AXStandardWindow",
            try window.metadata(kAXMainAttribute) as? Bool == true,
            try window.metadata(kAXModalAttribute) as? Bool == false,
            try window.metadata(kAXMinimizedAttribute) as? Bool == false,
            try window.metadata(kAXDefaultButtonAttribute) == nil,
            try window.metadata(kAXCancelButtonAttribute) == nil,
            let children = try window.metadata(kAXChildrenAttribute) as? [Element],
            children.count <= 4
        else { throw InputIssue.editor }
        let chrome = ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"]
        for child in children {
            guard try child.metadata(kAXRoleAttribute) as? String == "AXButton",
                let subrole = try child.metadata(kAXSubroleAttribute) as? String, chrome.contains(subrole)
            else { throw InputIssue.editor }
        }
    }
}

private struct FocusUnavailable: Error {}

extension AXUIElement: FocusElement {
    func metadata(_ key: String) throws -> Any? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(self, key as CFString, &value)
        if result == .noValue || result == .attributeUnsupported { return nil }
        guard result == .success, let value else { throw FocusUnavailable() }
        if [kAXFocusedUIElementAttribute, kAXFocusedWindowAttribute, kAXMainWindowAttribute, "AXEditableAncestor"]
            .contains(key)
        {
            guard CFGetTypeID(value) == AXUIElementGetTypeID() else { throw FocusUnavailable() }
            AXUIElementSetMessagingTimeout(value as! AXUIElement, 0.08)
        }
        return value
    }

    func isSettable(_ key: String) throws -> Bool? {
        var flag = DarwinBoolean(false)
        let result = AXUIElementIsAttributeSettable(self, key as CFString, &flag)
        if result == .cannotComplete || result == .invalidUIElement { throw FocusUnavailable() }
        return result == .success ? flag.boolValue : nil
    }
}
