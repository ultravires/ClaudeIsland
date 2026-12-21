import AppKit
import IslandCore
import SwiftUI

/// `ClaudeIsland --snapshot <dir>`：离屏渲染各状态的透明 PNG 与带桌面背景的预览图。
/// 锁屏/无头环境下也能验证视觉效果，同时为文档提供配图。
@MainActor
enum SnapshotRenderer {
    private static let canvasSize = CGSize(width: 1440, height: 250)

    static func run(outputDirectory: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let dir = URL(fileURLWithPath: outputDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let now = Date(timeIntervalSince1970: 1_797_800_000)
        let snapConfig = IslandConfig(hideWhenIdle: false, doneDisplaySeconds: 3600, maxVisibleSessions: 5)

        func make(
            _ id: String,
            project: String,
            model: String,
            status: IslandStatus,
            activity: String,
            prompt: String? = nil,
            turnAgo: TimeInterval = 60,
            finishedAgo: TimeInterval? = nil,
            subagents: Int = 0,
            lastMessage: String? = nil
        ) -> SessionState {
            SessionState(
                sessionId: id,
                cwd: "/Users/me/Workspaces/\(project)",
                project: project,
                model: model,
                status: status,
                activity: activity,
                prompt: prompt,
                since: now.addingTimeInterval(-turnAgo).islandMs,
                turnStartedAt: now.addingTimeInterval(-turnAgo).islandMs,
                startedAt: now.addingTimeInterval(-turnAgo - 40).islandMs,
                updatedAt: now.islandMs,
                finishedAt: finishedAgo.map { now.addingTimeInterval(-$0).islandMs },
                subagents: subagents,
                lastMessage: lastMessage,
                turnCount: 3
            )
        }

        func snapshot(_ sessions: [SessionState]) -> IslandSnapshot {
            SnapshotBuilder.build(
                sessions: sessions,
                now: now,
                config: snapConfig,
                isProcessAlive: { _ in true }
            )
        }

        let working = make(
            "s1", project: "ClaudeIsland", model: "claude-opus-5-5",
            status: .working, activity: "编辑 IslandPanel.swift",
            prompt: "给灵动岛加上悬停展开和任务状态展示", turnAgo: 83
        )
        let workingSub = make(
            "s2", project: "sculta", model: "claude-sonnet-5-5",
            status: .working, activity: "运行命令 · swift test",
            prompt: "跑一遍回归测试并修复失败用例", turnAgo: 204, subagents: 2
        )
        let waiting = make(
            "s3", project: "website", model: "claude-opus-5-5",
            status: .waiting, activity: "等待授权 · Bash",
            prompt: "部署到预发环境并验证 /health 接口", turnAgo: 47
        )
        let done = make(
            "s4", project: "dotfiles", model: "claude-haiku-5-5",
            status: .done, activity: "任务完成",
            prompt: "迁移 nvim 配置并校验",
            turnAgo: 138, finishedAgo: 3,
            lastMessage: "已完成 nvim 配置迁移并通过全部校验。"
        )
        let extra1 = make(
            "s5", project: "notebook", model: "claude-opus-5-5",
            status: .working, activity: "读取 analysis.ipynb",
            prompt: "整理上周的实验数据", turnAgo: 320
        )
        let extra2 = make(
            "s6", project: "blog", model: "claude-haiku-5-5",
            status: .done, activity: "任务完成",
            prompt: "校对新文章错别字",
            turnAgo: 400, finishedAgo: 20,
            lastMessage: "共修正 6 处错别字。"
        )

        let states: [(name: String, snapshot: IslandSnapshot, stage: IslandStage)] = [
            ("icon-working", snapshot([working]), .icon),
            ("icon-waiting", snapshot([waiting]), .icon),
            ("icon-done", snapshot([done]), .icon),
            ("icon-multi", snapshot([working, waiting, done]), .icon),
            ("single-working", snapshot([working]), .capsule),
            ("single-subagents", snapshot([workingSub]), .capsule),
            ("single-waiting", snapshot([waiting]), .capsule),
            ("single-done", snapshot([done]), .capsule),
            ("multi-collapsed", snapshot([working, waiting, done]), .capsule),
            ("multi-expanded", snapshot([working, waiting, done]), .detail),
            ("overflow-expanded", snapshot([extra1, working, waiting, done, extra2, workingSub]), .detail),
            ("idle", snapshot([]), .capsule),
            ("icon-idle", snapshot([]), .icon),
        ]

        for state in states {
            let windowSize = IslandLayout.windowSize(snapshot: state.snapshot, stage: state.stage)
            let transparent = IslandContentView(
                snapshot: state.snapshot,
                stage: state.stage,
                now: now
            )
            writePNG(
                transparent,
                size: windowSize,
                scale: 2,
                to: dir.appendingPathComponent("state-\(state.name).png")
            )
            writePNG(
                PreviewCanvas(snapshot: state.snapshot, stage: state.stage, now: now, canvasSize: canvasSize(for: windowSize)),
                size: canvasSize(for: windowSize),
                scale: 1,
                to: dir.appendingPathComponent("preview-\(state.name).png")
            )
        }

        print("已渲染 \(states.count) 组状态图到 \(dir.path)")
    }

    private static func canvasSize(for windowSize: CGSize) -> CGSize {
        CGSize(width: canvasSize.width, height: max(canvasSize.height, windowSize.height + 24))
    }

    private static func writePNG<V: View>(_ view: V, size: CGSize, scale: CGFloat, to url: URL) {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = scale
        renderer.isOpaque = false
        guard let cgImage = renderer.cgImage else {
            FileHandle.standardError.write(Data("渲染失败：\(url.lastPathComponent)\n".utf8))
            return
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        do {
            try data.write(to: url)
        } catch {
            FileHandle.standardError.write(Data("写入失败：\(url.lastPathComponent) \(error)\n".utf8))
        }
    }
}

/// 带模拟桌面背景的预览画布，用于检查胶囊在深色 / 浅色壁纸上的对比度。
struct PreviewCanvas: View {
    let snapshot: IslandSnapshot
    let stage: IslandStage
    let now: Date
    let canvasSize: CGSize

    var body: some View {
        let size = IslandLayout.windowSize(snapshot: snapshot, stage: stage)
        ZStack(alignment: .top) {
            DesktopBackdrop()
            IslandContentView(snapshot: snapshot, stage: stage, now: now)
                .frame(width: size.width, height: size.height)
                .padding(.top, IslandLayout.windowTopMargin)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .clipped()
    }
}

struct DesktopBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.09, blue: 0.15),
                    Color(red: 0.11, green: 0.13, blue: 0.23),
                    Color(red: 0.17, green: 0.11, blue: 0.17),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color(red: 0.93, green: 0.49, blue: 0.32).opacity(0.30), .clear],
                center: UnitPoint(x: 0.18, y: 0.85), startRadius: 0, endRadius: 420
            )
            RadialGradient(
                colors: [Color(red: 0.36, green: 0.46, blue: 0.96).opacity(0.32), .clear],
                center: UnitPoint(x: 0.82, y: 0.95), startRadius: 0, endRadius: 480
            )
        }
    }
}
