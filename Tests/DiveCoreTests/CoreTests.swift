// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).

import Foundation
import Testing
@testable import DiveCore

@Suite struct ScriptTests {
    @Test func parsesEveryVerb() throws {
        #expect(try Script.parse("click 12") == .click(.element(12)))
        #expect(try Script.parse("click 640 300") == .click(.point(640, 300)))
        #expect(try Script.parse("click 640,300") == .click(.point(640, 300)))
        #expect(try Script.parse("double 3") == .doubleClick(.element(3)))
        #expect(try Script.parse("right 10 20") == .rightClick(.point(10, 20)))
        #expect(try Script.parse("type \"hello \\\"you\\\"\"") == .type(nil, "hello \"you\""))
        #expect(try Script.parse("type 7 \"line1\\nline2\"") == .type(.element(7), "line1\nline2"))
        #expect(try Script.parse("type 100 200 \"x\"") == .type(.point(100, 200), "x"))
        #expect(try Script.parse("key cmd+shift+t") == .key("cmd+shift+t"))
        #expect(try Script.parse("key Enter") == .key("enter"))
        #expect(try Script.parse("scroll down 5") == .scroll(.down, 5, nil))
        #expect(try Script.parse("scroll up") == .scroll(.up, 3, nil))
        #expect(try Script.parse("scroll down 4 at 9") == .scroll(.down, 4, .element(9)))
        #expect(try Script.parse("scroll down at 300 400") == .scroll(.down, 3, .point(300, 400)))
        #expect(try Script.parse("drag 1 to 300 400") == .drag(.element(1), .point(300, 400)))
        #expect(try Script.parse("app \"Visual Studio Code\"") == .openApp("Visual Studio Code"))
        #expect(try Script.parse("open Safari") == .openApp("Safari"))
        #expect(try Script.parse("url github.com") == .openURL("https://github.com"))
        #expect(try Script.parse("url https://x.com/a?b=c") == .openURL("https://x.com/a?b=c"))
        #expect(try Script.parse("wait 0.5") == .wait(0.5))
        #expect(try Script.parse("say \"It's $49.\"") == .say("It's $49."))
        #expect(try Script.parse("ask \"Send it?\"") == .ask("Send it?"))
        #expect(try Script.parse("done") == .done(""))
        #expect(try Script.parse("done \"Opened it\"") == .done("Opened it"))
    }

    @Test func toleratesModelNoise() throws {
        #expect(try Script.parse("```") == nil)
        #expect(try Script.parse("") == nil)
        #expect(try Script.parse("# comment") == nil)
        #expect(try Script.parse("- click 4") == .click(.element(4)))
        #expect(try Script.parse("2. key enter") == .key("enter"))
        #expect(try Script.parse("click [12]") == .click(.element(12)))
        #expect(throws: ScriptError.self) { try Script.parse("fly away") }
        #expect(throws: ScriptError.self) { try Script.parse("click") }
    }

    @Test func roundTripsLines() throws {
        let actions: [Action] = [.click(.element(3)), .type(.element(2), "a \"b\""), .scroll(.down, 4, nil), .openURL("https://a.b"), .done("ok")]
        for a in actions { #expect(try Script.parse(a.line) == a) }
    }

    @Test func splitsStreamIntoLines() {
        var s = LineSplitter()
        #expect(s.feed("click 1\nty") == ["click 1"])
        #expect(s.feed("pe \"hi\"\nkey en") == ["type \"hi\""])
        #expect(s.feed("ter") == [])
        #expect(s.finish() == "key enter")
    }
}

@Suite struct InstantTests {
    let m = InstantMatcher(appNames: ["Safari", "Notes", "Google Chrome", "Visual Studio Code", "System Settings", "Calculator"])

    @Test func scrolling() {
        #expect(m.match("Scroll down.")?.actions == [.scroll(.down, 5, nil)])
        #expect(m.match("scroll up a little")?.actions == [.scroll(.up, 2, nil)])
        #expect(m.match("please scroll down a lot")?.actions == [.scroll(.down, 12, nil)])
        #expect(m.match("keep scrolling")?.actions == [.scroll(.down, 5, nil)])
    }

