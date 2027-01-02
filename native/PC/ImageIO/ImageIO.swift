// PNG and JPEG reading, under the names of Apple's. Other kinds, such as HEIC, read as missing.
@_exported import CoreGraphics
import Foundation
import skypicture
public final class CGImageSource { let data: Data; init(_ d: Data) { data = d } }
public func CGImageSourceCreateWithData(_ d: CFData, _ o: CFDictionary?) -> CGImageSource? { CGImageSource(d) }
public func CGImageSourceCreateWithURL(_ u: CFURL, _ o: CFDictionary?) -> CGImageSource? { (try? Data(contentsOf: u)).map(CGImageSource.init) }
public func CGImageSourceCreateImageAtIndex(_ s: CGImageSource, _ i: Int, _ o: CFDictionary?) -> CGImage? {
    var w: Int32 = 0, h: Int32 = 0
    guard let p = s.data.withUnsafeBytes({ sky_picture_read($0.bindMemory(to: UInt8.self).baseAddress, $0.count, &w, &h) }) else { return nil }
    defer { sky_picture_free(p) }
    var pixels = Array(UnsafeBufferPointer(start: p, count: Int(w) * Int(h) * 4))
    // Apple's pictures carry colour with its alpha multiplied in.
    pixels.withUnsafeMutableBufferPointer { b in
        for i in stride(from: 0, to: b.count, by: 4) where b[i + 3] != 255 { for j in 0..<3 { b[i + j] = UInt8((Int(b[i + j]) * Int(b[i + 3]) + 127) / 255) } }
    }
    return CGImage(width: Int(w), height: Int(h), pixels: pixels)
}
