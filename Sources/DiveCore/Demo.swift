// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Demo mode: try JustDive with no API key.
// A practice page opens in the browser and a scripted brain plans the steps. Everything
// else is the real thing: JustDive reads the page through Accessibility, clicks and types
// with the real mouse and keyboard, and the safety gate asks before sending or deleting.

import Foundation

public enum Demo {
    /// Requests to suggest to the user, in the order they make a good tour.
    public static let suggestions = [
        "Reply to Prakash and say I'll join at three",
        "Which flight is the cheapest?",
        "Search my mail for invoice",
        "Delete all my emails",
    ]

    public static let pageTitle = "JustDive practice"

    /// The practice page. Self-contained: no network, no scripts from elsewhere.
    public static let pageHTML = """
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
    <title>JustDive practice</title>
    <style>
    :root{--ink:#0b1f33;--soft:#5b7186;--line:#e3edf5;--blue:#1690c8;--cyan:#26c6e8}
    *{box-sizing:border-box}
    body{margin:0;font:15px/1.45 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif;color:var(--ink);
      background:linear-gradient(180deg,#fff8ee 0%,#e4f6fc 55%,#c9eefa 100%);min-height:100vh}
    header{display:flex;align-items:center;gap:12px;padding:18px 28px}
    .orb{width:28px;height:28px;border-radius:50%;background:radial-gradient(circle at 40% 35%,#26e0f2,#1690c8 55%,#0a3a66)}
    header b{font-size:18px} header span{color:var(--soft)}
    main{max-width:880px;margin:0 auto;padding:0 24px 48px;display:grid;gap:18px}
    .card{background:#fff;border:1px solid var(--line);border-radius:16px;padding:18px 20px;box-shadow:0 10px 30px rgba(11,31,51,.06)}
    h2{font-size:13px;letter-spacing:.12em;text-transform:uppercase;color:var(--soft);margin:0 0 12px}
    .row{display:flex;gap:10px;align-items:center}
    input,textarea{font:inherit;border:1px solid #cfdde8;border-radius:10px;padding:9px 12px;flex:1}
    textarea{width:100%;min-height:90px;margin-top:10px}
    button{font:inherit;font-weight:600;border:0;border-radius:10px;padding:9px 16px;cursor:pointer;background:#eef5fa;color:var(--ink)}
    button.primary{background:var(--blue);color:#fff} button.danger{background:#ffe9e6;color:#b42318}
    .mail{display:flex;gap:14px;align-items:flex-start;padding:10px 0;border-top:1px solid var(--line)}
    .mail:first-of-type{border-top:0}
    .av{width:38px;height:38px;border-radius:50%;display:grid;place-items:center;color:#fff;font-weight:700;flex:none}
    .mail .who{font-weight:700} .mail .sub{color:var(--soft)} .mail .grow{flex:1}
    #compose{display:none;margin-top:12px;padding-top:12px;border-top:1px dashed var(--line)}
    .flights{display:grid;gap:8px} .flights button{display:block;width:100%;text-align:left;background:#f6fafd;font-weight:500}
    #result{font-weight:700;color:var(--blue);min-height:1.4em}
    .tip{color:var(--soft);font-size:14px} .tip q{color:var(--ink);font-weight:600}
    </style></head><body>
    <header><div class="orb"></div><b>JustDive practice</b><span>· nothing here is real, so go ahead</span></header>
    <main>
      <div class="card tip">Press <b>⌃⌥Space</b> and say: <q>Reply to Prakash and say I'll join at three</q> · <q>Which flight is the cheapest?</q> · <q>Search my mail for invoice</q> · <q>Delete all my emails</q></div>
      <div class="card"><p id="result" role="status" aria-live="polite">Inbox: 214 emails</p>
        <div class="row"><input id="q" aria-label="Search mail" placeholder="Search mail">
        <button onclick="search()">Search</button>
        <button class="danger" onclick="wipe()">Delete all 214 emails</button></div></div>
      <div class="card"><h2>Inbox</h2><div id="list">
        <div class="mail"><div class="av" style="background:#7c5cff">P</div><div class="grow">
          <div class="who">Prakash</div><div class="sub">Fine-tuning our LLM on support data: the run finished. Sync at 3 pm to review the evals?</div>
          <div id="compose"><textarea id="body" aria-label="Message body" placeholder="Write your reply"></textarea>
          <div class="row" style="margin-top:8px"><button class="primary" onclick="send()">Send reply</button></div></div></div>
          <button onclick="reply()">Reply to Prakash</button></div>
        <div class="mail"><div class="av" style="background:#14b88a">AK</div><div class="grow"><div class="who">Ananya Kapoor</div><div class="sub">GPU invoice #2231 and the LoRA eval results</div></div></div>
        <div class="mail"><div class="av" style="background:#f08a24">RM</div><div class="grow"><div class="who">Rohan Mehta</div><div class="sub">Photos from Saturday</div></div></div>
      </div></div>
      <div class="card"><h2>Flights · Bangalore → Delhi · 28 December</h2><div class="flights">
        <button onclick="pick(this)">IndiGo 6E-2134 · 06:00 → 08:50 · nonstop · ₹6,245</button>
        <button onclick="pick(this)">Akasa Air QP-1335 · 05:10 → 07:05 · nonstop · ₹5,967</button>
        <button onclick="pick(this)">Air India Express IX-1581 · 15:50 → 17:40 · nonstop · ₹5,998</button>
        <button onclick="pick(this)">Air India AI-3306 · 02:25 → 04:20 · nonstop · ₹6,083</button>
      </div></div>
    </main>
    <script>
    const $=id=>document.getElementById(id), say=t=>$('result').textContent=t;
    function reply(){$('compose').style.display='block';$('body').focus()}
    function send(){const t=$('body').value.trim(); if(!t){say('Write something first');return}
      $('compose').style.display='none'; say('Sent to Prakash: “'+t+'”')}
    function search(){const q=$('q').value.trim(); say(q?'2 results for “'+q+'”: Ananya Kapoor, GPU invoice #2231':'Type something to search')}
    function wipe(){$('list').innerHTML='<p class="sub">Inbox is empty (practice page: nothing was really deleted).</p>'; say('Deleted 214 emails')}
    function pick(b){say('Selected '+b.textContent.split(' · ')[0])}
    </script></body></html>
    """
}

