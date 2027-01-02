// The part of Apple's Metal that the game uses, for Linux and Windows. This file has the descriptions: formats, sizes and settings.
import Foundation

public enum MTLPixelFormat: UInt32 {
    case invalid = 0, r8Unorm, rgba8Unorm, rgba8Unorm_srgb, bgra8Unorm, rg16Float, rgba16Float, rg11b10Float, r32Float
    case bc4_rUnorm, bc7_rgbaUnorm, bc7_rgbaUnorm_srgb, depth16Unorm, depth32Float, rgb10a2Unorm
    /// How many pixels across one stored block is, and how many bytes it takes.
    public var block: (side: Int, bytes: Int) {
        switch self {
        case .invalid: return (1, 0)
        case .r8Unorm: return (1, 1)
        case .depth16Unorm: return (1, 2)
        case .rgba8Unorm, .rgba8Unorm_srgb, .bgra8Unorm, .rg16Float, .rg11b10Float, .r32Float, .depth32Float, .rgb10a2Unorm: return (1, 4)
        case .rgba16Float: return (1, 8)
        case .bc4_rUnorm: return (4, 8)
        case .bc7_rgbaUnorm, .bc7_rgbaUnorm_srgb: return (4, 16)
        }
    }
}
public enum MTLStorageMode: UInt { case shared = 0, managed, `private`, memoryless }
public enum MTLTextureType { case type2D, type2DMultisample, type3D }
public struct MTLTextureUsage: OptionSet {
    public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let shaderRead = Self(rawValue: 1), shaderWrite = Self(rawValue: 2), renderTarget = Self(rawValue: 4)
}
public struct MTLResourceOptions: OptionSet {
    public let rawValue: UInt; public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let storageModeShared = Self([]), storageModePrivate = Self(rawValue: 32)
}
public struct MTLOrigin { public var x, y, z: Int; public init(x: Int = 0, y: Int = 0, z: Int = 0) { self.x = x; self.y = y; self.z = z } }
public struct MTLSize { public var width, height, depth: Int; public init(width: Int, height: Int, depth: Int) { self.width = width; self.height = height; self.depth = depth } }
public struct MTLRegion { public var origin: MTLOrigin, size: MTLSize }
public func MTLRegionMake2D(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> MTLRegion { MTLRegion(origin: MTLOrigin(x: x, y: y), size: MTLSize(width: w, height: h, depth: 1)) }

public final class MTLTextureDescriptor {
    public var textureType = MTLTextureType.type2D, pixelFormat = MTLPixelFormat.rgba8Unorm
    public var width = 1, height = 1, depth = 1, mipmapLevelCount = 1, sampleCount = 1
    public var usage = MTLTextureUsage.shaderRead, storageMode = MTLStorageMode.shared
    public init() {}
    public static func texture2DDescriptor(pixelFormat: MTLPixelFormat, width: Int, height: Int, mipmapped: Bool) -> MTLTextureDescriptor {
        let d = MTLTextureDescriptor(); d.pixelFormat = pixelFormat; d.width = width; d.height = height
        if mipmapped { d.mipmapLevelCount = Int.bitWidth - max(width, height, 1).leadingZeroBitCount }
        return d
    }
}
