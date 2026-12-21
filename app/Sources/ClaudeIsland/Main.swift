import AppKit
import Darwin
import IslandCore

// 程序入口。正常启动时创建 AppKit 应用；`--snapshot <dir>` 用于离屏渲染各状态预览图。
@main
struct ClaudeIslandMain {
    @MainActor static var delegate: AppDelegate?

    static func main() {
        let args = CommandLine.arguments

        if let index = args.firstIndex(of: "--snapshot"), index + 1 < args.count {
            MainActor.assumeIsolated {
                SnapshotRenderer.run(outputDirectory: args[index + 1])
            }
            return
        }

        if args.contains("--version") {
            print("Claude Island 0.1.0")
            return
        }

        let store = SessionStore()
        if let running = store.runningAppPID(), running != getpid() {
            // 已有实例在运行，避免重复显示两个灵动岛。
            return
        }

        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            Self.delegate = delegate
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            app.run()
        }
    }
}
