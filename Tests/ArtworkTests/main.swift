import AppKit
import SwiftUI
import IslandCore

final class ArtworkFixture: ObservableObject {
    @Published var snapshot = MediaSnapshot()
}

struct ArtworkFixtureView: View {
    @ObservedObject var fixture: ArtworkFixture
    var body: some View {
        Button {} label: { MediaArtwork(snapshot: fixture.snapshot, size: 32) }
            .buttonStyle(.plain).frame(width: 48, height: 48).background(Color.black)
    }
}

func artwork(_ color: NSColor) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                 isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let rgb = color.usingColorSpace(.deviceRGB)!
    let bytes = bitmap.bitmapData!
    for y in 0..<16 { for x in 0..<16 {
        let offset = y * bitmap.bytesPerRow + x * 4
        bytes[offset] = UInt8((rgb.redComponent * 255).rounded())
        bytes[offset + 1] = UInt8((rgb.greenComponent * 255).rounded())
        bytes[offset + 2] = UInt8((rgb.blueComponent * 255).rounded())
        bytes[offset + 3] = 255
    } }
    return bitmap.representation(using: .png, properties: [:])!
}

NSApplication.shared.setActivationPolicy(.prohibited)
let fixture = ArtworkFixture()
let host = NSHostingView(rootView: ArtworkFixtureView(fixture: fixture))
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 48, height: 48), styleMask: [.borderless], backing: .buffered, defer: false)
window.contentView = host
host.frame = CGRect(x: 0, y: 0, width: 48, height: 48)
var failures = 0
@MainActor func check(_ name: String, snapshot: MediaSnapshot, color: NSColor) {
    fixture.snapshot = snapshot
    RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    host.layoutSubtreeIfNeeded()
    let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let pixel = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)!.usingColorSpace(.deviceRGB)!
    let expected = color.usingColorSpace(.deviceRGB)!
    let channels = [pixel.redComponent, pixel.greenComponent, pixel.blueComponent]
    let expectedChannels = [expected.redComponent, expected.greenComponent, expected.blueComponent]
    let dominant = expectedChannels.firstIndex(of: expectedChannels.max()!)!
    let matches = channels.enumerated().allSatisfy { $0.offset == dominant || channels[dominant] > $0.element + 0.15 }
    if !matches { failures += 1 }
    print("\(matches ? "PASS" : "FAIL") \(name): \(pixel)")
}
DispatchQueue.main.async {
    check("first artwork renders from the current snapshot", snapshot: MediaSnapshot(bundleID: "fixture", title: "First", artwork: artwork(.red)), color: .red)
    check("same player next track renders new image", snapshot: MediaSnapshot(bundleID: "fixture", title: "Second", artwork: artwork(.blue)), color: .blue)
    check("late artwork renders for the current track", snapshot: MediaSnapshot(bundleID: "fixture", title: "Second", artwork: artwork(.green)), color: .green)
    check("returning to a cached image retains correct content", snapshot: MediaSnapshot(bundleID: "fixture", title: "First", artwork: artwork(.red)), color: .red)
    print("4 artwork checks, \(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
RunLoop.main.run()
