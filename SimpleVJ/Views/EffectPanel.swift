import SwiftUI

/// エフェクトの操作パネル。
/// 左: 対象（デッキ A・B、マスター）の切り替えと、チェーンの段（タップでオン/オフ、長押しで並べ替え・削除）。
/// 右: 編集中の段のパラメーター（XY パッド＋Z スライダー）。
struct EffectPanel: View {
    let effects: EffectsController
    /// エフェクトの選択画面（プレビュー付きの一覧）を開いているか
    @State private var isPickerPresented = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                targetPicker
                chainRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ParameterEditor(effects: effects)
                .frame(width: 300, alignment: .topLeading)
        }
        .padding(12)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .sheet(isPresented: $isPickerPresented) {
            EffectPickerView(effects: effects, target: effects.selectedTarget)
        }
    }

    private var targetPicker: some View {
        Picker(
            "エフェクトの対象",
            selection: Binding(
                get: { effects.selectedTarget },
                set: { target in
                    effects.selectedTarget = target
                    // 対象を変えたら、その対象の先頭の段を編集対象にする
                    effects.selectedSlotID = effects.chain(for: target).slots.first?.id
                }
            )
        ) {
            ForEach(EffectTarget.allCases) { target in
                Text(target.displayName).tag(target)
            }
        }
        .pickerStyle(.segmented)
    }

    private var chainRow: some View {
        let target = effects.selectedTarget
        let chain = effects.chain(for: target)
        return HStack(spacing: 8) {
            // 「追加」は左端に置き、段が増えても同じ場所にあるようにする
            Button {
                isPickerPresented = true
            } label: {
                Label(chain.isFull ? "最大 \(EffectChain.maxCount) 段" : "追加", systemImage: "plus")
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            .disabled(chain.isFull)
            // 8 段まで並ぶと横にはみ出すので、段の並びは横にスクロールできるようにする
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(chain.slots.enumerated()), id: \.element.id) { index, slot in
                        chip(slot, index: index, count: chain.slots.count, target: target)
                    }
                }
            }
        }
    }

    private func chip(_ slot: EffectSlot, index: Int, count: Int, target: EffectTarget) -> some View {
        EffectChip(
            slot: slot,
            isEditing: effects.selectedSlotID == slot.id,
            onToggle: { effects.toggle(slot.id, in: target) },
            onEdit: { effects.selectedSlotID = slot.id }
        )
        .contextMenu {
            Button {
                effects.selectedSlotID = slot.id
            } label: {
                Label("パラメーターを編集", systemImage: "slider.horizontal.3")
            }
            Button {
                effects.move(slot.id, in: target, by: -1)
            } label: {
                Label("前へ（先にかける）", systemImage: "arrow.left")
            }
            .disabled(index == 0)
            Button {
                effects.move(slot.id, in: target, by: 1)
            } label: {
                Label("後ろへ（後でかける）", systemImage: "arrow.right")
            }
            .disabled(index == count - 1)
            Button(role: .destructive) {
                effects.remove(slot.id, from: target)
            } label: {
                Label("削除", systemImage: "trash")
            }
        }
    }
}

/// チェーンの 1 段。本体のタップでオン/オフ、右の小さいボタンでパラメーターの編集を開く。
private struct EffectChip: View {
    let slot: EffectSlot
    let isEditing: Bool
    let onToggle: () -> Void
    let onEdit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onToggle) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(slot.isEnabled ? Color.green : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(slot.kind.displayName)
                        .lineLimit(1)
                    // 拍で動かしている段には印を付ける
                    if slot.beat != nil {
                        Image(systemName: "music.note")
                            .font(.caption)
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .accessibilityLabel("\(slot.kind.displayName)、\(slot.isEnabled ? "オン" : "オフ")\(slot.beat != nil ? "、拍で動かす" : "")")
            .accessibilityHint("タップでオンとオフを切り替えます")
            // パラメーターがなくても、「拍で動かす」を設定できるエフェクトは開けるようにする
            if !slot.kind.parameterNames.isEmpty || !slot.kind.isBeatDriven {
                Button(action: onEdit) {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityLabel("\(slot.kind.displayName) のパラメーターを編集")
            }
        }
        .buttonStyle(.plain)
        .font(.subheadline)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            (slot.isEnabled ? Color.white.opacity(0.18) : Color.white.opacity(0.06)),
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .stroke(isEditing ? Color.accentColor : .clear, lineWidth: 2)
        }
        .opacity(slot.isEnabled ? 1 : 0.6)
    }
}

/// 編集中の段のパラメーター。2 つ以上なら XY パッド、3 つ目は Z スライダー、1 つだけならスライダー。
private struct ParameterEditor: View {
    let effects: EffectsController

    var body: some View {
        if let slot = effects.selectedSlot {
            let target = effects.selectedTarget
            let names = slot.kind.parameterNames
            // getter は毎回いまの値を読む（描画時の値を持ち続けると、XY パッドで x と y を
            // 続けて設定したときに、後の y の設定が古い x で上書きしてしまう）
            let slotID = slot.id
            let binding = Binding(
                get: {
                    effects.chain(for: target).slots.first { $0.id == slotID }?.parameters ?? slot.parameters
                },
                set: { effects.setParameters($0, for: slotID, in: target) }
            )
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(slot.kind.displayName)
                        .font(.headline)
                    Spacer()
                    if !slot.kind.isBeatDriven {
                        BeatButton(effects: effects, slotID: slotID, target: target)
                    }
                }
                switch names.count {
                case 0:
                    Text("調整できるパラメーターはありません")
                        .foregroundStyle(.secondary)
                case 1:
                    labeledSlider(names[0], value: binding.x)
                default:
                    HStack(alignment: .top, spacing: 12) {
                        XYPad(x: binding.x, y: binding.y, xName: names[0], yName: names[1])
                            .frame(width: 120, height: 120)
                        if names.count >= 3 {
                            VStack(alignment: .leading) {
                                Text("Z: \(names[2])")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Slider(value: binding.z, in: 0...1)
                            }
                        }
                    }
                }
            }
        } else {
            Text("エフェクトを追加するか、段の \(Image(systemName: "slider.horizontal.3")) を押すと、ここでパラメーターを調整できます。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func labeledSlider(_ name: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
            Slider(value: value, in: 0...1)
        }
    }
}

