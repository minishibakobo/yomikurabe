"use strict";

const assert = require("node:assert/strict");
const { loadApp } = require("./dom");

const CHAPTER = {
  id: "ch01", title: "ぬ", file: "ch01.re", rev: "abc1234", sections: [[{ label: "ぬ" }]], blocks: [],
  findings: [], unlocated: [], issues: [], badges: {}, diff: null, verifications: {}, issues_error: null, findings_error: null
};
const URL_OK = "https://example.test/issues/1";
const NOTICE = "GitHubで起票済みか確かめてから再送すること";

function route(overrides = {}) {
  return (call) => {
    const path = call.url.split("?")[0];
    const handler = overrides[`${call.method} ${path}`];
    if (handler) return handler(call);
    if (call.method === "GET" && path === "/chapters") {
      return { status: 200, body: { rev: "abc1234", repo: "example/book", chapters: [{ id: "ch01", kind: "chap", title: "ぬ", pending: 0, changed: 0, issue_count: 0 }] } };
    }
    if (call.method === "GET" && path === "/chapters/ch01") return { status: 200, body: CHAPTER };
    if (call.method === "GET" && path === "/drafts") return { status: 200, body: { drafts: [], filed: [] } };
    if (call.method === "GET" && path === "/draft") {
      const q = new URL(call.url, "http://x").searchParams;
      const from = Number(q.get("from"));
      const to = Number(q.get("to"));
      const body = `# 内容\nぬね ${from}-${to}\n\n# 変更案\n\n# 理由\n\n# 現状\nぬ${from}\n`;
      return { status: 200, body: { chapter: "ch01", file: "ch01.re", from, to, title: "[ch01] ", original: `EN${from}`, body } };
    }
    if (call.method === "POST" && path === "/issues") {
      return { status: 200, body: { ok: true, draft: { id: "d1", status: "opened", attempts: 1, chapter: call.body.chapter, from: call.body.from, to: call.body.to, title: call.body.title, body: call.body.body, finding_id: call.body.finding_id, error: null } } };
    }
    return { status: 404, body: { error: `unrouted ${call.method} ${call.url}` } };
  };
}

async function start(overrides) {
  const app = loadApp(route(overrides));
  await app.settle();
  return app;
}

async function fillIn(app, from, to) {
  await app.evaluate(`setSelection(${from}, ${to})`);
  app.el("#title").value = "[ch01] ぬ";
  app.el("#body").value = "ぬね";
}

