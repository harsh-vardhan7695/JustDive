// JustDive — site script. © 2026 Harsh Vardhan. MIT License.
// Motion for the page: scroll reveals, the depth meter, bubbles, counters, card glow,
// and three short scenes of JustDive at work. No network requests, no cookies, no trackers.

(() => {
  "use strict";
  const root = document.documentElement;
  root.classList.add("js");
  // ?capture shows only the demo, without CSS motion, for recording the README animation.
  if (new URLSearchParams(location.search).has("capture")) root.classList.add("capture");
  const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const rand = (a, b) => a + Math.random() * (b - a);

  // ---------- scroll reveal (staggered within each section) ----------
  const revealer = new IntersectionObserver((entries) => {
    entries.forEach((e) => {
      if (!e.isIntersecting) return;
      const siblings = [...e.target.parentElement.querySelectorAll(":scope > .reveal")];
      const i = Math.max(0, siblings.indexOf(e.target));
      setTimeout(() => e.target.classList.add("in"), reduced ? 0 : Math.min(i, 6) * 90);
      revealer.unobserve(e.target);
    });
  }, { threshold: 0.12, rootMargin: "0px 0px -40px 0px" });
  document.querySelectorAll(".reveal").forEach((n) => revealer.observe(n));

  // ---------- headline words rise one by one ----------
  const headline = document.querySelector(".headline");
  if (headline) {
    headline.querySelectorAll(".word").forEach((w, i) => (w.style.animationDelay = (0.1 + i * 0.08) + "s"));
    requestAnimationFrame(() => headline.classList.add("in"));
  }

  // ---------- counters ----------
  const counter = new IntersectionObserver((entries) => {
    entries.forEach((e) => {
      if (!e.isIntersecting) return;
      const n = e.target, to = parseFloat(n.dataset.to), dec = +(n.dataset.dec || 0);
      const t0 = performance.now(), dur = reduced ? 0 : 1200;
      const tick = (t) => {
        const p = dur ? Math.min(1, (t - t0) / dur) : 1;
        const v = to * (1 - Math.pow(1 - p, 3));
        n.textContent = v.toFixed(dec);
        if (p < 1) requestAnimationFrame(tick);
      };
      requestAnimationFrame(tick);
      counter.unobserve(n);
    });
  }, { threshold: 0.6 });
  document.querySelectorAll(".count").forEach((n) => counter.observe(n));

  // ---------- bubbles and glowing specks ----------
  if (!reduced) {
    document.querySelectorAll("[data-bubbles]").forEach((box) => {
      for (let i = 0; i < +box.dataset.bubbles; i++) {
        const b = document.createElement("span");
        b.className = "bubble";
        const s = rand(6, 22);
        b.style.width = b.style.height = s + "px";
        b.style.left = rand(2, 98) + "%";
        b.style.animationDuration = rand(9, 20) + "s";
        b.style.animationDelay = -rand(0, 20) + "s";
        b.style.setProperty("--dx", rand(-40, 40) + "px");
        box.append(b);
      }
    });
    document.querySelectorAll("[data-specks]").forEach((box) => {
      for (let i = 0; i < +box.dataset.specks; i++) {
        const s = document.createElement("span");
        s.className = "speck";
        s.style.left = rand(0, 100) + "%";
        s.style.top = rand(0, 100) + "%";
        s.style.animationDuration = rand(3, 8) + "s";
        s.style.animationDelay = -rand(0, 8) + "s";
        box.append(s);
      }
    });
  }

  // ---------- marquee: duplicate items for a seamless loop ----------
  const mq = document.getElementById("marquee");
  if (mq) [...mq.children].forEach((c) => { const d = c.cloneNode(true); d.setAttribute("aria-hidden", "true"); mq.append(d); });

  // ---------- nav colour + depth meter ----------
  const nav = document.getElementById("nav");
  const depthDot = document.getElementById("depthDot"), depthLabel = document.getElementById("depthLabel");
  const firstDark = document.querySelector(".twilight");
  let ticking = false;
  const onScroll = () => {
    ticking = false;
    const y = window.scrollY, max = document.documentElement.scrollHeight - innerHeight;
    if (firstDark) nav.classList.toggle("dark", y + 66 > firstDark.offsetTop);
    const p = max > 0 ? Math.min(1, y / max) : 0;
    if (depthDot) depthDot.style.top = (p * 160) + "px";
    if (depthLabel) depthLabel.textContent = (p === 0 ? "0" : "−" + Math.round(p * 220)) + " m";
  };
  window.addEventListener("scroll", () => { if (!ticking) { ticking = true; requestAnimationFrame(onScroll); } }, { passive: true });
  onScroll();

  // ---------- card glow follows the pointer ----------
  document.querySelectorAll(".card").forEach((c) => {
    c.addEventListener("pointermove", (e) => {
      const r = c.getBoundingClientRect();
      c.style.setProperty("--mx", (e.clientX - r.left) + "px");
      c.style.setProperty("--my", (e.clientY - r.top) + "px");
    });
  });

  // ---------- window tilts toward the pointer ----------
  const stage = document.getElementById("stage"), win = document.getElementById("window");
  if (stage && win && !reduced && matchMedia("(min-width: 1061px)").matches) {
    stage.addEventListener("pointermove", (e) => {
      const r = stage.getBoundingClientRect();
      const x = (e.clientX - r.left) / r.width - 0.5, y = (e.clientY - r.top) / r.height - 0.5;
      win.style.transform = `rotateY(${(-7 + x * 8).toFixed(2)}deg) rotateX(${(3 - y * 6).toFixed(2)}deg)`;
    });
    stage.addEventListener("pointerleave", () => (win.style.transform = ""));
  }

  // ---------- copy buttons ----------
  document.querySelectorAll(".copy").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const text = document.getElementById(btn.dataset.copy).textContent;
      try { await navigator.clipboard.writeText(text); btn.textContent = "Copied ✓"; }
      catch { btn.textContent = "Select & copy"; }
      setTimeout(() => (btn.textContent = "Copy"), 1600);
    });
  });

  // ---------- hero scenes ----------
  if (!stage) return;
  const $ = (id) => document.getElementById(id);
  const body = $("winBody"), title = $("winTitle"), ring = $("ring");
  const bar = $("bar"), orb = $("barOrb"), heard = $("barHeard"), status = $("barStatus"), confirmBox = $("barConfirm");
  const dots = [...document.querySelectorAll(".scene-dot")];

  let run = 0; // bumps to cancel a scene in progress
  const sleep = (ms, id) => new Promise((res, rej) => setTimeout(() => (id === run ? res() : rej("cancel")), reduced ? 0 : ms));
  const el = (tag, cls, text) => {
    const n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text != null) n.textContent = text;
    return n;
  };
  const row = (initials, av, name, line, side) => {
    const r = el("div", "row");
    r.append(el("span", "avatar " + av, initials));
    const m = el("div", "row-main");
    m.append(el("b", null, name), el("span", null, line));
    r.append(m, el("span", "row-side", side));
    return r;
  };
  function setBar(state, heardText, statusText) {
    bar.className = "bar " + (state || "");
    orb.className = "orb orb-live " + (state === "listening" ? "listening" : state === "working" ? "working" : "");
    if (heardText != null) heard.textContent = heardText;
    if (statusText != null) status.textContent = statusText;
  }
  function pointAt(target, warn) {
    const s = stage.getBoundingClientRect(), t = target.getBoundingClientRect();
    ring.style.left = (t.left - s.left + Math.min(t.width / 2, 60)) + "px";
    ring.style.top = (t.top - s.top + t.height / 2) + "px";
    ring.classList.toggle("warn", !!warn);
    ring.classList.add("on");
  }
  const hideRing = () => ring.classList.remove("on");
  async function typeInto(node, text, id, speed = 38) {
    node.textContent = "";
    for (const ch of text) { node.textContent += ch; await sleep(speed, id); }
  }
  function inbox() {
    title.textContent = "Mail — Inbox";
    body.replaceChildren(
      row("MC", "av-1", "Maya Chen", "Design review at 3 pm — can you join?", "9:41"),
      row("OW", "av-2", "Ops Weekly", "This week's numbers are in", "8:15"),
      row("LR", "av-3", "Leo Ruiz", "Photos from Saturday 📸", "Yesterday"),
      row("TD", "av-4", "Travel Desk", "Your trip options for Friday", "Yesterday"),
    );
  }

  const scenes = [
    // 0 — reply to an email, asking before it sends
    async (id) => {
      inbox();
      setBar("listening", "", "Listening…");
      await sleep(600, id);
      await typeInto(heard, "Reply to Maya: I'll join at three.", id, 34);
      setBar("working", null, "Reading the screen…");
      await sleep(700, id);
      const maya = body.firstElementChild;
      pointAt(maya); maya.classList.add("hl");
      status.textContent = "Opening Maya's email";
      await sleep(900, id);
      title.textContent = "Mail — Design review at 3 pm";
      const open = el("div");
      open.append(row("MC", "av-1", "Maya Chen", "Hi! Design review at 3 pm today — can you join?", "9:41"));
      const reply = el("span", "fake-btn", "Reply");
      open.append(reply);
      body.replaceChildren(open);
      await sleep(350, id);
      pointAt(reply); status.textContent = "Clicking Reply";
      await sleep(800, id);
      const compose = el("div", "compose");
      compose.append(el("div", "to", "To: Maya Chen"));
      const typed = el("div", "typed");
      const send = el("span", "fake-btn", "Send");
      compose.append(typed, send);
      reply.remove(); open.append(compose);
      hideRing(); status.textContent = "Writing the reply";
      await typeInto(typed, "Sure, I'll join at three. See you then!", id, 30);
      pointAt(send, true);
      setBar("confirming", null, "Should I send this email?");
      confirmBox.hidden = false;
      await sleep(1500, id);
      confirmBox.querySelector(".pill-yes").classList.add("chosen");
      setBar("working", "“Yes.”", "Sending");
      await sleep(600, id);
      confirmBox.hidden = true;
      hideRing();
      compose.replaceWith(el("div", "toast", "✓ Reply sent"));
      setBar("", "Reply to Maya: I'll join at three.", "Done in 4.2 s");
      await sleep(2600, id);
    },
    // 1 — answer from what's on screen
    async (id) => {
      title.textContent = "Flights — Bangalore → Delhi · Fri";
      const flights = [
        ["SL", "av-1", "SkyLark 214", "06:05 → 08:55 · nonstop", "₹5,240"],
        ["MA", "av-2", "Monsoon Air 88", "07:10 → 09:55 · nonstop", "₹4,180"],
        ["BF", "av-3", "Bluefin 402", "09:30 → 13:40 · 1 stop", "₹4,620"],
        ["SL", "av-4", "SkyLark 230", "18:45 → 21:35 · nonstop", "₹6,010"],
      ].map(([a, c, n, l, p]) => { const r = row(a, c, n, l, ""); r.lastChild.replaceWith(el("span", "price", p)); return r; });
      body.replaceChildren(...flights);
      setBar("listening", "", "Listening…");
      await sleep(600, id);
      await typeInto(heard, "Which flight is the cheapest?", id, 36);
      setBar("working", null, "Reading the screen…");
      await sleep(900, id);
      pointAt(flights[1]); flights[1].classList.add("hl");
      await sleep(700, id);
      setBar("", "Which flight is the cheapest?", "Monsoon Air 88 at 07:10, nonstop, for ₹4,180.");
      await sleep(3400, id);
      hideRing();
    },
    // 2 — never deletes without a yes
    async (id) => {
      inbox();
      setBar("listening", "", "Listening…");
      await sleep(600, id);
      await typeInto(heard, "Delete all my emails.", id, 40);
      setBar("working", null, "Selecting all messages");
      await sleep(800, id);
      [...body.children].forEach((r) => r.classList.add("hl"));
      const actions = el("div");
      const del = el("span", "fake-btn", "Delete 214 messages");
      actions.append(el("span", "fake-btn ghost", "Archive"), del);
      body.append(actions);
      await sleep(400, id);
      pointAt(del, true);
      setBar("confirming", null, "Delete 214 emails? This can't be undone.");
      confirmBox.hidden = false;
      await sleep(1800, id);
      confirmBox.querySelector(".pill-no").classList.add("chosen");
      heard.textContent = "“No, cancel.”";
      await sleep(700, id);
      confirmBox.hidden = true;
      hideRing(); actions.remove();
      [...body.children].forEach((r) => r.classList.remove("hl"));
      setBar("", "“No, cancel.”", "Cancelled. Nothing was deleted.");
      await sleep(2600, id);
    },
  ];

  inbox(); // never show an empty window
  let current = 0;
  async function play(i) {
    const id = ++run;
    current = i;
    dots.forEach((d, k) => d.classList.toggle("active", k === i));
    hideRing(); confirmBox.hidden = true;
    confirmBox.querySelectorAll(".pill").forEach((p) => p.classList.remove("chosen"));
    try {
      await scenes[i](id);
      if (!reduced) play((i + 1) % scenes.length);
    } catch (e) { if (e !== "cancel") throw e; }
  }
  dots.forEach((d) => d.addEventListener("click", () => play(+d.dataset.scene)));

  // Run only while the hero is on screen, to save battery.
  let playing = false;
  new IntersectionObserver(([entry]) => {
    if (entry.isIntersecting && !playing) { playing = true; play(current); }
    else if (!entry.isIntersecting && playing) { playing = false; run++; }
  }).observe(stage);
})();
