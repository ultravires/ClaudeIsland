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
    private var statusMenu: NSMenu?
    private var statusItemStatus: IslandStatus?
    private var menuBarAnimationTimer: Timer?
    private var menuBarAnimationFrame = 0
    private var socketServer: IslandSocketServer?
    private var resignKeyObserver: Any?
    private var resignActiveObserver: Any?
    private var pendingFocusCollapse: DispatchWorkItem?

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
        // 状态面板是临时浮层：成为 key window 后一旦失去焦点（点击其他应用/桌面）立即隐藏。
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handlePanelLostFocus() }
        }
        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handlePanelLostFocus() }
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
        stopMenuBarAnimation()
        for observer in [resignKeyObserver, resignActiveObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
        resignKeyObserver = nil
        resignActiveObserver = nil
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

    /// 菜单栏图标点击后状态面板才出现；默认不展示任何顶部悬浮胶囊。
    private func applyLayout(animated: Bool) {
        guard let panel, let viewModel, let screen = targetScreen() else { return }
        let chrome = self.chrome(for: screen)
        if viewModel.chrome != chrome { viewModel.chrome = chrome }
        let snapshot = viewModel.snapshot
        updateStatusItem(for: snapshot)

        guard viewModel.isPresented else {
            hidePanel(panel)
            return
        }

        let size = IslandLayout.windowSize(snapshot: snapshot, stage: .detail, chrome: chrome)
        // 状态面板从菜单栏下方弹出，避免遮住菜单栏图标本身（再次点击图标即可收起）。
        let topOffset = viewModel.config.menuBarMode ? menuBarHeight(for: screen) + 4 : 0
        let origin = IslandLayout.windowOrigin(windowSize: size, screenFrame: screen.frame, topOffset: topOffset)
        let frame = NSRect(origin: origin, size: size)

        if !panel.isVisible {
            panel.setFrame(frame, display: true)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            focusPanel(panel)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                panel.animator().alphaValue = 1
            }
            return
        }

        if panel.frame != frame {
            if animated {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.24
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().setFrame(frame, display: true)
                }
            } else {
                panel.setFrame(frame, display: true)
            }
        }
        if panel.alphaValue < 1 { panel.alphaValue = 1 }
    }

    /// 展示状态面板时激活 App 并让面板成为 key window，以便接收 Esc 与失去焦点通知。
    private func focusPanel(_ panel: IslandPanel) {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    private func hidePanel(_ panel: IslandPanel) {
        guard panel.isVisible else { return }
        if panel.isKeyWindow { panel.resignKey() }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, !self.viewModel.isPresented else { return }
                self.panel.orderOut(nil)
                // 归还焦点给之前的前台应用。
                if NSApp.isActive { NSApp.hide(nil) }
            }
        }
    }

    /// 面板失去焦点（didResignKey / App 失去激活）时自动隐藏。
    /// 点击菜单栏图标本身也会先触发失去焦点，因此延迟一个极短窗口再收起；
    /// 若随后收到状态项点击动作，会取消这次收起并交由点击动作切换，避免“刚关又开”。
    private func handlePanelLostFocus() {
        guard viewModel.isPresented, pendingFocusCollapse == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.pendingFocusCollapse = nil
                guard self.viewModel.isPresented else { return }
                self.viewModel.collapse()
            }
        }
        pendingFocusCollapse = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private func cancelPendingFocusCollapse() {
        pendingFocusCollapse?.cancel()
        pendingFocusCollapse = nil
    }

    // MARK: - 菜单栏图标

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = BrandMark.statusItemImage()
            button.imagePosition = .imageOnly
            button.toolTip = "Claude Island"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let menu = NSMenu()
        menu.addItem(makeItem("显示 / 隐藏状态面板", #selector(toggleStatusPanel), key: ""))
        menu.addItem(makeItem("重新加载配置", #selector(reloadConfig), key: ""))
        menu.addItem(makeItem("清除已完成会话", #selector(clearFinished), key: ""))
        menu.addItem(.separator())
        menu.addItem(makeItem("退出 Claude Island", #selector(quit), key: "q"))
        statusMenu = menu
        statusItem = item
    }

    private func makeItem(_ title: String, _ action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    /// 菜单栏状态项与顶部图标态保持同一套状态语言：思考中橙色转圈 / 等待授权黄色举手 /
    /// 完成绿色圆点，空闲或完成后恢复单色应用图标。
    private func updateStatusItem(for snapshot: IslandSnapshot) {
        let status = snapshot.iconStatus
        guard status != statusItemStatus else { return }
        statusItemStatus = status
        stopMenuBarAnimation()
        switch status {
        case .working:
            menuBarAnimationFrame = 0
            applyMenuBarImage(BrandMark.statusImage(for: .working, frame: 0))
            startMenuBarAnimation()
        case .waiting, .done:
            applyMenuBarImage(BrandMark.statusImage(for: status))
        default:
            applyMenuBarImage(BrandMark.statusItemImage())
        }
    }

    private func applyMenuBarImage(_ image: NSImage) {
        guard let button = statusItem?.button else { return }
        button.image = image
        button.imagePosition = .imageOnly
    }

    private func startMenuBarAnimation() {
        let timer = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.advanceMenuBarAnimation() }
        }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        menuBarAnimationTimer = timer
    }

    private func advanceMenuBarAnimation() {
        guard statusItemStatus == .working else {
            stopMenuBarAnimation()
            return
        }
        menuBarAnimationFrame = (menuBarAnimationFrame + 1) % BrandMark.spinnerFrameCount
        applyMenuBarImage(BrandMark.statusImage(for: .working, frame: menuBarAnimationFrame))
    }

    private func stopMenuBarAnimation() {
        menuBarAnimationTimer?.invalidate()
        menuBarAnimationTimer = nil
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        // 顶部菜单弹出期间不重复响应。
        guard statusItem?.menu == nil else { return }
        cancelPendingFocusCollapse()
        let event = NSApp.currentEvent
        let isSecondary = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
        if isSecondary {
            presentStatusMenu(sender)
        } else {
            toggleStatusPanel()
        }
    }

    /// 左键点击菜单栏图标直接切换状态面板；右键（或 Control 点击）弹出功能菜单。
    private func presentStatusMenu(_ sender: NSStatusBarButton) {
        cancelPendingFocusCollapse()
        viewModel.collapse()
        guard let statusItem, let statusMenu else { return }
        statusItem.menu = statusMenu
        sender.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func toggleStatusPanel() {
        viewModel.togglePresented()
        // 在状态项点击事件内同步完成布局与聚焦，确保系统把激活权限授予本次用户交互。
        applyLayout(animated: true)
    }

    @objc private func reloadConfig() {
        viewModel.reloadConfig()
    }

    @objc private func clearFinished() {
        viewModel.clearFinished()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
