import CoreGraphics
import Foundation

/// SVG の `<path d="...">` を CGPath にする。
/// 使える命令: M L H V C S Q T A Z（小文字は直前の点からの相対座標）。
enum SVGPath {
    enum ParseError: Error, Equatable {
        /// 命令の前に数字がある、知らない命令がある、など
        case unexpected(Character)
        /// 命令に必要な数字が足りない
        case missingNumber
    }

    static func parse(_ data: String) throws -> CGPath {
        var scanner = Scanner(Array(data.utf8))
        let path = CGMutablePath()
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        // 直前の制御点（S・T で使う）。直前の命令が C/S（Q/T）でなければ nil
        var lastCubicControl: CGPoint?
        var lastQuadControl: CGPoint?
        var command: UInt8?

        while true {
            scanner.skipSeparators()
            guard let byte = scanner.peek else { break }
            if Scanner.isCommand(byte) {
                command = byte
                scanner.advance()
            } else if command == nil || !Scanner.startsNumber(byte) {
                throw ParseError.unexpected(Character(UnicodeScalar(byte)))
            }
            guard let cmd = command else { break }
            let relative = cmd >= UInt8(ascii: "a")
            let base = relative ? current : .zero
            func point() throws -> CGPoint {
                let x = try scanner.number()
                let y = try scanner.number()
                return CGPoint(x: base.x + x, y: base.y + y)
            }

            switch cmd | 0x20 { // 小文字にそろえて分ける
            case UInt8(ascii: "m"):
                current = try point()
                subpathStart = current
                path.move(to: current)
                // M の後に続く座標は L として扱う
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
                lastCubicControl = nil
                lastQuadControl = nil
            case UInt8(ascii: "l"):
                current = try point()
                path.addLine(to: current)
                lastCubicControl = nil
                lastQuadControl = nil
            case UInt8(ascii: "h"):
                let x = try scanner.number()
                current = CGPoint(x: (relative ? current.x : 0) + x, y: current.y)
                path.addLine(to: current)
                lastCubicControl = nil
                lastQuadControl = nil
            case UInt8(ascii: "v"):
                let y = try scanner.number()
                current = CGPoint(x: current.x, y: (relative ? current.y : 0) + y)
                path.addLine(to: current)
                lastCubicControl = nil
                lastQuadControl = nil
            case UInt8(ascii: "c"):
                let c1 = try point()
                let c2 = try point()
                let end = try point()
                path.addCurve(to: end, control1: c1, control2: c2)
                current = end
                lastCubicControl = c2
                lastQuadControl = nil
            case UInt8(ascii: "s"):
                // 1 つ目の制御点は、直前の制御点を今の点で折り返したもの
                let c1 = lastCubicControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let c2 = try point()
                let end = try point()
                path.addCurve(to: end, control1: c1, control2: c2)
                current = end
                lastCubicControl = c2
                lastQuadControl = nil
            case UInt8(ascii: "q"):
                let c = try point()
                let end = try point()
                path.addQuadCurve(to: end, control: c)
                current = end
                lastQuadControl = c
                lastCubicControl = nil
            case UInt8(ascii: "t"):
                let c = lastQuadControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                let end = try point()
                path.addQuadCurve(to: end, control: c)
                current = end
                lastQuadControl = c
                lastCubicControl = nil
            case UInt8(ascii: "a"):
                let rx = try scanner.number()
                let ry = try scanner.number()
                let rotation = try scanner.number()
                let largeArc = try scanner.flag()
                let sweep = try scanner.flag()
                let end = try point()
                addArc(to: path, from: current, to: end, rx: rx, ry: ry, rotationDegrees: rotation, largeArc: largeArc, sweep: sweep)
                current = end
                lastCubicControl = nil
                lastQuadControl = nil
            case UInt8(ascii: "z"):
                path.closeSubpath()
                current = subpathStart
                lastCubicControl = nil
                lastQuadControl = nil
                // Z は数字を取らないので、続く数字は受け付けない
                command = nil
            default:
                throw ParseError.unexpected(Character(UnicodeScalar(cmd)))
            }
        }
        return path
    }

