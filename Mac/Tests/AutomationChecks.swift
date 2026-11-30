import Foundation

@main
@MainActor
enum AutomationChecks {
    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nova-tests-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }

        let file = folder.appendingPathComponent("model.json")
        try Data(#"{"primary":"fixture"}"#.utf8).write(to: file)
        let runner = AutomationRunner()

        try await expect(.init(AutomationPlan.example, file: file, app: nil), on: runner, status: "Passed")
        try await expect(.init(#"[{"action":"containsText","value":"absent"}]"#, file: file, app: nil),
                         on: runner, status: "Failed")
        try await expect(.init(AutomationPlan.example, file: file, app: nil), on: runner, status: "Passed")

        let swift = folder.appendingPathComponent("Test.swift")
        try Data("let example = 42\n".utf8).write(to: swift)
        let syntax = try AutomationPlan(#"[{"action":"checkSwift"}]"#, file: swift, app: nil)
        try await expect(syntax, on: runner, status: "Passed")
        try Data("let = {\n".utf8).write(to: swift)
        try await expect(syntax, on: runner, status: "Failed")

        let link = folder.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        try await expect(.init(AutomationPlan.example, file: link, app: nil), on: runner, status: "Failed")

        for source in [
            #"[{"action":"shell","value":"pwd"}]"#,
            #"[{"action":"checkJSON","path":"/tmp/other"}]"#,
            #"[{"action":"pressButton","value":"OK"}]"#
        ] {
            guard (try? AutomationPlan(source, file: file, app: nil)) == nil else {
                throw NovaError("Unsafe workflow was accepted.")
            }
        }

        runner.start(try .init(AutomationPlan.example, file: file, app: nil))
        runner.stop()
        try await wait(for: runner)
        guard runner.status == "Stopped" else { throw NovaError("Cancellation failed.") }
        guard case .google(let query) = QuickAction.parse("Hi NOVA, search in Google C++ & Swift"),
              let url = QuickAction.googleURL(query),
              url.absoluteString.contains("C%2B%2B"),
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "C++ & Swift",
              case .coding(.claude, let prompt) = QuickAction.parse("Use Claude Code to run the tests"),
              prompt == "run the tests",
              CodingCLI.quote("don't $expand") == "'don'\"'\"'t $expand'" else {
            throw NovaError("Quick-action routing or shell argument encoding failed.")
        }
        guard case .recentGmail(10) = QuickAction.parse("In the Google, you open mail, click the mail and show me the 10 recent mail."),
              case .recentGmail(3) = QuickAction.parse("Show my last 3 emails."),
              case .help = QuickAction.parse("Hey no, what are the abilities you have?"),
              QuickAction.parse("Show my recent WhatsApp messages.") == nil else {
            throw NovaError("Gmail or help request routing failed.")
        }
        guard case .openWebsite(.gmail) = QuickAction.parse("Open Gmail."),
              case .openWebsite(.hostinger) = QuickAction.parse("Hey Nova, open Hostinger dashboard."),
              case .openWebsite(.analytics) = QuickAction.parse("Open Google Analytics."),
              case .readChromePage = QuickAction.parse("Read the current Chrome tab."),
              QuickAction.parse("Open Google Analytics and show my last seven days of traffic.") == nil else {
            throw NovaError("Chrome site or page command routing failed.")
        }
        guard case .youtube(let song) = QuickAction.parse("play fa fa funk sir song from youtube"),
              QuickAction.youtubeURL(song).flatMap(QuickAction.youtubeVideoID) == "slL2-2sNW_E",
              case .youtube(let other) = QuickAction.parse("Hey Nova, play C++ & music on YouTube."),
              let search = QuickAction.youtubeURL(other),
              search.host == "www.youtube.com", search.path == "/results",
              URLComponents(url: search, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "C++ & music",
              QuickAction.parse("Play football on the TV") == nil else {
            throw NovaError("YouTube playback request routing failed.")
        }
        for input in ["Search hosting", "Open Chrome and search for hosting", "Hi Nova, open Google Chrome. Search hosting"] {
            guard case .google(let query) = QuickAction.parse(input), query == "hosting" else {
                throw NovaError("Chrome search routing failed for \(input).")
            }
        }
        guard case .google(let hostinger) = QuickAction.parse("Open the Chrome and search Hostinger."),
              QuickAction.googleURL(hostinger)?.absoluteString == "https://www.google.com/search?q=Hostinger",
              QuickAction.googleURL("Node.js.")?.absoluteString == "https://www.google.com/search?q=Node.js",
              case .cursor(.calculator, "7", press: false) = QuickAction.parse("Move cursor to button 7 in Calculator."),
              case .cursor(.calculator, "7", press: true) = QuickAction.parse("Click button 7 in Calculator."),
              case .timer(300) = QuickAction.parse("Set a timer for 5 minutes."),
              case .mail(let email) = QuickAction.parse("Send email to person@example.com subject Check body A & B"),
              email.recipient == "person@example.com", email.subject == "Check",
              URLComponents(url: email.url!, resolvingAgainstBaseURL: false)?.queryItems?.last?.value == "A & B",
              case .openChrome = QuickAction.parse("Open the Chrome."),
              case .openChrome = QuickAction.parse("Open Chrome."),
              case .openChrome = QuickAction.parse("Hey Nova, open Google Chrome!"),
              QuickAction.parse("How do I open Chrome?") == nil,
              QuickAction.parse("Open Chrome settings") == nil else {
            throw NovaError("Chrome command routing failed.")
        }
        guard WakePhrase.request(in: "Hey, Nova!") == "",
              WakePhrase.request(in: "Hey, Nova. Hey, Nova.") == "",
              WakePhrase.request(in: "Hey, Nova. Hey, Nova. Open the Chrome and search Hostinger.") ==
                "Open the Chrome and search Hostinger.",
              WakePhrase.request(in: "Nova, open chat") == "open chat",
              WakePhrase.request(in: "ஹே, நோவா. வணக்கம்") == "வணக்கம்",
              WakePhrase.request(in: "I asked Nova yesterday") == nil,
              WakePhrase.request(in: "Novation") == nil else {
            throw NovaError("Wake-word matching failed.")
        }
        let audio = SpeechBuffer(rate: 1_000)
        let speech = Array(repeating: Float(0.25), count: 350)
        let pause = Array(repeating: Float(0), count: 800)
        let silence = Array(repeating: Float(0), count: 2_000)
        speech.withUnsafeBufferPointer { audio.append($0) }
        pause.withUnsafeBufferPointer { audio.append($0) }
        guard audio.take() == nil, audio.hasSpeech else {
            throw NovaError("A short pause split the spoken request.")
        }
        speech.withUnsafeBufferPointer { audio.append($0) }
        silence.withUnsafeBufferPointer { audio.append($0) }
        guard audio.take()?.count == 3_500 else { throw NovaError("Speech after the pause was clipped.") }

        // Simulate a new phrase arriving while the first clip is being decoded.
        speech.withUnsafeBufferPointer { audio.append($0) }
        silence.withUnsafeBufferPointer { audio.append($0) }
        guard audio.take()?.count == 2_350, !audio.hasSpeech,
              WakePhrase.endsSession("Stop listening."), !WakePhrase.endsSession("close Chrome") else {
            throw NovaError("Hands-free follow-up or close-command handling failed.")
        }
        let payload = "--dangerously-skip-permissions ' ; $(printf injected)"
        let launcher = folder.appendingPathComponent("launcher.sh")
        let stub = folder.appendingPathComponent("fake CLI")
        try Data("#!/bin/bash\nprintf '%s' \"${@: -1}\"\n".utf8).write(to: stub)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        for cli in CodingCLI.allCases {
            try Data(cli.command(executable: stub.path, directory: folder.path, prompt: payload).utf8).write(to: launcher)
            let invocation = Process()
            invocation.executableURL = URL(fileURLWithPath: "/bin/bash")
            invocation.arguments = [launcher.path]
            let output = Pipe()
            invocation.standardOutput = output
            try invocation.run()
            invocation.waitUntilExit()
            guard invocation.terminationStatus == 0,
                  String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) == payload else {
                throw NovaError("The coding prompt did not survive as a single literal shell argument.")
            }
        }
        print("Passed JSON checks, Swift syntax checks, replay, cancellation, and unsafe-plan rejection, and literal CLI argument handling.")
    }

    private static func expect(_ plan: AutomationPlan, on runner: AutomationRunner, status: String) async throws {
        runner.start(plan)
        try await wait(for: runner)
        guard runner.status == status else {
            throw NovaError("Expected \(status), got \(runner.status): \(runner.events)")
        }
    }

    private static func wait(for runner: AutomationRunner) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while runner.running {
            guard ContinuousClock.now < deadline else { throw NovaError("Automation test timed out.") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
