import AppKit
import SwiftUI
import IslandCore

final class FixtureWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

NSApplication.shared.setActivationPolicy(.prohibited)
UserDefaults.standard.set(false, forKey: "showMusic")
let model = AppModel()
let scene = IslandScene()
let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
let placement = NotchGeometry.islandFrames(screen: screen, safeTop: 32,
    auxiliaryLeft: CGRect(x: 0, y: 950, width: 663, height: 32),
    auxiliaryRight: CGRect(x: 848, y: 950, width: 664, height: 32),
    appCount: 1, compact: true, music: true, transport: false)!
scene.placement = placement
scene.frame = placement.frame
model.previewMusic = MediaSnapshot(bundleID: "fixture", title: "Surface test", artist: "Fixture")
model.detailSection = .music
let host = NSHostingView(rootView: IslandView(model: model, scene: scene, onSettings: {}, onHover: { _ in }))
host.sizingOptions = []
let initialFrame = placement.frame.offsetBy(dx: -10000, dy: 0)
let window = FixtureWindow(contentRect: initialFrame, styleMask: [.borderless], backing: .buffered, defer: false)
window.backgroundColor = .clear
window.isOpaque = false
window.contentView = host
window.orderFront(nil)
var failures = 0
var samples = 0

@MainActor func sample(_ label: String) {
    guard let image = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else {
        print("FAIL: unable to capture fixture window")
        exit(1)
    }
    let bitmap = NSBitmapImageRep(cgImage: image)
    var exposed = 0
    for x in stride(from: 4, to: bitmap.pixelsWide - 4, by: 4) {
        let pixel = bitmap.colorAt(x: x, y: 0)!.usingColorSpace(.deviceRGB)!
        if pixel.alphaComponent < 0.99 || max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) > 0.05 { exposed += 1 }
    }
    samples += 1
    if exposed > 0 {
        failures += 1
        print("FAIL \(label): \(exposed) exposed top-edge samples, host \(host.frame)")
    }
}

DispatchQueue.main.async {
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    sample("compact")
    for expanding in [true, false, true, false] {
        model.expanded = expanding
        for step in 1...16 {
            let eased = (1 - cos(CGFloat(step) / 16 * .pi)) / 2
            let progress = expanding ? eased : 1 - eased
            let width = placement.frame.width + (360 - placement.frame.width) * progress
            let height = 32 + 212 * progress
            let frame = CGRect(x: placement.frame.midX - width / 2, y: 982 - height, width: width, height: height)
            scene.frame = frame
            scene.expansion = progress
            window.setFrame(frame.offsetBy(dx: -10000, dy: 0), display: true)
            sample("\(expanding ? "expand" : "collapse") \(step)")
            RunLoop.main.run(until: Date().addingTimeInterval(0.008))
        }
    }
    print("\(samples) surface frames, \(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
RunLoop.main.run()
