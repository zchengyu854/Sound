import SwiftUI
import AppKit

@main
struct BreezeVoiceEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let store = AppStore()
    private var statusItem: NSStatusItem?
    private var orbPanel: FloatingOrbPanel?
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Dock + Menu Bar dual residency
        NSApp.setActivationPolicy(.regular)

        setupMenuBar()
        setupWindows()
        wireStoreCallbacks()
        setupAppMainMenu()

        Task {
            await store.bootstrap()
            // If first-time setup didn't open the main window, summon the detached voice orb directly!
            if mainWindow?.isVisible != true {
                if store.health?.llmConfigured == true && (!store.voices.isEmpty || !store.characters.isEmpty) {
                    store.showOrbAndStartCall(forceNew: false)
                } else {
                    openMainWindow(section: nil)
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            openMainWindow(section: nil)
        } else {
            mainWindow?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Closing the Main Window keeps the menu bar & detached floating voice orb alive!
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.shutdown()
    }

    // MARK: - Window Setup

    private func setupWindows() {
        // 1. Detached floating aurora voice orb panel
        let orbRoot = AuroraOrbView(store: store, call: store.callController)
        orbPanel = FloatingOrbPanel(rootView: orbRoot)

        // 2. Main native SwiftUI window
        let mainRoot = MainWindowView(store: store, backend: store.backend, call: store.callController)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1080, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "声语 · BreezeVoice"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: mainRoot)
        window.setContentSize(NSSize(width: 1080, height: 700))
        window.center()
        mainWindow = window
    }

    private func wireStoreCallbacks() {
        store.onShowOrb = { [weak self] in
            self?.orbPanel?.showFloating()
        }
        store.onHideOrb = { [weak self] in
            self?.orbPanel?.hideFloating()
        }
        store.onOpenMainWindow = { [weak self] section in
            self?.openMainWindow(section: section)
        }
    }

    func openMainWindow(section: MainSidebarSection?) {
        if let section {
            store.selectedSection = section
        }
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Top Menu Bar (NSStatusItem)

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "waveform.circle.fill", accessibilityDescription: "声语")
            button.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // Toggle floating orb
        let orbTitle = store.isOrbVisible
            ? "挂断并收起语音球 (\(store.hotkeyConfig.displayString))"
            : "呼出悬浮语音球开聊 (\(store.hotkeyConfig.displayString))"
        let toggleItem = NSMenuItem(title: orbTitle, action: #selector(menuToggleOrb), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        if store.isOrbVisible {
            let muteItem = NSMenuItem(
                title: store.callController.isMuted ? "取消静音" : "静音麦克风",
                action: #selector(menuToggleMute),
                keyEquivalent: ""
            )
            muteItem.target = self
            menu.addItem(muteItem)

            let newConvItem = NSMenuItem(title: "新开一段对话", action: #selector(menuNewConversation), keyEquivalent: "")
            newConvItem.target = self
            menu.addItem(newConvItem)
        }

        menu.addItem(.separator())

        // Character / Voice target submenu
        let targetMenu = NSMenu()
        if !store.characters.isEmpty {
            let header = NSMenuItem(title: "人物", action: nil, keyEquivalent: "")
            header.isEnabled = false
            targetMenu.addItem(header)
            for char in store.characters {
                let ci = NSMenuItem(title: char.name, action: #selector(menuSelectCharacter(_:)), keyEquivalent: "")
                ci.target = self
                ci.representedObject = char.id
                ci.state = (store.activeCharacterId == char.id) ? .on : .off
                targetMenu.addItem(ci)
            }
        }
        if !store.voices.isEmpty {
            if !store.characters.isEmpty { targetMenu.addItem(.separator()) }
            let header = NSMenuItem(title: "声音", action: nil, keyEquivalent: "")
            header.isEnabled = false
            targetMenu.addItem(header)
            for voice in store.voices {
                let vi = NSMenuItem(title: voice.name, action: #selector(menuSelectVoice(_:)), keyEquivalent: "")
                vi.target = self
                vi.representedObject = voice.id
                vi.state = (store.activeCharacterId == nil && store.activeVoiceId == voice.id) ? .on : .off
                targetMenu.addItem(vi)
            }
        }
        if targetMenu.items.isEmpty {
            let empty = NSMenuItem(title: "暂无声音，请打开主窗口添加", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            targetMenu.addItem(empty)
        }
        let targetParent = NSMenuItem(title: "当前对象：\(store.activeTargetDisplayName)", action: nil, keyEquivalent: "")
        targetParent.submenu = targetMenu
        menu.addItem(targetParent)

        // Pause preset submenu
        let pauseMenu = NSMenu()
        for preset in PausePreset.allCases {
            let pi = NSMenuItem(title: preset.label, action: #selector(menuSelectPause(_:)), keyEquivalent: "")
            pi.target = self
            pi.representedObject = preset.rawValue
            pi.state = (store.pausePreset == preset) ? .on : .off
            pauseMenu.addItem(pi)
        }
        let pauseParent = NSMenuItem(title: "停顿灵敏度：\(store.pausePreset.shortLabel)", action: nil, keyEquivalent: "")
        pauseParent.submenu = pauseMenu
        menu.addItem(pauseParent)

        menu.addItem(.separator())

        let mainItem = NSMenuItem(title: "打开主窗口与设置", action: #selector(menuOpenMain), keyEquivalent: ",")
        mainItem.target = self
        menu.addItem(mainItem)

        let statusText = store.health?.isTTSReady == true
            ? "后台状态：Breeze 引擎已就绪"
            : "后台状态：\(store.backend.state.label)"
        let statusEntry = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        statusEntry.isEnabled = false
        menu.addItem(statusEntry)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出声语（释放模型内存）", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func menuToggleOrb() { store.toggleOrb() }
    @objc private func menuToggleMute() { store.callController.toggleMute() }
    @objc private func menuNewConversation() { Task { await store.callController.startNewConversation() } }
    @objc private func menuOpenMain() { openMainWindow(section: nil) }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    @objc private func menuSelectCharacter(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            store.selectVoiceTarget(.character(id))
        }
    }

    @objc private func menuSelectVoice(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String {
            store.selectVoiceTarget(.voice(id))
        }
    }

    @objc private func menuSelectPause(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let preset = PausePreset(rawValue: raw) {
            store.pausePreset = preset
        }
    }

    // Standard macOS App menu (Copy/Paste/Close/Quit shortcuts work naturally in text fields)
    private func setupAppMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "设置…", action: #selector(openSettingsShortcut), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出声语", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSettingsShortcut() {
        openMainWindow(section: .settings)
    }
}
