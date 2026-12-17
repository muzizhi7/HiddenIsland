import AppKit
import SwiftUI

struct AppSource: Identifiable {
    let id: String
    let name: String
    let detail: String
    let symbol: String
    let bundleIDs: [String]
    let cli: String?
    let tint: Color

    var applicationURL: URL? {
        bundleIDs.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
    }
    var isPresent: Bool {
        if applicationURL != nil { return true }
        guard let cli = cli else { return false }
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":") +
            ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin", NSHomeDirectory() + "/.bun/bin"]
        return paths.contains { FileManager.default.isExecutableFile(atPath: $0 + "/" + cli) }
    }
    static let all: [AppSource] = [
        AppSource(id: "codex", name: "Codex", detail: "桌面应用 / CLI", symbol: "curlybraces", bundleIDs: ["com.openai.codex"], cli: "codex", tint: .white),
        AppSource(id: "cursor", name: "Cursor", detail: "Agent / Cmd+K", symbol: "cursorarrow", bundleIDs: ["com.todesktop.230313mzl4w4u92"], cli: "cursor", tint: .white),
        AppSource(id: "claude", name: "Claude Code", detail: "终端 / IDE / Code 模式", symbol: "asterisk", bundleIDs: ["com.anthropic.claudefordesktop"], cli: "claude", tint: Color(red: 0.86, green: 0.54, blue: 0.42)),
        AppSource(id: "gemini", name: "Gemini CLI", detail: "终端 Agent", symbol: "sparkle", bundleIDs: [], cli: "gemini", tint: .cyan),
        AppSource(id: "windsurf", name: "Windsurf", detail: "Cascade", symbol: "wind", bundleIDs: ["com.exafunction.windsurf"], cli: "windsurf", tint: .mint),
        AppSource(id: "opencode", name: "OpenCode", detail: "本地 Agent 插件", symbol: "chevron.left.forwardslash.chevron.right", bundleIDs: ["ai.opencode.desktop"], cli: "opencode", tint: .white),
        AppSource(id: "copilot", name: "GitHub Copilot", detail: "VS Code Agent · 预览接口", symbol: "chevron.left.slash.chevron.right", bundleIDs: ["com.microsoft.VSCode"], cli: "code", tint: .blue),
        AppSource(id: "terminal", name: "终端任务", detail: "构建 / 测试 / 自定义命令", symbol: "terminal", bundleIDs: ["com.apple.Terminal"], cli: nil, tint: .green)
    ]
    static func find(_ id: String) -> AppSource { all.first { $0.id == id } ?? all[0] }
}

struct SourceIcon: View {
    let source: AppSource
    var size: CGFloat = 28
    var body: some View {
        Group {
            if let url = source.applicationURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().interpolation(.high)
            } else {
                Image(systemName: source.symbol).resizable().scaledToFit().foregroundColor(source.tint).padding(5)
            }
        }.frame(width: size, height: size)
    }
}