/// 「拍で動かす」のボタン。いまの設定を短く出し、押すと設定の窓を開く
private struct BeatButton: View {
    let effects: EffectsController
    let slotID: UUID
    let target: EffectTarget
    @State private var isPresented = false

    private var slot: EffectSlot? {
        effects.chain(for: target).slots.first { $0.id == slotID }
    }

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Label(summary, systemImage: "music.note")
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(slot?.beat == nil ? Color.white.opacity(0.1) : Color.accentColor.opacity(0.35), in: Capsule())
        }
        .accessibilityLabel("拍で動かす")
        .accessibilityValue(summary)
        .popover(isPresented: $isPresented) {
            if let slot {
                BeatSettings(effects: effects, slot: slot, target: target)
                    // 「跳ねて戻る」が途中で切れない幅
                    .frame(width: 420)
                    .padding()
                    .preferredColorScheme(.dark)
            }
        }
    }

    private var summary: String {
        guard let slot, let beat = slot.beat else { return "拍: オフ" }
        return "\(beat.shape.displayName)・\(BeatSettings.lengthName(beat.beats))"
    }
}

/// 「拍で動かす」の設定。動かすもの・動き方・長さ・深さ
private struct BeatSettings: View {
    let effects: EffectsController
    let slot: EffectSlot
    let target: EffectTarget

    static func lengthName(_ beats: Double) -> String {
        switch beats {
        case 0.25: "1/4 拍"
        case 0.5: "1/2 拍"
        default: "\(Int(beats)) 拍"
        }
    }

    /// いまの設定（画面を開いたあとに変えた分も読む）
    private var current: BeatModulation? {
        effects.chain(for: target).slots.first { $0.id == slot.id }?.beat
    }

    private func update(_ change: (inout BeatModulation) -> Void) {
        guard var beat = current else { return }
        change(&beat)
        effects.setBeat(beat, for: slot.id, in: target)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle(isOn: Binding(
                get: { current != nil },
                set: { effects.setBeat($0 ? BeatModulation.initial(for: slot.kind) : nil, for: slot.id, in: target) }
            )) {
                Text("\(slot.kind.displayName) を拍で動かす")
                    .font(.headline)
            }
            if let beat = current {
                labeled("動かすもの") {
                    Picker("動かすもの", selection: Binding(get: { beat.target }, set: { value in update { $0.target = value } })) {
                        ForEach(slot.kind.beatTargets) { target in
                            Text(slot.kind.beatTargetName(target)).tag(target)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                labeled("動き方") {
                    Picker("動き方", selection: Binding(get: { beat.shape }, set: { value in update { $0.shape = value } })) {
                        ForEach(BeatModulation.Shape.allCases) { shape in
                            Text(shape.displayName).tag(shape)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                labeled("長さ") {
                    Picker("長さ", selection: Binding(get: { beat.beats }, set: { value in update { $0.beats = value } })) {
                        ForEach(BeatModulation.lengthChoices, id: \.self) { length in
                            Text(Self.lengthName(length)).tag(length)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                if beat.target != .onOff {
                    labeled("深さ \(Int((beat.depth * 100).rounded()))%") {
                        Slider(value: Binding(get: { beat.depth }, set: { value in update { $0.depth = value } }), in: 0...1)
                    }
                    Text("スライダーで決めた値から、深さの分だけ上げます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("動きが強い間だけ、エフェクトをかけます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func labeled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }
}

/// 2 つのパラメーターを同時に動かすパッド。右へ動かすと x が増え、上へ動かすと y が増える。
struct XYPad: View {
    @Binding var x: Double
    @Binding var y: Double
    let xName: String
    let yName: String

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.white.opacity(0.1))
                Path { path in
                    path.move(to: CGPoint(x: size.width / 2, y: 0))
                    path.addLine(to: CGPoint(x: size.width / 2, y: size.height))
                    path.move(to: CGPoint(x: 0, y: size.height / 2))
                    path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                }
                .stroke(Color.white.opacity(0.15), lineWidth: 1)
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 18, height: 18)
                    .position(x: x * size.width, y: (1 - y) * size.height)
                Text("X: \(xName) / Y: \(yName)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        x = XYPad.normalized(value.location.x, length: size.width)
                        y = 1 - XYPad.normalized(value.location.y, length: size.height)
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("XY パッド（X: \(xName)、Y: \(yName)）")
        .accessibilityValue("X \(Int(x * 100))%、Y \(Int(y * 100))%")
    }

    /// パッド上の位置を 0〜1 に直す（パッドの外までドラッグしても端で止める）
    nonisolated static func normalized(_ position: CGFloat, length: CGFloat) -> Double {
        guard length > 0 else { return 0.5 }
        return min(max(Double(position / length), 0), 1)
    }
}
