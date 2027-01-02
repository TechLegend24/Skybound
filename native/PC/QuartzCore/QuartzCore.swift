@_exported import CoreGraphics
import Metal
import Foundation
/// Seconds on a clock that only goes forward.
public func CACurrentMediaTime() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
public protocol CAMetalDrawable: MTLDrawable { var texture: MTLTexture { get } }
