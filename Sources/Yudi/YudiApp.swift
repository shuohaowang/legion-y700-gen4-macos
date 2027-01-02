import AppKit
import SwiftUI

@main struct YudiApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    var body: some Scene {
        MenuBarExtra {
            CommandsView(runtime: delegate)
        } label: {
            StatusIcon(runtime: delegate)
        }
        Settings {
            SettingsView(model: delegate.model)
                .onAppear { delegate.overlay.interrupt() }
        }
    }
}

private struct StatusIcon: View {
    @ObservedObject var runtime: AppDelegate
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Image(systemName: "waveform")
            .accessibilityLabel("语滴")
            .onAppear { runtime.preferences = { openSettings() } }
    }
}

private struct CommandsView: View {
    @ObservedObject var runtime: AppDelegate
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Button(runtime.hidden || runtime.capturing ? "显示悬浮窗" : "隐藏悬浮窗") {
            runtime.setShown(runtime.hidden || runtime.capturing)
        }
        Button("恢复默认位置") {
            runtime.model.resetPosition()
            runtime.setShown(true)
        }
        Divider()
        Button("试写与权限…") { runtime.trial() }
        Button("设置…") {
            runtime.preferences = { openSettings() }
            runtime.openPreferences()
        }.keyboardShortcut(",", modifiers: .command)
        Divider()
        Button("退出语滴") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    let model = Model(defaults: ProcessInfo.processInfo.arguments.contains("--self-check") ? nil : .standard)
    lazy var overlay = Overlay(model: model) { [weak self] in
        MacTarget(weChatCompatibility: self?.model.value.weChatCompatibility == true) { [weak self] in
            self?.setup?.focused == true
        }
    }
    var setup: SetupWindow?
    var preferences: (() -> Void)?
    @Published var hidden = false
    @Published var capturing = false
    private var ready = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
            if CommandLine.arguments.contains("--self-check") {
                Task { await NativeCheck.run(self) }
                return
            }
        #endif
        overlay.observe()
        overlay.captureChanged = { [weak self] value in self?.capturing = value }
        overlay.openSettings = { [weak self] in self?.openPreferences() }
        overlay.show()
        ready = true
        if !UserDefaults.standard.bool(forKey: "seenIntroduction") || CommandLine.arguments.contains("--trial") {
            trial()
            UserDefaults.standard.set(true, forKey: "seenIntroduction")
        }
    }
    func setShown(_ show: Bool) {
        hidden = !show
        if show { overlay.show() } else { overlay.hide() }
    }
    func trial() {
        if hidden || capturing { setShown(true) }
        if setup == nil {
            let item = SetupWindow()
            item.openSettings = { [weak self] in self?.openPreferences() }
            item.onClose = { [weak self] in self?.overlay.interrupt() }
            setup = item
        }
        setup?.show(model)
    }
    func openPreferences() {
        overlay.interrupt()
        NSApp.activate(ignoringOtherApps: true)
        if let preferences {
            preferences()
            return
        }
        // AppKit's menu shortcut remains available even if the status item is
        // not yet laid out, for example at the instant of a display change.
        if let menu = NSApp.mainMenu?.items.first?.submenu,
            let index = menu.items.firstIndex(where: { $0.keyEquivalent == "," })
        {
            menu.performActionForItem(at: index)
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if ready {
            setShown(true)
            trial()
        }
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { overlay.hide() }
}
