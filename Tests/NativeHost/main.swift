// Separate AppKit editor used only by Scripts/native-check.sh.
// Return only milestones. Neither editor is ever persisted or printed.
import AppKit

@MainActor final class TestEditor: NSObject, NSApplicationDelegate, NSTextViewDelegate {
    let first = NSTextView(frame: NSRect(x: 14, y: 86, width: 332, height: 54))
    let second = NSTextView(frame: NSRect(x: 14, y: 12, width: 332, height: 54))
    let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 360, height: 154),
        styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let result = URL(fileURLWithPath: CommandLine.arguments[1])
    func mark(_ phase: String) {
        try? phase.write(to: result, atomically: true, encoding: .utf8)
    }
    func applicationDidFinishLaunching(_ note: Notification) {
        window.title = "语滴 · 跨应用按键测试"
        window.isRestorable = false
        window.center()
        for view in [first, second] {
            view.isRichText = false
            view.font = NSFont.systemFont(ofSize: 16)
            view.textContainerInset = NSSize(width: 6, height: 6)
            window.contentView?.addSubview(view)
        }
        first.string = "试写文字"
        first.setSelectedRange(NSRange(location: 4, length: 0))
        first.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeFirstResponder(first)
        mark("ready")
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { NSApp.terminate(nil) }
    }
    func textDidChange(_ note: Notification) {
        if first.string == "试写文" { mark("deleted") }
        if first.string == "试写文\n" {
            DispatchQueue.main.async { [self] in
                window.makeFirstResponder(second)
                mark("moved")
            }
        }
    }
}
@main @MainActor struct Host {
    static func main() {
        let application = NSApplication.shared
        let editor = TestEditor()
        application.delegate = editor
        application.setActivationPolicy(.regular)
        withExtendedLifetime(editor) { application.run() }
    }
}
