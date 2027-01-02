// Stands in for Apple's simd module on Linux and Windows, with the same names, so the game's own files need no changes.
// Only what the game uses is here. SIMD2, SIMD3 and SIMD4 themselves are part of Swift on every system.
import Foundation

// MARK: Vectors

@inlinable @inline(__always) public func dot<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: FloatingPoint { (a * b).sum() }
@inlinable @inline(__always) public func length_squared<V: SIMD>(_ v: V) -> V.Scalar where V.Scalar: FloatingPoint { (v * v).sum() }
@inlinable @inline(__always) public func length<V: SIMD>(_ v: V) -> V.Scalar where V.Scalar: FloatingPoint { (v * v).sum().squareRoot() }
@inlinable @inline(__always) public func distance<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: FloatingPoint { length(a - b) }
@inlinable @inline(__always) public func normalize<V: SIMD>(_ v: V) -> V where V.Scalar: FloatingPoint { v / length(v) }
@inlinable @inline(__always) public func cross<S: FloatingPoint>(_ a: SIMD3<S>, _ b: SIMD3<S>) -> SIMD3<S> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

@inlinable @inline(__always) public func simd_dot<V: SIMD>(_ a: V, _ b: V) -> V.Scalar where V.Scalar: FloatingPoint { dot(a, b) }
@inlinable @inline(__always) public func simd_length<V: SIMD>(_ v: V) -> V.Scalar where V.Scalar: FloatingPoint { length(v) }
@inlinable @inline(__always) public func simd_length_squared<V: SIMD>(_ v: V) -> V.Scalar where V.Scalar: FloatingPoint { length_squared(v) }
@inlinable @inline(__always) public func simd_normalize<V: SIMD>(_ v: V) -> V where V.Scalar: FloatingPoint { normalize(v) }
@inlinable @inline(__always) public func simd_min<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: FloatingPoint { a.replacing(with: b, where: b .< a) }
@inlinable @inline(__always) public func simd_max<V: SIMD>(_ a: V, _ b: V) -> V where V.Scalar: FloatingPoint { a.replacing(with: b, where: b .> a) }
@inlinable @inline(__always) public func simd_clamp<V: SIMD>(_ v: V, _ lo: V, _ hi: V) -> V where V.Scalar: FloatingPoint { simd_min(simd_max(v, lo), hi) }
@inlinable @inline(__always) public func simd_smoothstep<S: BinaryFloatingPoint>(_ a: S, _ b: S, _ x: S) -> S { let t = Swift.min(Swift.max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }

// Plain min and max only for the one kind of vector the game uses them on. Made for all kinds, they slow the compiler's search through every min and max.
@inlinable @inline(__always) public func min(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD2<Float> { simd_min(a, b) }
@inlinable @inline(__always) public func max(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> SIMD2<Float> { simd_max(a, b) }

// MARK: Matrices, kept column by column and laid out in memory as Apple's are

public struct simd_float3x3 {
    public var columns: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)
    @inlinable public init(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) { columns = (a, b, c) }
    @inlinable public static func * (m: Self, v: SIMD3<Float>) -> SIMD3<Float> { let a = m.columns.0 * v.x, b = m.columns.1 * v.y, c = m.columns.2 * v.z; return a + b + c }
    @inlinable public static func * (m: Self, n: Self) -> Self { Self(m * n.columns.0, m * n.columns.1, m * n.columns.2) }
}

/// The two kinds of 4 by 4 matrix differ only in how finely they count.
public protocol Matrix4 {
    associatedtype S: BinaryFloatingPoint & SIMDScalar
    typealias V = SIMD4<S>
    var columns: (SIMD4<S>, SIMD4<S>, SIMD4<S>, SIMD4<S>) { get set }
    init(columns: (SIMD4<S>, SIMD4<S>, SIMD4<S>, SIMD4<S>))
}
public struct simd_float4x4: Matrix4 {
    public var columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    @inlinable @inline(__always) public init(columns: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)) { self.columns = columns }
    @inlinable public init(_ q: simd_quatf) { self.init(turn: q.vector) }
}
public struct simd_double4x4: Matrix4 {
    public var columns: (SIMD4<Double>, SIMD4<Double>, SIMD4<Double>, SIMD4<Double>)
    @inlinable @inline(__always) public init(columns: (SIMD4<Double>, SIMD4<Double>, SIMD4<Double>, SIMD4<Double>)) { self.columns = columns }
    @inlinable public init(_ q: simd_quatd) { self.init(turn: q.vector) }
}
extension Matrix4 {
    @inlinable @inline(__always) public init() { self.init(columns: (.zero, .zero, .zero, .zero)) }
    @inlinable @inline(__always) public init(_ a: SIMD4<S>, _ b: SIMD4<S>, _ c: SIMD4<S>, _ d: SIMD4<S>) { self.init(columns: (a, b, c, d)) }
    @inlinable @inline(__always) public init(diagonal d: SIMD4<S>) { self.init(columns: (SIMD4(d.x, 0, 0, 0), SIMD4(0, d.y, 0, 0), SIMD4(0, 0, d.z, 0), SIMD4(0, 0, 0, d.w))) }
    /// From a turn given as a quaternion: x, y, z and then the real part.
    @inlinable init(turn q: SIMD4<S>) {
        let x = q.x, y = q.y, z = q.z, w = q.w
        let xx = x * x, yy = y * y, zz = z * z, xy = x * y, xz = x * z, yz = y * z, wx = w * x, wy = w * y, wz = w * z
        let a = SIMD4<S>(1 - 2 * (yy + zz), 2 * (xy + wz), 2 * (xz - wy), 0)
        let b = SIMD4<S>(2 * (xy - wz), 1 - 2 * (xx + zz), 2 * (yz + wx), 0)
        let c = SIMD4<S>(2 * (xz + wy), 2 * (yz - wx), 1 - 2 * (xx + yy), 0)
        self.init(columns: (a, b, c, SIMD4(0, 0, 0, 1)))
    }
    @inlinable @inline(__always) public static func * (m: Self, v: SIMD4<S>) -> SIMD4<S> {
        let a = m.columns.0 * v.x, b = m.columns.1 * v.y, c = m.columns.2 * v.z, d = m.columns.3 * v.w
        return (a + b) + (c + d)
    }
    @inlinable @inline(__always) public static func * (m: Self, n: Self) -> Self { Self(columns: (m * n.columns.0, m * n.columns.1, m * n.columns.2, m * n.columns.3)) }
    @inlinable @inline(__always) public static func + (m: Self, n: Self) -> Self { Self(columns: (m.columns.0 + n.columns.0, m.columns.1 + n.columns.1, m.columns.2 + n.columns.2, m.columns.3 + n.columns.3)) }
    @inlinable @inline(__always) public static func += (m: inout Self, n: Self) { m = m + n }
    @inlinable public var transpose: Self {
        let (a, b, c, d) = columns
        return Self(columns: (SIMD4(a.x, b.x, c.x, d.x), SIMD4(a.y, b.y, c.y, d.y), SIMD4(a.z, b.z, c.z, d.z), SIMD4(a.w, b.w, c.w, d.w)))
    }
    /// The six small determinants of the first two columns and of the last two, from which the rest follows.
    @inlinable var minors: (s: (S, S, S, S, S, S), c: (S, S, S, S, S, S)) {
        let (a, b, c, d) = columns
        let s0 = a.x * b.y - b.x * a.y, s1 = a.x * b.z - b.x * a.z, s2 = a.x * b.w - b.x * a.w
        let s3 = a.y * b.z - b.y * a.z, s4 = a.y * b.w - b.y * a.w, s5 = a.z * b.w - b.z * a.w
        let c0 = c.x * d.y - d.x * c.y, c1 = c.x * d.z - d.x * c.z, c2 = c.x * d.w - d.x * c.w
        let c3 = c.y * d.z - d.y * c.z, c4 = c.y * d.w - d.y * c.w, c5 = c.z * d.w - d.z * c.w
        return ((s0, s1, s2, s3, s4, s5), (c0, c1, c2, c3, c4, c5))
    }
    @inlinable public var determinant: S {
        let (s, c) = minors
        let p = s.0 * c.5 - s.1 * c.4 + s.2 * c.3, q = s.3 * c.2 - s.4 * c.1 + s.5 * c.0
        return p + q
    }
    @inlinable public var inverse: Self {
        let (a, b, c, d) = columns, (s, k) = minors, i = 1 / determinant
        let w0 = SIMD4<S>(b.y * k.5 - b.z * k.4 + b.w * k.3, a.z * k.4 - a.y * k.5 - a.w * k.3, d.y * s.5 - d.z * s.4 + d.w * s.3, c.z * s.4 - c.y * s.5 - c.w * s.3)
        let w1 = SIMD4<S>(b.z * k.2 - b.x * k.5 - b.w * k.1, a.x * k.5 - a.z * k.2 + a.w * k.1, d.z * s.2 - d.x * s.5 - d.w * s.1, c.x * s.5 - c.z * s.2 + c.w * s.1)
        let w2 = SIMD4<S>(b.x * k.4 - b.y * k.2 + b.w * k.0, a.y * k.2 - a.x * k.4 - a.w * k.0, d.x * s.4 - d.y * s.2 + d.w * s.0, c.y * s.2 - c.x * s.4 - c.w * s.0)
        let w3 = SIMD4<S>(b.y * k.1 - b.x * k.3 - b.z * k.0, a.x * k.3 - a.y * k.1 + a.z * k.0, d.y * s.1 - d.x * s.3 - d.z * s.0, c.x * s.3 - c.y * s.1 + c.z * s.0)
        return Self(columns: (w0 * i, w1 * i, w2 * i, w3 * i))
    }
}
public typealias float3x3 = simd_float3x3
public typealias float4x4 = simd_float4x4
public typealias double4x4 = simd_double4x4
public let matrix_identity_float3x3 = simd_float3x3(SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1))
public let matrix_identity_float4x4 = simd_float4x4(diagonal: SIMD4(1, 1, 1, 1))
public let matrix_identity_double4x4 = simd_double4x4(diagonal: SIMD4(1, 1, 1, 1))

// MARK: Turns

public struct simd_quatf {
    public var vector: SIMD4<Float>
    @inlinable public init(angle: Float, axis: SIMD3<Float>) { let h = axis * sin(angle / 2); vector = SIMD4(h.x, h.y, h.z, cos(angle / 2)) }
    @inlinable public init(ix: Float, iy: Float, iz: Float, r: Float) { vector = SIMD4(ix, iy, iz, r) }
}
public struct simd_quatd {
    public var vector: SIMD4<Double>
    @inlinable public init(angle: Double, axis: SIMD3<Double>) { let h = axis * sin(angle / 2); vector = SIMD4(h.x, h.y, h.z, cos(angle / 2)) }
    @inlinable public init(ix: Double, iy: Double, iz: Double, r: Double) { vector = SIMD4(ix, iy, iz, r) }
}