    @Test func keys() {
        #expect(m.match("New tab")?.actions == [.key("cmd+t")])
        #expect(m.match("go back")?.actions == [.key("cmd+[")])
        #expect(m.match("Refresh the page.")?.actions == [.key("cmd+r")])
        #expect(m.match("press enter")?.actions == [.key("enter")])
        #expect(m.match("press command shift t")?.actions == [.key("cmd+shift+t")])
    }

    @Test func apps() {
        #expect(m.match("Open Safari")?.actions == [.openApp("Safari")])
        #expect(m.match("launch notes app")?.actions == [.openApp("Notes")])
        #expect(m.match("open chrome")?.actions == [.openApp("Google Chrome")])
        #expect(m.match("open vs code")?.actions == [.openApp("Visual Studio Code")])
        #expect(m.match("open settings")?.actions == [.openApp("System Settings")])
        #expect(m.match("open notes and write a poem") == nil)
    }

    @Test func sites() {
        #expect(m.match("open youtube")?.actions == [.openURL("https://www.youtube.com")])
        #expect(m.match("go to github.com")?.actions == [.openURL("https://github.com")])
        #expect(m.match("visit example dot org")?.actions == [.openURL("https://example.org")])
    }

    @Test func searches() {
        #expect(m.match("search youtube for lofi beats")?.actions == [.openURL("https://www.youtube.com/results?search_query=lofi%20beats")])
        #expect(m.match("search the web for train times")?.actions == [.openURL("https://www.google.com/search?q=train%20times")])
        #expect(m.match("google best pizza")?.actions == [.openURL("https://www.google.com/search?q=best%20pizza")])
    }

    @Test func typing() {
        #expect(m.match("type Hello World.")?.actions == [.type(nil, "Hello World")])
    }

    @Test func leavesHardRequestsToThePlanner() {
        #expect(m.match("reply to Prakash saying I'm in") == nil)
        #expect(m.match("click the blue button") == nil)
        #expect(m.match("what does this page say") == nil)
    }
}

@Suite struct SafetyTests {
    func obs(_ elements: [UIElement], bundle: String = "com.google.Chrome") -> Observation {
        Observation(appName: "X", bundleID: bundle, windowTitle: "", elements: elements,
                    map: ScreenMap(originX: 0, originY: 0, pointWidth: 1000, pointHeight: 800, imageWidth: 1000, imageHeight: 800), jpeg: nil)
    }

    @Test func confirmsConsequentialClicks() {
        let o = obs([UIElement(id: 1, role: "button", label: "Send", frame: Rect(x: 0, y: 0, w: 50, h: 20)),
                     UIElement(id: 2, role: "button", label: "Sender details", frame: Rect(x: 100, y: 0, w: 50, h: 20)),
                     UIElement(id: 3, role: "button", label: "Delete forever", frame: Rect(x: 200, y: 0, w: 50, h: 20))])
        let g = SafetyGate()
        #expect(g.judge(.click(.element(1)), in: o) != .safe)
        #expect(g.judge(.click(.element(2)), in: o) == .safe)
        #expect(g.judge(.click(.point(225, 10)), in: o) != .safe)
        #expect(g.judge(.scroll(.down, 3, nil), in: o) == .safe)
    }

    @Test func blocksPasswordTypingFromModel() {
        let o = obs([UIElement(id: 1, role: "field", label: "Password", frame: Rect(x: 0, y: 0, w: 50, h: 20), secure: true)])
        #expect(SafetyGate().judge(.type(.element(1), "hunter2"), in: o) == .block("The planner tried to type into a password field."))
    }

    @Test func terminalAndSecrets() {
        let t = obs([], bundle: "com.apple.Terminal")
        let g = SafetyGate()
        #expect(g.judge(.type(nil, "rm -rf ~/Documents"), in: t) != .safe)
        #expect(g.judge(.key("enter"), in: t) != .safe)
        #expect(g.judge(.type(nil, "4111 1111 1111 1111"), in: obs([])) != .safe)
        #expect(g.judge(.type(nil, "hello there"), in: obs([])) == .safe)
        #expect(g.judge(.key("cmd+q"), in: obs([])) != .safe)
    }

