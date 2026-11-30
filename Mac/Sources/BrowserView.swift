import SwiftUI

@MainActor
final class QuickActions: ObservableObject {
    enum Tab: Hashable { case workflows, browser, coding, terminal }
    @Published var tab: Tab = .workflows
    @Published var url = ""
    @Published var expected = ""
    @Published var browserDraftID = UUID()
    @Published var cli: CodingCLI = .codex
    @Published var codingPrompt = ""
    @Published var workflowReview: AutomationPlan?
    let browser = BrowserSession()
}

struct BrowserView: View {
    @ObservedObject var actions: QuickActions
    @ObservedObject var session: BrowserSession
    @State private var field = ""
    @State private var value = ""
    @State private var button = ""
    @State private var pointer = false
    @State private var review: BrowserPlan?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("http://localhost:3000 or https://…", text: $actions.url)
                    .accessibilityLabel("Website URL")
                Button("Load Demo") {
                    actions.url = ""
                    field = "#project"
                    value = "NOVA"
                    button = "#preview"
                    actions.expected = "Preview ready for NOVA"
                    error = nil
                }
                .disabled(session.running)
            }
            HStack {
                TextField("Field CSS selector (optional)", text: $field)
                TextField("Text to enter", text: $value)
            }
            HStack {
                TextField("Click CSS selector (optional)", text: $button)
                TextField("Expected visible text (optional)", text: $actions.expected)
            }
            HStack {
                Toggle("Move Mac pointer", isOn: $pointer)
                Spacer()
                if session.running {
                    Button("Stop Browser Check", action: session.stop)
                } else {
                    Button("Review Browser Check", action: prepare).buttonStyle(.borderedProminent)
                }
            }
            Text(error ?? session.result).font(.callout).textSelection(.enabled)
            BrowserSurface(session: session).frame(minHeight: 220)
        }
        .padding(14)
        .sheet(item: $review) { plan in
            VStack(alignment: .leading, spacing: 10) {
                Label("Review browser check", systemImage: "checkmark.shield").font(.title2.bold())
                Text(plan.url?.absoluteString ?? "Built-in offline demo").textSelection(.enabled)
                if !plan.field.isEmpty { Text("Fill \(plan.field) with “\(plan.value)”") }
                if !plan.button.isEmpty { Text("Click \(plan.button)") }
                if !plan.expected.isEmpty { Text("Expect “\(plan.expected)”") }
                if plan.movePointer { Text("Move the Mac pointer to each selected control.") }
                Text("This uses a separate browser session. A click can submit a form or change the site’s data.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { review = nil }.keyboardShortcut(.cancelAction)
                    Button("Start Browser Check") {
                        review = nil
                        session.start(plan)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(22).frame(width: 480)
        }
        .onChange(of: actions.url) { _ in error = nil }
        .onChange(of: actions.browserDraftID) { _ in
            field = ""
            value = ""
            button = ""
            pointer = false
        }
    }

    private func prepare() {
        let address = actions.url.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = BrowserPlan.webURL(address)
        guard address.isEmpty || url != nil else {
            error = "Enter a full HTTP or HTTPS URL, including the scheme."
            return
        }
        let selector = field.trimmingCharacters(in: .whitespacesAndNewlines)
        let click = button.trimmingCharacters(in: .whitespacesAndNewlines)
        guard address.utf8.count <= 2_048, selector.utf8.count <= 300, click.utf8.count <= 300,
              value.utf8.count <= 2_000, actions.expected.utf8.count <= 500 else {
            error = "Shorten the URL, selector, input, or expected text."
            return
        }
        error = nil
        review = BrowserPlan(url: url, field: selector, value: value, button: click,
                             expected: actions.expected, movePointer: pointer)
    }
}
