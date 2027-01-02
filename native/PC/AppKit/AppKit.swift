// The little of AppKit that the game's own files touch: text sizes for the display's lettering, and two desktop questions.
@_exported import CoreGraphics
@_exported import CoreText
@_exported import Combine
@_exported import ImageIO
@_exported import Foundation
public final class NSColor { public static let white = NSColor(), black = NSColor() }
public final class NSFont {
    public struct Weight { public static let regular = Weight(), medium = Weight(), semibold = Weight(), bold = Weight() }
    public let pointSize: CGFloat
    init(_ s: CGFloat) { pointSize = s }
    public var ascender: CGFloat { pointSize * 0.8 }
    public var descender: CGFloat { -pointSize * 0.2 }
    public static func monospacedSystemFont(ofSize s: CGFloat, weight: Weight) -> NSFont { NSFont(s) }
}
extension NSAttributedString.Key {
    public static let font = NSAttributedString.Key("NSFont"), foregroundColor = NSAttributedString.Key("NSColor"), strokeColor = NSAttributedString.Key("NSStrokeColor"), strokeWidth = NSAttributedString.Key("NSStrokeWidth")
}
extension NSString {
    public func size(withAttributes a: [NSAttributedString.Key: Any]) -> CGSize {
        let s = (a[.font] as? NSFont)?.pointSize ?? 12
        return CGSize(width: CGFloat(length) * s * 0.6, height: s * 1.2)
    }
}
public class NSResponder {}
public final class NSText: NSResponder {}
public final class NSWindow { public var firstResponder: NSResponder? }
public final class NSApplication { public var keyWindow: NSWindow? }
public let NSApp: NSApplication? = nil
/// Choosing a folder waits for the menus.
public final class NSOpenPanel {
    public enum Answer { case OK, cancel }
    public var canChooseDirectories = false, canChooseFiles = true, allowsMultipleSelection = false, prompt = "", message = ""
    public var url: URL?, urls: [URL] = []
    public init() {}
    public func runModal() -> Answer { .cancel }
}
