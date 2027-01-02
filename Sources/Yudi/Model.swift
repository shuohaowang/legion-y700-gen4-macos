import SwiftUI

struct Chord: Codable, Equatable {
    var mask: Int = 1
    var key: String = "Z"
    var modifiers: String {
        ["⌃", "⌥", "⇧", "⌘"].enumerated().compactMap { mask & (1 << $0.offset) == 0 ? nil : $0.element }.joined()
    }
    var display: String { modifiers + key }
    static let keys =
        Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").map(String.init)
        + ["Space", "Tab", "Esc", "↩", "⌫", "←", "→", "↑", "↓"] + (1...12).map { "F\($0)" }
    static let modifierChoices = [1, 2, 4, 8, 3, 5, 9, 6, 10, 12, 7, 11, 13, 14, 15]
    static let modLabels = ["Control", "Option", "Shift", "Command"]
    var fullModifiers: String {
        Self.modLabels.enumerated().compactMap { mask & (1 << $0.offset) == 0 ? nil : $0.element }.joined(
            separator: " + ")
    }
}

struct ActionInfo {
    let id, title, symbol: String
    let binding: Chord?
    var command: String { binding?.display ?? "" }
    var needsEditor: Bool { ["del", "ret", "line", "space"].contains(id) }
    var isCapture: Bool { id == "shot" || id == "region" }

    init(_ id: String, _ title: String, _ symbol: String, _ mask: Int = 0, _ key: String? = nil) {
        self.id = id
        self.title = title
        self.symbol = symbol
        binding = key.map { Chord(mask: mask, key: $0) }
    }
    static let all: [ActionInfo] = [
        .init("all", "全选", "square.dashed", 8, "A"),
        .init("copy", "复制", "square.on.square", 8, "C"),
        .init("paste", "粘贴", "clipboard", 8, "V"),
        .init("shot", "全屏截图到剪贴板", "viewfinder", 13, "3"),
        .init("undo", "撤销", "arrow.uturn.backward", 8, "Z"),
        .init("redo", "重做", "arrow.uturn.forward", 12, "Z"),
        .init("cut", "剪切", "scissors", 8, "X"),
        .init("line", "换行", "text.append", 4, "↩"),
        .init("region", "选区截图到剪贴板", "crop", 13, "4"),
        .init("space", "空格", "space", 0, "Space"),
        .init("tab", "制表符", "arrow.right.to.line", 0, "Tab"),
        .init("esc", "退出", "escape", 0, "Esc"),
        .init("del", "删除", "delete.left", 0, "⌫"),
        .init("ret", "回车", "return", 0, "↩"),
        .init("custom", "自定义组合键", "command"),
    ]
    static func resolve(_ type: String) -> ActionInfo {
        all.first(where: { $0.id == type }) ?? ActionInfo("unknown", "未设置", "questionmark")
    }
}
struct Slot: Codable, Equatable {
    var type: String
    var mask: Int
    var key: String
    var chord: Chord {
        get { .init(mask: mask, key: key) }
        set {
            mask = newValue.mask
            key = newValue.key
        }
    }
    var action: ActionInfo {
        type == "custom" ? ActionInfo("custom", chord.display, "command", mask, key) : .resolve(type)
    }
    var shortcut: String {
        type == "custom" ? chord.display : ActionInfo.all.first(where: { $0.id == type })?.command ?? ""
    }
}
struct Configuration: Codable, Equatable {
    static let sizes = [50, 60, 70, 80, 90, 100]
    static let defaultSize = 50
    // Version 1.0.0 had no size field. Keep the user's other settings intact.
    private var savedSize: Int?
    var sizePercent: Int {
        get { savedSize ?? Self.defaultSize }
        set { savedSize = newValue == Self.defaultSize ? nil : newValue }
    }
    var scale: CGFloat { CGFloat(sizePercent) / 100 }
    // Older preferences lack this key. Preserve the rest of the configuration on upgrade.
    private var savedWeChatCompatibility: Bool?
    var weChatCompatibility: Bool {
        get { savedWeChatCompatibility ?? true }
        set { savedWeChatCompatibility = newValue ? nil : false }
    }
    var delay: Double = 4
    var transparency: Double = 30
    var voice = Chord()
    var locked = false
    var pos: [Double]?
    var screen: UInt32?
    var slots: [Slot] = ActionInfo.all.prefix(8).enumerated().map {
        Slot(type: $0.element.id, mask: 8, key: String($0.offset + 1))
    }
    var isValid: Bool {
        guard Self.sizes.contains(sizePercent), (0...100).contains(transparency), slots.count == 8,
            [3, 3.5, 4, 4.5, 5].contains(delay),
            pos.map({ $0.count == 2 && $0.allSatisfy { (0...1).contains($0) } }) ?? true
        else { return false }
        return ([voice] + slots.map(\.chord)).allSatisfy {
            Chord.modifierChoices.contains($0.mask) && Chord.keys.contains($0.key)
        } && slots.allSatisfy { slot in ActionInfo.all.contains { $0.id == slot.type } }
    }
}

@MainActor final class Model: ObservableObject {
    private let defaults: UserDefaults?
    var onChange: ((Configuration, Configuration) -> Void)?
    @Published var value: Configuration {
        didSet {
            guard value != oldValue, value.isValid else { return }
            defaults?.set(try? JSONEncoder().encode(value), forKey: "settings.v1")
            onChange?(oldValue, value)
        }
    }
    @Published var pane: Int {
        didSet { defaults?.set(pane, forKey: "lastPane") }
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: "settings.v1"),
            let saved = try? JSONDecoder().decode(Configuration.self, from: data), saved.isValid
        {
            value = saved
        } else {
            value = Configuration()
        }
        pane = min(2, max(0, defaults?.integer(forKey: "lastPane") ?? 0))
    }

    func resetPosition() {
        var updated = value
        updated.pos = nil
        updated.screen = nil
        value = updated
    }
}
