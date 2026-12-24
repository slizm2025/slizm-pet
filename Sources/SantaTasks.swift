import AppKit
import SwiftUI

private func attentionColor(_ scheme: ColorScheme) -> Color {
    scheme == .dark
        ? Color(red: 1.0, green: 203.0 / 255.0, blue: 121.0 / 255.0)
        : Color(red: 156.0 / 255.0, green: 81.0 / 255.0, blue: 5.0 / 255.0)
}

@MainActor
final class SantaTaskPanel: NSObject, NSWindowDelegate, ObservableObject {
    @Published private(set) var tasks: [SessionActivity] = []
    private(set) var window: NSPanel?

    func update(_ tasks: [SessionActivity]) {
        if self.tasks != tasks { self.tasks = tasks }
    }

    func show(near anchor: NSRect, screen: NSScreen?, tasks: [SessionActivity]) {
        update(tasks)
        if let window { window.orderFrontRegardless(); return }
        guard let frame = (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        let size = NSSize(width: 360, height: 304)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.titled, .closable, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.title = "任务面板"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: TaskList(model: self))
        panel.contentMinSize = NSSize(width: 340, height: 168)
        panel.contentMaxSize = NSSize(width: 560, height: 720)
        panel.setContentSize(size)
        let x = anchor.maxX + size.width + 12 < frame.maxX ? anchor.maxX + 10 : anchor.minX - size.width - 10
        panel.setFrameOrigin(NSPoint(x: min(frame.maxX-size.width, max(frame.minX, x)),
                                    y: min(frame.maxY-panel.frame.height, max(frame.minY, anchor.maxY-panel.frame.height))))
        window = panel
        panel.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) { window = nil }
}

private struct TaskList: View {
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var model: SantaTaskPanel
    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }.background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        let waiting = model.tasks.filter { $0.line.attention }.count
        return HStack(spacing: 7) {
            Image(systemName: "square.stack.3d.up").foregroundStyle(.secondary)
            Text("\(model.tasks.count) 个会话").fontWeight(.semibold)
            Spacer()
            if waiting > 0 {
                Label("\(waiting) 个待处理", systemImage: "bell.badge.fill").foregroundStyle(attentionColor(scheme))
            } else if !model.tasks.isEmpty {
                Text("无需操作").foregroundStyle(.secondary)
            }
        }.font(.system(size: 12)).padding(.horizontal, 16).frame(height: 38)
    }

    @ViewBuilder private var content: some View {
        if model.tasks.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "cup.and.saucer").font(.system(size: 26))
                Text("当前没有活动会话")
            }.foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.tasks, id: \.key) { task in
                        TaskRow(task: task)
                        Divider().padding(.leading, 56)
                    }
                }
            }
        }
    }
}

private struct TaskRow: View {
    let task: SessionActivity
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    var body: some View {
        let agent = task.key.agent
        let line = task.line
        let tint = Color(nsColor: line.statusColor(dark: scheme == .dark))
        let project = task.project ?? (task.key.id.isEmpty ? "默认会话" : "会话 \(String(task.key.id.suffix(6)))")
        let available = agent.runningApp != nil
        let hint = agent.isCLI ? "请在原终端查看" : !available ? "\(agent.rawValue) 未运行" : task.key.deepLink == nil ? "切换到 \(agent.rawValue)" : "打开 Codex 会话"
        Button { task.key.focus() } label: {
            HStack(spacing: 10) {
                Image(nsImage: AgentArtwork.icon(agent)).resizable().interpolation(.high).frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Text(project).font(.system(size: 13, weight: .semibold)).truncationMode(.middle)
                        if task.project != nil && !task.key.id.isEmpty {
                            Text(String(task.key.id.suffix(6))).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).fixedSize()
                        }
                    }
                    HStack(spacing: 5) {
                        Text(agent.rawValue).foregroundStyle(.secondary).fixedSize()
                        Image(systemName: line.activity.symbol).font(.system(size: 10, weight: .medium)).foregroundStyle(tint)
                        Text(line.activity.title).foregroundStyle(tint)
                    }.font(.system(size: 12))
                }.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 5) {
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        Text(task.elapsed(tick.date.timeIntervalSince1970)).monospacedDigit()
                    }.font(.system(size: 12, weight: .medium))
                    Text(task.fromLog ? "本地日志" : "Hook").font(.system(size: 10)).foregroundStyle(.secondary)
                }.fixedSize()
                Image(systemName: available ? "arrow.up.right" : "minus").font(.system(size: 11)).foregroundStyle(.secondary)
            }.lineLimit(1).padding(.horizontal, 14).frame(height: 65)
                .background(tint.opacity(hovered && available ? 0.13 : line.attention ? 0.063 : 0))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(!available).onHover { hovered = $0 }.help(hint)
    }
}
