/* netcourse GUI. One page, hash-routed. Every decision lives on the server;
   this file renders JSON and reports errors where the learner can see them. */

"use strict";

const view = document.getElementById("view");
const banner = document.getElementById("banner");

/* ---- tiny DOM helper ----------------------------------------------------- */

function el(tag, attrs, ...children) {
  const node = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (k === "class") node.className = v;
    else if (k === "text") node.textContent = v;
    else if (k === "html") node.innerHTML = v;
    else if (k.startsWith("on")) node.addEventListener(k.slice(2), v);
    else if (v !== null && v !== undefined) node.setAttribute(k, v);
  }
  for (const child of children) {
    if (child === null || child === undefined) continue;
    node.append(child.nodeType ? child : document.createTextNode(child));
  }
  return node;
}

/* ---- API ------------------------------------------------------------------ */

async function api(path, body, method) {
  let res;
  try {
    res = await fetch(path, body !== undefined || method
      ? { method: method || "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(body || {}) }
      : undefined);
  } catch (e) {
    throw new Error("the app server is not responding - restart `nc` and reload");
  }
  let data = null;
  try { data = await res.json(); } catch (e) { /* non-JSON error page */ }
  if (!res.ok) {
    throw new Error((data && data.error) || `request failed (${res.status})`);
  }
  return data;
}

function toast(message, kind) {
  const box = document.getElementById("toasts");
  const t = el("div", { class: "toast " + (kind || ""), text: message });
  box.append(t);
  setTimeout(() => t.remove(), 6000);
}

function setClock(text) {
  if (text) document.getElementById("clock").textContent = text;
}

/* ---- health: LEDs + banner ------------------------------------------------ */

let lastHealth = null;

function led(id, state) {
  const i = document.querySelector(`#${id} .led`);
  i.className = "led " + state;
}

async function refreshHealth() {
  let h;
  try { h = await api("/api/health"); }
  catch (e) {
    led("led-docker", "off"); led("led-image", "off"); led("led-labs", "off");
    banner.replaceChildren(el("div", { class: "problem error" },
      el("span", { class: "grow", text: e.message })));
    return null;
  }
  lastHealth = h;
  led("led-docker", h.docker_ok ? "on" : "err");
  led("led-image", h.building ? "busy" : (h.image_ok ? "on" : (h.docker_ok ? "warn" : "off")));
  led("led-labs", h.labs_active.length ? "busy" : "off");

  banner.replaceChildren(...h.problems.map((p) => {
    const row = el("div", { class: "problem " + p.severity, "data-problem": p.id },
      el("span", { class: "grow", text: p.text }));
    if (p.action === "build") {
      row.append(el("button", {
        "data-testid": "btn-build-image",
        text: h.building ? "building..." : "build the image",
        disabled: h.building ? "1" : null,
        onclick: () => startBuild(),
      }));
    }
    return row;
  }));
  return h;
}

async function startBuild() {
  try { await api("/api/build-image", {}); }
  catch (e) { toast(e.message, "bad"); return; }
  toast("image build started - a few minutes. watch it on the doctor page.", "ok");
  refreshHealth();
  if (location.hash.startsWith("#/doctor")) render();
}

setInterval(refreshHealth, 15000);

/* ---- router ---------------------------------------------------------------- */

const routes = [
  [/^#?\/?$/, (m, seq) => renderHome(seq)],
  [/^#\/module\/([\w.-]+)$/, (m, seq) => renderModule(m[1], seq)],
  [/^#\/lesson\/([\w.-]+)$/, (m, seq) => renderLesson(m[1], seq)],
  [/^#\/practice\/([\w.-]+)$/, (m, seq) => renderRunner({ practice: m[1] }, seq)],
  [/^#\/drill$/, (m, seq) => renderRunner({ drill: true }, seq)],
  [/^#\/lab\/([\w.-]+)$/, (m, seq) => renderLab(m[1], seq)],
  [/^#\/stats$/, (m, seq) => renderStats(seq)],
  [/^#\/doctor$/, (m, seq) => renderDoctor(seq)],
];

let leaveHook = null; /* a view can register cleanup (the lab screen does) */
let navSeq = 0;       /* two renders can be in flight; only the newest may paint */

function stale(seq) { return seq !== navSeq; }

async function render() {
  if (leaveHook) { const fn = leaveHook; leaveHook = null; try { fn(); } catch (e) {} }
  const seq = ++navSeq;
  const hash = location.hash || "#/";
  for (const [pattern, handler] of routes) {
    const m = hash.match(pattern);
    if (m) {
      try { await handler(m, seq); }
      catch (e) { if (!stale(seq)) showFatal(e.message); }
      return;
    }
  }
  showFatal(`no such page: ${hash}`);
}

function showFatal(message) {
  view.replaceChildren(
    crumbs([["home", "#/"]]),
    el("div", { class: "card" },
      el("div", { class: "feedback bad", text: message }),
      el("div", {}, el("a", { href: "#/", text: "back to the start" }))));
}

function crumbs(parts) {
  const wrap = el("div", { class: "crumbs" });
  parts.forEach(([label, href], i) => {
    if (i) wrap.append(" / ");
    wrap.append(href ? el("a", { href, text: label }) : el("span", { text: label }));
  });
  return wrap;
}

window.addEventListener("hashchange", render);

/* ---- home ------------------------------------------------------------------ */

function moduleTable(rows, testPrefix) {
  const table = el("table", { class: "grid" },
    el("thead", {}, el("tr", {},
      el("th", { text: "module" }), el("th", { text: "title" }),
      el("th", { text: "done" }), el("th", { text: "items" }),
      el("th", { text: "labs" }), el("th", { text: "drills" }),
      el("th", { text: "due" }), el("th", { text: "h" }))));
  const body = el("tbody", {});
  for (const r of rows) {
    const bar = el("span", { class: "meterbar" },
      el("i", { style: `width:${Math.round(r.done_frac * 100)}%` }));
    const tr = el("tr", {
      class: r.unlocked ? "click" : "locked",
      "data-testid": `${testPrefix}-${r.id}`,
      onclick: r.unlocked
        ? () => { location.hash = `#/module/${r.id}`; }
        : () => toast(`${r.id.toUpperCase()} is locked - master the earlier modules first`, "bad"),
    },
      el("td", { class: "mono", text: r.id.toUpperCase() }),
      el("td", { text: r.title + (r.unlocked ? "" : "  (locked)") }),
      el("td", {}, bar),
      el("td", { class: "num", text: `${r.items_ok}/${r.items_total}` }),
      el("td", { class: "num", text: r.labs }),
      el("td", { class: "num", text: r.drills }),
      el("td", { class: "num", text: r.due ? String(r.due) : "-" }),
      el("td", { class: "num", text: String(r.hours) }));
    body.append(tr);
  }
  table.append(body);
  return table;
}

function continueTarget(step) {
  if (step.kind === "lesson") return `#/lesson/${step.module_id}`;
  if (step.kind === "practice") return `#/practice/${step.module_id}`;
  if (step.kind === "lab" && step.lab_id) return `#/lab/${step.lab_id}`;
  if (step.kind === "drill") return step.lab_id ? `#/lab/${step.lab_id}` : "#/drill";
  return "#/stats";
}

async function renderHome(seq) {
  const data = await api("/api/home");
  setClock(data.clock);
  if (stale(seq)) return;
  const step = data["continue"];
  const cont = el("div", {
    class: "card click", "data-testid": "continue-card",
    onclick: () => { location.hash = continueTarget(step); },
  },
    el("div", { class: "mono", style: "color:var(--accent)", text: "> " + step.headline }),
    el("div", { class: "dim", text: step.detail || "" }));
  const due = el("div", {
    class: "card" + (data.due ? " click" : ""), "data-testid": "due-card",
    onclick: data.due ? () => { location.hash = "#/drill"; } : null,
  },
    el("span", {
      class: data.due ? "" : "dim",
      text: data.due
        ? `${data.due} drill item${data.due === 1 ? "" : "s"} waiting - click to drill them`
        : "nothing due, the queue is empty",
    }));
  view.replaceChildren(
    el("div", { class: "eyebrow", text: "CONTINUE" }), cont,
    el("div", { class: "eyebrow", text: "DUE" }), due,
    el("div", { class: "eyebrow", text: "MODULES" }),
    moduleTable(data.modules, "module-row"));
  refreshHealth();
}

/* ---- one module ------------------------------------------------------------ */

async function renderModule(moduleId, seq) {
  const data = await api(`/api/module/${moduleId}`);
  setClock(data.clock);
  if (stale(seq)) return;
  const row = data.row;
  const menu = el("div", { class: "menu" });

  const entry = (testid, mark, markClass, kind, title, target) =>
    el("div", {
      class: "card click", "data-testid": testid,
      onclick: () => { location.hash = target; },
    },
      el("span", { class: "tag mark " + markClass, text: mark }),
      el("span", { class: "what" },
        el("div", { text: title }),
        el("div", { class: "kind", text: kind })));

  if (data.has_lesson) {
    menu.append(entry("menu-lesson", row.lesson_seen ? "read" : "new", row.lesson_seen ? "ok" : "new",
      "lesson", "read the lesson", `#/lesson/${data.id}`));
  }
  menu.append(entry("menu-practice", `${row.items_ok}/${row.items_total}`,
    row.items_ok >= row.items_total && row.items_total ? "ok" : "part",
    "practice", "practice questions", `#/practice/${data.id}`));
  for (const lab of data.labs) {
    const mark = lab.passed ? "pass" : (lab.attempts ? `${Math.round(lab.score * 100)}%` : "new");
    menu.append(entry(`menu-lab-${lab.id}`, mark, lab.passed ? "ok" : (lab.attempts ? "part" : "new"),
      `${lab.kind} lab`, lab.title, `#/lab/${lab.id}`));
  }
  if (row.due) {
    menu.append(entry("menu-drill", String(row.due), "part",
      "drill", "drill the missed items", "#/drill"));
  }

  view.replaceChildren(
    crumbs([["home", "#/"], [data.id.toUpperCase(), null]]),
    el("h1", { class: "title", text: `${data.id.toUpperCase()}  ${data.title}` }),
    el("p", { class: "subtitle", text: data.outcome }),
    menu);
}

/* ---- lesson ---------------------------------------------------------------- */

async function renderLesson(moduleId, seq) {
  const data = await api(`/api/lesson/${moduleId}`);
  if (stale(seq)) return;
  view.replaceChildren(
    crumbs([["home", "#/"], [data.id.toUpperCase(), `#/module/${data.id}`], ["lesson", null]]),
    el("h1", { class: "title", text: `${data.id.toUpperCase()}  ${data.title}  -  lesson` }),
    el("div", { class: "lesson", html: data.html }),
    el("div", { class: "btnrow" },
      el("button", {
        class: "primary", "data-testid": "btn-lesson-practice", text: "practice questions",
        onclick: () => { location.hash = `#/practice/${data.id}`; },
      })));
}

/* ---- practice / drill runner ----------------------------------------------- */

async function renderRunner(what, seq) {
  const spec = what.drill ? await api("/api/drill")
    : await api(`/api/practice/${what.practice}`);
  const state = {
    ids: spec.items, idx: 0, correct: 0, wrong: 0,
    heading: spec.heading,
    back: what.drill ? "#/" : `#/module/${what.practice}`,
  };
  if (stale(seq)) return;
  const backCrumb = what.drill
    ? crumbs([["home", "#/"], ["drill", null]])
    : crumbs([["home", "#/"], [what.practice.toUpperCase(), state.back], ["practice", null]]);
  view.replaceChildren(
    backCrumb,
    el("h1", { class: "title", text: state.heading }),
    el("div", { id: "runner-body" }));
  await showItem(state);
}

async function showItem(state) {
  const body = document.getElementById("runner-body");
  if (!body) return;
  if (!state.ids.length || state.idx >= state.ids.length) {
    const text = state.ids.length
      ? `done.  ${state.correct} correct, ${state.wrong} wrong, ${state.ids.length} items.`
      : "nothing to practise here.";
    body.replaceChildren(
      el("div", { class: "done-summary", "data-testid": "runner-summary", text }),
      el("div", { class: "btnrow" },
        el("button", { "data-testid": "btn-runner-back", text: "back",
          onclick: () => { location.hash = state.back; } })));
    return;
  }
  const item = await api(`/api/item/${state.ids[state.idx]}`);
  body.replaceChildren(itemCard(state, item));
}

function itemCard(state, item) {
  const card = el("div", { class: "card", "data-testid": "item-card" });
  const ctx = { selectedChoice: null, pendingReveal: null, countdown: null };

  card.append(el("div", { class: "counter",
    text: `${state.idx + 1} of ${state.ids.length}   ${item.id}   ${item.type}`
      + (item.variant ? `   retry ${item.variant}` : "") }));
  card.append(el("div", { class: "prompt", text: item.prompt }));
  if (item.given) card.append(el("pre", { class: "given", text: item.given }));

  /* answer controls */
  const answers = el("div", {});
  if (item.choices.length) {
    const wrap = el("div", { class: "choices" });
    for (const c of item.choices) {
      wrap.append(el("button", {
        class: "choice", "data-testid": `choice-${c.key}`, "data-key": c.key,
        text: `${c.key})  ${c.text}`,
        onclick: (ev) => {
          ctx.selectedChoice = c.key;
          wrap.querySelectorAll(".choice").forEach((b) => b.classList.remove("selected"));
          ev.currentTarget.classList.add("selected");
        },
      }));
    }
    answers.append(wrap);
  } else if (item.steps.length) {
    answers.append(el("div", { class: "steps",
      text: item.steps.map((s) => `  ${s.key})  ${s.text}`).join("\n") }));
    answers.append(el("input", { type: "text", id: "answer-input",
      "data-testid": "answer-input",
      placeholder: "the keys in order, space or comma separated" }));
  } else if (item.kind === "numeric" && item.fields.length) {
    for (const name of item.fields) {
      answers.append(el("div", { class: "fieldrow" },
        el("label", { text: name }),
        el("input", { type: "text", class: "field-input", "data-field": name,
          "data-testid": `field-${name}`, placeholder: name })));
    }
  } else {
    answers.append(el("input", { type: "text", id: "answer-input",
      "data-testid": "answer-input", placeholder: "your answer" }));
  }
  card.append(answers);

  const hints = el("div", { class: "hints", "data-testid": "hints" });
  for (const block of item.opened) hints.append(hintBlock(block));
  card.append(hints);

  const gate = el("div", {}); /* the hypothesis line mounts here when the gate asks */
  card.append(gate);

  const feedback = el("div", { class: "feedback", "data-testid": "feedback" });
  card.append(feedback);

  const say = (text, cls) => {
    feedback.textContent = text;
    feedback.className = "feedback " + (cls || "");
  };

  /* buttons */
  let answered = item.answered;
  const btn = (testid, label, onclick, extra) =>
    el("button", { "data-testid": testid, text: label, onclick, class: extra || "" });

  const submitBtn = btn("btn-submit", "submit answer", () => submit(), "primary");
  const nextBtn = btn("btn-next", "next", () => { state.idx += 1; showItem(state); });
  nextBtn.disabled = answered === null || answered === undefined;
  const row = el("div", { class: "btnrow" },
    submitBtn,
    btn("btn-hint", "hint", () => reveal("hint")),
    btn("btn-solution", "reveal solution", () => reveal("solution")),
    btn("btn-explain", "why", () => explain()),
    btn("btn-retry", "retry (new seed)", () => retry()),
    btn("btn-skip", "skip", () => { state.idx += 1; showItem(state); }),
    nextBtn);
  card.append(row);

  const meterLine = el("div", { class: "meterline", "data-testid": "meter" });
  card.append(meterLine);
  const setMeter = (m) => {
    const parts = [`score x${m.multiplier.toFixed(2)}`];
    if (m.next_cost !== null && m.next_cost !== undefined) {
      parts.push(`${m.next_name} drops it to x${m.next_cost.toFixed(2)}`);
    }
    parts.push(`free hints ${m.free_hints}`);
    if (m.answer_locked) parts.push(`answer locked: ${m.answer_locked}`);
    meterLine.textContent = parts.join("   ");
  };
  setMeter(item.meter);

  function collect() {
    if (item.choices.length) return ctx.selectedChoice || "";
    if (item.kind === "numeric" && item.fields.length) {
      const out = {};
      card.querySelectorAll(".field-input").forEach((i) => { out[i.dataset.field] = i.value; });
      return out;
    }
    const input = card.querySelector("#answer-input");
    return input ? input.value : "";
  }

  function blank(response) {
    if (typeof response === "object") return !Object.values(response).some((v) => String(v).trim());
    return !String(response).trim();
  }

  async function submit() {
    if (answered !== null && answered !== undefined) { state.idx += 1; showItem(state); return; }
    const response = collect();
    if (blank(response)) {
      say("pick or type an answer first, or reveal the solution", "warn");
      return;
    }
    let out;
    try { out = await api(`/api/item/${item.id}/answer`, { response, elapsed_ms: 0 }); }
    catch (e) { say(e.message, "bad"); return; }
    answered = out.ok;
    setClock(out.clock);
    setMeter(out.meter);
    nextBtn.disabled = false;
    if (out.ok) {
      say(`correct.  scored ${out.multiplier.toFixed(2)}.`, "ok");
      state.correct += 1;
    } else {
      say("wrong.  take a hint, reveal the solution, retry with a new seed, or move on.", "bad");
      state.wrong += 1;
    }
  }

  function hintBlock(block) {
    const cls = block.id === "solution" ? "solution" : (block.id === "attempt" ? "why" : "");
    return el("div", { class: "hintblock " + cls, "data-testid": `block-${block.id}` },
      el("div", { class: "hint-title", text: block.title }),
      el("div", { class: "hint-body", text: block.body }));
  }

  function mountGate(need, waitS) {
    gate.replaceChildren();
    if (need) {
      const input = el("input", { type: "text", "data-testid": "hypothesis-input",
        placeholder: "one line: what did you try, and what happened?" });
      const sendIt = async () => {
        const text = input.value.trim();
        if (!text) return;
        try { await api(`/api/item/${item.id}/hypothesis`, { text }); }
        catch (e) { say(e.message, "bad"); return; }
        hints.append(hintBlock({ id: "attempt", title: "you tried", body: text }));
        gate.replaceChildren();
        if (ctx.pendingReveal) reveal(ctx.pendingReveal);
      };
      input.addEventListener("keydown", (ev) => { if (ev.key === "Enter") sendIt(); });
      gate.append(el("div", { class: "gate", "data-testid": "gate" },
        el("div", { class: "why", text: "this level opens after one honest line about your attempt" }),
        input, " ",
        el("button", { "data-testid": "btn-hypothesis", text: "record it", onclick: sendIt })));
      input.focus();
    } else if (waitS > 0) {
      const line = el("div", { class: "why" });
      gate.append(el("div", { class: "gate", "data-testid": "gate" }, line));
      let left = Math.ceil(waitS);
      line.textContent = `think for ${left}s more - it opens by itself`;
      clearInterval(ctx.countdown);
      ctx.countdown = setInterval(() => {
        left -= 1;
        if (left <= 0) {
          clearInterval(ctx.countdown);
          gate.replaceChildren();
          if (ctx.pendingReveal) reveal(ctx.pendingReveal);
        } else {
          line.textContent = `think for ${left}s more - it opens by itself`;
        }
      }, 1000);
    }
  }

  async function reveal(kind) {
    ctx.pendingReveal = kind;
    let out;
    try { out = await api(`/api/item/${item.id}/${kind}`, {}); }
    catch (e) { say(e.message, "bad"); return; }
    if (out.refused) { say(out.refused, "warn"); ctx.pendingReveal = null; return; }
    if (out.locked) { say(out.reason, "warn"); mountGate(out.need_attempt, out.wait_s); return; }
    ctx.pendingReveal = null;
    gate.replaceChildren();
    hints.append(hintBlock({ id: out.level === 4 ? "solution" : `hint-${out.level}`,
      title: out.title, body: out.body }));
    setMeter(out.meter);
    say("", "");
  }

  async function explain() {
    const existing = card.querySelector("[data-testid=block-explain]");
    if (existing) { existing.remove(); return; }
    let out;
    try { out = await api(`/api/item/${item.id}/explain`); }
    catch (e) { say(e.message, "warn"); return; }
    const block = el("div", { class: "hintblock why", "data-testid": "block-explain" },
      el("div", { class: "hint-title", text: out.title }),
      el("div", { class: "hint-body", text: out.body }));
    hints.append(block);
  }

  async function retry() {
    let fresh;
    try { fresh = await api(`/api/item/${item.id}/retry`, {}); }
    catch (e) { say(e.message, "bad"); return; }
    const body = document.getElementById("runner-body");
    body.replaceChildren(itemCard(state, fresh));
  }

  card.addEventListener("keydown", (ev) => {
    if (ev.key === "Enter" && ev.target.tagName === "INPUT"
        && !ev.target.dataset.testid?.startsWith("hypothesis")) submit();
  });

  return card;
}

/* ---- lab ------------------------------------------------------------------- */

async function renderLab(labId, seq) {
  let info = await api(`/api/lab/${labId}`);
  if (stale(seq)) return;
  const ctx = { node: info.entry, ws: null, term: null, verifying: false };

  const statusLine = el("div", { class: "lab-status", "data-testid": "lab-status" });
  const setStatus = (text, cls) => {
    statusLine.textContent = text;
    statusLine.className = "lab-status " + (cls || "");
  };

  const topo = el("pre", { class: "topo", "data-testid": "lab-topo", text: info.topology });
  const task = el("pre", { class: "task", "data-testid": "lab-task", text: info.task });
  const hints = el("div", { class: "hints", "data-testid": "lab-hints" });
  for (const block of info.opened) hints.append(labHintBlock(block));
  const gate = el("div", {});
  const checksBox = el("div", { class: "checks", "data-testid": "lab-checks" });
  const scoreLine = el("div", { class: "score", "data-testid": "lab-score" });
  const meterLine = el("div", { class: "meterline", "data-testid": "lab-meter" });

  const setMeter = (m) => {
    const parts = [`score x${m.multiplier.toFixed(2)}`];
    if (m.next_cost !== null && m.next_cost !== undefined) {
      parts.push(`${m.next_name} drops it to x${m.next_cost.toFixed(2)}`);
    }
    parts.push(`free hints ${m.free_hints}`);
    meterLine.textContent = parts.join("   ");
  };
  setMeter(info.meter);

  function labHintBlock(block) {
    const cls = block.id === "solution" ? "solution" : (block.id === "attempt" ? "why" : "");
    return el("div", { class: "hintblock " + cls, "data-testid": `block-${block.id}` },
      el("div", { class: "hint-title", text: block.title }),
      el("div", { class: "hint-body", text: block.body }));
  }

  /* node picker */
  const nodeRow = el("div", { class: "nodes", "data-testid": "lab-nodes" });
  const drawNodes = () => {
    nodeRow.replaceChildren(el("span", { class: "dim mono", text: "node:" }));
    for (const n of info.nodes) {
      nodeRow.append(el("button", {
        class: "node-btn" + (n === ctx.node ? " current" : ""),
        "data-testid": `node-${n}`, text: n,
        onclick: () => { ctx.node = n; drawNodes(); },
      }));
    }
  };
  drawNodes();

  /* buttons */
  const shellBtn = el("button", { class: "primary", "data-testid": "btn-shell",
    text: "open shell", onclick: () => openShell() });
  const verifyBtn = el("button", { "data-testid": "btn-verify", text: "verify",
    onclick: () => verify() });
  const retryStartBtn = el("button", { class: "primary", "data-testid": "btn-lab-start",
    text: "start the lab", onclick: () => start() });
  retryStartBtn.hidden = true;
  const btnRow = el("div", { class: "btnrow" },
    shellBtn, verifyBtn, retryStartBtn,
    el("button", { "data-testid": "btn-lab-hint", text: "hint", onclick: () => reveal("hint") }),
    el("button", { "data-testid": "btn-lab-solution", text: "solution",
      onclick: () => reveal("solution") }),
    el("button", { class: "danger", "data-testid": "btn-lab-reset", text: "reset topology",
      onclick: () => reset() }),
    el("button", { class: "danger", "data-testid": "btn-lab-abandon", text: "abandon + back",
      onclick: () => abandon() }));

  const termPanel = el("div", { id: "term-panel" });
  termPanel.hidden = true;

  view.replaceChildren(
    crumbs([["home", "#/"], [info.module.toUpperCase(), `#/module/${info.module}`],
      [info.id, null]]),
    el("h1", { class: "title", text: `${info.id}  ${info.title}` }),
    el("div", { class: "lab-cols" },
      el("div", {},
        el("div", { class: "eyebrow", text: "TOPOLOGY" }), topo,
        el("div", { class: "eyebrow", text: "TASK" }), task,
        hints, gate, meterLine),
      el("div", {},
        statusLine, nodeRow, btnRow,
        el("div", { class: "eyebrow", text: "CHECKS" }), checksBox, scoreLine)),
    termPanel);

  /* leaving the lab view closes the shell; the topology stays up on the server
     until abandon, so navigating away and back does not destroy work. */
  leaveHook = () => closeShell();

  async function refreshInfo() {
    info = await api(`/api/lab/${labId}`);
    topo.textContent = info.topology;
    task.textContent = info.task;
  }

  async function start() {
    retryStartBtn.hidden = true;
    setStatus("starting the topology - this takes a moment", "");
    let out;
    try { out = await api(`/api/lab/${labId}/start`, {}); }
    catch (e) { setStatus(`cannot start this lab: ${e.message}`, "bad"); retryStartBtn.hidden = false; return; }
    if (out.phase === "error") {
      setStatus(`cannot start this lab: ${out.error}`, "bad");
      toast(out.error, "bad");
      retryStartBtn.hidden = false;
      return;
    }
    info = out;
    topo.textContent = info.topology;
    task.textContent = info.task;
    setStatus(`up: ${info.running.join(", ") || "none"} - open a shell and get to work`, "ok");
    verify();
  }

  async function verify() {
    /* a verify that lands while one is running is queued, never dropped:
       the shell can exit while the auto-verify is still on the wire. */
    if (ctx.verifying) { ctx.reverify = true; return; }
    ctx.verifying = true;
    setStatus(`node ${ctx.node} - verifying`, "");
    let run;
    try { run = await api(`/api/lab/${labId}/verify`, {}); }
    catch (e) {
      ctx.verifying = false;
      setStatus(e.message, "bad");
      if (/not up/.test(e.message)) retryStartBtn.hidden = false;
      return;
    }
    ctx.verifying = false;
    if (ctx.reverify) { ctx.reverify = false; verify(); return; }
    setClock(run.clock);
    setMeter(run.meter);
    checksBox.replaceChildren();
    if (run.env_error) {
      setStatus("environment error - this does not count against you", "warn");
      checksBox.append(el("div", { class: "checkline skip", text: run.stderr || "no detail" }));
      return;
    }
    for (const c of run.checks) {
      const mark = { ok: "ok", fail: "FAIL", skip: "skip" }[c.status] || "?";
      checksBox.append(el("div", {
        class: "checkline " + ({ ok: "pass", fail: "fail", skip: "skip" }[c.status] || ""),
        "data-check": c.id,
      },
        el("span", { class: "st", text: mark }),
        el("span", { text: `${c.id}  ${c.message}` })));
      if (c.hint && c.status === "fail") {
        checksBox.append(el("div", { class: "check-hint", text: `hint: ${c.hint}` }));
      }
    }
    scoreLine.textContent = `score ${run.earned}/${run.total}` + (run.passed ? "   PASSED" : "");
    scoreLine.className = "score" + (run.passed ? " pass" : "");
    if (run.passed) {
      setStatus("passed. abandon tears it down and takes you back.", "ok");
    } else {
      const failed = run.checks.filter((c) => c.status === "fail").length;
      setStatus(`node ${ctx.node} - ${failed} check${failed === 1 ? "" : "s"} still failing`, "warn");
    }
  }

  async function reveal(kind) {
    let out;
    try { out = await api(`/api/lab/${labId}/${kind}`, {}); }
    catch (e) { toast(e.message, "bad"); return; }
    if (out.refused) { setStatus(out.refused, "warn"); return; }
    if (out.locked) {
      setStatus(`locked: ${out.reason}`, "warn");
      if (out.need_attempt) mountLabGate(kind);
      return;
    }
    gate.replaceChildren();
    hints.append(labHintBlock({ id: out.level === 4 ? "solution" : `hint-${out.level}`,
      title: out.title, body: out.body }));
    setMeter(out.meter);
    refreshInfo(); /* a lab hint can change want_hints on the next verify */
  }

  function mountLabGate(pendingKind) {
    gate.replaceChildren();
    const input = el("input", { type: "text", "data-testid": "lab-hypothesis-input",
      placeholder: "one line: what do you think is wrong?" });
    const sendIt = async () => {
      const text = input.value.trim();
      if (!text) return;
      try { await api(`/api/lab/${labId}/hypothesis`, { text }); }
      catch (e) { toast(e.message, "bad"); return; }
      hints.append(labHintBlock({ id: "attempt", title: "you tried", body: text }));
      gate.replaceChildren();
      reveal(pendingKind);
    };
    input.addEventListener("keydown", (ev) => { if (ev.key === "Enter") sendIt(); });
    gate.append(el("div", { class: "gate", "data-testid": "lab-gate" },
      el("div", { class: "why", text: "write your hypothesis first" }),
      input, " ",
      el("button", { "data-testid": "btn-lab-hypothesis", text: "record it", onclick: sendIt })));
    input.focus();
  }

  async function reset() {
    closeShell();
    checksBox.replaceChildren();
    scoreLine.textContent = "";
    setStatus("tearing the topology down and rebuilding it", "");
    let out;
    try { out = await api(`/api/lab/${labId}/reset`, {}); }
    catch (e) { setStatus(`reset failed: ${e.message}`, "bad"); return; }
    if (out.phase === "error") { setStatus(`cannot start this lab: ${out.error}`, "bad"); retryStartBtn.hidden = false; return; }
    info = out;
    setStatus(`up: ${info.running.join(", ") || "none"} - fresh topology`, "ok");
    verify();
  }

  async function abandon() {
    closeShell();
    try { await api(`/api/lab/${labId}/abandon`, {}); }
    catch (e) { toast(e.message, "bad"); }
    history.length > 1 ? history.back() : (location.hash = `#/module/${info.module}`);
  }

  /* ---- terminal ---- */

  function closeShell() {
    if (ctx.ws) { try { ctx.ws.close(); } catch (e) {} ctx.ws = null; }
    if (ctx.term) { try { ctx.term.dispose(); } catch (e) {} ctx.term = null; }
    termPanel.hidden = true;
  }

  function openShell() {
    if (info.phase !== "up") {
      setStatus("the lab is not up, nothing to shell into", "warn");
      return;
    }
    closeShell();
    termPanel.hidden = false;
    termPanel.replaceChildren(
      el("div", { id: "term-head" },
        el("span", { text: `shell on ${ctx.node}` }),
        el("span", { class: "dim", text: "ctrl+d or `exit` leaves and re-verifies" }),
        el("button", { style: "margin-left:auto", "data-testid": "btn-close-shell",
          text: "close shell", onclick: () => { closeShell(); verify(); } })),
      el("div", { id: "term-mount" }));
    const mount = document.getElementById("term-mount");
    const term = new Terminal({
      fontFamily: "ui-monospace, Menlo, monospace", fontSize: 14,
      cursorBlink: true,
      theme: { background: "#0c1120", foreground: "#d7dde9", cursor: "#f2a83b" },
    });
    const FitCtor = window.FitAddon && (window.FitAddon.FitAddon || window.FitAddon);
    const fit = FitCtor ? new FitCtor() : null;
    if (fit) term.loadAddon(fit);
    term.open(mount);
    if (fit) fit.fit();
    ctx.term = term;

    const proto = location.protocol === "https:" ? "wss" : "ws";
    const ws = new WebSocket(`${proto}://${location.host}/ws/lab/${labId}/shell/${ctx.node}`);
    ws.binaryType = "arraybuffer";
    ctx.ws = ws;
    ws.onopen = () => {
      ws.send(JSON.stringify({ resize: [term.cols, term.rows] }));
      term.focus();
    };
    ws.onmessage = (ev) => {
      if (typeof ev.data === "string") {
        try {
          const control = JSON.parse(ev.data);
          if (control.error) { toast(control.error, "bad"); }
        } catch (e) {}
        return;
      }
      term.write(new Uint8Array(ev.data));
    };
    ws.onclose = () => {
      if (ctx.ws === ws) {
        closeShell();
        setStatus(`node ${ctx.node} - back from the shell, verifying`, "");
        verify();
      }
    };
    term.onData((d) => { if (ws.readyState === 1) ws.send(new TextEncoder().encode(d)); });
    term.onResize(({ cols, rows }) => {
      if (ws.readyState === 1) ws.send(JSON.stringify({ resize: [cols, rows] }));
    });
    const onWinResize = () => { if (fit) fit.fit(); };
    window.addEventListener("resize", onWinResize);
    const oldLeave = leaveHook;
    leaveHook = () => { window.removeEventListener("resize", onWinResize); if (oldLeave) oldLeave(); };
  }

  /* boot the lab: already up -> just verify; otherwise start it */
  if (info.phase === "up") {
    setStatus(`up: ${info.running.join(", ") || "none"} - open a shell and get to work`, "ok");
    verify();
  } else {
    start();
  }
  refreshHealth();
}

/* ---- stats ----------------------------------------------------------------- */

async function renderStats(seq) {
  const s = await api("/api/stats");
  setClock(s.clock);
  if (stale(seq)) return;
  const stat = (k, v, extra) => el("div", { class: "card stat" },
    el("div", { class: "k", text: k }),
    el("div", { class: "v", html: v + (extra ? ` <small>${extra}</small>` : "") }));
  view.replaceChildren(
    crumbs([["home", "#/"], ["stats", null]]),
    el("h1", { class: "title", text: "stats" }),
    el("div", { class: "stat-grid" },
      stat("TIME ON TASK", s.clock),
      stat("MODULES GREEN", `${s.totals.modules_done}/${s.totals.modules}`),
      stat("ITEMS CORRECT", `${s.correct}/${s.attempts}`,
        `${Math.round(s.accuracy * 100)}% of attempts`),
      stat("ITEMS GREEN", `${s.totals.items_ok}/${s.totals.items}`),
      stat("LABS PASSED", String(s.labs_passed), `${s.labs_clean} with no hint`),
      stat("REVEALS USED", String(s.reveals), `${s.free_hints} free hints left`),
      stat("DRILL QUEUE", String(s.due))),
    el("div", { class: "eyebrow", text: "PER MODULE" }),
    moduleTable(s.modules, "stats-row"),
    el("div", { class: "btnrow" },
      el("button", { "data-testid": "btn-drill", text: "drill the queue",
        onclick: () => { location.hash = "#/drill"; } }),
      el("button", { "data-testid": "btn-export", text: "export progress json",
        onclick: async () => {
          try {
            const out = await api("/api/export", {});
            toast(`exported ${out.path}`, "ok");
          } catch (e) { toast(e.message, "bad"); }
        } })));
}

/* ---- doctor ---------------------------------------------------------------- */

async function renderDoctor(seq) {
  const h = await refreshHealth();
  if (stale(seq)) return;
  if (!h) { showFatal("the app server is not responding"); return; }
  const row = (k, ok, text) => el("div", { class: "doctor-row" },
    el("span", { class: "k", text: k }),
    el("span", { class: ok ? "ok" : "bad", text: ok ? "ok" : "FAIL" }),
    el("span", { text }));
  const buildLog = el("pre", { class: "buildlog", "data-testid": "build-log" });
  buildLog.hidden = true;

  async function pollBuild() {
    let status;
    try { status = await api("/api/build-image", undefined, "GET"); } catch (e) { return; }
    if (status.tail.length || status.running || status.rc !== null) {
      buildLog.hidden = false;
      buildLog.textContent = (status.tail || []).join("\n")
        + (status.running ? "\n... building ..." : `\n[build finished, exit ${status.rc}]`);
    }
    if (status.running) setTimeout(pollBuild, 2000);
    else refreshHealth();
  }

  view.replaceChildren(
    crumbs([["home", "#/"], ["doctor", null]]),
    el("h1", { class: "title", text: "doctor" }),
    el("p", { class: "subtitle",
      text: "preflight for the lab backend. lessons and questions never need docker;"
        + " labs always do." }),
    el("div", { class: "card" },
      row("docker", h.docker_ok, h.docker_ok ? h.docker_detail
        : h.docker_detail + " - labs will not start until it runs"),
      row("lab image", h.image_ok, h.image_ok ? h.image
        : `${h.image} is missing - build it below`),
      el("div", { class: "doctor-row" },
        el("span", { class: "k", text: "labs active" }),
        el("span", { class: "mono", text: h.labs_active.join(", ") || "none" }))),
    el("div", { class: "btnrow" },
      el("button", { "data-testid": "btn-doctor-build",
        text: h.building ? "building..." : "build the lab image",
        disabled: (h.building || !h.docker_ok) ? "1" : null,
        onclick: async () => { await startBuild(); pollBuild(); } }),
      el("button", { "data-testid": "btn-doctor-recheck", text: "re-check",
        onclick: () => render() }),
      el("button", { "data-testid": "btn-doctor-reap", text: "clean up orphan containers",
        onclick: async () => {
          try {
            const out = await api("/api/reap", {});
            toast(`removed ${out.removed} orphan container(s)`, "ok");
          } catch (e) { toast(e.message, "bad"); }
        } })),
    buildLog);
  if (h.building) pollBuild();
}

/* ---- boot ------------------------------------------------------------------- */

refreshHealth();
render();
