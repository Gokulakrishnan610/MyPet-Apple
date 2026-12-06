import AppKit
import SwiftUI

/// A glowing cursor that follows the agent. The headless tool process announces each target over
/// `DistributedNotificationCenter`, and this click-through overlay animates to it.
@MainActor
final class AgentCursor: ObservableObject {
    static let shared = AgentCursor()

    @Published var position = CGPoint(x: -200, y: -200)
    @Published var label = ""
    @Published var visible = false
    @Published var pulse = 0

    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    func start() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: .init("local.rova.cursor"), object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo
            let x = (info?["x"] as? Double) ?? 0, y = (info?["y"] as? Double) ?? 0
            let text = (info?["label"] as? String) ?? ""
            Task { @MainActor in self?.show(CGPoint(x: x, y: y), label: text) }
        }
    }

    func stop() {
        hideTask?.cancel()
        withAnimation(.easeOut(duration: 0.25)) { visible = false }
        panel?.orderOut(nil)
    }

    private func show(_ point: CGPoint, label text: String) {
        if panel == nil { makePanel() }
        let frame = NSScreen.screens.first?.frame ?? .zero
        panel?.setFrame(frame, display: false)
        panel?.orderFrontRegardless()
        label = text
        if !visible { position = point }
        visible = true
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) { position = point }
        pulse += 1
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.6)) { self?.visible = false }
            try? await Task.sleep(for: .seconds(0.7))
            if self?.visible == false { self?.panel?.orderOut(nil) }
        }
    }

    private func makePanel() {
        let frame = NSScreen.screens.first?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let new = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        new.isOpaque = false
        new.backgroundColor = .clear
        new.hasShadow = false
        new.ignoresMouseEvents = true
        new.level = .screenSaver
        new.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        new.contentView = NSHostingView(rootView: AgentCursorView(cursor: self))
        panel = new
    }
}

private struct AgentCursorView: View {
    @ObservedObject var cursor: AgentCursor
    @State private var ring = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ZStack {
                Circle()
                    .stroke(LinearGradient(colors: [.cyan, .purple], startPoint: .top, endPoint: .bottom), lineWidth: 2)
                    .frame(width: 46, height: 46)
                    .scaleEffect(ring ? 1.5 : 0.6).opacity(ring ? 0 : 0.9)
                Circle()
                    .fill(RadialGradient(colors: [.cyan.opacity(0.55), .clear], center: .center, startRadius: 0, endRadius: 30))
                    .frame(width: 60, height: 60)
                Image(systemName: "location.north.fill")
                    .font(.system(size: 23, weight: .bold))
                    .rotationEffect(.degrees(-28))
                    .foregroundStyle(LinearGradient(colors: [.white, Color(red: 0.6, green: 0.9, blue: 1)], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .cyan, radius: 9).shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                    .offset(x: 10, y: 12)
                if !cursor.label.isEmpty {
                    Text(cursor.label.prefix(32))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.35)))
                        .offset(x: 46, y: 36)
                }
            }
            .position(x: cursor.position.x, y: cursor.position.y)
            .opacity(cursor.visible ? 1 : 0)
        }
        .ignoresSafeArea()
        .onChange(of: cursor.pulse) { _ in
            ring = false
            withAnimation(.easeOut(duration: 0.7)) { ring = true }
        }
    }
}
