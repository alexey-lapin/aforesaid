import AppKit

/// The mark of the page (web/public/icon.svg) in one colour, as the menu bar wants it: the lines are cut out of the tile,
/// and a little further apart, so that they stay separate at this size.
enum MenuIcon {
    static func mark(off: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            // One unit is one of the 32 in the page's icon.
            context.translateBy(x: 1, y: 1)
            context.scaleBy(x: 0.5, y: 0.5)
            context.setLineCap(.round)
            func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ width: CGFloat) {
                context.setLineWidth(width)
                context.move(to: CGPoint(x: x1, y: y1))
                context.addLine(to: CGPoint(x: x2, y: y2))
                context.strokePath()
            }
            context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 32, height: 32), cornerWidth: 7, cornerHeight: 7, transform: nil))
            context.fillPath()
            context.setBlendMode(.clear)
            line(7, 10, 18, 10, 3)
            line(7, 16, 25, 16, 3)
            line(14, 22, 25, 22, 3)
            if off {
                line(1, 1, 31, 31, 9)
                context.setBlendMode(.normal)
                line(1, 1, 31, 31, 3)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
