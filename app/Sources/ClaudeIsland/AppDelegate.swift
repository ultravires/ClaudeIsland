import AppKit
import Darwin
import IslandCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: SessionStore!
    private var viewModel: IslandViewModel!
    private var panel: IslandPanel!
    private var hostingView: NSHostingView<IslandRootView>!
    private var statusItem: NSStatusItem?
    private var socketServer: IslandSocketServer?
    private var outsideClickMonitor: Any?
    private var resignKeyObserver: Any?
    private var mouseLeaveTimer: Timer?
    private var pointerSeenInsidePanel = false
    private var pointerOutsideSince: Date?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        store = SessionStore()
        store.ensureDirectories()

        viewModel = IslandViewModel(store: store)
        viewModel.onLayoutNeedsUpdate = { [weak self] in
            self?.applyLayout(animated: true)
        }

        hostingView = NSHostingView(rootView: IslandRootView(viewModel: viewModel))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        panel = IslandPanel()
        panel.contentView = hostingView
        panel.alphaValue = 0
        panel.onEscape = { [weak self] in
            guard let self, self.viewModel.expanded else { return }
            self.viewModel.collapse()
        }
        // 展开时面板会临时成为 key window（用于接收 Esc）；点击外部窗口会立刻失去 key，
        // 以此作为自动收起信号，不依赖辅助功能权限的全局事件监听。
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.viewModel.expanded, self.viewModel.config.menuBarMode else { return }
                self.viewModel.collapse()
            }
        }

        setUpStatusItem()
        store.writePID(getpid())
        // 旧版本按会话写的 JSON 状态文件已废弃；启动时顺手清理。
        store.removeLegacySessions()

        viewModel.start()
        applyLayout(animated: false)
        startSocketServer()
    }

    func applicationWillTerminate(_ notification: Notification) {
        socketServer?.stop()
        socketServer = nil
        removeOutsideClickMonitor()
        stopMouseLeaveTracking()
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
            self.resignKeyObserver = nil
        }
        viewModel?.stop()
        store?.removePID(ifEquals: getpid())
    }

    // MARK: - 本地 socket 服务

    /// hook / CLI 通过 `~/.claude/island/island.sock` 与 App 通信；状态只保存在内存中。
    private func startSocketServer() {
        let model = viewModel!
        let server = IslandSocketServer(socketURL: store.socketURL) { line in
            await MainActor.run { model.handleSocketRequest(line) }
        }
        do {
            try server.start()
            socketServer = server
        } catch {
            // socket 启动失败时 App 仍可正常运行（仅无法接收新事件）。
            socketServer = nil
        }
    }

    // MARK: - 布局

    private func targetScreen() -> NSScreen? {
        let screens = NSScreen.screens
        switch viewModel.config.screen {
        case "mouse":
            let mouse = NSEvent.mouseLocation
            return screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? screens.first
        case "builtin":
            return screens.first {
                $0.localizedName.contains("Built-in") || $0.localizedName.contains("内建")
            } ?? NSScreen.main ?? screens.first
        default:
            return NSScreen.main ?? screens.first
        }
    }

    /// 系统菜单栏实际占用的高度；无刘海屏通常为 24–30pt，有刘海屏更高。
    private func menuBarHeight(for screen: NSScreen) -> CGFloat {
        let reserved = screen.frame.maxY - screen.visibleFrame.maxY
        let safeTop = screen.safeAreaInsets.top
        return max(reserved, safeTop, 24)
    }

    private func chrome(for screen: NSScreen) -> IslandChrome {
        guard viewModel.config.menuBarMode else { return .standard }
        return .menuBar(menuBarHeight: menuBarHeight(for: screen))
    }

    /// 菜单栏模式下展开态是临时浮层：点击外部任意位置立刻收起。
    private func updateOutsideClickMonitor(expanded: Bool) {
        let shouldMonitor = expanded && viewModel.config.menuBarMode
        if shouldMonitor, outsideClickMonitor == nil {
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.viewModel.expanded, self.viewModel.config.menuBarMode else { return }
                    self.viewModel.collapse()
                }
            }
        } else if !shouldMonitor {
            removeOutsideClickMonitor()
        }
    }

    private func removeOutsideClickMonitor() {
        guard let monitor = outsideClickMonitor else { return }
        NSEvent.removeMonitor(monitor)
        outsideClickMonitor = nil
    }

    /// 菜单栏模式的展开浮层是临时的：展开期间轻量轮询指针位置，
    /// 指针进入过面板后一旦移出超过 0.18s 即自动收起。只在展开期间挂 12.5Hz 定时器。
    private func updateMouseLeaveTracking(expanded: Bool, frame: NSRect) {
        guard expanded && viewModel.config.menuBarMode else {
            stopMouseLeaveTracking()
            return
        }
        guard mouseLeaveTimer == nil else { return }
        pointerSeenInsidePanel = frame.contains(NSEvent.mouseLocation)
        pointerOutsideSince = nil
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkMouseLeftPanel() }
        }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        mouseLeaveTimer = timer
    }

    private func checkMouseLeftPanel() {
        guard let panel, viewModel.expanded, viewModel.config.menuBarMode else {
            stopMouseLeaveTracking()
            return
        }
        if panel.frame.contains(NSEvent.mouseLocation) {
            pointerSeenInsidePanel = true
            pointerOutsideSince = nil
        } else if pointerSeenInsidePanel {
            let now = Date()
            if let since = pointerOutsideSince {
                if now.timeIntervalSince(since) >= 0.18 {
                    viewModel.collapse()
                }
            } else {
                pointerOutsideSince = now
            }
        }
    }

    private func stopMouseLeaveTracking() {
        mouseLeaveTimer?.invalidate()
        mouseLeaveTimer = nil
        pointerSeenInsidePanel = false
        pointerOutsideSince = nil
    }

    /// 展开时让面板成为 key window 以接收 Esc；收起时归还焦点，避免抢走键盘输入。
    private func syncKeyWindowState(expanded: Bool) {
        guard let panel else { return }
        if expanded && viewModel.config.menuBarMode {
            if !panel.isKeyWindow { panel.makeKey() }
        } else if panel.isKeyWindow {
            panel.resignKey()
        }
    }

    private func applyLayout(animated: Bool) {
        guard let panel, let viewModel, let screen = targetScreen() else { return }
        let chrome = self.chrome(for: screen)
        if viewModel.chrome != chrome { viewModel.chrome = chrome }
        let snapshot = viewModel.snapshot
        let stage = viewModel.stage
        let expanded = viewModel.expanded
        let size = IslandLayout.windowSize(snapshot: snapshot, stage: stage, chrome: chrome)
        let origin = IslandLayout.windowOrigin(windowSize: size, screenFrame: screen.frame)
        let frame = NSRect(origin: origin, size: size)
        let shouldHide = snapshot.isEmpty && viewModel.config.hideWhenIdle
        updateOutsideClickMonitor(expanded: expanded)
        if shouldHide { stopMouseLeaveTracking() } else { updateMouseLeaveTracking(expanded: expanded, frame: frame) }

        if shouldHide {
            guard panel.isVisible else { return }
            if panel.isKeyWindow { panel.resignKey() }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                panel.animator().alphaValue = 0
            } completionHandler: {
                Task { @MainActor in
                    if self.viewModel.snapshot.isEmpty && self.viewModel.config.hideWhenIdle {
                        self.panel.orderOut(nil)
                    }
                }
            }
            return
        }

        if !panel.isVisible {
            panel.setFrame(frame, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                panel.animator().alphaValue = 1
            }
            syncKeyWindowState(expanded: expanded)
            return
        }

        if panel.frame != frame {
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.26
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().setFrame(frame, display: true)
                }
            } else {
                panel.setFrame(frame, display: true)
            }
        }
        if panel.alphaValue < 1 { panel.alphaValue = 1 }
        syncKeyWindowState(expanded: expanded)
    }

    // MARK: - 菜单栏图标

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Claude Island")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Claude Island"
        }

        let menu = NSMenu()
        menu.addItem(makeItem("展开 / 收起灵动岛", #selector(toggleExpanded), key: ""))
        menu.addItem(makeItem("重新加载配置", #selector(reloadConfig), key: ""))
        menu.addItem(makeItem("清除已完成会话", #selector(clearFinished), key: ""))
        menu.addItem(.separator())
        menu.addItem(makeItem("退出 Claude Island", #selector(quit), key: "q"))
        item.menu = menu
        statusItem = item
    }

    private func makeItem(_ title: String, _ action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggleExpanded() {
        if viewModel.expanded {
            viewModel.collapse()
        } else {
            viewModel.togglePinned()
        }
        applyLayout(animated: true)
    }

    @objc private func reloadConfig() {
        viewModel.reloadConfig()
        applyLayout(animated: false)
    }

    @objc private func clearFinished() {
        viewModel.clearFinished()
        applyLayout(animated: true)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
