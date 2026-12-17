import Foundation
import CoreGraphics

public struct IslandPlacement: Equatable {
    public let left: CGRect
    public let right: CGRect
    public let notch: CGRect
    public var frame: CGRect { left.union(notch).union(right) }
}

public enum NotchGeometry {
    public static func islandFrames(screen: CGRect, safeTop: CGFloat, auxiliaryLeft: CGRect?, auxiliaryRight: CGRect?, appCount: Int, compact: Bool, music: Bool = false, transport: Bool = false, utilityCount: Int = 0) -> IslandPlacement? {
        guard appCount > 0 || music || utilityCount > 0, safeTop > 0, safeTop < screen.height / 2,
              let left = auxiliaryLeft, let right = auxiliaryRight,
              left.width > 0, right.width > 0, left.maxX < right.minX,
              left.minX >= screen.minX, right.maxX <= screen.maxX,
              abs(left.maxY - screen.maxY) < 1, abs(right.maxY - screen.maxY) < 1 else { return nil }
        let taskSlots = min(max(0, appCount), music || utilityCount > 0 ? 1 : 3)
        let slots = min(3, (music ? 1 : 0) + taskSlots + max(0, utilityCount))
        let leftWidth = CGFloat(slots) * (compact ? 28 : 36) + 4
        let rightWidth: CGFloat = (compact ? 28 : 36) * (music && transport ? 3 : 1)
        guard leftWidth <= left.width, rightWidth <= right.width else { return nil }
        let y = screen.maxY - safeTop
        return IslandPlacement(left: CGRect(x: left.maxX - leftWidth, y: y, width: leftWidth, height: safeTop),
                               right: CGRect(x: right.minX, y: y, width: rightWidth, height: safeTop),
                               notch: CGRect(x: left.maxX, y: y, width: right.minX - left.maxX, height: safeTop))
    }
    public static func expandedFrame(placement: IslandPlacement, screen: CGRect, contentHeight: CGFloat) -> CGRect? {
        guard contentHeight.isFinite, contentHeight >= 0 else { return nil }
        let width = min(360, screen.width)
        let height = min(screen.height, placement.frame.height + contentHeight)
        let x = min(max(floor(placement.notch.midX - width / 2), screen.minX), screen.maxX - width)
        return CGRect(x: x, y: screen.maxY - height, width: width, height: height)
    }
    public static func isFullscreen(window: CGRect, screen: CGRect, primaryTop: CGFloat, safeTop: CGFloat) -> Bool {
        let expected = CGRect(x: screen.minX, y: primaryTop - screen.maxY, width: screen.width, height: screen.height)
        return abs(window.minX - expected.minX) < 2 && abs(window.width - expected.width) < 2 &&
            window.minY >= expected.minY - 2 && window.minY <= expected.minY + safeTop + 2 &&
            abs(window.maxY - expected.maxY) < 2
    }
}
