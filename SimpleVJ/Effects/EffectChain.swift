import CoreImage
import Foundation
import Observation

/// チェーンの 1 段
struct EffectSlot: Identifiable, Equatable, Codable, Sendable {
    let id: UUID
    let kind: EffectKind
    var parameters: EffectParameters
    var isEnabled = true
    /// 拍で動かす設定。nil ならオフ（古い保存にはこの項目がないが、そのまま読める）
    var beat: BeatModulation?

    init(kind: EffectKind, id: UUID = UUID()) {
        self.id = id
        self.kind = kind
        parameters = kind.defaultParameters
    }
}

/// 1 つの対象（デッキ A・B、オーバーレイ、マスター）にかけるエフェクトの並び。最大 8 段。
/// （全部の対象で 8 段ずつ使うと重いが、間に合わないフレームは飛ばし、熱くなったらフレームレートを下げる）
struct EffectChain: Equatable, Sendable {
    static let maxCount = 8

    private(set) var slots: [EffectSlot] = []

    var isFull: Bool { slots.count >= Self.maxCount }

    /// 末尾に追加する。いっぱいなら追加せずに nil を返す。
    @discardableResult
    mutating func append(_ kind: EffectKind) -> EffectSlot? {
        guard !isFull else { return nil }
        let slot = EffectSlot(kind: kind)
        slots.append(slot)
        return slot
    }

    mutating func remove(id: UUID) {
        slots.removeAll { $0.id == id }
    }

    /// `offset` 段だけ前（負）または後ろ（正）に動かす。端を越える分は端で止める。
    mutating func move(id: UUID, by offset: Int) {
        guard let index = slots.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index + offset, 0), slots.count - 1)
        guard target != index else { return }
        let slot = slots.remove(at: index)
        slots.insert(slot, at: target)
    }

    mutating func toggle(id: UUID) {
        guard let index = slots.firstIndex(where: { $0.id == id }) else { return }
        slots[index].isEnabled.toggle()
    }

    mutating func setParameters(_ parameters: EffectParameters, id: UUID) {
        guard let index = slots.firstIndex(where: { $0.id == id }) else { return }
        slots[index].parameters = EffectParameters(x: parameters.x, y: parameters.y, z: parameters.z)
    }

    mutating func setBeat(_ beat: BeatModulation?, id: UUID) {
        guard let index = slots.firstIndex(where: { $0.id == id }), !slots[index].kind.isBeatDriven else { return }
        slots[index].beat = beat
    }

    /// Renderer に渡す形。オフの段は含めない。
    var renderEffects: [any ImageEffect] {
        slots.filter(\.isEnabled).map { ConfiguredEffect(kind: $0.kind, parameters: $0.parameters, beat: $0.beat) }
    }
}

/// 種類とパラメーターを固定したエフェクト。レンダースレッドで使う。
struct ConfiguredEffect: ImageEffect {
    let kind: EffectKind
    let parameters: EffectParameters
    /// 拍で動かす設定（なければ動かさない）
    var beat: BeatModulation?

    init(kind: EffectKind, parameters: EffectParameters, beat: BeatModulation? = nil) {
        self.kind = kind
        self.parameters = parameters
        self.beat = beat
    }

    var preservesLayout: Bool { kind.preservesLayout }

    func apply(to image: CIImage) -> CIImage {
        kind.apply(to: image, parameters: parameters)
    }

    /// 拍で動かすときは、BPM の時計があるときだけ、拍の位置で決まるパラメーター・オン / オフにする
    func apply(to image: CIImage, context: EffectContext) -> CIImage {
        guard let beat, let position = context.beat else {
            return kind.apply(to: image, parameters: parameters, context: context)
        }
        guard beat.isApplied(beat: position) else { return image }
        return kind.apply(to: image, parameters: beat.modulated(parameters, beat: position), context: context)
    }
}

