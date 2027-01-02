// Shaders and what they are built into. They come ready made from PC/shaders.py, which reads Resources/Shaders.metal.
import Foundation
import skygpu

public final class MTLCompileOptions { public init() {} }
public enum MTLDataType { case bool }
public final class MTLFunctionConstantValues {
    var leafy = false; public init() {}
    public func setConstantValue(_ p: UnsafeRawPointer, type: MTLDataType, index: Int) { precondition(index == 0, "only one constant is known"); leafy = p.load(as: Bool.self) }
}
public final class MTLLibrary {
    /// Where the shaders are: beside the program, unless it says otherwise.
    public static var folder = ProcessInfo.processInfo.environment["SKYBOUND_SHADERS"].map { URL(fileURLWithPath: $0) } ?? URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("Shaders")
    struct About: Decodable {
        struct Slot: Decodable { let slot, binding: Int32, type: String, solid: Bool }
        struct Sampler: Decodable { let repeatX, repeatY, smoothSizes, compares: Bool, steep: Float }
        let name, stage: String, slots: [Slot], samplers: [Sampler], group: [Int]
    }
    private let home: URL, all: [String: About]
    init(_ home: URL) throws {
        self.home = home; let list = try JSONDecoder().decode([About].self, from: Data(contentsOf: home.appendingPathComponent("shaders.json")))
        all = Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0) })
    }
    public var functionNames: [String] { all.keys.sorted() }
    public func makeFunction(name: String) -> MTLFunction? { all[name].flatMap { a in (try? Data(contentsOf: home.appendingPathComponent(name + ".spv"))).map { MTLFunction(a, $0, nil) } } }
    public func makeFunction(name: String, constantValues: MTLFunctionConstantValues) throws -> MTLFunction {
        guard let f = makeFunction(name: name) else { throw MTLFailure(why: "There is no shader named \(name).") }
        f.leafy = constantValues.leafy; return f
    }
}
public final class MTLFunction {
    public let name: String
    let raw: sky_shader, group: [Int]; var leafy: Bool?
    private let code: UnsafeMutablePointer<UInt32>, slots: UnsafeMutablePointer<sky_slot>, samplers: UnsafeMutablePointer<sky_sampler>, title: UnsafeMutablePointer<CChar>
    init(_ a: MTLLibrary.About, _ d: Data, _ leafy: Bool?) {
        name = a.name; group = a.group; self.leafy = leafy
        code = .allocate(capacity: d.count / 4); d.copyBytes(to: UnsafeMutableRawBufferPointer(start: code, count: d.count / 4 * 4))
        slots = .allocate(capacity: a.slots.count + 1); samplers = .allocate(capacity: a.samplers.count + 1)
        for (i, s) in a.slots.enumerated() { (slots + i).initialize(to: sky_slot(slot: s.slot, binding: s.binding, kind: ["uniform": 0, "storage": 1, "texture": 2, "image": 3][s.type]!, solid: s.solid)) }
        for (i, s) in a.samplers.enumerated() { (samplers + i).initialize(to: sky_sampler(repeat_x: s.repeatX, repeat_y: s.repeatY, smooth_sizes: s.smoothSizes, compares: s.compares, steep: s.steep)) }
        let text = Array(a.name.utf8CString); title = .allocate(capacity: text.count); title.initialize(from: text, count: text.count)
        raw = sky_shader(code: code, bytes: d.count / 4 * 4, slots: slots, slot_count: Int32(a.slots.count), samplers: samplers, sampler_count: Int32(a.samplers.count), name: title)
    }
    deinit { code.deallocate(); slots.deallocate(); samplers.deallocate(); title.deallocate() }
}

public enum MTLCompareFunction: Int32 { case always = 0, less, greater, greaterEqual }
public final class MTLDepthStencilDescriptor { public var depthCompareFunction = MTLCompareFunction.always, isDepthWriteEnabled = false; public init() {} }
public final class MTLDepthStencilState { let compare: MTLCompareFunction, write: Bool; init(compare: MTLCompareFunction, write: Bool) { self.compare = compare; self.write = write } }

/// A few things that are there as soon as they are asked for.
public final class MTLSome<T> { private var all: [Int: T] = [:]; private let make: () -> T; init(_ make: @escaping () -> T) { self.make = make }
    public subscript(i: Int) -> T! { get { if let x = all[i] { return x }; let x = make(); all[i] = x; return x } set { all[i] = newValue } }
    func list(while ok: (T) -> Bool) -> [T] { var out: [T] = [], i = 0; while let x = all[i], ok(x) { out.append(x); i += 1 }; return out }
}
public enum MTLBlendFactor { case zero, one, destinationColor, oneMinusSourceAlpha }
public final class MTLRenderPipelineColorAttachmentDescriptor {
    public var pixelFormat = MTLPixelFormat.invalid, isBlendingEnabled = false
    public var sourceRGBBlendFactor = MTLBlendFactor.one, sourceAlphaBlendFactor = MTLBlendFactor.one, destinationRGBBlendFactor = MTLBlendFactor.zero, destinationAlphaBlendFactor = MTLBlendFactor.zero
    var mix: Int32 {
        if !isBlendingEnabled { return Int32(SKY_COPY.rawValue) }
        switch (sourceRGBBlendFactor, sourceAlphaBlendFactor, destinationRGBBlendFactor, destinationAlphaBlendFactor) {
        case (.one, .one, .oneMinusSourceAlpha, .oneMinusSourceAlpha): return Int32(SKY_BLEND.rawValue)
        case (.destinationColor, .zero, .one, .one): return Int32(SKY_BRIGHTEN.rawValue)
        default: fatalError("this way of blending is not known to PC/Vulkan")
        }
    }
}
public final class MTLRenderPipelineDescriptor {
    public var vertexFunction, fragmentFunction: MTLFunction?, rasterSampleCount = 1, isAlphaToCoverageEnabled = false, isAlphaToOneEnabled = false, depthAttachmentPixelFormat = MTLPixelFormat.invalid
    public let colorAttachments = MTLSome { MTLRenderPipelineColorAttachmentDescriptor() }; public init() {}
}
public final class MTLRenderPipelineState {
    let raw: OpaquePointer; deinit { sky_pipeline_free(raw) }
    init(_ p: MTLRenderPipelineDescriptor) throws {
        guard let v = p.vertexFunction else { throw MTLFailure(why: "A vertex shader is missing.") }
        let f = p.fragmentFunction, c = p.colorAttachments.list { $0.pixelFormat != .invalid }; var d = sky_drawing()
        d.vertex = v.raw; if let f { d.fragment = f.raw; d.has_fragment = true; d.set_leafy = f.leafy != nil; d.leafy = f.leafy ?? false }
        withUnsafeMutableBytes(of: &d.colors) { b in for (i, x) in c.enumerated() { b.storeBytes(of: Int32(x.pixelFormat.rawValue), toByteOffset: i * 4, as: Int32.self) } }
        d.color_count = Int32(c.count); d.depth = Int32(p.depthAttachmentPixelFormat.rawValue); d.samples = Int32(p.rasterSampleCount); d.mix = c.first?.mix ?? 0
        raw = try withExtendedLifetime((v, f)) { try asking { sky_pipeline_draw(&d, $0, $1) } }
    }
}
public final class MTLComputePipelineState {
    let raw: OpaquePointer, group: [Int]; deinit { sky_pipeline_free(raw) }
    init(_ f: MTLFunction) throws { group = f.group; var s = f.raw; raw = try withExtendedLifetime(f) { try asking { sky_pipeline_compute(&s, $0, $1) } } }
}
