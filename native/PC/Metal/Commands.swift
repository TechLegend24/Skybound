// Lists of work for the graphics chip. Everything a list uses is kept until the chip is done with it.
import Dispatch
import Foundation
import skygpu

public final class MTLCommandQueue {
    public let device: MTLDevice; let waiter = DispatchQueue(label: "graphics done", qos: .userInteractive)
    init(_ d: MTLDevice) { device = d }
    public func makeCommandBuffer() -> MTLCommandBuffer? { sky_list_begin().map { MTLCommandBuffer($0, self) } }
}
public protocol MTLDrawable: AnyObject { var texture: MTLTexture { get }; var pixels: (width: Int, height: Int) { get } }
public enum MTLCommandBufferStatus { case notEnqueued, committed, completed, error }
public final class MTLCommandBuffer {
    public private(set) var status = MTLCommandBufferStatus.notEnqueued
    let list: OpaquePointer; private let queue: MTLCommandQueue, done = DispatchGroup(); private var sent = false, handlers: [(MTLCommandBuffer) -> Void] = []
    var held = ContiguousArray<AnyObject>()
    public private(set) var gpuStartTime = 0.0, gpuEndTime = 0.0, error: Error?
    init(_ l: OpaquePointer, _ q: MTLCommandQueue) { list = l; queue = q; held.reserveCapacity(256) }
    deinit { if !sent { sky_list_free(list) } }
    public func addCompletedHandler(_ f: @escaping (MTLCommandBuffer) -> Void) { handlers.append(f) }
    public func commit() {
        precondition(!sent, "handed in twice"); sent = true; status = .committed; done.enter(); let ok = sky_list_commit(list)
        queue.waiter.async { [self] in
            var s = 0.0; if !ok || !sky_list_wait(list, &s) { error = MTLFailure(why: "The graphics chip gave up on a list of commands.") }
            gpuEndTime = s; status = error == nil ? .completed : .error; sky_list_free(list); held.removeAll(); done.leave(); let h = handlers; handlers = []; for f in h { f(self) }
        }
    }
    /// Call after the last drawing pass: the picture is copied to the window when the list is handed in.
    public func present(_ d: MTLDrawable) { held.append(d.texture); sky_present(list, d.texture.raw, Int32(d.pixels.width), Int32(d.pixels.height)) }
    public func waitUntilCompleted() { done.wait() }
    public func makeBlitCommandEncoder() -> MTLBlitCommandEncoder? { MTLBlitCommandEncoder(self) }
    public func makeComputeCommandEncoder() -> MTLComputeCommandEncoder? { MTLComputeCommandEncoder(self) }
    public func makeRenderCommandEncoder(descriptor: MTLRenderPassDescriptor) -> MTLRenderCommandEncoder? { MTLRenderCommandEncoder(self, descriptor) }
}

public enum MTLLoadAction { case dontCare, load, clear }
public enum MTLStoreAction { case dontCare, store, multisampleResolve, storeAndMultisampleResolve }
public enum MTLMultisampleDepthResolveFilter { case sample0 }
public struct MTLClearColor { public var red, green, blue, alpha: Double; public init(red: Double = 0, green: Double = 0, blue: Double = 0, alpha: Double = 0) { self.red = red; self.green = green; self.blue = blue; self.alpha = alpha } }
public class MTLRenderPassAttachmentDescriptor {
    public var texture, resolveTexture: MTLTexture?, loadAction = MTLLoadAction.dontCare, storeAction = MTLStoreAction.dontCare
    func target(_ clear: (Float, Float, Float, Float), _ cb: MTLCommandBuffer) -> sky_target {
        let resolves = storeAction == .multisampleResolve || storeAction == .storeAndMultisampleResolve; cb.held.append(texture!); if resolves, let r = resolveTexture { cb.held.append(r) }
        return sky_target(to: texture!.raw, resolved: resolves ? resolveTexture?.raw : nil, load: Int32(loadAction == .load ? SKY_KEEP : loadAction == .clear ? SKY_CLEAR : SKY_ANY), store: storeAction == .store || storeAction == .storeAndMultisampleResolve, clear: clear)
    }
}
public final class MTLRenderPassColorAttachmentDescriptor: MTLRenderPassAttachmentDescriptor { public var clearColor = MTLClearColor(alpha: 1) }
public final class MTLRenderPassDepthAttachmentDescriptor: MTLRenderPassAttachmentDescriptor { public var clearDepth = 1.0, depthResolveFilter = MTLMultisampleDepthResolveFilter.sample0; public override init() { super.init(); loadAction = .clear } }
public final class MTLRenderPassDescriptor { public let colorAttachments = MTLSome { MTLRenderPassColorAttachmentDescriptor() }, depthAttachment: MTLRenderPassDepthAttachmentDescriptor! = MTLRenderPassDepthAttachmentDescriptor(); public init() {} }

