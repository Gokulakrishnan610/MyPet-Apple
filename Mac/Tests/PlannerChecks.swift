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
        // Spoken requests: a filler word first, and "in the chrome" at the end.
        expect("a open chrome and open youtube in the chrome.", [(.openApp, "chrome"), (.openURL, "https://www.youtube.com")])
        expect("um, play believer on youtube", [(.youtube, "believer")])
        expect("open github.com in safari", [(.openURL, "https://github.com")])
        expect("open chrome and play believer on youtube", [(.openApp, "chrome"), (.youtube, "believer")])
        expect("open notes and then open calculator", [(.openApp, "notes"), (.openApp, "calculator")])
        expect("open vs code", [(.openApp, "vs code")])
        expect("list the files in ~/Downloads/MyPet/scripts", [(.computer, nil)])
        expect("show me the files on my desktop", [(.computer, nil)])
        let searched = TaskPlanner.withContext([PlanStep(skill: .openURL, input: "https://youtube.com"), PlanStep(skill: .google, input: "lofi music")])
        let siteOK = searched.count == 1 && searched[0].input == "https://www.youtube.com/results?search_query=lofi%20music"
        if !siteOK { failures += 1 }
        print(siteOK ? "ok  " : "FAIL", "search after opening YouTube →", searched.map(\.input))
        // Spoken app names find the installed app.
        for (spoken, app) in [("chrome", "Google Chrome"), ("openChrome", "Google Chrome"), ("Chrome", "Google Chrome"), ("notes", "Notes"),
                              ("the calculator app", "Calculator"), ("system settings", "System Settings"), ("finder", "Finder")] {
            let found = AppFinder.find(spoken)?.deletingPathExtension().lastPathComponent
            let ok = found == app
            if !ok { failures += 1 }
            print(ok ? "ok  " : "FAIL", "app “\(spoken)” →", found ?? "nil")
        }
        for (step, want) in [(PlanStep(skill: .computer, input: "openYoutube"), "openURL(https://www.youtube.com)"),
                             (PlanStep(skill: .openApp, input: "openChrome"), "openApp(Chrome)"),
                             (PlanStep(skill: .openApp, input: "youtube"), "openURL(https://www.youtube.com)"),
                             (PlanStep(skill: .computer, input: "rename the files in Downloads"), "computer(rename the files in Downloads)")] {
            let got = TaskPlanner.refine(step)
            let text = "\(got.skill.rawValue)(\(got.input))"
            if text != want { failures += 1 }
            print(text == want ? "ok  " : "FAIL", "model step \(step.input) →", text)
        }
        let missing = AppFinder.find("definitely not an app") == nil
        if !missing { failures += 1 }
        print(missing ? "ok  " : "FAIL", "unknown app names are refused")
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

        expect("remember that my favourite editor is VS Code", [(.remember, "my favourite editor is VS Code")])
        expect("remind me to drink water in 20 minutes", [(.reminder, "drink water")])
        expect("remind me at 6:30 pm to call amma", [(.reminder, "call amma")])
        expect("every day at 8am, tell me the weather in Chennai", [(.schedule, "tell me the weather in Chennai")])
        expect("check the price of airpods pro on amazon every 6 hours", [(.schedule, "check the price of airpods pro on amazon")])
        expect("set volume to 40", [(.system, "volume 40")])
        expect("mute", [(.system, "mute")])
        expect("turn on dark mode", [(.system, "dark")])
        expect("what's my battery?", [(.system, "battery")])
        expect("lock the screen", [(.system, "lock")])
        expect("what time is it and what's today's date?", [(.system, "now")])
        expect("what is the time in London?", [(.chat, nil)])

        expect("morning briefing", [(.briefing, nil)])
        expect("good morning", [(.briefing, nil)])
        expect("what's on my calendar today?", [(.calendar, "today")])
        expect("do i have meetings tomorrow?", [(.calendar, "tomorrow")])
        expect("add a meeting called design review tomorrow at 3pm", [(.calendarAdd, "design review")])
        expect("tell me when the price of iphone 16 drops below 60000", [(.watch, nil)])
        expect("tell me when example.com changes", [(.watch, nil)])
        expect("open youtube.com", [(.openURL, nil)])
        expect("weekly summary", [(.weekly, nil)])
        expect("clean up my downloads", [(.cleanup, nil)])
        expect("undo the clean-up", [(.undoCleanup, nil)])
        expect("translate this to tamil", [(.clipboard, "translate to tamil")])
        expect("fix this code", [(.clipboard, "fix")])
        expect("summarise what i copied", [(.clipboard, "summarise")])
        expect("what's on my screen?", [(.screen, nil)])
        expect("explain this error", [(.screen, nil)])
        expect("summarise ~/Documents/report.pdf", [(.document, nil)])
        expect("save that as a skill called price-check", [(.saveSkill, "price-check")])
        expect("resume", [(.resume, nil)])

        let watch = Watchers.parse("tell me when airpods pro on flipkart drops below 20k")
        let watchOK = watch?.0.product?.lowercased() == "airpods pro" && watch?.0.store == "flipkart.com" && watch?.0.below == 20_000
        if !watchOK { failures += 1 }
        print(watchOK ? "ok  " : "FAIL", "price watch →", watch.map { "\($0.0.product ?? "") @\($0.0.store ?? "") < \($0.0.below ?? 0) \($0.1)" } ?? "nil")
        let weekday = Schedules.parse("on friday at 10:30", now: Date(timeIntervalSince1970: 1_800_000_000))
        let weekdayOK = weekday.map { Calendar.current.component(.weekday, from: $0.0) == 6 && Calendar.current.component(.minute, from: $0.0) == 30 } ?? false
        if !weekdayOK { failures += 1 }
        print(weekdayOK ? "ok  " : "FAIL", "weekday times →", weekday.map { "\($0.0)" } ?? "nil")
        let sorted = FolderCleanup.category(URL(fileURLWithPath: "/x/a.PDF")) == "Documents" && FolderCleanup.category(URL(fileURLWithPath: "/x/b.dmg")) == "Installers"
        if !sorted { failures += 1 }
        print(sorted ? "ok  " : "FAIL", "clean-up categories")

        func when(_ text: String, repeats: Bool, line: Int = #line) {
            let base = Date(timeIntervalSince1970: 1_800_000_000)
            let parsed = Schedules.parse(text, now: base)
            let ok = parsed != nil && parsed!.0 > base && (parsed!.1 != nil) == repeats
            if !ok { failures += 1 }
            print(ok ? "ok  " : "FAIL", "when “\(text)” →", parsed.map { "\($0.0) every \($0.1 ?? 0)" } ?? "nil")
        }
        when("in 10 minutes", repeats: false)
        when("at 18:30", repeats: false)
        when("6pm", repeats: false)
        when("tomorrow at 9am", repeats: false)
        when("every 2 hours", repeats: true)
        when("every day at 8:00", repeats: true)
        when("daily 7am", repeats: true)
        let badWhen = Schedules.parse("whenever", now: .now) == nil && Schedules.parse("every 10 seconds", now: .now) == nil
        if !badWhen { failures += 1 }
        print(badWhen ? "ok  " : "FAIL", "unclear or too-frequent times are refused")

        let skill = UserSkills.parse("---\nname: standup\ndescription: Write my daily standup from git log\n---\n1. Run git log\n2. Summarise", fallbackName: "x")
        let skillOK = skill.name == "standup" && skill.description.hasPrefix("Write my daily") && skill.body.hasPrefix("1. Run")
        if !skillOK { failures += 1 }
        print(skillOK ? "ok  " : "FAIL", "SKILL.md front matter →", skill.name, "|", skill.description)

        let path = (try? RovaTools.filePath("~/.ssh/id_ed25519")) == nil && (try? RovaTools.filePath("~/Documents/notes.txt")) != nil
        if !path { failures += 1 }
        print(path ? "ok  " : "FAIL", "file tools refuse key and password stores")

        let memoryOK = (try? LongMemory.remember("my password is Hunter2024")) == nil
        if !memoryOK { failures += 1 }
        print(memoryOK ? "ok  " : "FAIL", "memory refuses passwords")

        let refusal = TaskRunner.isRefusal("I'm sorry, but I can't help with that request.")
            && TaskRunner.isRefusal("I can’t assist with creating that.")
            && TaskRunner.isRefusal("I understand that you have requested a rap diss track. However, I must inform you that I am not programmed to do that.")
            && !TaskRunner.isRefusal("Here is a Python function that reverses a list.")
            && !TaskRunner.isRefusal(String(repeating: "I can't stress this enough: test your code. ", count: 30))
        if !refusal { failures += 1 }
        print(refusal ? "ok  " : "FAIL", "declined replies are detected, normal answers are not")

        let parallel = PlanStep(skill: .webAnswer, input: "x").isIndependent && PlanStep(skill: .shop, input: "x").isIndependent
            && !PlanStep(skill: .computer, input: "x").isIndependent && !PlanStep(skill: .chat, input: "x").isIndependent
        if !parallel { failures += 1 }
        print(parallel ? "ok  " : "FAIL", "only lookups run in parallel")

        let scratch = FileManager.default.temporaryDirectory.appending(path: "rova-undo-\(UUID().uuidString).txt")
        try? "before".write(to: scratch, atomically: true, encoding: .utf8)
        FileSnapshots.take(scratch)
        try? "after".write(to: scratch, atomically: true, encoding: .utf8)
        let restored = (try? FileSnapshots.undo()) != nil && (try? String(contentsOf: scratch, encoding: .utf8)) == "before"
        try? FileManager.default.removeItem(at: scratch)
        if !restored { failures += 1 }
        print(restored ? "ok  " : "FAIL", "undo restores a file Rova changed")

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
