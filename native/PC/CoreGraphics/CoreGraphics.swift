// The part of Apple's CoreGraphics that the game draws with, done on the processor: filled and stroked paths,
// clipping, pictures and two blend modes, into 8-bit grey or colour. As on Apple's, y points up and the first row is the top one.
@_exported import Foundation

public enum CGImageAlphaInfo: UInt32 { case none = 0, premultipliedLast = 1, premultipliedFirst = 2, last = 3, first = 4, noneSkipLast = 5, noneSkipFirst = 6 }
public struct CGBitmapInfo { public let rawValue: UInt32; public static let byteOrder16Little = CGBitmapInfo(rawValue: 1 << 12), byteOrder32Little = CGBitmapInfo(rawValue: 2 << 12) }
public enum CGBlendMode: Int32 { case normal, multiply, screen, overlay, darken, lighten }
public enum CGLineCap: Int32 { case butt, round, square }

public final class CGColorSpace {
    public static let sRGB = "kCGColorSpaceSRGB"
    let grey: Bool
    init(grey: Bool) { self.grey = grey }
    public convenience init?(name: String) { self.init(grey: false) }
}
public func CGColorSpaceCreateDeviceGray() -> CGColorSpace { CGColorSpace(grey: true) }
public func CGColorSpaceCreateDeviceRGB() -> CGColorSpace { CGColorSpace(grey: false) }

public final class CGColor {
    let r, g, b, a: CGFloat
    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { r = red; g = green; b = blue; a = alpha }
    public convenience init(srgbRed: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { self.init(red: srgbRed, green: green, blue: blue, alpha: alpha) }
    public convenience init(gray: CGFloat, alpha: CGFloat) { self.init(red: gray, green: gray, blue: gray, alpha: alpha) }
    public var components: [CGFloat]? { [r, g, b, a] }
    public var alpha: CGFloat { a }
    public func copy(alpha: CGFloat) -> CGColor? { CGColor(red: r, green: g, blue: b, alpha: alpha) }
}

/// A picture: rows from the top, colour with its alpha already multiplied in, or one grey byte each.
public final class CGImage {
    public let width, height: Int
    public let pixels: [UInt8]
    public let channels: Int
    public init(width: Int, height: Int, channels: Int = 4, pixels: [UInt8]) { self.width = width; self.height = height; self.channels = channels; self.pixels = pixels }
}

/// x' = a x + c y + tx, y' = b x + d y + ty.
struct Matrix {
    var a: CGFloat = 1, b: CGFloat = 0, c: CGFloat = 0, d: CGFloat = 1, tx: CGFloat = 0, ty: CGFloat = 0
    func apply(_ p: CGPoint) -> CGPoint { CGPoint(x: a * p.x + c * p.y + tx, y: b * p.x + d * p.y + ty) }
    func undo(_ p: CGPoint) -> CGPoint {
        let det = a * d - b * c, x = p.x - tx, y = p.y - ty
        return CGPoint(x: (d * x - c * y) / det, y: (a * y - b * x) / det)
    }
    var scale: CGFloat { sqrt(abs(a * d - b * c)) }
}

/// Runs of points, each open or closed.
struct Lines {
    var all: [(points: [CGPoint], closed: Bool)] = []
    mutating func move(_ p: CGPoint) { all.append(([p], false)) }
    mutating func add(_ p: CGPoint) { if all.isEmpty || all[all.count - 1].closed { move(all.last?.points.first ?? p) }; all[all.count - 1].points.append(p) }
    mutating func close() { if !all.isEmpty { all[all.count - 1].closed = true } }
    mutating func arc(_ c: CGPoint, _ rx: CGFloat, _ ry: CGFloat, _ from: CGFloat, _ sweep: CGFloat, _ m: Matrix) {
        let n = max(4, Int(abs(sweep) * sqrt(max(rx, ry) * m.scale) * 1.2))
        for i in 0...n {
            let t = from + sweep * CGFloat(i) / CGFloat(n), p = m.apply(CGPoint(x: c.x + rx * cos(t), y: c.y + ry * sin(t)))
            if i == 0 && (all.isEmpty || all[all.count - 1].closed) { move(p) } else { add(p) }
        }
    }
    mutating func rect(_ r: CGRect, _ m: Matrix) {
        move(m.apply(CGPoint(x: r.minX, y: r.minY)))
        for p in [CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)] { add(m.apply(p)) }
        close()
    }
    mutating func rounded(_ r: CGRect, _ w: CGFloat, _ h: CGFloat, _ m: Matrix) {
        let w = min(w, r.width / 2), h = min(h, r.height / 2), q = CGFloat.pi / 2
        if w <= 0 || h <= 0 { rect(r, m); return }
        all.append(([], false))
        arc(CGPoint(x: r.maxX - w, y: r.minY + h), w, h, -q, q, m)
        arc(CGPoint(x: r.maxX - w, y: r.maxY - h), w, h, 0, q, m)
        arc(CGPoint(x: r.minX + w, y: r.maxY - h), w, h, q, q, m)
        arc(CGPoint(x: r.minX + w, y: r.minY + h), w, h, 2 * q, q, m)
        close()
    }
}

