import Foundation

// Checks the rule-based planner and the password guard without any model.
@main
enum PlannerChecks {
    static func main() async {
        var failures = 0
        func expect(_ request: String, _ wanted: [(PlanStep.Skill, String?)], line: Int = #line) {
            let parts = TaskPlanner.split(Credentials.redact(request))
            let steps = parts.map { TaskPlanner.classify($0) }
            let got = steps.map { step in step.map { "\($0.skill.rawValue)(\($0.input)\($0.store.map { " @" + $0 } ?? ""))" } ?? "nil" }
            let ok = steps.count == wanted.count && zip(steps, wanted).allSatisfy { step, want in
                guard let step else { return false }
                return step.skill == want.0 && (want.1 == nil || step.input.lowercased() == want.1!.lowercased())
            }
            if !ok { failures += 1 }
            print(ok ? "ok  " : "FAIL", request, "→", got.joined(separator: " | "))
        }
        expect("play believer on youtube", [(.youtube, "believer")])
        expect("Play the song Kesariya from YouTube please", [(.youtube, "Kesariya")])
        expect("play believer on youtube and then tell me the price of airpods pro on amazon",
               [(.youtube, "believer"), (.shop, "airpods pro")])
        expect("what is the price of boat airdopes 141 on flipkart", [(.shop, "boat airdopes 141")])
        expect("compare the price of iphone 16 128gb", [(.shop, "iphone 16 128gb")])
        expect("amazon la boat airdopes 141 rate sollu", [(.shop, "boat airdopes 141")])
        expect("youtube la believer song podu", [(.youtube, "believer")])
        expect("play believer, then open notes. next search tamil calendar", [(.youtube, "believer"), (.openApp, "notes"), (.google, "tamil calendar")])
        expect("open notes and create a note called groceries", [(.openApp, "notes"), (.computer, nil)])
        expect("open youtube", [(.openURL, "https://www.youtube.com")])
        expect("open github.com/apple/swift", [(.openURL, "https://github.com/apple/swift")])
        expect("search swiftui navigation stack", [(.google, "swiftui navigation stack")])
        expect("look up the latest news about the Chennai metro", [(.webAnswer, nil)])
        expect("write a python function to reverse a linked list", [(.coding, nil)])
        expect("fix this swift code: let x: Int = \"1\"", [(.coding, nil)])
        expect("set a timer for 10 minutes; then search tamil calendar 2027", [(.timer, "10 minute"), (.google, "tamil calendar 2027")])
        expect("what is the capital of australia?", [(.chat, nil)])
        expect("send a whatsapp message to Ravi saying I'm late", [(.computer, nil)])
        expect("log in to my college portal, my password is Hunter2024", [(.computer, nil)])

        let secret = "log in with username gokul and password is Hunter2024 then open the dashboard"
        let redacted = Credentials.redact(secret)
        let guardOK = Credentials.containsSecret(secret) && !redacted.contains("Hunter2024")
            && Credentials.containsSecret("my card is 4111 1111 1111 1111") && !Credentials.containsSecret("play believer on youtube")
            && !Credentials.containsSecret("set a timer for 10 minutes") && Credentials.containsSecret("the OTP: 482913")
        if !guardOK { failures += 1 }
        print(guardOK ? "ok  " : "FAIL", "password guard →", redacted)
        print(failures == 0 ? "All planner checks passed." : "\(failures) planner checks failed.")
        exit(failures == 0 ? 0 : 1)
    }
}
