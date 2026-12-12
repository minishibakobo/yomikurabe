"use strict";

const STATUS_LABEL = { pending: "未処理", rejected: "却下", filed: "起票済み" };
const S = {
  meta: null,
  chapters: [],
  data: null,
  sel: null,
  anchor: null,
  draft: null,
  finding: null,
  draftToken: 0,
  tops: [],
  askTimer: null,
  loaded: null,
  drafts: [],
  confirmMode: "new",
  filedDrafts: [],
  dirty: false,
  editing: null,
  filed: null,
  diffIdx: -1,
  diffChapter: null,
  diffLines: []
};

const $ = (selector, root = document) => root.querySelector(selector);
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

const TOKEN = document.querySelector('meta[name="yomikurabe-token"]').content;

async function api(path, options) {
  let r;
  try {
    r = await fetch(path, options);
  } catch (e) {
    return { ok: false, status: 0, body: { error: `通信に失敗しました: ${e.message}` } };
  }
  const text = await r.text();
  let body;
  try {
    body = JSON.parse(text);
  } catch (e) {
    body = { error: `HTTP ${r.status}: ${text.slice(0, 300)}` };
  }
  return { ok: r.ok, status: r.status, body };
}

const post = (path, data) =>
  api(path, { method: "POST", headers: { "content-type": "application/json", "X-Yomikurabe-Token": TOKEN }, body: JSON.stringify(data) });

