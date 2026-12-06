import SwiftUI

struct DesktopPet: View {
    @ObservedObject var assistant: Assistant
    @ObservedObject var automation: AutomationRunner
    let openChat: () -> Void
    let dictate: () -> Void
    let openAutomation: () -> Void
    let hide: () -> Void
    let move: (Bool) -> Void
    @State private var walking = false
    @State private var hovering = false
    @State private var reactionStarted: Date?
    @State private var clock = Date()
    private var isWorried: Bool { assistant.worried.map { clock.timeIntervalSince($0) < 8 } ?? false }
    private var isSleeping: Bool {
        !assistant.busy && !assistant.listening && !assistant.transcribing && !automation.running
            && clock.timeIntervalSince(assistant.lastActive) > 300
    }

    var body: some View {
        VStack(spacing: 2) {
            Pet(style: assistant.petStyle, walking: walking,
                active: assistant.busy || assistant.listening || assistant.transcribing || automation.running,
                hovering: hovering, reactionStarted: reactionStarted,
                voiceWorkStarted: assistant.petVoiceWorkStarted, voiceWorkInProgress: assistant.busy,
                worried: isWorried, sleeping: isSleeping)
                .frame(width: 106, height: 106)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                    .onChanged { _ in walking = true; move(false) }
                    .onEnded { _ in walking = false; move(true) })
                .onTapGesture(perform: greet)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(assistant.petStyle.rawValue), NOVA desktop pet")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, greet)
            HStack(spacing: 9) {
                Button(action: openChat) { Image(systemName: "square.and.pencil") }
                    .help("Open chat").accessibilityLabel("Open chat")
                Button(action: dictate) { Image(systemName: assistant.listening ? "mic.fill" : "waveform") }
                    .help("Dictate").accessibilityLabel("Dictate")
                Menu {
                    Button("Automation Studio", action: openAutomation)
                    if automation.running { Button("Stop Automation", action: automation.stop) }
                    Divider()
                    Picker("Companion", selection: $assistant.petStyle) {
                        ForEach(PetStyle.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Button("Hide Pet", action: hide)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Pet actions")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color(red: 0.13, green: 0.14, blue: 0.20), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.16)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: assistant.celebrated) { reactionStarted = $0 }
        .onChange(of: assistant.worried) { _ in clock = .now }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                clock = .now
            }
        }
        .task(id: reactionStarted) {
            guard reactionStarted != nil else { return }
            do { try await Task.sleep(for: .milliseconds(760)) } catch { return }
            reactionStarted = nil
        }
    }

    private func greet() {
        reactionStarted = .now
        openChat()
    }
}
