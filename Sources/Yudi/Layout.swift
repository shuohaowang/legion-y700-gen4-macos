import Foundation

enum Mode: Equatable { case compact, edit, wheel }
enum ControlID: Hashable {
    case grip, voice, delete, enter, pin, collapse
    case shortcut(Int)
    func caption(_ config: Configuration) -> String {
        switch self {
        case .grip: return config.locked ? "已锁定位置，点按切换编辑条" : "拖动移位，点按切换编辑条"
        case .voice: return "长按 \(config.voice.display) 说话，点按切换轮盘"
        case .delete: return "删除，按住连续删除"
        case .enter: return "回车"
        case .pin: return config.locked ? "解锁位置" : "固定位置"
        case .collapse: return "收起"
        case .shortcut(let i):
            let action = config.slots[i].action
            return action.id == "custom" ? action.command : "\(action.title)  \(action.command)"
        }
    }
}

extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
    init(center: CGPoint, width w: CGFloat, height h: CGFloat) {
        self.init(x: center.x - w / 2, y: center.y - h / 2, width: w, height: h)
    }
}

struct Layout {
    struct Key {
        let id: ControlID
        let frame: CGRect
        var offsetX: CGFloat = 0
    }
    let mode: Mode
    let anchor: CGPoint
    let backing: CGRect?
    let footprint: CGRect
    let keys: [Key]

    static func position(_ cfg: Configuration, on area: CGRect) -> CGPoint {
        let ratios = cfg.pos ?? [0.78, 0.42]
        return CGPoint(x: area.minX + area.width * ratios[0], y: area.minY + area.height * ratios[1])
    }
    static func save(_ anchor: CGPoint, on area: CGRect) -> [Double] {
        [
            min(1, max(0, (anchor.x - area.minX) / max(1, area.width))),
            min(1, max(0, (anchor.y - area.minY) / max(1, area.height))),
        ]
    }

    // AppKit screen coordinates. Compute the unobstructed bounds from hit targets,
    // not symbol dimensions. The voice anchor does not shift as the bar expands.
    init(_ mode: Mode, preferred: CGPoint, area: CGRect, scale: CGFloat = 1) {
        self.mode = mode
        let safe = area.insetBy(dx: 8, dy: 8)
        func points(_ value: CGFloat) -> CGFloat { (value * scale).rounded() }
        let flip = preferred.x.rounded() + points(-74) + points(206) > safe.maxX && preferred.x > safe.midX
        var relative: [Key] = []
        let bounds: CGRect
        if mode == .wheel {
            func circle(_ id: ControlID, x: CGFloat, y: CGFloat, size: CGFloat) {
                let diameter = points(size)
                let frame = CGRect(
                    x: (x * scale - diameter / 2).rounded(), y: (y * scale - diameter / 2).rounded(),
                    width: diameter, height: diameter)
                relative.append(Key(id: id, frame: frame))
            }
            circle(.voice, x: 0, y: 0, size: 56)
            for i in 0..<8 {
                let angle = CGFloat(i) * .pi / 4
                circle(.shortcut(i), x: 100 * sin(angle), y: 100 * cos(angle), size: 64)
            }
            let tools: [ControlID] = [.grip, .pin, .delete, .enter, .collapse]
            for (i, tool) in tools.enumerated() {
                circle(tool, x: CGFloat(i - 2) * 58, y: -167, size: 50)
            }
            bounds = relative.reduce(CGRect.null) { $0.union($1.frame) }
        } else {
            let left = mode == .edit && flip
            let width = points(mode == .compact ? 102 : (left ? 207 : 206))
            let start = left ? points(-74) + points(102) - width : points(-74)
            bounds = CGRect(x: start, y: points(-28), width: width, height: points(56))
            // Assign the whole height to each key. Extra touch padding doesn't
            // move the icons or the boundary between the grip and the waveform.
            func button(_ id: ControlID, _ x: CGFloat, _ low: CGFloat, _ high: CGFloat) {
                let frame = CGRect(x: low, y: bounds.minY, width: high - low, height: bounds.height)
                relative.append(Key(id: id, frame: frame, offsetX: x * scale - frame.midX))
            }
            button(.grip, -48, points(-74), points(-24))
            button(.voice, 0, points(-24), points(26))
            if mode == .edit {
                if left {
                    button(.delete, -99, points(-125), points(-74))
                    button(.enter, -151, bounds.minX, points(-125))
                } else {
                    button(.delete, 52, points(26), points(78))
                    button(.enter, 104, points(78), bounds.maxX)
                }
            }
        }
        func fit(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            low <= high ? min(max(value.rounded(), low), high) : (low + high) / 2
        }
        let x = fit(preferred.x, safe.minX - bounds.minX, safe.maxX - bounds.maxX)
        let y = fit(preferred.y, safe.minY - bounds.minY, safe.maxY - bounds.maxY)
        anchor = CGPoint(x: x, y: y)
        footprint = bounds.offsetBy(dx: x, dy: y)
        backing = mode == .wheel ? nil : footprint
        keys = relative.map { Key(id: $0.id, frame: $0.frame.offsetBy(dx: x, dy: y), offsetX: $0.offsetX) }
    }
    func rect(_ id: ControlID) -> CGRect? { keys.first(where: { $0.id == id })?.frame }
}
