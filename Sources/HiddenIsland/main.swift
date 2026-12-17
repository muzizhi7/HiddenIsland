import AppKit

if CommandLine.arguments.contains("--diagnostics") {
    let screens: [[String: Any]] = NSScreen.screens.map {
        ["name": $0.localizedName, "frame": NSStringFromRect($0.frame), "safeTop": $0.safeAreaInsets.top,
         "left": NSStringFromRect($0.auxiliaryTopLeftArea ?? .zero), "right": NSStringFromRect($0.auxiliaryTopRightArea ?? .zero)]
    }
    if let data = try? JSONSerialization.data(withJSONObject: screens, options: [.prettyPrinted]), let output = String(data: data, encoding: .utf8) { print(output) }
} else {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