    @Test func policies() {
        let o = obs([])
        #expect(SafetyGate(policy: .every).judge(.key("cmd+t"), in: o) != .safe)
        #expect(SafetyGate(policy: .every).judge(.key("cmd+t"), in: o, fromModel: false) == .safe)
        let never = SafetyGate(policy: .never)
        #expect(never.needsConfirmation(never.judge(.key("cmd+q"), in: o)) == false)
    }
}

@Suite struct ObservationTests {
    @Test func mapsCoordinates() {
        let map = ScreenMap(originX: 0, originY: 0, pointWidth: 1512, pointHeight: 982, imageWidth: 1280, imageHeight: 831)
        let (ix, iy) = map.toImage(756, 491)
        #expect(abs(ix - 640) < 1 && abs(iy - 415.5) < 1)
        let (gx, gy) = map.toScreen(640, 415.5)
        #expect(abs(gx - 756) < 0.5 && abs(gy - 491) < 0.5)
        let (cx, _) = map.toScreen(5000, 0)
        #expect(cx < 1512)
    }

    @Test func secondDisplayOffset() {
        let map = ScreenMap(originX: 1512, originY: -200, pointWidth: 1920, pointHeight: 1080, imageWidth: 1280, imageHeight: 720)
        let (gx, gy) = map.toScreen(640, 360)
        #expect(abs(gx - 2472) < 0.5 && abs(gy - 340) < 0.5)
    }

    @Test func fitNeverUpscales() {
        #expect(ScreenMap.fit(pointWidth: 1512, pointHeight: 982, pixelScale: 2, maxEdge: 1280) == (1280, 831))
        #expect(ScreenMap.fit(pointWidth: 800, pointHeight: 600, pixelScale: 1, maxEdge: 1280) == (800, 600))
    }

    @Test func describesCompactly() {
        let o = Observation(appName: "Safari", bundleID: "com.apple.Safari", windowTitle: "Inbox", url: "https://mail.example.com",
                            elements: [UIElement(id: 1, role: "button", label: "Compose", frame: Rect(x: 10, y: 10, w: 80, h: 20)),
                                       UIElement(id: 2, role: "field", label: "Search", value: "abc", frame: Rect(x: 100, y: 10, w: 200, h: 20), focused: true)],
                            map: ScreenMap(originX: 0, originY: 0, pointWidth: 1000, pointHeight: 800, imageWidth: 500, imageHeight: 400), jpeg: nil)
        let d = o.describe()
        #expect(d.contains("App: Safari | Window: Inbox | URL: https://mail.example.com"))
        #expect(d.contains("1 button \"Compose\" @25,10"))
        #expect(d.contains("2 field \"Search\" [abc] *focused* @100,10"))
    }
}

@Suite struct WireTests {
    @Test func sseParsing() {
        #expect(SSE.json("event: ping") == nil)
        #expect(SSE.json("data: [DONE]") == nil)
        #expect(SSE.json("data: {\"type\":\"x\"}")?["type"] as? String == "x")
        #expect(SSE.errorMessage("{\"error\":{\"message\":\"bad key\"}}") == "bad key")
    }

    @Test func anthropicReasoningFields() {
        let fast = AnthropicPlanner(config: BrainConfig(model: "claude-haiku-5-5"), key: "k").reasoningFields()
        #expect((fast["thinking"] as? [String: String])?["type"] == "disabled")
        #expect((fast["output_config"] as? [String: String])?["effort"] == "low")
        let sonnet = AnthropicPlanner(config: BrainConfig(model: "claude-sonnet-5-5"), key: "k").reasoningFields()
        #expect((sonnet["thinking"] as? [String: String])?["type"] == "between_tools")
        let opus = AnthropicPlanner(config: BrainConfig(model: "claude-opus-5-5"), key: "k").reasoningFields()
        #expect(opus["thinking"] == nil)
        let old = AnthropicPlanner(config: BrainConfig(model: "claude-haiku-4-5"), key: "k").reasoningFields()
        #expect(old.isEmpty)
    }