public final class CGPath {
    let rect: CGRect, corner: CGSize
    public init(roundedRect: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat, transform: UnsafeRawPointer?) { rect = roundedRect; corner = CGSize(width: cornerWidth, height: cornerHeight) }
    public convenience init(rect: CGRect, transform: UnsafeRawPointer?) { self.init(roundedRect: rect, cornerWidth: 0, cornerHeight: 0, transform: transform) }
}

public final class CGContext {
    private struct State {
        var matrix = Matrix(), fill: [CGFloat] = [0, 0, 0, 1], stroke: [CGFloat] = [0, 0, 0, 1], width: CGFloat = 1
        var dash: [CGFloat] = [], phase: CGFloat = 0, cap = CGLineCap.butt, blend = CGBlendMode.normal, smooth = true
        var mask: [UInt8]? = nil
    }
    public let width, height, bytesPerRow: Int
    public var data: UnsafeMutableRawPointer? { UnsafeMutableRawPointer(pixels) }
    private let pixels: UnsafeMutablePointer<UInt8>, owned: Bool, channels: Int
    private var state = State(), saved: [State] = [], path = Lines()
    /// Where text is next drawn.
    public var textPosition = CGPoint(x: 0, y: 0)

    public init?(data: UnsafeMutableRawPointer?, width: Int, height: Int, bitsPerComponent: Int, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32) {
        guard width > 0, height > 0, bitsPerComponent == 8 else { return nil }
        self.width = width; self.height = height; channels = space.grey ? 1 : 4
        self.bytesPerRow = bytesPerRow == 0 ? width * channels : bytesPerRow
        owned = data == nil
        if let d = data { pixels = d.assumingMemoryBound(to: UInt8.self) }
        else { pixels = .allocate(capacity: self.bytesPerRow * height); pixels.initialize(repeating: 0, count: self.bytesPerRow * height) }
    }
    deinit { if owned { pixels.deallocate() } }

    public func saveGState() { saved.append(state) }
    public func restoreGState() { if let s = saved.popLast() { state = s } }
    public func translateBy(x: CGFloat, y: CGFloat) { let p = state.matrix.apply(CGPoint(x: x, y: y)); state.matrix.tx = p.x; state.matrix.ty = p.y }
    public func scaleBy(x: CGFloat, y: CGFloat) { state.matrix.a *= x; state.matrix.b *= x; state.matrix.c *= y; state.matrix.d *= y }
    public func rotate(by t: CGFloat) {
        let m = state.matrix, k = cos(t), s = sin(t)
        state.matrix.a = m.a * k + m.c * s; state.matrix.b = m.b * k + m.d * s
        state.matrix.c = m.c * k - m.a * s; state.matrix.d = m.d * k - m.b * s
    }

    public func setFillColor(_ c: CGColor) { state.fill = [c.r, c.g, c.b, c.a] }
    public func setFillColor(gray: CGFloat, alpha: CGFloat) { state.fill = [gray, gray, gray, alpha] }
    public func setStrokeColor(_ c: CGColor) { state.stroke = [c.r, c.g, c.b, c.a] }
    public func setStrokeColor(gray: CGFloat, alpha: CGFloat) { state.stroke = [gray, gray, gray, alpha] }
    public func setLineWidth(_ w: CGFloat) { state.width = w }
    public func setLineCap(_ c: CGLineCap) { state.cap = c }
    public func setLineDash(phase: CGFloat, lengths: [CGFloat]) { state.phase = phase; state.dash = lengths }
    public func setBlendMode(_ m: CGBlendMode) { state.blend = m }
    public func setShouldAntialias(_ on: Bool) { state.smooth = on }
    public func setAllowsFontSmoothing(_ on: Bool) {}

