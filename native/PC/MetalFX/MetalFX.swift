// No upscaler yet, so the renderer draws at the size it is shown. AMD's FSR 1 is meant to go here.
@_exported import Metal
public enum MTLFXSpatialScalerColorProcessingMode { case perceptual, linear, hdr }
public protocol MTLFXSpatialScaler: AnyObject {
    var colorTexture: MTLTexture? { get set }
    var outputTexture: MTLTexture? { get set }
    var colorTextureUsage: MTLTextureUsage { get }
    var outputTextureUsage: MTLTextureUsage { get }
    func encode(commandBuffer: MTLCommandBuffer)
}
public final class MTLFXSpatialScalerDescriptor {
    public var inputWidth = 0, inputHeight = 0, outputWidth = 0, outputHeight = 0
    public var colorTextureFormat = MTLPixelFormat.bgra8Unorm, outputTextureFormat = MTLPixelFormat.bgra8Unorm
    public var colorProcessingMode = MTLFXSpatialScalerColorProcessingMode.perceptual
    public init() {}
    public func makeSpatialScaler(device: MTLDevice) -> MTLFXSpatialScaler? { nil }
    public static func supportsDevice(_ d: MTLDevice) -> Bool { false }
}
