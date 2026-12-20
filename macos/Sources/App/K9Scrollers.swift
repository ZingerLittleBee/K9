import AppKit
import ObjectiveC

final class K9Scroller: NSScroller {
    private static let trackThickness: CGFloat = 12
    private static let restingThickness: CGFloat = 6
    private static let hoverThickness: CGFloat = 8
    private static let edgeInset: CGFloat = 2
    private static let endInset: CGFloat = 2

    private var hoverArea: NSTrackingArea?
    private var isHovering = false {
        didSet {
            if oldValue != isHovering {
                needsDisplay = true
            }
        }
    }

    override class var isCompatibleWithOverlayScrollers: Bool {
        self == K9Scroller.self
    }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        trackThickness
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.width > 0, knob.height > 0 else { return }
        let thickness = isHovering ? Self.hoverThickness : Self.restingThickness
        let isVertical = bounds.height >= bounds.width
        let pill: NSRect
        if isVertical {
            pill = NSRect(
                x: bounds.maxX - Self.edgeInset - thickness,
                y: knob.minY + Self.endInset,
                width: thickness,
                height: max(knob.height - Self.endInset * 2, thickness)
            )
        } else {
            pill = NSRect(
                x: knob.minX + Self.endInset,
                y: isFlipped ? bounds.maxY - Self.edgeInset - thickness : bounds.minY + Self.edgeInset,
                width: max(knob.width - Self.endInset * 2, thickness),
                height: thickness
            )
        }
        NSColor.labelColor.withAlphaComponent(isHovering ? 0.45 : 0.3).setFill()
        NSBezierPath(roundedRect: pill, xRadius: thickness / 2, yRadius: thickness / 2).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea {
            removeTrackingArea(hoverArea)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovering = true
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovering = false
    }
}

enum K9Scrollers {
    private static var isInstalled = false

    static func install() {
        guard !isInstalled else { return }
        isInstalled = true
        exchange(
            class_getClassMethod(NSScroller.self, #selector(getter: NSScroller.preferredScrollerStyle)),
            class_getClassMethod(NSScroller.self, #selector(getter: NSScroller.k9_preferredScrollerStyle))
        )
        exchange(
            class_getInstanceMethod(NSScrollView.self, #selector(NSScrollView.tile)),
            class_getInstanceMethod(NSScrollView.self, #selector(NSScrollView.k9_tile))
        )
    }

    private static func exchange(_ original: Method?, _ replacement: Method?) {
        guard let original, let replacement else { return }
        method_exchangeImplementations(original, replacement)
    }
}

extension NSScroller {
    @objc dynamic class var k9_preferredScrollerStyle: NSScroller.Style {
        .overlay
    }
}

extension NSScrollView {
    private static let k9SuppressTileKey = UnsafeRawPointer(bitPattern: 0x4B395449)!

    @objc dynamic func k9_tile() {
        if objc_getAssociatedObject(self, Self.k9SuppressTileKey) != nil {
            return
        }
        let needsStyle = scrollerStyle != .overlay
        let needsVertical = hasVerticalScroller && !(verticalScroller is K9Scroller)
        let needsHorizontal = hasHorizontalScroller && !(horizontalScroller is K9Scroller)
        if needsStyle || needsVertical || needsHorizontal {
            objc_setAssociatedObject(self, Self.k9SuppressTileKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            if needsStyle {
                scrollerStyle = .overlay
            }
            if needsVertical {
                verticalScroller = K9Scroller()
            }
            if needsHorizontal {
                horizontalScroller = K9Scroller()
            }
            objc_setAssociatedObject(self, Self.k9SuppressTileKey, nil, .OBJC_ASSOCIATION_ASSIGN)
        }
        k9_tile()
    }
}