    public func beginPath() { path = Lines() }
    public func closePath() { path.close() }
    public func move(to p: CGPoint) { path.move(state.matrix.apply(p)) }
    public func addLine(to p: CGPoint) { path.add(state.matrix.apply(p)) }
    public func addLines(between p: [CGPoint]) { guard let f = p.first else { return }; move(to: f); for q in p.dropFirst() { addLine(to: q) } }
    public func addRect(_ r: CGRect) { path.rect(r, state.matrix) }
    public func addPath(_ p: CGPath) { path.rounded(p.rect, p.corner.width, p.corner.height, state.matrix) }
    public func addEllipse(in r: CGRect) { path.all.append(([], false)); path.arc(CGPoint(x: r.midX, y: r.midY), r.width / 2, r.height / 2, 0, 2 * .pi, state.matrix); path.close() }
    public func addArc(center: CGPoint, radius: CGFloat, startAngle: CGFloat, endAngle: CGFloat, clockwise: Bool) {
        var sweep = endAngle - startAngle
        if clockwise { while sweep > 0 { sweep -= 2 * .pi } } else { while sweep < 0 { sweep += 2 * .pi } }
        if abs(endAngle - startAngle) >= 2 * .pi { sweep = clockwise ? -2 * .pi : 2 * .pi }
        path.arc(center, radius, radius, startAngle, sweep, state.matrix)
    }

    public func fillPath() { paint(path, state.fill); beginPath() }
    public func strokePath() { paint(stroked(path), state.stroke); beginPath() }
    public func fill(_ r: CGRect) { var l = Lines(); l.rect(r, state.matrix); paint(l, state.fill); beginPath() }
    public func fill(_ r: [CGRect]) { for x in r { fill(x) } }
    public func fillEllipse(in r: CGRect) { beginPath(); addEllipse(in: r); fillPath() }
    public func stroke(_ r: CGRect) { beginPath(); addRect(r); strokePath() }
    public func strokeEllipse(in r: CGRect) { beginPath(); addEllipse(in: r); strokePath() }
    public func strokeLineSegments(between p: [CGPoint]) { beginPath(); for i in stride(from: 0, to: p.count - 1, by: 2) { move(to: p[i]); addLine(to: p[i + 1]) }; strokePath() }
    public func clip() {
        var mask = [UInt8](repeating: 0, count: width * height)
        cover(path) { x, row, c in let old = state.mask.map { CGFloat($0[row * width + x]) / 255 } ?? 1; mask[row * width + x] = UInt8(c * old * 255 + 0.5) }
        state.mask = mask; beginPath()
    }
    public func clip(to r: CGRect) { beginPath(); addRect(r); clip() }

    public func makeImage() -> CGImage? {
        var out = [UInt8](repeating: 0, count: width * height * channels)
        out.withUnsafeMutableBufferPointer { b in for y in 0..<height { (b.baseAddress! + y * width * channels).update(from: pixels + y * bytesPerRow, count: width * channels) } }
        return CGImage(width: width, height: height, channels: channels, pixels: out)
    }

    public func draw(_ image: CGImage, in r: CGRect) {
        var l = Lines(); l.rect(r, state.matrix)
        let w = image.width, h = image.height, n = image.channels, m = state.matrix
        cover(l) { x, row, cover in
            let p = m.undo(CGPoint(x: CGFloat(x) + 0.5, y: CGFloat(height - row) - 0.5))
            let u = (p.x - r.minX) / r.width * CGFloat(w) - 0.5, v = (r.maxY - p.y) / r.height * CGFloat(h) - 0.5
            let x0 = Int(floor(u)), y0 = Int(floor(v)), fx = u - CGFloat(x0), fy = v - CGFloat(y0)
            var sum: [CGFloat] = [0, 0, 0, 0]
            for (dx, dy, k) in [(0, 0, (1 - fx) * (1 - fy)), (1, 0, fx * (1 - fy)), (0, 1, (1 - fx) * fy), (1, 1, fx * fy)] {
                let i = (min(max(y0 + dy, 0), h - 1) * w + min(max(x0 + dx, 0), w - 1)) * n
                for j in 0..<4 { sum[j] += k * CGFloat(n == 4 ? image.pixels[i + j] : j == 3 ? 255 : image.pixels[i]) / 255 }
            }
            let a = sum[3]
            blend(x, row, a > 0 ? [sum[0] / a, sum[1] / a, sum[2] / a, a] : sum, cover)
        }
    }

