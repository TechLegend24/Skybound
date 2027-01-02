// The graphics chip and what lives in its memory, for Linux and Windows. The work is done by PC/Vulkan.
import Foundation
import skygpu

public struct MTLFailure: LocalizedError { let why: String; public var errorDescription: String? { why } }
/// Calls something in C that may leave a reason for failing.
func asking<T>(_ body: (UnsafeMutablePointer<CChar>, Int) -> T?) throws -> T {
    var why = [CChar](repeating: 0, count: 400)
    if let x = why.withUnsafeMutableBufferPointer({ body($0.baseAddress!, $0.count) }) { return x }
    throw MTLFailure(why: why.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
}

public protocol MTLResource: AnyObject {}
public struct MTLResourceID { public init() {} }
public final class MTLBuffer: MTLResource {
    let raw: OpaquePointer; public let length: Int
    init?(_ n: Int) { guard let b = sky_buffer_make(n) else { return nil }; raw = b; length = n }
    deinit { sky_buffer_free(raw) }
    public var allocatedSize: Int { length }
    public func contents() -> UnsafeMutableRawPointer { sky_buffer_memory(raw) }
    public var gpuAddress: UInt64 { 0 } // only for drawing all land at once, which is not done here
}
public final class MTLTexture: MTLResource {
    let raw: OpaquePointer; public unowned let device: MTLDevice
    public let width, height, depth, mipmapLevelCount, sampleCount: Int, pixelFormat: MTLPixelFormat
    init?(_ d: MTLTextureDescriptor, _ device: MTLDevice) {
        let kind = d.textureType == .type3D ? SKY_3D : d.textureType == .type2DMultisample ? SKY_2D_SMOOTH : SKY_2D
        guard let t = sky_texture_make(Int32(kind), Int32(d.pixelFormat.rawValue), Int32(d.width), Int32(d.height), Int32(d.depth), Int32(d.mipmapLevelCount), Int32(d.sampleCount), Int32(d.usage.rawValue), d.storageMode == .memoryless) else { return nil }
        raw = t; width = d.width; height = d.height; depth = d.depth; mipmapLevelCount = d.mipmapLevelCount; sampleCount = d.sampleCount; pixelFormat = d.pixelFormat; self.device = device
    }
    deinit { sky_texture_free(raw) }
    /// A guess, at four bytes a pixel.
    public var allocatedSize: Int { width * height * depth * sampleCount * 4 * (mipmapLevelCount > 1 ? 4 : 3) / 3 }
    public var gpuResourceID: MTLResourceID { MTLResourceID() }
    public func replace(region r: MTLRegion, mipmapLevel: Int, withBytes: UnsafeRawPointer, bytesPerRow: Int) {
        sky_texture_fill(raw, Int32(mipmapLevel), Int32(r.origin.x), Int32(r.origin.y), Int32(r.size.width), Int32(r.size.height), withBytes, bytesPerRow)
    }
}

public enum MTLGPUFamily { case metal3, apple7 }
public enum MTLArgumentBuffersTier { case tier1, tier2 }
public final class MTLDevice {
    static let only: Result<MTLDevice, Error> = Result { try MTLDevice() }
    private init() throws { _ = try asking { sky_open($0, $1) ? true : nil } }
    public var name: String { String(cString: sky_name()) }
    public func supportsFamily(_ f: MTLGPUFamily) -> Bool { false }
    public var argumentBuffersSupport: MTLArgumentBuffersTier { .tier1 }
    public func makeTexture(descriptor: MTLTextureDescriptor) -> MTLTexture? { MTLTexture(descriptor, self) }
    public func makeBuffer(length: Int, options: MTLResourceOptions = []) -> MTLBuffer? { MTLBuffer(length) }
    public func makeBuffer(bytes: UnsafeRawPointer, length: Int, options: MTLResourceOptions = []) -> MTLBuffer? { let b = MTLBuffer(length); b?.contents().copyMemory(from: bytes, byteCount: length); return b }
    public func makeCommandQueue() -> MTLCommandQueue? { MTLCommandQueue(self) }
    public func makeDepthStencilState(descriptor: MTLDepthStencilDescriptor) -> MTLDepthStencilState? { MTLDepthStencilState(compare: descriptor.depthCompareFunction, write: descriptor.isDepthWriteEnabled) }
    public func makeLibrary(source: String, options: MTLCompileOptions?) throws -> MTLLibrary { try MTLLibrary(MTLLibrary.folder) }
    public func makeRenderPipelineState(descriptor: MTLRenderPipelineDescriptor) throws -> MTLRenderPipelineState { try MTLRenderPipelineState(descriptor) }
    public func makeComputePipelineState(function: MTLFunction) throws -> MTLComputePipelineState { try MTLComputePipelineState(function) }
}
public func MTLCreateSystemDefaultDevice() -> MTLDevice? {
    switch MTLDevice.only {
    case .success(let d): return d
    case .failure(let e): FileHandle.standardError.write(Data("Graphics: \(e.localizedDescription)\n".utf8)); return nil
    }
}
