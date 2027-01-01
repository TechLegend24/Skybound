// Draws the app icon: swift icon.swift <output.png>
import Cocoa
let S = 1024.0
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let c = NSGraphicsContext.current!.cgContext
func rgb(_ h: Int) -> CGColor { CGColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
func fill(_ pts: [(Double, Double)], _ color: Int) { c.beginPath(); c.addLines(between: pts.map { CGPoint(x: $0.0, y: $0.1) }); c.closePath(); c.setFillColor(rgb(color)); c.fillPath() }
c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)); c.clip()
c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [rgb(0x1c4f82), rgb(0x9fd0e6)] as CFArray, locations: [0, 1])!, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 420), options: [])
fill([(100, 470), (260, 545), (420, 455), (600, 580), (780, 470), (924, 530), (924, 100), (100, 100)], 0x7a5a3c)
fill([(100, 380), (330, 450), (560, 350), (760, 430), (924, 370), (924, 100), (100, 100)], 0x4f6b3a)
fill([(100, 260), (400, 330), (640, 240), (924, 300), (924, 100), (100, 100)], 0x2f4a30)
c.translateBy(x: 512, y: 540); c.rotate(by: -0.62); c.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: CGColor(gray: 0, alpha: 0.45))
c.beginTransparencyLayer(auxiliaryInfo: nil)
let half: [(Double, Double)] = [(0, 330), (34, 270), (44, 130), (330, -40), (330, -105), (44, -30), (32, -205), (125, -275), (125, -325), (0, -290)]
fill(half + half.reversed().map { (-$0.0, $0.1) }, 0xf4f7f2)
for s in [1.0, -1.0] { fill([(230 * s, 19), (330 * s, -40), (330 * s, -105), (230 * s, -79)], 0xff6426); fill([(32 * s, -205), (125 * s, -275), (125 * s, -325), (0, -290), (0, -170)], 0xff6426) }
c.endTransparencyLayer()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