    /// The outline of a stroke, as shapes that all wind the same way so that their overlaps fill once.
    private func stroked(_ lines: Lines) -> Lines {
        let m = state.matrix, half = state.width / 2
        var out = Lines()
        func shape(_ p: [CGPoint]) {
            var area: CGFloat = 0
            for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; area += a.x * b.y - a.y * b.x }
            let q = area < 0 ? Array(p.reversed()) : p
            out.move(m.apply(q[0])); for x in q.dropFirst() { out.add(m.apply(x)) }; out.close()
        }
        func dot(_ c: CGPoint) {
            let n = max(8, Int(sqrt(half * m.scale) * 8))
            shape((0..<n).map { i in let t = 2 * .pi * CGFloat(i) / CGFloat(n); return CGPoint(x: c.x + half * cos(t), y: c.y + half * sin(t)) })
        }
        for run in lines.all where run.points.count > 1 {
            var p = run.points.map { m.undo($0) }
            if run.closed { p.append(p[0]) }
            var pieces = [p]
            if !state.dash.isEmpty && state.dash.reduce(0, +) > 0 {
                let dash = state.dash.count % 2 == 0 ? state.dash : state.dash + state.dash
                var i = 0, left = dash[0], skip = state.phase.truncatingRemainder(dividingBy: dash.reduce(0, +))
                while skip > 0 { if skip >= left { skip -= left; i = (i + 1) % dash.count; left = dash[i] } else { left -= skip; skip = 0 } }
                pieces = []; var piece: [CGPoint] = i % 2 == 0 ? [p[0]] : []
                for k in 1..<p.count {
                    var a = p[k - 1]; let b = p[k]
                    var length = hypot(b.x - a.x, b.y - a.y)
                    while length > left {
                        let t = left / length
                        a = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t); length -= left
                        if i % 2 == 0 { piece.append(a); pieces.append(piece); piece = [] } else { piece = [a] }
                        i = (i + 1) % dash.count; left = dash[i]
                    }
                    left -= length
                    if i % 2 == 0 { piece.append(b) }
                }
                if piece.count > 1 { pieces.append(piece) }
            }
            for var q in pieces where q.count > 1 {
                let closed = run.closed && state.dash.isEmpty
                if state.cap == .square && !closed {
                    func out(_ a: CGPoint, _ b: CGPoint) -> CGPoint { let l = max(hypot(a.x - b.x, a.y - b.y), 1e-9); return CGPoint(x: a.x + (a.x - b.x) / l * half, y: a.y + (a.y - b.y) / l * half) }
                    q[0] = out(q[0], q[1]); q[q.count - 1] = out(q[q.count - 1], q[q.count - 2])
                }
                for k in 1..<q.count {
                    let a = q[k - 1], b = q[k], l = hypot(b.x - a.x, b.y - a.y)
                    if l < 1e-9 { continue }
                    let nx = -(b.y - a.y) / l * half, ny = (b.x - a.x) / l * half
                    shape([CGPoint(x: a.x + nx, y: a.y + ny), CGPoint(x: b.x + nx, y: b.y + ny), CGPoint(x: b.x - nx, y: b.y - ny), CGPoint(x: a.x - nx, y: a.y - ny)])
                }
                // Corners: a mitre as on Apple's, unless it would reach too far.
                for k in (closed ? 0 : 1)..<(q.count - 1) {
                    let a = q[k == 0 ? q.count - 2 : k - 1], b = q[k], c = q[k + 1]
                    let l1 = hypot(b.x - a.x, b.y - a.y), l2 = hypot(c.x - b.x, c.y - b.y)
                    if l1 < 1e-9 || l2 < 1e-9 { continue }
                    let ux = (b.x - a.x) / l1, uy = (b.y - a.y) / l1, vx = (c.x - b.x) / l2, vy = (c.y - b.y) / l2
                    let turn = ux * vy - uy * vx
                    if abs(turn) < 1e-6 { continue }
                    let s: CGFloat = turn > 0 ? -half : half
                    let p1 = CGPoint(x: b.x - uy * s, y: b.y + ux * s), p2 = CGPoint(x: b.x - vy * s, y: b.y + vx * s)
                    let t = ((p2.x - p1.x) * vy - (p2.y - p1.y) * vx) / turn
                    let tip = CGPoint(x: p1.x + ux * t, y: p1.y + uy * t)
                    shape(hypot(tip.x - b.x, tip.y - b.y) <= 10 * half ? [b, p1, tip, p2] : [b, p1, p2])
                }
                if state.cap == .round && !closed { dot(q[0]); dot(q[q.count - 1]) }
            }
        }
        return out
    }

    /// Calls `pixel` with how much of each pixel the shape covers: exact across, four lines down.
    private func cover(_ lines: Lines, _ pixel: (_ x: Int, _ row: Int, _ cover: CGFloat) -> Void) {
        struct Edge { var x0, y0, x1, y1: CGFloat; var wind: Int }
        var edges: [Edge] = [], low = CGFloat(height), high: CGFloat = 0
        for run in lines.all where run.points.count > 2 {
            for i in run.points.indices {
                var a = run.points[i], b = run.points[(i + 1) % run.points.count]
                a.y = CGFloat(height) - a.y; b.y = CGFloat(height) - b.y
                if a.y == b.y || !a.x.isFinite || !b.x.isFinite || !a.y.isFinite || !b.y.isFinite { continue }
                let e = a.y < b.y ? Edge(x0: a.x, y0: a.y, x1: b.x, y1: b.y, wind: 1) : Edge(x0: b.x, y0: b.y, x1: a.x, y1: a.y, wind: -1)
                edges.append(e); low = min(low, e.y0); high = max(high, e.y1)
            }
        }
        let first = Int(max(0, min(floor(low), CGFloat(height)))), last = Int(max(0, min(ceil(high), CGFloat(height))))
        if first >= last { return }
        edges.sort { $0.y0 < $1.y0 }
        let samples = state.smooth ? 4 : 1
        var row = [CGFloat](repeating: 0, count: width + 1), next = 0, live: [Edge] = []
        for y in first..<last {
            while next < edges.count && edges[next].y0 < CGFloat(y + 1) { live.append(edges[next]); next += 1 }
            live.removeAll { $0.y1 <= CGFloat(y) }
            var left = width, right = 0
            for s in 0..<samples {
                let at = CGFloat(y) + (CGFloat(s) + 0.5) / CGFloat(samples)
                var cross: [(x: CGFloat, wind: Int)] = []
                for e in live where e.y0 <= at && at < e.y1 { cross.append((e.x0 + (e.x1 - e.x0) * (at - e.y0) / (e.y1 - e.y0), e.wind)) }
                cross.sort { $0.x < $1.x }
                var wind = 0, from: CGFloat = 0
                for c in cross {
                    if wind == 0 { from = c.x }
                    wind += c.wind
                    if wind != 0 { continue }
                    var a = max(0, min(from, CGFloat(width))), b = max(0, min(c.x, CGFloat(width)))
                    if !state.smooth { a = (a - 0.5).rounded(.up); b = (b - 0.5).rounded(.up) }
                    if b <= a { continue }
                    let i = Int(a), j = min(Int(b), width)
                    if i == j { row[i] += b - a }
                    else { row[i] += CGFloat(i + 1) - a; for k in (i + 1)..<j { row[k] += 1 }; row[j] += b - CGFloat(j) }
                    left = min(left, i); right = max(right, min(j + 1, width))
                }
            }
            if left < right { for x in left..<right where row[x] > 0 { pixel(x, y, min(1, row[x] / CGFloat(samples))) } }
            for x in min(left, width)...width { row[x] = 0 }
        }
    }

    private func paint(_ lines: Lines, _ colour: [CGFloat]) { cover(lines) { x, row, c in blend(x, row, colour, c) } }

    private func blend(_ x: Int, _ row: Int, _ colour: [CGFloat], _ cover: CGFloat) {
        var k = cover * colour[3]
        if let m = state.mask { k *= CGFloat(m[row * width + x]) / 255 }
        if k <= 0 { return }
        let p = pixels + row * bytesPerRow + x * channels
        let grey = channels == 1
        let under = grey ? 1 : CGFloat(p[3]) / 255
        for j in 0..<(grey ? 1 : 3) {
            let source = grey ? 0.299 * colour[0] + 0.587 * colour[1] + 0.114 * colour[2] : colour[j]
            let old = CGFloat(p[j]) / 255
            var over = source * k + old * (1 - k)
            if state.blend == .lighten { over = source * k * (1 - under) + old * (1 - k) + k * max(source * under, old) }
            p[j] = UInt8(max(0, min(1, over)) * 255 + 0.5)
        }
        if !grey { p[3] = UInt8(max(0, min(1, k + under * (1 - k))) * 255 + 0.5) }
    }
}

// Text. Until a font is chosen, a line takes up its room but draws nothing.
public typealias CFData = Data
public typealias CFURL = URL
public typealias CFString = String
public typealias CFDictionary = [AnyHashable: Any]
public func CFDataGetBytePtr(_ d: CFData) -> UnsafePointer<UInt8>? {
    d.withUnsafeBytes { let p = UnsafeMutablePointer<UInt8>.allocate(capacity: $0.count); p.initialize(from: $0.bindMemory(to: UInt8.self).baseAddress!, count: $0.count); return UnsafePointer(p) }
}
public final class CGDataProvider { public let data: CFData?; public init?(data: CFData) { self.data = data } }
extension CGImage {
    public var bitsPerComponent: Int { 8 }
    public var bitsPerPixel: Int { channels * 8 }
    public var bytesPerRow: Int { width * channels }
    public var dataProvider: CGDataProvider? { CGDataProvider(data: Data(pixels)) }
}