/// エフェクトをかける対象
enum EffectTarget: String, CaseIterable, Identifiable, Sendable {
    case deckA
    case deckB
    case overlay1
    case overlay2
    case overlay3
    case master

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .deckA: "デッキ A"
        case .deckB: "デッキ B"
        case .overlay1: "レイヤー 1"
        case .overlay2: "レイヤー 2"
        case .overlay3: "レイヤー 3"
        case .master: "マスター"
        }
    }

    /// オーバーレイのレイヤーなら、その番号（0 始まり）
    var overlayLayer: Int? {
        switch self {
        case .overlay1: 0
        case .overlay2: 1
        case .overlay3: 2
        case .deckA, .deckB, .master: nil
        }
    }

    /// オーバーレイのレイヤー（0 始まり）を対象にする
    static func overlay(_ layer: Int) -> EffectTarget {
        switch layer {
        case 1: .overlay2
        case 2: .overlay3
        default: .overlay1
        }
    }
}

/// デッキ・マスターごとのエフェクトチェーンを持ち、変わるたびに Renderer に渡す。
@MainActor
@Observable
final class EffectsController {
    private(set) var chains: [EffectTarget: EffectChain] = [:]
    /// 画面で編集している対象と段
    var selectedTarget: EffectTarget = .master
    var selectedSlotID: UUID?

    @ObservationIgnored private let renderer: Renderer?

    init(renderer: Renderer?) {
        self.renderer = renderer
    }

    /// エフェクトの選択画面のサムネイルの元にする、いまの描画の状態（Renderer がなければ空の状態）
    func previewSourceState() -> PipelineState {
        renderer?.currentState ?? PipelineState()
    }

    func chain(for target: EffectTarget) -> EffectChain {
        chains[target] ?? EffectChain()
    }

    var selectedSlot: EffectSlot? {
        guard let selectedSlotID else { return nil }
        return chain(for: selectedTarget).slots.first { $0.id == selectedSlotID }
    }

    /// 選択中の対象に追加し、追加した段を編集対象にする。いっぱいなら何もしない。
    func add(_ kind: EffectKind, to target: EffectTarget? = nil) {
        let target = target ?? selectedTarget
        var chain = chain(for: target)
        guard let slot = chain.append(kind) else { return }
        update(target, chain)
        selectedTarget = target
        selectedSlotID = slot.id
    }

    func remove(_ id: UUID, from target: EffectTarget) {
        var chain = chain(for: target)
        chain.remove(id: id)
        update(target, chain)
        if selectedSlotID == id { selectedSlotID = nil }
    }

    func move(_ id: UUID, in target: EffectTarget, by offset: Int) {
        var chain = chain(for: target)
        chain.move(id: id, by: offset)
        update(target, chain)
    }

    func toggle(_ id: UUID, in target: EffectTarget) {
        var chain = chain(for: target)
        chain.toggle(id: id)
        update(target, chain)
    }

    /// 段の「拍で動かす」を変える（nil でオフ）
    func setBeat(_ beat: BeatModulation?, for id: UUID, in target: EffectTarget) {
        var chain = chain(for: target)
        chain.setBeat(beat, id: id)
        update(target, chain)
    }

    func setParameters(_ parameters: EffectParameters, for id: UUID, in target: EffectTarget) {
        var chain = chain(for: target)
        chain.setParameters(parameters, id: id)
        update(target, chain)
    }

    private func update(_ target: EffectTarget, _ chain: EffectChain) {
        chains[target] = chain
        let effects = chain.renderEffects
        renderer?.updateState { state in
            switch target {
            case .deckA: state.deckAEffects = effects
            case .deckB: state.deckBEffects = effects
            case .overlay1, .overlay2, .overlay3:
                if let layer = target.overlayLayer, state.overlays.indices.contains(layer) {
                    state.overlays[layer].effects = effects
                }
            case .master: state.masterEffects = effects
            }
        }
    }
}