const scenarios = {
  async the_open_button_opens_the_new_issue_page_before_any_request_and_then_saves_the_draft() {
    const app = await start();
    await fillIn(app, 6, 7);
    app.el("#title").value = "[ch01] 「A」は「B」とするほうがよい";
    app.el("#body").value = "# 内容\nぬね & ほま\n";
    const before = app.calls.length;
    const pending = app.evaluate("submitIssue()");
    assert.equal(app.opens.length, 1);
    assert.deepEqual(app.opens[0], {
      url: `https://github.com/example/book/issues/new?title=${encodeURIComponent("[ch01] 「A」は「B」とするほうがよい")}&body=${encodeURIComponent("# 内容\nぬね & ほま\n")}`,
      target: "_blank",
      features: "noopener",
      callsBefore: before
    });
    await pending;
    const post = app.calls.find((c) => c.method === "POST" && c.url === "/issues");
    assert.deepEqual([post.body.chapter, post.body.from, post.body.to, post.body.body], ["ch01", 6, 7, "# 内容\nぬね & ほま\n"]);
    assert.ok(app.el("#result").textContent.includes("GitHubの新規issue画面を開きました"));
    assert.equal(app.el("#saved-draft").hidden, false);
    assert.ok(app.el("#saved-draft-info").textContent.includes("GitHubで開いた"));
    assert.deepEqual(app.alerts, []);
  },

  async a_url_over_8000_characters_opens_with_the_title_only_and_copies_the_body() {
    const app = await start();
    await fillIn(app, 6, 7);
    const body = "あ".repeat(3000);
    app.el("#title").value = "[ch01] ぬね";
    app.el("#body").value = body;
    const pending = app.evaluate("submitIssue()");
    assert.equal(app.opens.length, 1);
    assert.equal(app.opens[0].url, `https://github.com/example/book/issues/new?title=${encodeURIComponent("[ch01] ぬね")}`);
    assert.deepEqual(app.clips, [body]);
    await pending;
    assert.ok(app.el("#result").textContent.includes("本文が長いためクリップボードにコピーしました。GitHubの本文欄に貼り付けてください"));
  },

  async a_url_of_exactly_8000_characters_still_carries_the_body() {
    const app = await start();
    await fillIn(app, 6, 7);
    const prefix = "https://github.com/example/book/issues/new?title=" + encodeURIComponent("[ch01] ぬ") + "&body=";
    app.el("#title").value = "[ch01] ぬ";
    app.el("#body").value = "a".repeat(8000 - prefix.length);
    app.evaluate("submitIssue()");
    assert.equal(app.opens[0].url.length, 8000);
    assert.deepEqual(app.clips, []);
    app.opens.length = 0;
    app.el("#body").value = "a".repeat(8001 - prefix.length);
    app.evaluate("submitIssue()");
    assert.ok(!app.opens[0].url.includes("&body="));
    assert.equal(app.clips.length, 1);
  },

  async content_already_filed_is_not_opened_and_shows_the_existing_url() {
    const filed = { chapter: "ch01", from: 6, to: 7, title: "[ch01] ぬ", body: "ぬね", url: "https://example.test/issues/9", number: 9 };
    const app = await start({ "GET /drafts": () => ({ status: 200, body: { drafts: [], filed: [filed] } }) });
    await fillIn(app, 6, 7);
    await app.evaluate("submitIssue()");
    assert.equal(app.opens.length, 0);
    assert.ok(!app.calls.some((c) => c.method === "POST" && c.url === "/issues"));
    assert.ok(app.el("#result").innerHTML.includes("起票済みです"));
    assert.ok(app.el("#result").innerHTML.includes("https://example.test/issues/9"));
  },

  async a_server_side_duplicate_shows_the_existing_url_and_keeps_open_disabled() {
    const app = await start({
      "POST /issues": () => ({ status: 409, body: { ok: false, duplicate: true, error: "起票済みです", url: "https://example.test/issues/9", number: 9 } })
    });
    await fillIn(app, 6, 7);
    await app.evaluate("submitIssue()");
    assert.ok(app.el("#result").innerHTML.includes("https://example.test/issues/9"));
    assert.equal(app.el("#btn-submit").disabled, true);
  },

  async reopening_a_saved_draft_opens_github_again_with_the_edited_text_and_records_it() {
    const saved = { id: "d9", chapter: "ch01", from: 6, to: 7, title: "[ch01] ぱぴぷぺぽ", body: "ぱぴぷぺぽぱ\n", status: "opened", attempts: 1, error: null, finding_id: null };
    const app = await start({
      "GET /drafts": () => ({ status: 200, body: { drafts: [saved], filed: [] } }),
      "POST /drafts/d9/open": (call) => ({ status: 200, body: { ok: true, draft: { ...saved, ...call.body, attempts: 2 } } })
    });
    app.evaluate('loadSavedDraft("d9")');
    app.ctx.window.fire("hashchange");
    await app.settle();
    assert.ok(app.el("#saved-draft-info").textContent.includes("GitHubで開いた"));
    app.el("#body").value = "まみむめも\n";
    const pending = app.evaluate("retryDraft()");
    assert.equal(app.opens.length, 1);
    assert.equal(app.opens[0].url, `https://github.com/example/book/issues/new?title=${encodeURIComponent("[ch01] ぱぴぷぺぽ")}&body=${encodeURIComponent("まみむめも\n")}`);
    await pending;
    const post = app.calls.find((c) => c.url === "/drafts/d9/open");
    assert.deepEqual([post.body.title, post.body.body], ["[ch01] ぱぴぷぺぽ", "まみむめも\n"]);
    assert.equal(app.calls.filter((c) => c.url === "/drafts/d9/retry").length, 0);
  },

  async the_sidebar_lists_opened_drafts_and_the_buttons_say_open_on_github() {
    const fs = require("node:fs");
    const path = require("node:path");
    const erb = fs.readFileSync(path.join(__dirname, "..", "..", "views", "index.erb"), "utf8");
    assert.ok(erb.includes('id="btn-retry" type="button" class="primary">GitHubで開き直す<'));
    assert.ok(erb.includes('id="modal-ok" type="button" class="primary">GitHubで開く<'));
    assert.ok(!erb.includes("起票する"));
    assert.ok(!erb.includes("DRY RUN"));
    const opened = { id: "d9", chapter: "ch01", from: 6, to: 7, title: "[ch01] ぬ", body: "b", status: "opened", attempts: 1, error: null };
    const app = await start({ "GET /drafts": () => ({ status: 200, body: { drafts: [opened], filed: [] } }) });
    assert.ok(app.el("#open-drafts").innerHTML.includes("GitHubで開いた"));
    assert.ok(app.el("#open-drafts").innerHTML.includes('data-draft="d9"'));
  },

  async line_badges_link_to_the_issue_and_show_closed_ones_differently() {
    const block = { index: 0, sec: 0, en: [{ line: 7, html: "E", note: false }], ja: [{ line: 8, html: "ぬ", note: false }] };
    const badges = { 8: [{ number: 5, state: "OPEN", url: "https://example.test/issues/5" }, { number: 6, state: "CLOSED", url: "https://example.test/issues/6" }] };
    const app = await start({ "GET /chapters/ch01": () => ({ status: 200, body: { ...CHAPTER, blocks: [block], badges } }) });
    const html = app.el("#content").innerHTML;
    assert.ok(html.includes('<a class="badge" href="https://example.test/issues/5" target="_blank" rel="noopener" title="#5 open">#5</a>'));
    assert.ok(html.includes('<a class="badge closed" href="https://example.test/issues/6" target="_blank" rel="noopener" title="#6 closed">#6</a>'));
  },

  async a_candidate_with_existing_issues_says_so_with_links_and_states() {
    const app = await start();
    const f = '{ id: "f1", line: 8, end_line: 8, current: "c", problem: "p", proposals: [], confidence: "high", status: "pending"';
    const html = app.evaluate(`findingHtml(${f}, existing_issues: [{ number: 5, state: "OPEN", url: "https://example.test/issues/5" }, { number: 6, state: "CLOSED", url: "https://example.test/issues/6" }] }, true)`);
    assert.ok(html.includes("既存issueあり"));
    assert.ok(html.includes('<a href="https://example.test/issues/5" target="_blank" rel="noopener">#5（open）</a>'));
    assert.ok(html.includes('<a href="https://example.test/issues/6" target="_blank" rel="noopener">#6（closed）</a>'));
    assert.ok(html.indexOf("p</div>") < html.indexOf("既存issueあり"));
    const none = app.evaluate(`findingHtml(${f}, existing_issues: [] }, true)`);
    assert.ok(!none.includes("既存issueあり"));
    const absent = app.evaluate(`findingHtml(${f} }, true)`);
    assert.ok(!absent.includes("既存issueあり"));
  },

  async the_frontend_has_no_gh_dry_run_or_sending_state() {
    const fs = require("node:fs");
    const path = require("node:path");
    const js = fs.readFileSync(path.join(__dirname, "..", "..", "public", "app.js"), "utf8");
    assert.ok(!/dry_run|DRY RUN|S\.sending|"sending"|\/retry/.test(js));
  },

  async pressing_enter_in_the_form_does_not_submit_it() {
    const app = await start();
    const event = app.el("#draft").fire("submit");
    assert.equal(event.defaultPrevented, true);
  },

  async changing_the_range_keeps_edited_text_and_says_so() {
    const app = await start();
    await app.evaluate("setSelection(6, 7)");
    app.el("#title").value = "[ch01] ばびぶべぼ";
    app.el("#body").value = "ばびぶべぼぱ";
    app.el("#body").fire("input");
    await app.evaluate("setSelection(8, 8)");
    assert.equal(app.el("#title").value, "[ch01] ばびぶべぼ");
    assert.equal(app.el("#body").value, "ばびぶべぼぱ");
    assert.ok(app.el("#result").textContent.includes("範囲が変わりました。編集中の下書きは保持しています"));
    const payload = app.evaluate("currentPayload()");
    assert.deepEqual([payload.chapter, payload.from, payload.to, payload.body], ["ch01", 6, 7, "ばびぶべぼぱ"]);
  },

  async changing_the_range_without_edits_loads_the_new_draft() {
    const app = await start();
    await app.evaluate("setSelection(6, 7)");
    await app.evaluate("setSelection(8, 8)");
    assert.ok(app.el("#body").value.includes("ぬね 8-8"));
    assert.equal(app.el("#result").hidden, true);
  },

  async rebuilding_discards_the_edits_and_follows_the_new_range() {
    const app = await start();
    await app.evaluate("setSelection(6, 7)");
    app.el("#body").value = "ばびぶべぼぱ";
    app.el("#body").fire("input");
    await app.evaluate("setSelection(8, 8)");
    await app.el("#btn-rebuild").fire("click");
    await app.settle();
    assert.ok(app.el("#body").value.includes("ぬね 8-8"));
    const payload = app.evaluate("currentPayload()");
    assert.deepEqual([payload.from, payload.to], [8, 8]);
  },

  async starting_a_draft_from_a_finding_replaces_edited_text() {
    const finding = { id: "f1", line: 8, end_line: 8, current: "c", current_text: "c", problem: "p", proposals: ["ぬX"], proposals_text: ["ぬX"], confidence: "high", status: "pending", moved: false };
    const app = await start({ "GET /chapters/ch01": () => ({ status: 200, body: { ...CHAPTER, findings: [finding] } }) });
    await app.evaluate("setSelection(6, 7)");
    app.el("#body").value = "ばびぶべぼぱ";
    app.el("#body").fire("input");
    app.evaluate('startDraftFromFinding(findingById("f1"))');
    app.ctx.window.fire("hashchange");
    await app.settle();
    assert.ok(app.el("#body").value.includes("- ぬX"));
    const payload = app.evaluate("currentPayload()");
    assert.deepEqual([payload.from, payload.to, payload.finding_id], [8, 8, "f1"]);
  },

  async chapter_get_carries_the_token() {
    const app = await start();
    const get = app.calls.find((c) => c.method === "GET" && c.url === "/chapters/ch01");
    assert.ok(get);
    assert.equal(get.headers["X-Yomikurabe-Token"], "tok-123");
  },

  async refused_second_ask_leaves_the_running_one_alone_and_shows_the_reason() {
    let asks = 0;
    const app = await start({
      "POST /ask": () => (++asks === 1 ? { status: 200, body: { id: "j1", status: "running" } } : { status: 409, body: { ok: false, error: "Claudeに問い合わせ中です" } })
    });
    await app.evaluate("setSelection(6, 7)");
    await app.evaluate("askClaude()");
    const running = app.evaluate("S.askTimer");
    assert.ok(running);
    await app.evaluate("askClaude()");
    assert.ok(!app.timers.cleared.includes(running));
    assert.equal(app.evaluate("S.askTimer"), running);
    assert.ok(app.el("#ask-status").textContent.includes("Claudeに問い合わせ中です"));
  },

  async a_pending_candidate_has_exactly_the_draft_verify_and_reject_buttons() {
    const app = await start();
    const html = app.evaluate('findingHtml({ id: "f1", line: 8, end_line: 8, current: "c", problem: "p", proposals: [], confidence: "high", status: "pending" }, true)');
    const labels = [...html.matchAll(/<button[^>]*>([^<]*)<\/button>/g)].map((m) => m[1].trim());
    assert.deepEqual(labels, ["この候補で下書き", "原文と照合", "却下"]);
  },

  async a_verified_candidate_offers_to_verify_again() {
    const app = await start();
    app.evaluate('S.data.verifications = { f1: { verdict: "valid", reason: "r", verified_at: "t", rev: "abc" } }');
    const html = app.evaluate('findingHtml({ id: "f1", line: 8, end_line: 8, current: "c", problem: "p", proposals: [], confidence: "high", status: "pending" }, true)');
    const labels = [...html.matchAll(/<button[^>]*>([^<]*)<\/button>/g)].map((m) => m[1].trim());
    assert.deepEqual(labels, ["この候補で下書き", "照合し直す", "却下"]);
  },

  async only_a_rejected_candidate_offers_to_put_it_back_to_pending() {
    const app = await start();
    const html = (status) => app.evaluate(`findingHtml({ id: "f1", line: 8, end_line: 8, current: "c", problem: "p", proposals: [], confidence: "high", status: "${status}" }, true)`);
    const labels = (h) => [...h.matchAll(/<button[^>]*>([^<]*)<\/button>/g)].map((m) => m[1].trim());
    assert.deepEqual(labels(html("rejected")), ["この候補で下書き", "原文と照合", "却下", "未処理に戻す"]);
    assert.ok(!labels(html("filed")).includes("未処理に戻す"));
    assert.ok(!labels(html("pending")).includes("未処理に戻す"));
  },

  async the_adopted_status_no_longer_exists_in_the_labels() {
    const app = await start();
    assert.deepEqual(Object.keys(app.evaluate("STATUS_LABEL")), ["pending", "rejected", "filed"]);
    assert.ok(!app.evaluate("findingHtml").toString().includes("adopted"));
  },

  async a_draft_from_a_finding_fills_proposals_and_reason_and_names_the_change_in_the_title() {
    const finding = {
      id: "f1", line: 8, end_line: 8, current: "ぬねのは、", current_text: "ぬねのは、", problem: "ふへほまみむめもや。", proposals: ["ほまみむ", "ぬ2"], proposals_text: ["ほまみむ", "ぬ2"],
      confidence: "high", status: "pending", moved: false, note: "ひふへ"
    };
    const app = await start({ "GET /chapters/ch01": () => ({ status: 200, body: { ...CHAPTER, findings: [finding] } }) });
    app.evaluate('startDraftFromFinding(findingById("f1"))');
    app.ctx.window.fire("hashchange");
    await app.settle();
    assert.equal(app.el("#title").value, "[ch01] 「ぬねのは、」は「ほまみむ」とするほうがよい");
    const body = app.el("#body").value;
    assert.ok(body.includes("# 変更案\n- ほまみむ\n- ぬ2\n\n# 理由\nふへほまみむめもや。\n\n# 現状\nぬ8\n"));
    assert.ok(!body.includes("ひふへ"));
    assert.deepEqual([...body.matchAll(/^# (.+)$/gm)].map((m) => m[1]), ["内容", "変更案", "理由", "現状"]);
  },

  async a_draft_from_a_finding_with_a_reason_puts_the_reason_in_the_reason_section() {
    const finding = {
      id: "f1", line: 8, end_line: 8, current: "ぬねのは、", current_text: "ぬねのは、", problem: "ふへほまみむめもや。", proposals: ["ほまみむ"], proposals_text: ["ほまみむ"],
      reason: "「ほまみむ」めもや、ゆよらりるれろわをん。", confidence: "high", status: "pending", moved: false
    };
    const app = await start({ "GET /chapters/ch01": () => ({ status: 200, body: { ...CHAPTER, findings: [finding] } }) });
    app.evaluate('startDraftFromFinding(findingById("f1"))');
    app.ctx.window.fire("hashchange");
    await app.settle();
    const body = app.el("#body").value;
    assert.ok(body.includes("# 理由\n「ほまみむ」めもや、ゆよらりるれろわをん。\n\n# 現状\n"));
    assert.ok(!body.includes("ふへほまみむめもや。"));
  },

  async a_finding_html_shows_the_issue_reason_after_the_problem_only_when_present() {
    const app = await start();
    const withReason = app.evaluate('findingHtml({ id: "f1", line: 8, end_line: 8, current: "c", problem: "ふへほま。", reason: "みむめも。", proposals: [], confidence: "high", status: "pending" }, true)');
    assert.ok(withReason.includes("issueの理由: みむめも。"));
    assert.ok(withReason.indexOf("ふへほま。") < withReason.indexOf("issueの理由: みむめも。"));
    const without = app.evaluate('findingHtml({ id: "f1", line: 8, end_line: 8, current: "c", problem: "ふへほま。", proposals: [], confidence: "high", status: "pending" }, true)');
    assert.ok(!without.includes("issueの理由"));
  },

  async a_draft_from_a_finding_names_the_sentence_and_the_part_in_the_content_section() {
    const current = "なにぬねのはひふへほ、";
    const text = "ふへほまみ。なにぬねのはひふへほ、ヌネノハヒフヘホマミみむめもや。ゆよらりる。";
    const finding = { id: "f1", line: 8, end_line: 8, current, current_text: current, problem: "p", proposals: ["ぬ"], proposals_text: ["ぬ"], confidence: "high", status: "pending", moved: false };
    const app = await start({
      "GET /chapters/ch01": () => ({ status: 200, body: { ...CHAPTER, findings: [finding] } }),
      "GET /draft": () => ({ status: 200, body: { chapter: "ch01", file: "ch01.re", from: 8, to: 8, title: "[ch01] ", current: text, original: "EN", body: `# 内容\n\`ch01\` の「ぬ」（[ch01.re:8](https://github.com/example/book/blob/main/ch01.re#L8)）\n「${text}」で始まる箇所。\n\n# 変更案\n\n# 理由\n\n# 現状\n${text}\n` } })
    });
    app.evaluate('startDraftFromFinding(findingById("f1"))');
    app.ctx.window.fire("hashchange");
    await app.settle();
    const body = app.el("#body").value;
    assert.ok(body.startsWith("# 内容\n`ch01` の「ぬ」（[ch01.re:8](https://github.com/example/book/blob/main/ch01.re#L8)）\n「なにぬねのはひふへほ、ヌネノハヒフヘホマミみむめもや。」の文のうち、「なにぬねのはひふへほ、」の箇所。\n\n# 変更案\n- ぬ\n"));
    assert.ok(!body.includes("で始まる箇所"));
  },

  async content_line_for_a_candidate_covers_whole_sentence_long_text_and_fallback() {
    const app = await start();
    const line = (current, text) => app.evaluate(`candidateContentLine(${JSON.stringify(current)}, ${JSON.stringify(text)})`);
    assert.equal(line("ぬねのは、", "ふへ。ぬねのは、"), "「ぬねのは、」の文。");
    const sentence = "あ".repeat(45) + "。";
    assert.equal(line("あ".repeat(30), sentence), `「${"あ".repeat(40)}…」の文のうち、「${"あ".repeat(25)}…」の箇所。`);
    assert.equal(line("ひふへほ、…ぺぽぱぴぷぺ…", "ひふへほ、ほまみぺぽぱぴぷぺそ。"), "「ひふへほ、ほまみぺぽぱぴぷぺそ。」の文のうち、「ひふへほ、…ぺぽぱぴぷぺ…」の箇所。");
    assert.equal(line("あいう。\nえおか。", "あいう。\nえおか。"), "「あいう。」の文のうち、「あいう。 えおか。」の箇所。");
    assert.equal(line("ぱぴぷぺぽぱ", "ぐげござじず。\nえおか"), "「ぐげござじず。」で始まる箇所。");
    assert.equal(line("ぱぴぷぺぽぱ", ""), null);
  },

  async a_draft_from_a_finding_keeps_a_content_without_a_second_line_when_there_is_no_japanese() {
    const finding = { id: "f1", line: 8, end_line: 8, current: "c", current_text: "c", problem: "p", proposals: ["ぬ"], proposals_text: ["ぬ"], confidence: "high", status: "pending", moved: false };
    const app = await start({
      "GET /chapters/ch01": () => ({ status: 200, body: { ...CHAPTER, findings: [finding] } }),
      "GET /draft": () => ({ status: 200, body: { chapter: "ch01", file: "ch01.re", from: 8, to: 8, title: "[ch01] ", current: "", original: "EN", body: "# 内容\nぬねのは\n\n# 変更案\n\n# 理由\n\n# 現状\n" } })
    });
    app.evaluate('startDraftFromFinding(findingById("f1"))');
    app.ctx.window.fire("hashchange");
    await app.settle();
    assert.ok(app.el("#body").value.startsWith("# 内容\nぬねのは\n\n# 変更案\n- ぬ\n"));
  },

  async a_title_made_from_a_candidate_uses_the_expanded_texts_while_the_body_keeps_the_raw_proposals() {
    const text = "ばびぶべぼぱヌネノハヒフヘホマミぴぷぺぽぱぴ、ふへほまみ。";
    const finding = {
      id: "f1", line: 8, end_line: 8, current: "ばびぶべぼぱ@<w>{foo bar}ぴぷぺ", current_text: "ばびぶべぼぱヌネノハヒフヘホマミぴぷぺ", problem: "p",
      proposals: ["@<w>{baz qux}ぬねの"], proposals_text: ["ヤユヨワヲンヴヵヶぬねの"], confidence: "high", status: "pending", moved: false
    };
    const app = await start({
      "GET /chapters/ch01": () => ({ status: 200, body: { ...CHAPTER, findings: [finding] } }),
      "GET /draft": () => ({ status: 200, body: { chapter: "ch01", file: "ch01.re", from: 8, to: 8, title: "[ch01] ", current: text, original: "EN", body: `# 内容\nぬねのは\n「${text}」で始まる箇所。\n\n# 変更案\n\n# 理由\n\n# 現状\n${text}\n` } })
    });
    app.evaluate('startDraftFromFinding(findingById("f1"))');
    app.ctx.window.fire("hashchange");
    await app.settle();
    assert.equal(app.el("#title").value, "[ch01] 「ばびぶべぼぱヌネノハヒフヘホマミぴぷぺ」は「ヤユヨワヲンヴヵヶぬねの」とするほうがよい");
    const body = app.el("#body").value;
    assert.ok(body.includes("# 変更案\n- @<w>{baz qux}ぬねの\n"));
    assert.ok(body.includes("「ばびぶべぼぱヌネノハヒフヘホマミぴぷぺぽぱぴ、ふへほまみ。」の文のうち、「ばびぶべぼぱヌネノハヒフヘホマミぴぷぺ」の箇所。"));
    assert.ok(!app.el("#title").value.includes("@<"));
    assert.ok(!body.split("# 変更案")[0].includes("@<"));
  },

  async a_candidate_without_proposals_gets_a_review_title() {
    const finding = { id: "f1", line: 8, end_line: 8, current: "ぬねのは、", current_text: "ぬねのは、", problem: "p", proposals: [], proposals_text: [], confidence: "high", status: "pending", moved: false };
    const app = await start({ "GET /chapters/ch01": () => ({ status: 200, body: { ...CHAPTER, findings: [finding] } }) });
    app.evaluate('startDraftFromFinding(findingById("f1"))');
    app.ctx.window.fire("hashchange");
    await app.settle();
    assert.equal(app.el("#title").value, "[ch01] 「ぬねのは、」をより自然な言い回しにしたい");
    assert.ok(app.el("#body").value.includes("# 変更案\n\n# 理由\np\n"));
  },

  async long_current_and_proposal_are_cut_to_25_characters_and_newlines_become_spaces() {
    const app = await start();
    const long = "あ".repeat(30);
    const title = app.evaluate(`findingTitle("ch01", { current_text: "${long}", proposals_text: ["い".repeat(26)] })`);
    assert.equal(title, `[ch01] 「${"あ".repeat(25)}…」は「${"い".repeat(25)}…」とするほうがよい`);
    const exact = app.evaluate(`findingTitle("ch01", { current_text: "${"あ".repeat(25)}", proposals_text: ["x"] })`);
    assert.equal(exact, `[ch01] 「${"あ".repeat(25)}」は「x」とするほうがよい`);
    const lines = app.evaluate('findingTitle("ch01", { current_text: "あいう\\nえおか", proposals_text: ["ぬ\\nえ"] })');
    assert.equal(lines, "[ch01] 「あいう えおか」は「ぬ え」とするほうがよい");
    const none = app.evaluate(`findingTitle("ch01", { current_text: "${long}", proposals_text: [] })`);
    assert.equal(none, `[ch01] 「${"あ".repeat(25)}…」をより自然な言い回しにしたい`);
  },

  async a_draft_without_a_candidate_has_only_the_chapter_prefix_and_empty_sections() {
    const app = await start();
    await app.evaluate("setSelection(6, 7)");
    assert.equal(app.el("#title").value, "[ch01] ");
    assert.ok(app.el("#body").value.includes("# 変更案\n\n# 理由\n\n# 現状\nぬ6\n"));
  },

  async an_empty_title_is_refused_on_screen_before_the_confirmation_opens() {
    const app = await start();
    await app.evaluate("setSelection(6, 7)");
    app.el("#modal").hidden = true;
    app.el("#title").value = "[ch01]  ";
    app.el("#body").value = "ぬね";
    const before = app.calls.length;
    app.evaluate('openConfirm("new")');
    assert.equal(app.el("#modal").hidden, true);
    assert.equal(app.el("#result").hidden, false);
    assert.equal(app.el("#result").textContent, "タイトルに何をするかを書いてください");
    assert.equal(app.calls.length, before);
    assert.deepEqual(app.alerts, []);
    app.el("#title").value = "";
    app.evaluate('openConfirm("retry")');
    assert.equal(app.el("#modal").hidden, true);
    assert.equal(app.el("#result").textContent, "タイトルに何をするかを書いてください");
    assert.deepEqual(app.alerts, []);
  },

  async an_empty_body_is_refused_on_screen_before_the_confirmation_opens() {
    const app = await start();
    await app.evaluate("setSelection(6, 7)");
    app.el("#modal").hidden = true;
    app.el("#title").value = "[ch01] 「A」は「B」とするほうがよい";
    app.el("#body").value = "  ";
    app.evaluate('openConfirm("new")');
    assert.equal(app.el("#modal").hidden, true);
    assert.equal(app.el("#result").hidden, false);
    assert.equal(app.el("#result").textContent, "本文を書いてください");
    assert.deepEqual(app.alerts, []);
  },

  async a_title_that_says_what_to_change_opens_the_confirmation_with_the_full_text() {
    const app = await start();
    await app.evaluate("setSelection(6, 7)");
    app.el("#modal").hidden = true;
    app.el("#title").value = "[ch01] 「A」は「B」とするほうがよい";
    app.evaluate('openConfirm("new")');
    assert.equal(app.el("#modal").hidden, false);
    assert.ok(app.el("#modal-meta").innerHTML.includes("[ch01] 「A」は「B」とするほうがよい"));
    assert.ok(app.el("#modal-body").textContent.includes("# 現状\nぬ6"));
    assert.deepEqual(app.alerts, []);
  },

  async the_original_is_not_part_of_the_issue_body_and_the_toggle_is_gone() {
    const fs = require("node:fs");
    const path = require("node:path");
    const root = path.join(__dirname, "..", "..");
    const js = fs.readFileSync(path.join(root, "public", "app.js"), "utf8");
    const erb = fs.readFileSync(path.join(root, "views", "index.erb"), "utf8");
    assert.ok(!js.includes("toggleOriginal"));
    assert.ok(!js.includes("include-original"));
    assert.ok(!js.includes("include_original"));
    assert.ok(!erb.includes("include-original"));
    assert.ok(!erb.includes("原文を含める"));
    const app = await start();
    await app.evaluate("setSelection(6, 7)");
    assert.ok(!app.calls.some((c) => c.url.includes("include_original")));
    assert.ok(!app.el("#body").value.includes("# 原文"));
  },

  async a_failed_state_change_is_shown_on_screen_without_alert() {
    const finding = { id: "f1", line: 8, end_line: 8, current: "c", current_text: "c", problem: "p", proposals: [], proposals_text: [], confidence: "high", status: "pending", moved: false };
    const app = await start({
      "GET /chapters/ch01": () => ({ status: 200, body: { ...CHAPTER, findings: [finding] } }),
      "POST /findings/f1/state": () => ({ status: 400, body: { ok: false, error: "statusが不正です" } })
    });
    await app.evaluate('setFindingState("f1", "rejected")');
    assert.deepEqual(app.alerts, []);
    assert.equal(app.el('.verify-status[data-fid="f1"]').textContent, "statusが不正です");
  },

  async opening_a_saved_draft_shows_the_saved_title_and_body_as_they_are() {
    const saved = {
      id: "d9", chapter: "ch01", from: 6, to: 7, title: "[ch01] ぱぴぷぺぽ", body: "# 内容\nぱぴぷぺぽぱ\n\n# 現状\nぬ\n\n# 変更案\n- ぬねの\n",
      status: "failed", attempts: 1, error: null, finding_id: null
    };
    const app = await start({ "GET /drafts": () => ({ status: 200, body: { drafts: [saved] } }) });
    app.evaluate('loadSavedDraft("d9")');
    app.ctx.window.fire("hashchange");
    await app.settle();
    assert.equal(app.el("#title").value, saved.title);
    assert.equal(app.el("#body").value, saved.body);
  },

  async the_frontend_never_calls_alert_or_confirm() {
    const fs = require("node:fs");
    const path = require("node:path");
    const source = fs.readFileSync(path.join(__dirname, "..", "..", "public", "app.js"), "utf8");
    assert.ok(!/\b(alert|confirm)\s*\(/.test(source));
  }
};

module.exports = scenarios;
