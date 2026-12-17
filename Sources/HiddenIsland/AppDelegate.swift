import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel!
    private var overlay: OverlayController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "隐岛")
        appMenu.addItem(withTitle: "退出隐岛", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        for (title, action, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"),
                                     ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            editMenu.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
        model = AppModel()
        overlay = OverlayController(model: model)
        overlay.onSettings = { [weak self] in self?.showSettings() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "menubar.rectangle", accessibilityDescription: "隐岛")
            button.toolTip = "隐岛"
            button.target = self
            button.action = #selector(statusClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        if !CommandLine.arguments.contains("--background") { showSettings() }
    }

    @objc private func statusClicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            let settings = NSMenuItem(title: "隐岛设置…", action: #selector(showSettings), keyEquivalent: ",")
            settings.target = self; menu.addItem(settings)
            let recent = NSMenuItem(title: "近期任务", action: #selector(showRecentTasks), keyEquivalent: "")
            recent.target = self; menu.addItem(recent)
            if model.showShelf {
                let files = NSMenuItem(title: "文件暂存架", action: #selector(showFiles), keyEquivalent: "")
                files.target = self; menu.addItem(files)
            }
            if model.showCountdown {
                let timer = NSMenuItem(title: "倒计时", action: #selector(showCountdown), keyEquivalent: "")
                timer.target = self; menu.addItem(timer)
            }
            menu.addItem(.separator())
            let size = NSMenuItem(title: "最小岛面", action: #selector(toggleCompact), keyEquivalent: "")
            size.state = model.compact ? .on : .off; size.target = self; menu.addItem(size)
            let tasks = NSMenuItem(title: "任务 App 上岛", action: #selector(toggleTasks), keyEquivalent: "")
            tasks.state = model.showTasks ? .on : .off; tasks.target = self; menu.addItem(tasks)
            let music = NSMenuItem(title: "音乐上岛", action: #selector(toggleMusic), keyEquivalent: "")
            music.state = model.showMusic ? .on : .off; music.target = self; menu.addItem(music)
            menu.addItem(.separator())
            let quit = NSMenuItem(title: "退出隐岛", action: #selector(quit), keyEquivalent: "q")
            quit.target = self; menu.addItem(quit)
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else if !model.hasActivity { showSettings() }
        else { model.toggleDetail() }
    }

    @objc func showSettings() {
        model.expanded = false
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 650), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "隐岛"
            window.appearance = NSAppearance(named: .darkAqua)
            window.titlebarAppearsTransparent = true
            window.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 1)
            window.minSize = NSSize(width: 800, height: 590)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            window.setFrameAutosaveName("HiddenIslandSettings")
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func toggleCompact() { model.compact.toggle() }
    @objc private func toggleTasks() { model.showTasks.toggle() }
    @objc private func toggleMusic() { model.showMusic.toggle() }
    @objc private func showFiles() { model.presentDetail(.files) }
    @objc private func showCountdown() { model.presentDetail(.timer) }
    @objc private func showRecentTasks() { model.showRecentTasks = true; model.presentDetail(.tasks) }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) { model.media.stop() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showSettings(); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}
