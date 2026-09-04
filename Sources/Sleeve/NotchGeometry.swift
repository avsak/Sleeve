import AppKit

enum NotchGeometry {

    /// The screen with the built-in camera: only that one has a non-zero top inset.
    static var hostScreen: NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main
    }

    static func menuBarHeight(of screen: NSScreen) -> CGFloat {
        let byVisible = screen.frame.maxY - screen.visibleFrame.maxY
        if byVisible > 1 { return byVisible }
        return max(screen.safeAreaInsets.top, 24)
    }

    /// The notch rectangle in screen coordinates (origin at the bottom left).
    /// On Macs without a notch it returns a strip in the middle of the menu bar.
    static func notchRect(on screen: NSScreen) -> CGRect {
        let frame = screen.frame
        let barHeight = menuBarHeight(of: screen)

        var width: CGFloat = 190
        if screen.safeAreaInsets.top > 0 {
            let left = screen.auxiliaryTopLeftArea?.width ?? 0
            let right = screen.auxiliaryTopRightArea?.width ?? 0
            let measured = frame.width - left - right
            if measured > 40, measured < frame.width * 0.5 {
                width = measured
            }
        }

        return CGRect(
            x: frame.midX - width / 2,
            y: frame.maxY - barHeight,
            width: width,
            height: barHeight
        )
    }
}