function parseHash() {
  const m = location.hash.match(/^#(\w+)(?::(\d+)(?:-(\d+))?)?$/);
  if (!m) return null;
  const from = m[2] ? Number(m[2]) : null;
  return { id: m[1], from, to: m[3] ? Number(m[3]) : from };
}

function setHash(id, from, to) {
  const h = from == null ? `#${id}` : from === to ? `#${id}:${from}` : `#${id}:${from}-${to}`;
  if (location.hash === h) return false;
  location.hash = h;
  return true;
}

async function loadChapters() {
  const { ok, body } = await api("/chapters");
  const err = $("#issues-error");
  if (!ok) {
    err.hidden = false;
    err.textContent = `章の一覧を取得できませんでした: ${body.error}`;
    return;
  }
  S.meta = body;
  S.chapters = body.chapters;
  $("#rev").textContent = body.rev;
  err.hidden = !body.issues_error;
  if (body.issues_error) {
    const e = body.issues_error;
    err.textContent = e.exitstatus === 0 ? e.stderr : `gh issue list に失敗しました (exit ${e.exitstatus})\n${e.stderr}`;
  }
  renderSidebar();
}

function renderSidebar() {
  const cur = S.data && S.data.id;
  const html = S.chapters.map((c) => {
    if (c.kind === "part") {
      return `<div class="part">${esc(c.id)} ${esc(c.title || "")}</div>`;
    }
    const f = c.pending ? `<span class="count f" title="未処理のfindings">${c.pending}</span>` : "";
    const ch = c.changed ? `<span class="count c" title="原稿が変わった（直された可能性）">${c.changed}</span>` : "";
    const i = c.issue_count ? `<span class="count i" title="issue">${c.issue_count}</span>` : "";
    const sub = c.kind === "chap" ? " sub" : "";
    const active = c.id === cur ? " active" : "";
    return `<a class="ch${sub}${active}" href="#${esc(c.id)}"><span class="id">${esc(c.id)}</span><span class="name">${esc(c.title || "")}</span>${f}${ch}${i}</a>`;
  });
  $("#chapters").innerHTML = html.join("");
  renderChapterIssues();
}

function renderChapterIssues() {
  const box = $("#chapter-issues");
  if (!S.data) {
    box.innerHTML = "";
    return;
  }
  const mentions = S.data.issues.filter((i) => i.mention).length;
  const items = S.data.issues.map((i) => {
    const closed = i.state === "CLOSED" ? " closed" : "";
    const tag = i.mention ? '<span class="mentiontag">言及</span>' : "";
    return `<div class="issue${closed}">${tag}<a href="${esc(i.url)}" target="_blank" rel="noopener">#${i.number}</a> ${esc(i.title)}</div>`;
  });
  const extra = mentions ? `、言及 ${mentions}` : "";
  box.innerHTML = `<h3>${esc(S.data.id)} のissue (${items.length - mentions}${extra})</h3>${items.join("")}`;
}

async function loadChapter(id) {
  const { ok, body } = await api(`/chapters/${encodeURIComponent(id)}`, { headers: { "X-Yomikurabe-Token": TOKEN } });
  if (!ok) {
    $("#content").innerHTML = `<p class="err">${esc(body.error || "読み込みに失敗しました")}</p>`;
    return false;
  }
  S.data = body;
  renderChapter();
  renderSidebar();
  return true;
}

function badgeHtml(b) {
  const state = b.state === "CLOSED" ? "closed" : "open";
  return `<a class="badge${state === "closed" ? " closed" : ""}" href="${esc(b.url)}" target="_blank" rel="noopener" title="#${b.number} ${state}">#${b.number}</a>`;
}

function existingHtml(f) {
  const list = f.existing_issues || [];
  if (!list.length) return "";
  const links = list.map((i) => `<a href="${esc(i.url)}" target="_blank" rel="noopener">#${i.number}（${i.state === "CLOSED" ? "closed" : "open"}）</a>`);
  return `<div class="existing">既存issueあり ${links.join("、")}</div>`;
}

function findingMap() {
  const d = S.data;
  const jaLines = [];
  d.blocks.forEach((b) => b.ja.forEach((l) => jaLines.push(l.line)));
  const set = new Set(jaLines);
  const byLine = {};
  const lost = [...d.unlocated];
  d.findings.forEach((f) => {
    let host = set.has(f.line) ? f.line : jaLines.find((n) => n >= f.line && n <= f.end_line);
    if (host == null) {
      lost.push(f);
      return;
    }
    (byLine[host] = byLine[host] || []).push(f);
  });
  return { byLine, lost };
}

function rowHtml(side, l, extra) {
  const df = S.data.diff || {};
  const added = (df.added || []).includes(l.line);
  const deleted = (df.deleted || []).includes(l.line);
  const cls = `${l.note ? " note" : ""}${added ? " diff" : ""}${deleted ? " diffdel" : ""}`;
  const tag = `${l.note ? '<span class="notetag">訳注</span>' : ""}${deleted ? '<span class="deltag">削除あり</span>' : ""}`;
  return `<div class="row${cls}" data-line="${l.line}" data-side="${side}"><a class="ln" data-line="${l.line}">${l.line}</a><span class="tx">${tag}${l.html}</span>${extra || ""}</div>`;
}

const VERDICT_LABEL = { valid: "妥当", weak: "好みの範囲、または根拠が弱い", wrong: "誤り、またはガイドで決定済み", unknown: "判定不能" };

function verdictOf(f) {
  const v = (S.data.verifications || {})[f.id];
  return v ? v.verdict : null;
}

function markerClass(f) {
  const v = verdictOf(f);
  return `fmark ${f.confidence}${f.status !== "pending" ? " done" : ""}${v ? ` v-${v}` : ""}`;
}

function chapterBarHtml() {
  const df = S.data.diff;
  let info = "";
  if (df && df.error) {
    info = `差分を取れませんでした (exit ${df.error.exitstatus}) ${esc(df.error.stderr)}`;
  } else if (df && df.changed) {
    const del = df.deleted.length ? `、削除あり${df.deleted.length}箇所` : "";
    info = `この章の差分: ${df.added.length}行${del}（${esc(df.base)} → ${esc(df.head)}）`;
  } else if (df) {
    info = `この章の差分: なし（基準 ${esc(df.base)}）`;
  }
  const hasDiff = df && df.changed && !df.error && (df.added.length || df.deleted.length);
  const read = df && (df.changed || df.error) ? '<button type="button" data-act="mark-read">既読にする</button>' : "";
  const next = hasDiff ? '<button type="button" data-act="next-diff">次の差分</button>' : "";
  return `<div class="chapter-bar"><span id="diff-info">${info}</span>${next}${read}<span class="sep"></span><button type="button" data-act="verify-chapter">この章の未処理を照合</button><span id="verify-progress"></span><button type="button" id="btn-verify-cancel" data-act="verify-cancel" hidden>中止</button></div>`;
}

function renderChapter() {
  const d = S.data;
  const { byLine, lost } = findingMap();
  const parts = [chapterBarHtml()];
  if (d.findings_error) parts.push(`<div class="err">${esc(d.findings_error)}</div>`);
  if (lost.length) {
    parts.push(`<div class="unlocated"><h3>原稿が変わった（直された可能性）findings (${lost.length})</h3>${lost.map((f) => findingHtml(f, false)).join("")}</div>`);
  }
  d.blocks.forEach((b) => {
    const en = b.en.map((l) => rowHtml("en", l)).join("");
    const ja = b.ja
      .map((l) => {
        const badges = (d.badges[l.line] || []).map(badgeHtml).join("");
        const marks = (byLine[l.line] || [])
          .map((f) => `<button type="button" class="${markerClass(f)}" data-fid="${esc(f.id)}" title="${esc(f.problem)}"></button>`)
          .join("");
        const moved = (byLine[l.line] || []).some((f) => f.moved) ? '<span class="movedtag">行が移動</span>' : "";
        return rowHtml("ja", l, badges || marks ? `<span class="side">${badges}${moved}${marks}</span>` : "");
      })
      .join("");
    parts.push(`<section class="block" data-index="${b.index}" data-sec="${b.sec}"><div class="col en">${en}</div><div class="col ja">${ja}</div></section>`);
  });
  $("#content").innerHTML = parts.join("");
  S.tops = [...document.querySelectorAll(".block")].map((el) => el.offsetTop);
  const df = d.diff || {};
  S.diffLines = [...new Set([...(df.added || []), ...(df.deleted || [])])].sort((a, b) => a - b);
  if (S.diffChapter !== d.id) S.diffIdx = -1;
  S.diffChapter = d.id;
  highlight();
  updateSticky();
}

function highlight() {
  const sel = S.sel;
  document.querySelectorAll(".block").forEach((el) => {
    let hit = false;
    el.querySelectorAll(".row").forEach((row) => {
      const n = Number(row.dataset.line);
      const on = !!sel && n >= sel.from && n <= sel.to;
      row.classList.toggle("sel", on);
      if (on) hit = true;
    });
    el.querySelectorAll(".row").forEach((row) => {
      row.classList.toggle("pair", hit && !row.classList.contains("sel"));
    });
  });
}

function updateSticky() {
  const d = S.data;
  if (!d) return;
  const main = $("#main");
  const content = $("#content");
  const pos = main.scrollTop + $("#sticky").offsetHeight - content.offsetTop + 1;
  let lo = 0;
  let hi = S.tops.length - 1;
  let idx = 0;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (S.tops[mid] <= pos) {
      idx = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  const block = d.blocks[idx];
  const path = block ? d.sections[block.sec] : [];
  const labels = path.map((h) => h.label);
  const head = labels.length ? labels : [d.title || d.id];
  $("#sticky").innerHTML = `<span class="crumb">${esc(d.id)}</span> ${head.map(esc).join(' <span class="crumb">＞</span> ')}`;
}

async function applyHash() {
  const h = parseHash() || { id: defaultChapter(), from: null, to: null };
  if (!S.data || S.data.id !== h.id) {
    S.draft = null;
    S.sel = null;
    S.finding = null;
    S.anchor = null;
    if (!(await loadChapter(h.id))) return;
    $("#main").scrollTop = 0;
  }
  await setSelection(h.from, h.to, { scroll: true });
}

function defaultChapter() {
  const c = S.chapters.find((x) => x.kind === "chap") || S.chapters.find((x) => x.kind !== "part");
  return c ? c.id : "";
}

async function setSelection(from, to, opts = {}) {
  const prev = S.sel;
  S.sel = from == null ? null : { from: Math.min(from, to), to: Math.max(from, to) };
  S.anchor = S.sel ? S.anchor ?? S.sel.from : null;
  const f = S.filed;
  if (f && !(S.sel && S.data && f.chapter === S.data.id && f.from === S.sel.from && f.to === S.sel.to)) S.filed = null;
  highlight();
  if (!S.sel) {
    showPane(false);
    return;
  }
  if (opts.scroll) {
    const row = document.querySelector(`.row.sel[data-side="ja"]`) || document.querySelector(".row.sel");
    if (row) row.scrollIntoView({ block: "center" });
  }
  const same = prev && prev.from === S.sel.from && prev.to === S.sel.to;
  if (!same || !S.draft) await loadDraft();
}

async function loadDraft() {
  const token = ++S.draftToken;
  const { from, to } = S.sel;
  const { ok, body } = await api(`/draft?chapter=${encodeURIComponent(S.data.id)}&from=${from}&to=${to}`);
  if (token !== S.draftToken) return;
  if (!ok) {
    const l = S.loaded;
    if (l && l.chapter === S.data.id && l.from === from && l.to === to) {
      S.draft = { chapter: l.chapter, from: l.from, to: l.to, file: `${l.chapter}.re`, body: l.body, original: "" };
      fillForm();
      return;
    }
    showPane(false);
    $("#pane-empty").textContent = body.error || "下書きを作れません";
    return;
  }
  S.draft = body;
  const f = S.finding;
  if (f && !(f.line === body.from && f.end_line === body.to)) S.finding = null;
  fillForm();
}

function showPane(on) {
  $("#pane-empty").hidden = on;
  $("#pane-body").hidden = !on;
  if (!on) $("#pane-empty").textContent = "日本語または英語の行番号をクリックして行を選びます。shift+クリックで範囲を広げます。";
}

function fillForm() {
  const d = S.draft;
  showPane(true);
  const e = S.editing;
  if (S.dirty && e) {
    $("#btn-rebuild").hidden = false;
    if (!(e.chapter === d.chapter && e.from === d.from && e.to === d.to)) {
      $("#result").hidden = false;
      $("#result").textContent = "範囲が変わりました。編集中の下書きは保持しています";
    }
    return;
  }
  $("#btn-rebuild").hidden = true;
  $("#range-label").textContent = `${d.file}:${d.from === d.to ? d.from : `${d.from}-${d.to}`}`;
  const title = $("#title");
  const prefix = `[${d.chapter}] `;
  if (!title.value.startsWith(prefix) || S.titleReset) title.value = S.finding ? findingTitle(d.chapter, S.finding) : prefix;
  S.titleReset = false;
  $("#body").value = S.finding ? applyFinding(d.body, S.finding, d.current) : d.body;
  $("#btn-submit").disabled = false;
  $("#preview").hidden = true;
  $("#result").hidden = true;
  const l = S.loaded;
  if (l && !(l.chapter === d.chapter && l.from === d.from && l.to === d.to)) S.loaded = null;
  if (S.loaded) {
    $("#title").value = S.loaded.title;
    $("#body").value = S.loaded.body;
  }
  S.dirty = false;
  const finding = S.finding ? S.finding.id : S.loaded ? S.loaded.finding_id : null;
  S.editing = { chapter: d.chapter, from: d.from, to: d.to, findingId: finding };
  renderToolbar();
  renderFiled();
}

async function rebuildDraft() {
  S.dirty = false;
  S.editing = null;
  S.loaded = null;
  S.finding = null;
  S.titleReset = true;
  await loadDraft();
}

function filedHtml(f) {
  const link = f.url ? `: <a href="${esc(f.url)}" target="_blank" rel="noopener">${esc(f.url)}</a>` : "";
  return `${esc(f.message)}${link}`;
}

function renderFiled() {
  if (!S.filed) return;
  $("#result").hidden = false;
  $("#result").innerHTML = filedHtml(S.filed);
}

const DRAFT_STATUS = { pending: "未送信", failed: "失敗", opened: "GitHubで開いた" };

function renderToolbar() {
  const l = S.loaded;
  $("#saved-draft").hidden = !l;
  $("#btn-submit").disabled = !!l || !!S.filed;
  if (l) {
    const note = l.error && l.error.stderr ? `\n${l.error.stderr}` : "";
    $("#saved-draft-info").textContent = `保存済みの下書き: data/drafts/${l.id}.md（${DRAFT_STATUS[l.status] || l.status}、試行${l.attempts}回）${note}`;
    $("#saved-draft-info").classList.toggle("err", !!(l.error && l.error.uncertain));
  }
}

async function loadOpenDrafts() {
  const r = await api("/drafts");
  if (!r.ok) return;
  S.drafts = r.body.drafts;
  S.filedDrafts = r.body.filed || [];
  const box = $("#open-drafts");
  if (!S.drafts.length) {
    box.innerHTML = "";
    return;
  }
  const items = S.drafts.map((d) => `<a data-draft="${esc(d.id)}" title="${esc(d.id)}">${esc(d.chapter)}:${d.from}-${d.to} ${esc(d.title)} <span class="st">${esc(DRAFT_STATUS[d.status] || d.status)}</span></a>`);
  box.innerHTML = `<h3>未送信の下書き (${S.drafts.length})</h3>${items.join("")}`;
}

function loadSavedDraft(id) {
  const d = S.drafts.find((x) => x.id === id);
  if (!d) return;
  S.loaded = d;
  S.finding = null;
  S.draft = null;
  S.dirty = false;
  S.editing = null;
  S.titleReset = false;
  S.anchor = d.from;
  closePopover();
  setHash(d.chapter, d.from, d.to) || applyHash();
}

const clip = (text, limit = 25) => {
  const chars = [...String(text).replace(/\r?\n/g, " ")];
  return chars.length > limit ? `${chars.slice(0, limit).join("")}…` : chars.join("");
};

function findingTitle(chapter, f) {
  const current = clip(f.current_text);
  const first = f.proposals_text.length ? clip(f.proposals_text[0]) : null;
  return first === null ? `[${chapter}] 「${current}」をより自然な言い回しにしたい` : `[${chapter}] 「${current}」は「${first}」とするほうがよい`;
}

function sectionText(heading, content) {
  return content ? `# ${heading}\n${content}\n` : `# ${heading}\n`;
}

function sentencesOf(line) {
  return line.match(/[^。]*。|[^。]+$/g) || [];
}

function candidateContentLine(current, text) {
  const focus = String(current || "");
  const lines = String(text || "").split("\n");
  const keys = [focus, focus.split(/…|\.\.\./).map((s) => s.trim()).find((s) => s), focus.split("\n")[0]].filter((k) => k);
  for (const key of keys) {
    const line = lines.find((l) => l.includes(key));
    const sentence = line && sentencesOf(line).find((s) => s.includes(key));
    if (!sentence) continue;
    const strip = (s) => (s.endsWith("。") ? s.slice(0, -1) : s);
    if (strip(focus) === strip(sentence)) return `「${clip(focus, 25)}」の文。`;
    return `「${clip(sentence, 40)}」の文のうち、「${clip(focus, 25)}」の箇所。`;
  }
  const first = lines.find((l) => l.trim());
  return first ? `「${clip(first, 40)}」で始まる箇所。` : null;
}

function applyFinding(body, f, currentText) {
  const bullets = f.proposals.map((p) => `- ${p}`).join("\n");
  const locator = candidateContentLine(f.current_text, currentText);
  const withLocator = body.replace(/^(# 内容\n[^\n]*\n)(?:[^\n]+\n)?(\n# 変更案\n\n# 理由\n\n)/, (_, head, rest) => `${head}${locator ? `${locator}\n` : ""}${rest}`);
  return withLocator.replace("# 変更案\n\n# 理由\n\n", () => `${sectionText("変更案", bullets)}\n${sectionText("理由", f.reason || f.problem)}\n`);
}

function onLineClick(line, shift) {
  const d = S.data;
  if (shift && S.anchor != null && S.sel) {
    const from = Math.min(S.anchor, line);
    const to = Math.max(S.anchor, line);
    setHash(d.id, from, to) || applyHash();
  } else {
    S.anchor = line;
    if (!S.dirty) {
      S.titleReset = true;
      S.finding = null;
      S.loaded = null;
    }
    setHash(d.id, line, line) || applyHash();
  }
}

function findingById(id) {
  const d = S.data;
  return d.findings.find((f) => f.id === id) || d.unlocated.find((f) => f.id === id);
}

function findingHtml(f, withDraft) {
  const status = f.status === "filed" ? (f.issue ? `起票済み(#${f.issue})` : "起票済み(番号不明)") : STATUS_LABEL[f.status];
  const props = f.proposals.length ? `<ul>${f.proposals.map((p) => `<li>${esc(p)}</li>`).join("")}</ul>` : "";
  const reason = f.reason ? `<div>issueの理由: ${esc(f.reason)}</div>` : "";
  const note = f.note ? `<div class="meta-line">${esc(f.note)}</div>` : "";
  const orig = f.original ? `<div class="quote">原文: ${esc(f.original)}</div>` : "";
  const lines = f.line == null ? "" : `${f.line}${f.end_line && f.end_line !== f.line ? `-${f.end_line}` : ""}`;
  const v = (S.data.verifications || {})[f.id];
  const verif = v
    ? `<div class="verif v-${esc(v.verdict)}"><b>照合: ${esc(VERDICT_LABEL[v.verdict] || v.verdict)}</b><div>${esc(v.reason)}</div>${v.better_proposal ? `<div class="quote">より良い案: ${esc(v.better_proposal)}</div>` : ""}<div class="meta-line">${esc(v.verified_at)} ・ 原稿 ${esc(v.rev)}</div></div>`
    : "";
  const flags = `${f.changed ? '<span class="flag">原稿が変わった（直された可能性）</span>' : ""}${f.moved ? '<span class="flag">行が移動</span>' : ""}`;
  const restoreBtn = f.status === "rejected" ? `<button type="button" data-act="state" data-state="pending" data-fid="${esc(f.id)}">未処理に戻す</button>` : "";
  const draftBtn = withDraft ? `<button type="button" data-act="draft" data-fid="${esc(f.id)}">この候補で下書き</button>` : "";
  return `<div class="finding" data-fid="${esc(f.id)}">
    <div class="meta-line"><span class="conf ${esc(f.confidence)}">${esc(f.confidence)}</span> ${esc(f.id)} ・ ${lines} ・ ${esc(status)}</div>
    <div class="quote">現状: ${esc(f.current)}</div>${orig}
    ${flags}<div>${esc(f.problem)}</div>${existingHtml(f)}${reason}${props}${note}${verif}<div class="verify-status" data-fid="${esc(f.id)}"></div>
    <div class="buttons">${draftBtn}
      <button type="button" data-act="verify" data-fid="${esc(f.id)}">${v ? "照合し直す" : "原文と照合"}</button>
      <button type="button" data-act="state" data-state="rejected" data-fid="${esc(f.id)}">却下</button>${restoreBtn}
    </div></div>`;
}

function openPopover(f, anchorEl) {
  const pop = $("#popover");
  pop.innerHTML = findingHtml(f, true);
  pop.hidden = false;
  const r = anchorEl.getBoundingClientRect();
  const left = Math.max(8, Math.min(window.innerWidth - 440, r.left - 420));
  const top = Math.max(8, Math.min(window.innerHeight - pop.offsetHeight - 8, r.bottom + 4));
  pop.style.left = `${left}px`;
  pop.style.top = `${top}px`;
  pop.dataset.fid = f.id;
}

function closePopover() {
  $("#popover").hidden = true;
}

async function setFindingState(id, status) {
  const { ok, body } = await post(`/findings/${encodeURIComponent(id)}/state`, { status });
  if (!ok) {
    const where = document.querySelector(`.verify-status[data-fid="${CSS.escape(id)}"]`);
    if (where) where.textContent = body.error;
    return;
  }
  const f = findingById(id);
  f.status = body.state.status;
  f.issue = body.state.issue;
  document.querySelectorAll(`.fmark[data-fid="${CSS.escape(id)}"]`).forEach((el) => el.classList.toggle("done", f.status !== "pending"));
  document.querySelectorAll(`.finding[data-fid="${CSS.escape(id)}"]`).forEach((el) => {
    el.outerHTML = findingHtml(f, !el.closest(".unlocated"));
  });
  await loadChapters();
}

function startDraftFromFinding(f) {
  S.finding = f;
  S.loaded = null;
  S.dirty = false;
  S.editing = null;
  S.titleReset = true;
  S.anchor = f.line;
  S.draft = null;
  closePopover();
  setHash(S.data.id, f.line, f.end_line) || applyHash();
}

function currentPayload() {
  const e = S.editing || {};
  return { chapter: e.chapter, from: e.from, to: e.to, title: $("#title").value, body: $("#body").value, finding_id: e.findingId };
}

function showPreview() {
  const p = $("#preview");
  const { title, body } = currentPayload();
  p.textContent = `${title}\n\n${body}`;
  p.hidden = !p.hidden;
}

function openConfirm(mode) {
  S.confirmMode = mode;
  const { title, body } = currentPayload();
  const refusal = !title.replace(/^\s*\[[^\]]*\]\s*/, "").trim() ? "タイトルに何をするかを書いてください" : !body.trim() ? "本文を書いてください" : null;
  if (refusal) {
    $("#modal").hidden = true;
    $("#result").hidden = false;
    $("#result").textContent = refusal;
    return;
  }
  $("#modal-meta").innerHTML = `開く先: <code>${esc(S.meta.repo)}</code><br>タイトル: <b>${esc(title)}</b>`;
  $("#modal-body").textContent = body;
  $("#modal").hidden = false;
}

const MAX_URL = 8000;

function newIssueUrl(title, body) {
  const base = `https://github.com/${S.meta.repo}/issues/new?title=${encodeURIComponent(title)}`;
  const full = `${base}&body=${encodeURIComponent(body)}`;
  return full.length > MAX_URL ? { url: base, long: true } : { url: full, long: false };
}

function openOnGitHub(title, body) {
  const { url, long } = newIssueUrl(title, body);
  const copied = long ? navigator.clipboard.writeText(body).then(() => true, () => false) : null;
  window.open(url, "_blank", "noopener");
  return copied;
}

function filedMatch(p) {
  return S.filedDrafts.find((d) => d.chapter === p.chapter && d.from === p.from && d.to === p.to && d.title === p.title && d.body === p.body);
}

function markFiled(message, d) {
  const e = S.editing || {};
  S.filed = { chapter: e.chapter, from: e.from, to: e.to, url: d.url, number: d.number, message };
  S.dirty = false;
  $("#result").hidden = false;
  $("#result").innerHTML = filedHtml(S.filed);
  renderToolbar();
}

async function finishOpen(r, copied) {
  const res = $("#result");
  res.hidden = false;
  if (!r.ok && r.body.duplicate) {
    markFiled(r.body.error, r.body);
    return;
  }
  if (!r.ok) {
    res.textContent = `GitHubの画面は開きましたが、下書きの保存に失敗しました: ${r.body.error}`;
    return;
  }
  S.loaded = r.body.draft;
  S.dirty = false;
  const d = r.body.draft;
  const lines = [`GitHubの新規issue画面を開きました。下書きは data/drafts/${d.id}.md に保存済みです。起票したら「再読込」で状態を反映します`];
  if (copied !== null) {
    lines.push(
      (await copied)
        ? "本文が長いためクリップボードにコピーしました。GitHubの本文欄に貼り付けてください"
        : "本文が長いためURLに入れていません。クリップボードへのコピーに失敗したので、本文欄の内容を手でコピーしてください"
    );
  }
  res.textContent = lines.join("\n");
  renderToolbar();
  await loadOpenDrafts();
}

async function submitIssue() {
  $("#modal").hidden = true;
  const p = currentPayload();
  const filed = filedMatch(p);
  if (filed) {
    markFiled("起票済みです", filed);
    return;
  }
  const copied = openOnGitHub(p.title, p.body);
  $("#result").hidden = false;
  $("#result").textContent = "下書きを保存中...";
  await finishOpen(await post("/issues", p), copied);
}

async function retryDraft() {
  $("#modal").hidden = true;
  const p = currentPayload();
  const filed = filedMatch(p);
  if (filed) {
    markFiled("起票済みです", filed);
    return;
  }
  const copied = openOnGitHub(p.title, p.body);
  $("#result").hidden = false;
  $("#result").textContent = "下書きを保存中...";
  await finishOpen(await post(`/drafts/${S.loaded.id}/open`, { title: p.title, body: p.body }), copied);
}

async function saveDraft() {
  const { title, body } = currentPayload();
  const r = await post(`/drafts/${S.loaded.id}`, { title, body });
  $("#result").hidden = false;
  if (!r.ok) {
    $("#result").textContent = r.body.error;
    return;
  }
  S.loaded = r.body.draft;
  S.dirty = false;
  $("#result").textContent = `下書きを保存しました: data/drafts/${S.loaded.id}.md`;
  renderToolbar();
  await loadOpenDrafts();
}

async function discardDraft() {
  const id = S.loaded.id;
  const r = await post(`/drafts/${id}/discard`, {});
  $("#result").hidden = false;
  $("#result").textContent = r.ok ? `下書きを破棄しました（data/drafts/${id}.md は残っています）` : r.body.error;
  if (r.ok) {
    S.loaded = null;
    S.dirty = false;
  }
  renderToolbar();
  await loadOpenDrafts();
}

async function askClaude() {
  if (!S.sel) return;
  const panel = $("#ask-panel");
  panel.hidden = false;
  document.body.classList.add("with-ask");
  if (!S.askTimer) {
    $("#ask-status").textContent = "Claudeに問い合わせ中...";
    $("#ask-output").textContent = "";
  }
  const { ok, body } = await post("/ask", { chapter: S.data.id, from: S.sel.from, to: S.sel.to });
  if (!ok) {
    $("#ask-status").textContent = body.error;
    return;
  }
  clearInterval(S.askTimer);
  $("#ask-status").textContent = "Claudeに問い合わせ中...";
  $("#ask-output").textContent = "";
  const job = body.id;
  S.askTimer = setInterval(async () => {
    const r = await api(`/ask/${job}`);
    if (r.body.status === "running") return;
    clearInterval(S.askTimer);
    S.askTimer = null;
    if (r.body.status === "done") {
      $("#ask-status").textContent = "完了";
      $("#ask-output").textContent = r.body.output;
    } else {
      $("#ask-status").textContent = `失敗 (exit ${r.body.error.exitstatus})`;
      $("#ask-output").textContent = r.body.error.stderr;
    }
  }, 2000);
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function pollJob(id, onTick) {
  for (;;) {
    const r = await api(`/verify/${id}`);
    if (!r.ok) {
      const failed = { status: "error", done: 0, total: 0, error: { exitstatus: null, stderr: r.body.error } };
      onTick(failed);
      return failed;
    }
    onTick(r.body);
    if (r.body.status !== "running") return r.body;
    await sleep(1500);
  }
}

async function refreshVerifications() {
  const r = await api("/verifications");
  if (!r.ok) return;
  S.data.verifications = r.body;
  S.data.findings.forEach((f) => {
    document.querySelectorAll(`.fmark[data-fid="${CSS.escape(f.id)}"]`).forEach((el) => (el.className = markerClass(f)));
  });
  const pop = $("#popover");
  if (!pop.hidden && pop.dataset.fid) {
    const f = findingById(pop.dataset.fid);
    if (f) pop.innerHTML = findingHtml(f, true);
  }
}

async function verifyOne(fid) {
  const statusEl = () => document.querySelector(`.verify-status[data-fid="${CSS.escape(fid)}"]`);
  if (statusEl()) statusEl().textContent = "照合中...";
  const r = await post("/verify", { chapter: S.data.id, finding_id: fid });
  if (!r.ok) {
    if (statusEl()) statusEl().textContent = r.body.error;
    return;
  }
  const job = await pollJob(r.body.id, () => {});
  await refreshVerifications();
  if (job.status === "error" && statusEl()) statusEl().textContent = `照合に失敗しました (exit ${job.error.exitstatus}) ${job.error.stderr}`;
}

async function verifyChapter() {
  const prog = () => $("#verify-progress");
  const r = await post("/verify_chapter", { chapter: S.data.id });
  if (!r.ok) {
    prog().textContent = r.body.error;
    return;
  }
  S.verifyJob = r.body.id;
  if ($("#btn-verify-cancel")) $("#btn-verify-cancel").hidden = false;
  const job = await pollJob(r.body.id, async (j) => {
    if (prog()) prog().textContent = `${j.done}/${j.total}`;
    if (j.done > 0) await refreshVerifications();
  });
  S.verifyJob = null;
  await refreshVerifications();
  if ($("#btn-verify-cancel")) $("#btn-verify-cancel").hidden = true;
  const label = { done: "完了", cancelled: "中止", error: `失敗 (exit ${job.error ? job.error.exitstatus : ""}) ${job.error ? job.error.stderr : ""}` }[job.status];
  if (prog()) prog().textContent = `${job.done}/${job.total} ${label}`;
}

async function cancelVerify() {
  if (S.verifyJob) await post(`/verify/${S.verifyJob}/cancel`, {});
}

function nextDiff() {
  if (!S.diffLines.length) return;
  S.diffIdx = (S.diffIdx + 1) % S.diffLines.length;
  const line = S.diffLines[S.diffIdx];
  const row = document.querySelector(`.row[data-line="${line}"]`);
  if (row) row.scrollIntoView({ block: "center" });
  $("#diff-info").dataset.pos = `${S.diffIdx + 1}/${S.diffLines.length}`;
}

async function markRead() {
  await post(`/chapters/${encodeURIComponent(S.data.id)}/read`, {});
  await loadChapter(S.data.id);
}

async function afterSourceChanged() {
  await loadChapters();
  await loadOpenDrafts();
  if (S.data) await loadChapter(S.data.id);
  if (S.sel && S.dirty) {
    $("#result").hidden = false;
    $("#result").textContent = "原稿が更新されました。下書きは保持しています";
  } else if (S.sel) {
    S.draft = null;
    await loadDraft();
  }
}

async function updateSource() {
  const btn = $("#update-source");
  const out = $("#update-result");
  btn.disabled = true;
  out.hidden = false;
  out.classList.remove("err");
  out.textContent = "更新中...";
  try {
    const r = await post("/source/update", {});
    const b = r.body;
    if (!r.ok) {
      out.classList.add("err");
      out.textContent = b.exitstatus === undefined ? `原稿の更新に失敗しました: ${b.error}` : `原稿の更新に失敗しました (exit ${b.exitstatus})\n${b.stderr}`;
    } else {
      out.textContent = b.before === b.after ? `更新なし（${b.after}）` : `${b.before} → ${b.after}（${b.commits} commits）`;
      await afterSourceChanged();
    }
  } finally {
    btn.disabled = false;
  }
}

async function reloadAll() {
  const btn = $("#reload");
  btn.disabled = true;
  try {
    await post("/reload", {});
    await afterSourceChanged();
  } finally {
    btn.disabled = false;
  }
}

document.addEventListener("click", (e) => {
  const ln = e.target.closest(".ln");
  if (ln) {
    onLineClick(Number(ln.dataset.line), e.shiftKey);
    return;
  }
  const mark = e.target.closest(".fmark");
  if (mark) {
    openPopover(findingById(mark.dataset.fid), mark);
    return;
  }
  const dr = e.target.closest("[data-draft]");
  if (dr) {
    loadSavedDraft(dr.dataset.draft);
    return;
  }
  const act = e.target.closest("[data-act]");
  if (act) {
    const kind = act.dataset.act;
    if (kind === "next-diff") return nextDiff();
    if (kind === "mark-read") return markRead();
    if (kind === "verify-chapter") return verifyChapter();
    if (kind === "verify-cancel") return cancelVerify();
    const f = findingById(act.dataset.fid);
    if (kind === "verify") verifyOne(f.id);
    else if (kind === "draft") startDraftFromFinding(f);
    else setFindingState(f.id, act.dataset.state);
    return;
  }
  if (!e.target.closest("#popover")) closePopover();
});

document.addEventListener("keydown", (e) => {
  if (e.key === "Escape") {
    closePopover();
    $("#modal").hidden = true;
  }
});

$("#main").addEventListener("scroll", () => requestAnimationFrame(updateSticky));
$("#title").addEventListener("input", () => (S.dirty = true));
$("#body").addEventListener("input", () => (S.dirty = true));
$("#draft").addEventListener("submit", (e) => e.preventDefault());
$("#btn-rebuild").addEventListener("click", rebuildDraft);
$("#btn-preview").addEventListener("click", showPreview);
$("#btn-submit").addEventListener("click", () => openConfirm("new"));
$("#btn-retry").addEventListener("click", () => openConfirm("retry"));
$("#btn-save-draft").addEventListener("click", saveDraft);
$("#btn-discard").addEventListener("click", discardDraft);
$("#btn-ask").addEventListener("click", askClaude);
$("#modal-cancel").addEventListener("click", () => ($("#modal").hidden = true));
$("#modal-ok").addEventListener("click", () => (S.confirmMode === "retry" ? retryDraft() : submitIssue()));
$("#reload").addEventListener("click", reloadAll);
$("#update-source").addEventListener("click", updateSource);
window.addEventListener("hashchange", applyHash);

(async function init() {
  await loadChapters();
  await loadOpenDrafts();
  await applyHash();
})();