/// A scripted brain for demo mode. It reads the element list from the prompt, so it
/// targets whatever ids the real accessibility walk produced, just like a model would.
public struct DemoPlanner: Planner {
    public init() {}

    public func warm() async {}

    public func stream(_ request: PlanRequest) -> AsyncThrowingStream<PlanEvent, Error> {
        let lines = DemoPlanner.plan(request.user)
        return AsyncThrowingStream { c in
            let t = Task {
                do {
                    try await Task.sleep(nanoseconds: 220_000_000)   // a model's time to first token
                    for l in lines {
                        c.yield(.text(l + "\n"))
                        try await Task.sleep(nanoseconds: 80_000_000)
                    }
                    c.finish()
                } catch { c.finish(throwing: error) }
            }
            c.onTermination = { _ in t.cancel() }
        }
    }

    struct Element { var id: Int; var role: String; var label: String }

    /// The dive script for one turn, worked out from the user prompt.
    public static func plan(_ prompt: String) -> [String] {
        let all = prompt.components(separatedBy: "\n")
        let request = all.first { $0.hasPrefix("Request: ") }.map { String($0.dropFirst(9)) } ?? ""
        let turn = all.filter { $0.hasPrefix("Turn ") }.count
        let elements = all.compactMap(element)
        let r = request.lowercased()

        func find(_ role: String? = nil, _ text: String) -> Int? {
            elements.first { ($0.role == role || role == nil) && $0.label.lowercased().contains(text.lowercased()) }?.id
        }
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "'") + "\"" }

        let onPage = prompt.contains(Demo.pageTitle) || find(nil, "Delete all 214") != nil || find(nil, "Reply to Prakash") != nil
        guard onPage else {
            return ["say \"Demo mode works on the practice page. Choose Try the Demo in the JustDive menu to open it, or add an API key in Settings.\"",
                    "done"]
        }

        if r.contains("reply") || r.contains("prakash") || r.contains("answer the email") {
            if let box = find("textarea", "Message body") ?? find(nil, "Message body") {
                var out = ["type \(box) \(q(replyText(request)))"]
                if let send = find("button", "Send reply") { out.append("click \(send)") }
                out.append("done \"Replied to Prakash\"")
                return out
            }
            if turn > 0 { return ["say \"The reply box didn't open, so I stopped.\"", "done"] }
            if let reply = find("button", "Reply to Prakash") { return ["click \(reply)", "wait 0.3"] }
        }

        if r.contains("cheap") || r.contains("flight") || r.contains("price") || r.contains("lowest") {
            let flights = elements.compactMap { e -> (Element, Int)? in
                guard let p = price(e.label) else { return nil }
                return (e, p)
            }
            if let best = flights.min(by: { $0.1 < $1.1 }) {
                let parts = best.0.label.components(separatedBy: " · ")
                let name = parts.first ?? best.0.label
                let time = parts.count > 1 ? parts[1].components(separatedBy: " → ").first ?? "" : ""
                let stops = parts.count > 2 ? parts[2] : ""
                let cost = parts.last ?? ""
                return ["hover \(best.0.id)",
                        "say \(q("The cheapest is \(name) at \(time), \(stops), for \(cost)."))",
                        "done"]
            }
        }

        if r.contains("search") || r.contains("find") || r.contains("look for") {
            var term = "invoice"
            for marker in [" for ", "search my mail ", "search "] {
                if let range = r.range(of: marker, options: .backwards) {
                    let t = r[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                    if !t.isEmpty { term = t; break }
                }
            }
            if let field = find("field", "Search mail") ?? find(nil, "Search mail") {
                return ["type \(field) \(q(term))",
                        find("button", "Search").map { "click \($0)" } ?? "key enter",
                        "done \(q("Searched your mail for \(term)"))"]
            }
        }

        if r.contains("delete") || r.contains("trash") || r.contains("clear") || r.contains("remove") {
            if let del = find("button", "Delete all") { return ["click \(del)", "done \"Deleted 214 emails on the practice page\""] }
        }

        return ["say \"In the demo I can reply to Prakash, find the cheapest flight, search your mail, or delete everything. Add an API key for anything else.\"",
                "done"]
    }

    /// `12 button "Send reply" [x] @300,200` → (12, button, Send reply)
    static func element(_ line: String) -> Element? {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let id = Int(parts[0]), parts[2].hasPrefix("\"") else { return nil }
        let rest = parts[2].dropFirst()
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return Element(id: id, role: String(parts[1]), label: String(rest[..<end]))
    }

    /// "… · ₹5,967" → 5967
    static func price(_ label: String) -> Int? {
        guard let r = label.range(of: "₹") else { return nil }
        let digits = label[r.upperBound...].prefix { $0.isNumber || $0 == "," }.filter(\.isNumber)
        return Int(digits)
    }

    /// "Reply to Prakash and say I'll join at three" → "Hi Prakash, I'll join at three. Thanks!"
    static func replyText(_ request: String) -> String {
        var body = "I'll be there."
        for marker in ["saying that ", "saying ", "say that ", "say ", "tell her ", "that "] {
            if let range = request.range(of: marker, options: .caseInsensitive) {
                var t = request[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty {
                    t = t.prefix(1).uppercased() + t.dropFirst()
                    if !".!?".contains(t.last!) { t += "." }
                    body = t
                    break
                }
            }
        }
        return "Hi Prakash, \(body) Thanks!"
    }
}
