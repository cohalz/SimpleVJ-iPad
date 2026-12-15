import Foundation
import os

/// 実機で起きたことを後から調べるための記録。
/// アプリの Documents/diagnostics.log に追記し、Mac から devicectl で取り出して読む。
/// （本番中に落ちたときや、外部ディスプレイが期待どおりに動かないときの調査用）
enum DiagnosticLog {
    /// ファイルがこの大きさを超えたら、古い半分を捨てる
    static let maxBytes = 256 * 1024

    private static let lock = OSAllocatedUnfairLock()
    /// 時刻の書式（ミリ秒まで）。値型なのでどのスレッドから使ってもよい
    private static let timeStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .current)

    static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appending(path: "diagnostics.log")
    }

    /// 1 行書き足す。失敗しても落とさない（記録のせいで落ちないように）。
    static func write(_ message: String, to url: URL = fileURL) {
        let line = "\(Date.now.formatted(timeStyle)) \(message)\n"
        sceneLog.info("\(message, privacy: .public)")
        lock.withLock {
            let fileManager = FileManager.default
            if !fileManager.fileExists(atPath: url.path(percentEncoded: false)) {
                fileManager.createFile(atPath: url.path(percentEncoded: false), contents: nil)
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
            trimIfNeeded(url)
        }
    }

    private static func trimIfNeeded(_ url: URL) {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.size] as? Int,
              size > maxBytes,
              let data = try? Data(contentsOf: url)
        else { return }
        // 新しい方の半分を残す（行の途中から始まらないよう、最初の改行の後から）
        let tail = data.suffix(maxBytes / 2)
        let start = tail.firstIndex(of: UInt8(ascii: "\n")).map { tail.index(after: $0) } ?? tail.startIndex
        try? Data(tail[start...]).write(to: url, options: .atomic)
    }
}