public enum MTLPrimitiveType { case triangle, triangleStrip }
public enum MTLIndexType { case uint16, uint32 }
public enum MTLCullMode { case none, back }
public enum MTLWinding { case clockwise, counterClockwise }
public enum MTLDepthClipMode { case clip, clamp }
public struct MTLResourceUsage { public static let read = Self() }
public struct MTLRenderStages: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let vertex = Self(rawValue: 1), fragment = Self(rawValue: 2) }

public final class MTLRenderCommandEncoder {
    private let cb: MTLCommandBuffer, l: OpaquePointer; private var cull = MTLCullMode.none, front = MTLWinding.clockwise, given = [MTLBuffer?](repeating: nil, count: 16)
    init(_ cb: MTLCommandBuffer, _ d: MTLRenderPassDescriptor) {
        self.cb = cb; l = cb.list
        let colors = d.colorAttachments.list { $0.texture != nil }.map { let c = $0.clearColor; return $0.target((Float(c.red), Float(c.green), Float(c.blue), Float(c.alpha)), cb) }
        if d.depthAttachment.texture != nil { var z = d.depthAttachment.target((Float(d.depthAttachment.clearDepth), 0, 0, 0), cb); sky_pass_begin(l, colors, Int32(colors.count), &z) } else { sky_pass_begin(l, colors, Int32(colors.count), nil) }
    }
    public func endEncoding() { sky_pass_end(l) }
    public func setRenderPipelineState(_ p: MTLRenderPipelineState) { cb.held.append(p); sky_use(l, p.raw) }
    public func setDepthStencilState(_ s: MTLDepthStencilState?) { sky_depth(l, s?.compare.rawValue ?? 0, s?.write ?? false) }
    public func setCullMode(_ m: MTLCullMode) { cull = m; sky_cull(l, cull == .back, front == .counterClockwise) }
    public func setFrontFacing(_ w: MTLWinding) { front = w; sky_cull(l, cull == .back, front == .counterClockwise) }
    public func setDepthClipMode(_ m: MTLDepthClipMode) { sky_clamp(l, m == .clamp) }
    public func setVertexBytes(_ p: UnsafeRawPointer, length: Int, index: Int) { sky_set_bytes(l, 0, Int32(index), p, length) }
    public func setFragmentBytes(_ p: UnsafeRawPointer, length: Int, index: Int) { sky_set_bytes(l, 1, Int32(index), p, length) }
    public func setVertexBuffer(_ b: MTLBuffer?, offset: Int, index: Int) { guard let b else { return }; given[index] = b; cb.held.append(b); sky_set_buffer(l, 0, Int32(index), b.raw, offset) }
    public func setVertexBufferOffset(_ offset: Int, index: Int) { if let b = given[index] { sky_set_buffer(l, 0, Int32(index), b.raw, offset) } }
    public func setFragmentBuffer(_ b: MTLBuffer?, offset: Int, index: Int) { guard let b else { return }; cb.held.append(b); sky_set_buffer(l, 1, Int32(index), b.raw, offset) }
    public func setVertexTexture(_ t: MTLTexture?, index: Int) { if let t { cb.held.append(t) }; sky_set_texture(l, 0, Int32(index), t?.raw) }
    public func setFragmentTexture(_ t: MTLTexture?, index: Int) { if let t { cb.held.append(t) }; sky_set_texture(l, 1, Int32(index), t?.raw) }
    public func drawPrimitives(type: MTLPrimitiveType, vertexStart: Int, vertexCount: Int, instanceCount: Int = 1) { if vertexCount > 0, instanceCount > 0 { sky_draw(l, type == .triangleStrip, Int32(vertexStart), Int32(vertexCount), Int32(instanceCount)) } }
    public func drawIndexedPrimitives(type: MTLPrimitiveType, indexCount: Int, indexType: MTLIndexType, indexBuffer: MTLBuffer, indexBufferOffset: Int, instanceCount: Int = 1) {
        if indexCount > 0, instanceCount > 0 { cb.held.append(indexBuffer); sky_draw_indexed(l, indexBuffer.raw, indexBufferOffset, indexType == .uint32, Int32(indexCount), Int32(instanceCount)) }
    }
    public func useResources(_ r: [MTLResource], usage: MTLResourceUsage, stages: MTLRenderStages) {}
}
public final class MTLComputeCommandEncoder {
    private let cb: MTLCommandBuffer, l: OpaquePointer; private var group = [1, 1, 1]
    init(_ cb: MTLCommandBuffer) { self.cb = cb; l = cb.list; sky_compute_begin(l) }
    public func endEncoding() { sky_compute_end(l) }
    public func setComputePipelineState(_ p: MTLComputePipelineState) { group = p.group; cb.held.append(p); sky_use(l, p.raw) }
    public func setBytes(_ p: UnsafeRawPointer, length: Int, index: Int) { sky_set_bytes(l, 0, Int32(index), p, length) }
    public func setBuffer(_ b: MTLBuffer?, offset: Int, index: Int) { guard let b else { return }; cb.held.append(b); sky_set_buffer(l, 0, Int32(index), b.raw, offset) }
    public func setTexture(_ t: MTLTexture?, index: Int) { if let t { cb.held.append(t) }; sky_set_texture(l, 0, Int32(index), t?.raw) }
    /// The size of a group is built into the shader here, so only the number of threads counts.
    public func dispatchThreads(_ n: MTLSize, threadsPerThreadgroup: MTLSize) { sky_dispatch(l, Int32((n.width + group[0] - 1) / group[0]), Int32((n.height + group[1] - 1) / group[1]), Int32((n.depth + group[2] - 1) / group[2])) }
}
public final class MTLBlitCommandEncoder {
    private let cb: MTLCommandBuffer, l: OpaquePointer
    init(_ cb: MTLCommandBuffer) { self.cb = cb; l = cb.list }
    public func endEncoding() {}
    public func generateMipmaps(for t: MTLTexture) { cb.held.append(t); sky_sizes(l, t.raw) }
    public func copy(from: MTLTexture, sourceSlice: Int, sourceLevel: Int, sourceOrigin o: MTLOrigin, sourceSize s: MTLSize, to: MTLTexture, destinationSlice: Int, destinationLevel: Int, destinationOrigin p: MTLOrigin) {
        cb.held.append(from); cb.held.append(to); sky_copy(l, from.raw, Int32(sourceLevel), Int32(o.x), Int32(o.y), Int32(s.width), Int32(s.height), to.raw, Int32(destinationLevel), Int32(p.x), Int32(p.y))
    }
    public func copy(from: MTLTexture, sourceSlice: Int, sourceLevel: Int, sourceOrigin: MTLOrigin, sourceSize s: MTLSize, to: MTLBuffer, destinationOffset: Int, destinationBytesPerRow: Int, destinationBytesPerImage: Int) {
        precondition(sourceOrigin.x == 0 && sourceOrigin.y == 0 && sourceOrigin.z == 0, "only whole pictures are read back"); cb.held.append(from); cb.held.append(to)
        sky_copy_out(l, from.raw, Int32(sourceLevel), Int32(s.width), Int32(s.height), to.raw, destinationOffset, destinationBytesPerRow)
    }
}
