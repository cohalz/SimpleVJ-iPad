import Foundation
import Testing
@testable import SimpleVJ

struct DiagnosticLogTests {
    @Test("1 行ずつ、時刻付きで追記する")
    func appends() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = temp.url.appending(path: "diagnostics.log")

        DiagnosticLog.write("一行目", to: url)
        DiagnosticLog.write("二行目", to: url)

        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].hasSuffix(" 一行目"))
        #expect(lines[1].hasSuffix(" 二行目"))
        // 先頭は ISO 8601 の時刻
        #expect(lines[0].first?.isNumber == true)
    }

    @Test("大きくなりすぎたら古い方を捨て、行の途中から始まらない")
    func trims() throws {
        let temp = try TemporaryDirectory()
        defer { temp.remove() }
        let url = temp.url.appending(path: "diagnostics.log")
        let filler = String(repeating: "x", count: 1000)

        for index in 0..<400 {
            DiagnosticLog.write("\(index) \(filler)", to: url)
        }

        let data = try Data(contentsOf: url)
        #expect(data.count <= DiagnosticLog.maxBytes)
        let text = try #require(String(data: data, encoding: .utf8))
        let lines = text.split(separator: "\n")
        #expect(lines.last?.contains("399 ") == true, "新しい行は残る")
        #expect(!text.contains(" 0 \(filler)"), "古い行は捨てる")
        #expect(lines.first?.first?.isNumber == true, "先頭は時刻から始まる（行の途中ではない）")
    }

    @Test("書けない場所でも落ちない")
    func unwritableLocation() {
        DiagnosticLog.write("どこにも書けない", to: URL(filePath: "/nonexistent-directory/diagnostics.log"))
    }
}