    /// SVG の弧（端点の指定）を、中心と角度の指定に直して描く（SVG 仕様の付録 B.2.4 の手順）
    static func addArc(
        to path: CGMutablePath, from start: CGPoint, to end: CGPoint,
        rx rxIn: CGFloat, ry ryIn: CGFloat, rotationDegrees: CGFloat, largeArc: Bool, sweep: Bool
    ) {
        var rx = abs(rxIn)
        var ry = abs(ryIn)
        // 半径が 0 か、始点と終点が同じなら直線（仕様どおり）
        guard rx > 0, ry > 0, start != end else {
            path.addLine(to: end)
            return
        }
        let phi = rotationDegrees * .pi / 180
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)
        let dx = (start.x - end.x) / 2
        let dy = (start.y - end.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy
        // 半径が小さすぎて届かないときは広げる
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            rx *= sqrt(lambda)
            ry *= sqrt(lambda)
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var coefficient = sqrt(max(0, numerator / denominator))
        if largeArc == sweep { coefficient = -coefficient }
        let cx1 = coefficient * rx * y1 / ry
        let cy1 = -coefficient * ry * x1 / rx
        let center = CGPoint(
            x: cosPhi * cx1 - sinPhi * cy1 + (start.x + end.x) / 2,
            y: sinPhi * cx1 + cosPhi * cy1 + (start.y + end.y) / 2
        )
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let startAngle = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var delta = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }
        // 半径 1 の円の弧を、楕円の大きさ・傾き・中心に変換して足す
        let transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: phi)
            .scaledBy(x: rx, y: ry)
        path.addRelativeArc(center: .zero, radius: 1, startAngle: startAngle, delta: delta, transform: transform)
    }
}

/// パスの文字列を読み進める
private struct Scanner {
    let bytes: [UInt8]
    var index = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    var peek: UInt8? { index < bytes.count ? bytes[index] : nil }

    mutating func advance() { index += 1 }

    static func isCommand(_ byte: UInt8) -> Bool {
        "MmLlHhVvCcSsQqTtAaZz".utf8.contains(byte)
    }

    static func startsNumber(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || byte == UInt8(ascii: "-") || byte == UInt8(ascii: "+") || byte == UInt8(ascii: ".")
    }

    /// 空白とカンマを飛ばす
    mutating func skipSeparators() {
        while let byte = peek, byte == UInt8(ascii: " ") || byte == UInt8(ascii: ",") || byte == 0x0A || byte == 0x0D || byte == 0x09 {
            advance()
        }
    }

    /// 数字を 1 つ読む。「-6.608.957」のように区切りなしで続く書き方（-6.608 と .957）にも対応する
    mutating func number() throws -> CGFloat {
        skipSeparators()
        let start = index
        if let byte = peek, byte == UInt8(ascii: "-") || byte == UInt8(ascii: "+") { advance() }
        var sawDot = false
        var sawDigit = false
        while let byte = peek {
            if (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) {
                sawDigit = true
                advance()
            } else if byte == UInt8(ascii: "."), !sawDot {
                sawDot = true
                advance()
            } else {
                break
            }
        }
        // 指数（1e-3 など）
        if sawDigit, let byte = peek, byte == UInt8(ascii: "e") || byte == UInt8(ascii: "E") {
            advance()
            if let sign = peek, sign == UInt8(ascii: "-") || sign == UInt8(ascii: "+") { advance() }
            while let byte = peek, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) { advance() }
        }
        guard sawDigit, let text = String(bytes: bytes[start..<index], encoding: .ascii), let value = Double(text) else {
            index = start
            throw SVGPath.ParseError.missingNumber
        }
        return CGFloat(value)
    }

    /// 弧の旗（0 か 1 の 1 文字）。「002.8」のように続けて書かれることがあるので 1 文字だけ読む
    mutating func flag() throws -> Bool {
        skipSeparators()
        guard let byte = peek, byte == UInt8(ascii: "0") || byte == UInt8(ascii: "1") else {
            throw SVGPath.ParseError.missingNumber
        }
        advance()
        return byte == UInt8(ascii: "1")
    }
}