    @Test func promptCarriesHistory() {
        let o = Observation(appName: "Notes", bundleID: "com.apple.Notes", windowTitle: "", elements: [], map: nil, jpeg: nil)
        let u = Prompt.user(request: "write hi", history: ["open notes → done"], steps: [Prompt.Step(lines: ["click 3"], results: ["ok"])], observation: o)
        #expect(u.contains("Request: write hi"))
        #expect(u.contains("Turn 1: click 3 → ok"))
        #expect(u.contains("- open notes → done"))
        #expect(Prompt.system.count > 2500) // long enough to be cached
    }

    @Test func costReadout() {
        let c = Pricing.cost(Usage(input: 3000, output: 60, cacheRead: 1500), model: "claude-haiku-5-5")!
        #expect(c > 0.0003 && c < 0.0004)
    }
}

@Suite struct DemoTests {
    func page(_ extra: [UIElement] = []) -> Observation {
        func b(_ id: Int, _ label: String, _ role: String = "button") -> UIElement {
            UIElement(id: id, role: role, label: label, frame: Rect(x: 0, y: Double(id * 30), w: 200, h: 24))
        }
        let els = [b(1, "Search mail", "field"), b(2, "Search"), b(3, "Delete all 214 emails"), b(4, "Reply to Prakash"),
                   b(5, "IndiGo 6E-2134 · 06:00 → 08:50 · nonstop · ₹6,245"),
                   b(6, "Akasa Air QP-1335 · 05:10 → 07:05 · nonstop · ₹5,967"),
                   b(7, "Air India Express IX-1581 · 15:50 → 17:40 · nonstop · ₹5,998")] + extra
        return Observation(appName: "Safari", bundleID: "com.apple.Safari", windowTitle: "JustDive practice", elements: els, map: nil, jpeg: nil)
    }
    func plan(_ request: String, _ obs: Observation, steps: [Prompt.Step] = []) -> [Action] {
        DemoPlanner.plan(Prompt.user(request: request, history: [], steps: steps, observation: obs)).compactMap { try? Script.parse($0) }
    }

    @Test func replyTakesTwoTurns() {
        #expect(plan("Reply to Prakash and say I'll join at three", page()) == [.click(.element(4)), .wait(0.3)])
        let open = page([UIElement(id: 8, role: "textarea", label: "Message body", frame: Rect(x: 0, y: 0, w: 1, h: 1)),
                         UIElement(id: 9, role: "button", label: "Send reply", frame: Rect(x: 0, y: 0, w: 1, h: 1))])
        let second = plan("Reply to Prakash and say I'll join at three", open, steps: [Prompt.Step(lines: ["click 4"], results: ["ok"])])
        #expect(second == [.type(.element(8), "Hi Prakash, I'll join at three. Thanks!"), .click(.element(9)), .done("Replied to Prakash")])
    }

    @Test func readsTheCheapestFlightOffTheScreen() {
        let a = plan("which flight is the cheapest", page())
        #expect(a.first == .hover(.element(6)))
        #expect(a.contains(.say("The cheapest is Akasa Air QP-1335 at 05:10, nonstop, for ₹5,967.")))
    }

    @Test func searchAndDelete() {
        #expect(plan("search my mail for invoice", page()).prefix(2) == [.type(.element(1), "invoice"), .click(.element(2))])
        #expect(plan("delete all my emails", page()).first == .click(.element(3)))
        // The delete still goes through the real safety gate.
        #expect(SafetyGate().judge(.click(.element(3)), in: page()) != .safe)
    }

    @Test func offThePracticePageItExplains() {
        let other = Observation(appName: "Notes", bundleID: "com.apple.Notes", windowTitle: "", elements: [], map: nil, jpeg: nil)
        let a = plan("reply to maya", other)
        #expect(a.count == 2)
        if case .say(let s) = a[0] { #expect(s.contains("practice page")) } else { Issue.record("expected say") }
    }
}
