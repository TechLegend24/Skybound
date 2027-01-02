// Lines of text, measured as a fixed-width font would be. See CoreGraphics: nothing is drawn until there is a font.
@_exported import CoreGraphics
import Foundation
public let kCTFontAttributeName = "NSFont", kCTForegroundColorAttributeName = "CTForegroundColor"
public final class CTFont { public let name: String, size: CGFloat; public init(name: String, size: CGFloat) { self.name = name; self.size = size } }
public func CTFontCreateWithName(_ n: CFString, _ size: CGFloat, _ m: UnsafeRawPointer?) -> CTFont { CTFont(name: n, size: size) }
public final class CFAttributedString { let text: String, size: CGFloat; init(_ t: String, _ s: CGFloat) { text = t; size = s } }
public func CFAttributedStringCreate(_ a: UnsafeRawPointer?, _ s: CFString, _ attributes: CFDictionary) -> CFAttributedString? {
    CFAttributedString(s, (attributes[kCTFontAttributeName] as? CTFont)?.size ?? 12)
}
public final class CTLine { let width: CGFloat; init(width: CGFloat) { self.width = width } }
public func CTLineCreateWithAttributedString(_ s: CFAttributedString) -> CTLine { CTLine(width: CGFloat(s.text.count) * s.size * 0.6) }
public func CTLineCreateWithAttributedString(_ s: NSAttributedString) -> CTLine { CTLine(width: CGFloat(s.string.count) * 7) }
public func CTLineGetTypographicBounds(_ l: CTLine, _ a: UnsafeMutablePointer<CGFloat>?, _ d: UnsafeMutablePointer<CGFloat>?, _ g: UnsafeMutablePointer<CGFloat>?) -> Double { Double(l.width) }
public func CTLineDraw(_ l: CTLine, _ c: CGContext) {}
