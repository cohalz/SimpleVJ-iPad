import Foundation

/// 素材の種類
enum MediaKind: String, Codable, Sendable {
    case video
    case image
    /// 文字の素材。ファイルは持たず、設定（TextSpec）だけを一覧に保存する
    case text
    /// ロゴの素材。形はアプリに入っていて、設定（LogoSpec）だけを一覧に保存する
    case logo
    /// その場で描く動画素材。設定（GeneratorSpec）だけを一覧に保存する
    case generator
    /// 言葉から作った動く素材。設定（SceneSpec）だけを一覧に保存する
    case scene
    /// AI が書いたプログラムで描く素材。設定（ShaderSpec）だけを一覧に保存する
    case shader
    /// 名札の素材（アイコンと DJ 名）。設定（NameTagSpec）を一覧に保存し、アイコンの写しをファイルに持つ
    case nameTag
    /// カメラの素材。設定（CameraSpec）だけを一覧に保存し、読み込むとその場の映像を映す
    case camera
    /// 音の波形の素材。設定（WaveformSpec）だけを一覧に保存し、読み込むとマイクの音を描く
    case waveform

    /// 実体のファイルがあるか（ファイルそのものが素材の動画・画像）
    var hasFile: Bool { self == .video || self == .image }

    /// ライブラリから消すときに、ファイルも一緒に消すか（名札はアイコンの写しを持つ）
    var ownsFile: Bool { hasFile || self == .nameTag }
}

/// ライブラリに登録した素材 1 件。動画・画像の実体のファイルはアプリのサンドボックスに置く。
struct MediaItem: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let kind: MediaKind
    /// メディア用ディレクトリの中のファイル名（`<id>.<拡張子>`）。名札ではアイコンの写し（なければ空）
    var fileName: String
    let addedAt: Date
    /// 動画の長さ（秒）。画像や、長さを読めなかった動画では nil
    var duration: Double?
    /// 文字の素材の設定。文字以外では nil（古い一覧にはこの項目がないが、そのまま読める）
    var text: TextSpec?
    /// ロゴの素材の設定。ロゴ以外では nil
    var logo: LogoSpec?
    /// ジェネレーターの素材の設定。ジェネレーター以外では nil
    var generator: GeneratorSpec?
    /// シーンの素材の設定。シーン以外では nil
    var scene: SceneSpec?
    /// プログラムの素材の設定。プログラム以外では nil
    var shader: ShaderSpec?
    /// 名札の素材の設定。名札以外では nil
    var nameTag: NameTagSpec?
    /// カメラの素材の設定。カメラ以外では nil
    var camera: CameraSpec?
    /// 音の波形の素材の設定。波形以外では nil
    var waveform: WaveformSpec?
}

/// ライブラリのファイルの置き場所
struct LibraryDirectories: Sendable {
    /// 素材の実体と一覧を置く場所（消えると困るので Application Support に置く）
    let root: URL
    /// サムネイルの置き場所（作り直せるので Caches に置く）
    let thumbnails: URL

    var media: URL { root.appending(path: "Media", directoryHint: .isDirectory) }
    var index: URL { root.appending(path: "library.json", directoryHint: .notDirectory) }

    static var `default`: LibraryDirectories {
        let fileManager = FileManager.default
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return LibraryDirectories(
            root: support.appending(path: "Library", directoryHint: .isDirectory),
            thumbnails: caches.appending(path: "Thumbnails", directoryHint: .isDirectory)
        )
    }

    /// ディレクトリを作る。素材の動画は大きいので iCloud バックアップの対象から外す。
    func prepare() throws {
        let fileManager = FileManager.default
        for directory in [root, media, thumbnails] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mediaURL = media
        try mediaURL.setResourceValues(values)
    }
}

/// ライブラリの一覧（並び順を含む）を JSON で読み書きする
enum LibraryIndex {
    /// 読めない・壊れている場合は空の一覧を返す（起動できなくなるのを防ぐ）。
    /// 実体のファイルが消えている項目は取り除く。
    static func load(from directories: LibraryDirectories) -> [MediaItem] {
        guard let data = try? Data(contentsOf: directories.index),
              let items = try? JSONDecoder().decode([MediaItem].self, from: data)
        else { return [] }
        let fileManager = FileManager.default
        return items.filter { item in
            // 文字・ロゴの素材は設定があれば残す。動画・画像は実体のファイルがあるものだけ残す
            switch item.kind {
            case .text: return item.text != nil
            case .logo: return item.logo != nil
            case .generator: return item.generator != nil
            case .scene: return item.scene != nil
            case .shader: return item.shader != nil
            // アイコンの写しが消えていても、名前だけの名札として残す
            case .nameTag: return item.nameTag != nil
            case .camera: return item.camera != nil
            case .waveform: return item.waveform != nil
            case .video, .image: break
            }
            return fileManager.fileExists(atPath: directories.media.appending(path: item.fileName).path(percentEncoded: false))
        }
    }

    static func save(_ items: [MediaItem], to directories: LibraryDirectories) throws {
        let data = try JSONEncoder().encode(items)
        try data.write(to: directories.index, options: .atomic)
    }
}
