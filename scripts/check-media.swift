import AppKit
import CryptoKit

let command = CommandLine.arguments.dropFirst().first ?? "get"
let resources = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/HiddenIsland.app/Contents/Resources/MediaRemoteAdapter")
let process = Process()
let pipe = Pipe()
process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
process.arguments = [resources.appendingPathComponent("mediaremote-adapter.pl").path,
                     resources.appendingPathComponent("MediaRemoteAdapter.framework").path,
                     command, "--micros"]
process.standardOutput = pipe
process.standardError = FileHandle.standardError
let outputDirectory = URL(fileURLWithPath: ".build/verification/media", isDirectory: true)
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
var merged: [String: Any] = [:]
func inspect(_ data: Data) {
    guard let json = try? JSONSerialization.jsonObject(with: data) else { return }
    if let envelope = json as? [String: Any] {
        let payload = envelope["payload"] as? [String: Any] ?? envelope
        if envelope["diff"] as? Bool != true { merged = [:] }
        for (key, value) in payload { merged[key] = value is NSNull ? nil : value }
        var result = merged.filter { ["title", "artist", "album", "playing", "bundleIdentifier", "uniqueIdentifier", "contentItemIdentifier", "elapsedTimeMicros"].contains($0.key) }
        result["receivedAt"] = Date().timeIntervalSince1970
        if let base64 = merged["artworkData"] as? String, let artwork = Data(base64Encoded: base64) {
            let digest = SHA256.hash(data: artwork).map { String(format: "%02x", $0) }.joined()
            result["artworkHash"] = digest
            if let image = NSImage(data: artwork), let tiff = image.tiffRepresentation,
               let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) {
                try? png.write(to: outputDirectory.appendingPathComponent(digest + ".png"))
            }
        } else { result["artworkHash"] = "none" }
        if let resultData = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), let text = String(data: resultData, encoding: .utf8) { print(text); fflush(stdout) }
    } else { print("null"); fflush(stdout) }
}
try process.run()
if command == "stream" {
    DispatchQueue.global().asyncAfter(deadline: .now() + 45) { if process.isRunning { process.terminate() } }
    var buffer = Data()
    while true {
        let chunk = pipe.fileHandleForReading.availableData
        if chunk.isEmpty { break }
        buffer.append(chunk)
        while let newline = buffer.firstIndex(of: 0x0A) {
            inspect(Data(buffer[..<newline]))
            buffer.removeSubrange(...newline)
        }
    }
} else { inspect(pipe.fileHandleForReading.readDataToEndOfFile()) }
process.waitUntilExit()
