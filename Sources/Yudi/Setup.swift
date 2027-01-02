import AppKit
import SwiftUI

/// A local text editor for verifying return and deletion without opening a chat.
/// This window never saves the contents or starts recording by itself.
@MainActor final class SetupWindow: NSObject, NSWindowDelegate {
    private let editor = NSTextView()
    private let content = SetupStatus()
    private var refreshTimer: Timer?
    private let window: NSWindow
    var focused: Bool { window.isKeyWindow && window.firstResponder === editor }
    var showing: Bool { window.isVisible }
    var openSettings: (() -> Void)?
    var onClose: (() -> Void)?

    override init() {
        window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 540, height: 434),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = "语滴 · 试写与权限"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.center()
        let header = NSHostingView(rootView: SetupHeader(status: content))
        header.frame = CGRect(x: 0, y: 166, width: 540, height: 268)
        let scroll = NSScrollView(frame: CGRect(x: 22, y: 59, width: 496, height: 109))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        editor.frame = CGRect(origin: .zero, size: scroll.contentSize)
        editor.isRichText = false
        editor.font = NSFont.systemFont(ofSize: 18)
        editor.textContainerInset = NSSize(width: 10, height: 10)
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.autoresizingMask = .width
        editor.textContainer?.widthTracksTextView = true
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.setAccessibilityLabel("语滴试写区")
        scroll.documentView = editor
        let clear = NSButton(title: "清空试写", target: self, action: #selector(clearInput))
        let settings = NSButton(title: "设置…", target: self, action: #selector(settingsAction))
        settings.keyEquivalent = ","
        settings.keyEquivalentModifierMask = .command
        clear.frame = CGRect(x: 422, y: 12, width: 100, height: 34)
        settings.frame = CGRect(x: 16, y: 12, width: 94, height: 34)
        for item: NSView in [header, scroll, clear, settings] { window.contentView?.addSubview(item) }
        window.initialFirstResponder = editor
    }
    @objc private func clearInput() {
        editor.string = ""
        editor.undoManager?.removeAllActions()
        window.makeFirstResponder(editor)
    }
    @objc private func settingsAction() { openSettings?() }
    func show(_ model: Model) {
        content.model = model
        refresh()
        if refreshTimer == nil {
            refreshTimer = Timer.scheduledTimer(
                timeInterval: 1.25, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(editor)
    }
    @objc private func refresh() { content.refresh() }
    func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        editor.string = ""
        editor.undoManager?.removeAllActions()
        onClose?()
    }
    #if DEBUG
        var testWindow: NSWindow { window }
        var testEditor: NSTextView { editor }
    #endif
}

@MainActor private final class SetupStatus: ObservableObject {
    @Published var allowed = false
    @Published var enabled = false
    @Published var shortcut = ""
    @Published var requiresRestart = false
    weak var model: Model?
    func refresh() {
        let ok = SystemAccess.allowed
        let hasIME = SystemAccess.doubao != nil
        let next = model?.value.voice.display ?? "⌃Z"
        let stale = AXIsProcessTrusted() && !ok
        if ok != allowed { allowed = ok }
        if hasIME != enabled { enabled = hasIME }
        if next != shortcut { shortcut = next }
        if stale != requiresRestart { requiresRestart = stale }
    }
}

private struct SetupHeader: View {
    @ObservedObject var status: SetupStatus
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").font(.title)
                Text("试试按住说话").font(.title2.bold())
                Spacer()
            }
            VStack(spacing: 0) {
                check(
                    status.allowed, name: "辅助功能",
                    help: status.requiresRestart ? "请退出后重新打开语滴" : "用于发送快捷键和检查输入焦点",
                    action: SystemAccess.openAccess)
                Divider().padding(.horizontal, 12)
                check(
                    status.enabled, name: "豆包输入法", help: "把豆包的「按住说话」设为 \(status.shortcut)",
                    action: SystemAccess.openKeyboard)
            }
            .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
            Text("点下方试写区，长按悬浮窗的声波，看到豆包语音提示后再说话。松手后试试删除和回车。轻点声波可以打开轮盘。")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Text("录音由豆包处理。关闭此窗口后自动清空试写内容。")
                .foregroundStyle(.secondary).font(.caption)
        }
        .padding(.horizontal, 22).frame(width: 540)
    }
    private func check(_ ok: Bool, name: String, help: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: ok ? "checkmark.circle" : "exclamationmark.circle").font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).fontWeight(.medium)
                Text(help).foregroundStyle(.secondary).font(.caption)
            }
            Spacer()
            if ok { Text("已启用").foregroundStyle(.secondary) } else { Button("前往设置…", action: action) }
        }.padding(.horizontal, 14).frame(height: 53)
    }
}
