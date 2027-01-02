import SwiftUI

struct FloatingPane: View {
    @ObservedObject var model: Model
    var body: some View {
        Form {
            Section {
                Picker("闲置后自动收起", selection: $model.value.delay) {
                    ForEach([3.0, 3.5, 4, 4.5, 5], id: \.self) { delay in
                        Text("\(delay.formatted()) 秒").tag(delay)
                    }
                }
                LabeledContent("背景透明度") {
                    HStack(spacing: 10) {
                        Slider(
                            value: Binding(
                                get: { model.value.transparency },
                                set: { model.value.transparency = $0.rounded() }
                            ), in: 0...100
                        )
                        .accessibilityLabel("背景透明度")
                        .accessibilityValue("\(Int(model.value.transparency))%")
                        .frame(width: 185)
                        Text("\(Int(model.value.transparency))%").monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                HStack(spacing: 12) {
                    Text("悬浮窗大小")
                    Spacer()
                    CompactPreview(value: model.value)
                    Picker("悬浮窗大小", selection: $model.value.sizePercent) {
                        ForEach(Configuration.sizes, id: \.self) { percent in
                            Text("\(percent)%").tag(percent)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 81)
                }
                Toggle("固定悬浮窗位置", isOn: $model.value.locked)
                    .toggleStyle(.switch)
            } footer: {
                Text("松手后显示删除和回车。每次操作后重新计时，收起后仅保留把手和语音键。")
            }
            Section("手势") {
                LabeledContent("轻点声波", value: "打开快捷轮盘")
                LabeledContent("轻点把手", value: "展开或收起编辑条")
                LabeledContent("长按删除", value: "连续删除")
            }
            Section {
                HStack {
                    Button("还原悬浮窗位置") { model.resetPosition() }
                        .disabled(model.value.pos == nil)
                    Spacer()
                    Button("恢复默认设置") {
                        model.value.sizePercent = Configuration.defaultSize
                        model.value.delay = 4
                        model.value.transparency = 30
                        model.value.locked = false
                        model.resetPosition()
                    }
                }
            }
        }.formStyle(.grouped)
    }
}
private struct CompactPreview: View {
    let value: Configuration
    var body: some View {
        ZStack {
            Capsule().fill(Color(nsColor: .textBackgroundColor))
                .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
                .opacity(1 - value.transparency / 100)
            Group {
                if value.locked {
                    Image(systemName: "lock").font(.system(size: 16))
                } else {
                    Grid(horizontalSpacing: 3, verticalSpacing: 3) {
                        ForEach(0..<3, id: \.self) { _ in
                            GridRow {
                                Circle().frame(width: 3, height: 3)
                                Circle().frame(width: 3, height: 3)
                            }
                        }
                    }.opacity(0.68)
                }
            }.offset(x: -25)
            HStack(spacing: 2.4) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule().frame(width: 2.3, height: [8, 16, 23, 16, 8][index])
                }
            }.offset(x: 23)
        }
        .foregroundStyle(.primary)
        .frame(width: 102, height: 56)
        .scaleEffect(value.scale)
        .accessibilityHidden(true)
    }
}
struct KeyControls: View {
    @Binding var chord: Chord
    var body: some View {
        Picker("修饰键", selection: $chord.mask) {
            ForEach(Chord.modifierChoices, id: \.self) { id in
                let c = Chord(mask: id)
                Text("\(c.fullModifiers)  (\(c.modifiers))").tag(id)
            }
        }
        Picker("主键", selection: $chord.key) {
            ForEach(Chord.keys, id: \.self) { key in Text(key).tag(key) }
        }
    }
}
struct VoicePane: View {
    @ObservedObject var model: Model
    var body: some View {
        Form {
            Section {
                LabeledContent("语音输入", value: "豆包输入法")
                LabeledContent("触发方式", value: "长按说话，松手结束")
            }
            Section {
                LabeledContent("快捷键") {
                    Text(model.value.voice.display).monospacedDigit()
                        .accessibilityLabel(model.value.voice.fullModifiers + " + " + model.value.voice.key)
                }
                KeyControls(chord: $model.value.voice)
            } header: {
                Text("按住说话")
            } footer: {
                Text("请与豆包的“按住说话”设置保持一致。语滴只负责发送快捷键，录音与识别由豆包完成。")
            }
            Section {
                Toggle("微信输入兼容模式", isOn: $model.value.weChatCompatibility)
                    .toggleStyle(.switch)
            } footer: {
                Text("微信未提供焦点信息时，按键会发给当前微信主窗口。请先点一下输入框，回车可能直接发送消息。")
            }
            HStack {
                Spacer()
                Button("恢复默认快捷键") { model.value.voice = Chord() }
            }
        }.formStyle(.grouped)
    }
}
struct WheelPane: View {
    @ObservedObject var model: Model
    let positions = ["正上", "右上", "正右", "右下", "正下", "左下", "正左", "左上"]
    let arrows = [
        "arrow.up", "arrow.up.right", "arrow.right", "arrow.down.right",
        "arrow.down", "arrow.down.left", "arrow.left", "arrow.up.left",
    ]
    var body: some View {
        Form {
            Section {
                ForEach(0..<8, id: \.self) { i in
                    let slot = model.value.slots[i]
                    Picker(selection: $model.value.slots[i].type) {
                        ForEach(ActionInfo.all, id: \.id) { action in
                            Text(action.title).tag(action.id)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: arrows[i]).frame(width: 16).foregroundStyle(.secondary)
                            Text(positions[i]).frame(width: 36, alignment: .leading)
                            Text(slot.shortcut).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    if slot.type == "custom" {
                        KeyControls(chord: $model.value.slots[i].chord)
                    }
                }
            } header: {
                Text("轮盘位置")
            } footer: {
                Text("轻点声波打开轮盘。选择“自定义组合键”可分别设置修饰键和主键。")
            }
            HStack {
                Spacer()
                Button("恢复默认布局") { model.value.slots = Configuration().slots }
            }
        }.formStyle(.grouped)
    }
}
struct SettingsView: View {
    @ObservedObject var model: Model
    var body: some View {
        TabView(selection: $model.pane) {
            FloatingPane(model: model).tabItem { Label("悬浮窗", systemImage: "rectangle.on.rectangle") }.tag(0)
            VoicePane(model: model).tabItem { Label("语音", systemImage: "waveform") }.tag(1)
            WheelPane(model: model).tabItem { Label("快捷轮盘", systemImage: "circle.hexagongrid") }.tag(2)
        }
        .frame(width: 530, height: [471.0, 470, 470][model.pane])
        .tint(.primary)
    }
}
