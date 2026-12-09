import AppKit

struct NotchGeometry {
    let frame: NSRect
    let notchHeight: CGFloat
    let notchWidth: CGFloat

    init(screen: NSScreen) {
        self.init(screenFrame: screen.frame, notchHeight: screen.safeAreaInsets.top,
                  leftEdge: screen.auxiliaryTopLeftArea?.maxX, rightEdge: screen.auxiliaryTopRightArea?.minX)
    }

    init(screenFrame: CGRect, notchHeight: CGFloat, leftEdge: CGFloat? = nil, rightEdge: CGFloat? = nil) {
        self.notchHeight = notchHeight
        let notchLeft = leftEdge ?? screenFrame.midX - 52
        let notchRight = rightEdge ?? screenFrame.midX + 52
        notchWidth = max(60, notchRight - notchLeft)
        let width = min(1_040, screenFrame.width * 0.82)
        let height = min(714, screenFrame.height * 0.69)
        let top = screenFrame.maxY
        frame = NSRect(x: (notchLeft + notchRight - width) / 2, y: top - height, width: width, height: height)
    }

    static let agentButtonWidth: CGFloat = 27
    static let agentSwitcherHeight: CGFloat = 24
    static let projectPickerWidth: CGFloat = 160
    private static let shoulderWidth: CGFloat = 34
    private static let contentInset = shoulderWidth + 12

    func agentSwitcherFrame(count: Int, hasProjectPicker: Bool = false) -> NSRect {
        let naturalWidth = CGFloat(count) * Self.agentButtonWidth
        let width = hasProjectPicker && !fitsBesideNotch(width: naturalWidth)
            ? min(naturalWidth, max(0, projectPickerFrame().minX - Self.contentInset - 6)) : naturalWidth
        let height = Self.agentSwitcherHeight
        let y = fitsBesideNotch(width: naturalWidth)
            ? frame.height - (notchHeight + height) / 2
            : frame.height - notchHeight - height - 7
        return NSRect(x: Self.contentInset, y: y, width: width, height: height)
    }

    func projectPickerFrame() -> NSRect {
        let width = min(Self.projectPickerWidth, max(80, (frame.width - 70) / 3))
        let height = Self.agentSwitcherHeight
        let y = fitsBesideNotch(width: width)
            ? frame.height - (notchHeight + height) / 2
            : frame.height - notchHeight - height - 7
        return NSRect(x: frame.width - width - Self.contentInset, y: y, width: width, height: height)
    }

    private func fitsBesideNotch(width: CGFloat) -> Bool {
        notchHeight >= Self.agentSwitcherHeight && width + Self.contentInset + 8 <= (frame.width - notchWidth) / 2
    }

    func terminalFrame(agentCount: Int = 0, hasProjectPicker: Bool = false) -> NSRect {
        let bottom: CGFloat = 62
        let top = frame.height - notchHeight - 12
        let width = CGFloat(agentCount) * Self.agentButtonWidth
        let needsRow = (agentCount > 0 && !fitsBesideNotch(width: width))
            || (hasProjectPicker && projectPickerFrame().minY < frame.height - notchHeight)
        return NSRect(x: Self.contentInset, y: bottom, width: frame.width - 2 * Self.contentInset,
                      height: top - bottom - (needsRow ? Self.agentSwitcherHeight + 3 : 0))
    }

    func path(progress: CGFloat) -> CGPath {
        let top = frame.height
        let widthProgress = min(1, max(0, progress))
        let compactWidth = max(1, notchWidth - 16)
        let compactBottom = top - max(1, notchHeight - 3)
        let halfWidth = (compactWidth + (frame.width - compactWidth) * widthProgress) / 2
        let left = frame.width / 2 - halfWidth
        let right = frame.width / 2 + halfWidth
        let bottom = compactBottom + (34 - compactBottom) * progress
        let height = top - bottom
        let shoulderWidth = min(Self.shoulderWidth * widthProgress, halfWidth * 0.2)
        let shoulderDepth = min(23 * widthProgress, height * 0.24)
        let bodyLeft = left + shoulderWidth
        let bodyRight = right - shoulderWidth
        let radius = min((height - shoulderDepth) / 2, 12 + 20 * widthProgress)
        let bottomControl = radius * 0.68
        let shape = CGMutablePath()
        // Put the fill past the window clip so the top row has no antialiased seam.
        let fillTop = top + widthProgress
        shape.move(to: CGPoint(x: left, y: fillTop))
        shape.addLine(to: CGPoint(x: right, y: fillTop))
        shape.addLine(to: CGPoint(x: right, y: top))
        // Pair two cubics so the shoulder meets both straight edges with zero curvature.
        // Keep the segments at zero progress for path interpolation.
        func shoulder(_ edge: CGFloat, _ direction: CGFloat, reversed: Bool) {
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: edge + direction * shoulderWidth * x, y: top - shoulderDepth * y)
            }
            let mid = point(0.8, 0.2)
            if reversed {
                shape.addCurve(to: mid, control1: point(1, 0.8), control2: point(1, 0.4))
                shape.addCurve(to: point(0, 0), control1: point(0.6, 0), control2: point(0.2, 0))
            } else {
                shape.addCurve(to: mid, control1: point(0.2, 0), control2: point(0.6, 0))
                shape.addCurve(to: point(1, 1), control1: point(1, 0.4), control2: point(1, 0.8))
            }
        }
        shoulder(right, -1, reversed: false)
        shape.addLine(to: CGPoint(x: bodyRight, y: bottom + radius))
        shape.addCurve(to: CGPoint(x: bodyRight - radius, y: bottom),
                       control1: CGPoint(x: bodyRight, y: bottom + radius - bottomControl),
                       control2: CGPoint(x: bodyRight - radius + bottomControl, y: bottom))
        shape.addLine(to: CGPoint(x: bodyLeft + radius, y: bottom))
        shape.addCurve(to: CGPoint(x: bodyLeft, y: bottom + radius),
                       control1: CGPoint(x: bodyLeft + radius - bottomControl, y: bottom),
                       control2: CGPoint(x: bodyLeft, y: bottom + radius - bottomControl))
        shape.addLine(to: CGPoint(x: bodyLeft, y: top - shoulderDepth))
        shoulder(left, 1, reversed: true)
        shape.closeSubpath()
        return shape
    }
}
