import CoreGraphics
import XCTest
@testable import SwipeNotch

final class NotchGeometryTests: XCTestCase {
    func testRoundedCompactPathFitsInsideTheCameraCutout() {
        let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1710, height: 1112),
                                     notchHeight: 38, leftEdge: 751, rightEdge: 959)
        let compact = geometry.path(progress: 0)
        let bounds = compact.boundingBoxOfPath
        XCTAssertLessThan(bounds.height, geometry.notchHeight)
        XCTAssertLessThan(bounds.width, geometry.notchWidth)
        XCTAssertFalse(compact.contains(CGPoint(x: bounds.minX + 1, y: bounds.minY + 1)))
        XCTAssertTrue(compact.contains(CGPoint(x: bounds.midX, y: bounds.minY + 1)))
    }

    func testMenuBarShouldersBlendIntoThePanelDuringThePull() {
        for notchHeight: CGFloat in [0, 38] {
            let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                         notchHeight: notchHeight)
            for progress: CGFloat in [0.15, 0.5, 1, 1.045] {
                let path = geometry.path(progress: progress)
                let bounds = path.boundingBoxOfPath
                let shoulder = 34 * min(1, progress)
                let inset = shoulder * 0.65
                let nearBar = geometry.frame.height - 0.2
                let belowBar = geometry.frame.height - 24
                for x in [bounds.minX + inset, bounds.maxX - inset] {
                    XCTAssertTrue(path.contains(CGPoint(x: x, y: nearBar)))
                    XCTAssertFalse(path.contains(CGPoint(x: x, y: belowBar)))
                }
                XCTAssertTrue(path.contains(CGPoint(x: bounds.midX, y: belowBar)))
                XCTAssertLessThanOrEqual(bounds.width, geometry.frame.width)
            }
        }
    }

    func testExpandedFillExtendsPastTheVisibleMenuBarEdge() throws {
        let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                     notchHeight: 38)
        let path = geometry.path(progress: 1)
        for scale in [1, 2] {
            let width = Int(geometry.frame.width) * scale
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: 1, bitsPerComponent: 8,
                                                 bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                                    | CGBitmapInfo.byteOrder32Big.rawValue))
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            context.translateBy(x: 0, y: -geometry.frame.height)
            context.addPath(path)
            context.fillPath()
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertEqual(bytes[(width / 2) * 4 + 3], 255, "The fill should cross the clip without fading")
        }
    }

    func testExpandedPanelKeepsControlsAndTerminalInsideTheMask() {
        let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                     notchHeight: 38)
        let path = geometry.path(progress: 1)
        let frames = [geometry.agentSwitcherFrame(count: 6, hasProjectPicker: true),
                      geometry.projectPickerFrame(), geometry.terminalFrame(agentCount: 6, hasProjectPicker: true)]
        for frame in frames {
            for x in [frame.minX, frame.maxX] {
                for y in [frame.minY, frame.maxY] {
                    XCTAssertTrue(path.contains(CGPoint(x: x, y: y)))
                }
            }
        }
    }

    func testShoulderCurvatureEasesIntoBothStraightEdges() {
        let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                     notchHeight: 38)
        let path = geometry.path(progress: 1)
        var curves: [[CGPoint]] = []
        path.applyWithBlock { element in
            if element.pointee.type == .addCurveToPoint {
                curves.append((0..<3).map { element.pointee.points[$0] })
            }
        }
        guard curves.count == 6 else { return XCTFail("Expected two segments per shoulder") }
        let (upper, lower) = (curves[0], curves[1])
        let join = upper[2]
        XCTAssertEqual(upper[0].y, geometry.frame.height)
        XCTAssertEqual(upper[1].y, geometry.frame.height)
        XCTAssertEqual(lower[0].x, lower[2].x)
        XCTAssertEqual(lower[1].x, lower[2].x)
        XCTAssertEqual(2 * join.x - upper[1].x, lower[0].x, accuracy: 0.0001)
        XCTAssertEqual(2 * join.y - upper[1].y, lower[0].y, accuracy: 0.0001)
        XCTAssertEqual(join.x - 2 * upper[1].x + upper[0].x,
                       lower[1].x - 2 * lower[0].x + join.x, accuracy: 0.0001)
        XCTAssertEqual(join.y - 2 * upper[1].y + upper[0].y,
                       lower[1].y - 2 * lower[0].y + join.y, accuracy: 0.0001)
    }

    func testTerminalStartsJustBelowTheCutout() {
        let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1710, height: 1112),
                                     notchHeight: 38)
        XCTAssertEqual(geometry.frame.height - geometry.terminalFrame().maxY, 50)
    }
    func testSwitcherFitsBesideTheCameraWithoutAddingTerminalPadding() {
        let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1710, height: 1112),
                                     notchHeight: 38, leftEdge: 751, rightEdge: 959)
        let switcher = geometry.agentSwitcherFrame(count: TerminalAgent.allCases.count)
        let cutoutLeft = (geometry.frame.width - geometry.notchWidth) / 2
        XCTAssertLessThan(switcher.maxX, cutoutLeft)
        XCTAssertEqual(geometry.terminalFrame(agentCount: TerminalAgent.allCases.count), geometry.terminalFrame())
    }

    func testSwitcherClearsTerminalContentWithoutAPhysicalNotch() {
        let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1280, height: 800), notchHeight: 0)
        XCTAssertGreaterThan(geometry.agentSwitcherFrame(count: 4).minY,
                             geometry.terminalFrame(agentCount: 4).maxY)
    }
}
