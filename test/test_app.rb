require_relative "test_helper"

class TestApp < Test::Unit::TestCase
  include Rack::Test::Methods

  def setup
    @dir = Dir.mktmpdir("yomikurabe-test-")
    @runner = Fixtures.default_runner
    build
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def build
    config = Fixtures.config(data_dir: @dir)
    @services = Yomikurabe::Services.build(config: config, runner: @runner, async: false)
    @services.issues.reload!
    @app = Yomikurabe::App.with_services(@services)
  end

  def app
    @app
  end

  def get(path, params = {}, env = {}, &blk)
    super(path, params, { "HTTP_HOST" => "127.0.0.1:4567" }.merge(env), &blk)
  end

  def post(path, params = {}, env = {}, &blk)
    super(path, params, { "HTTP_HOST" => "127.0.0.1:4567" }.merge(env), &blk)
  end



  def issue_req(extra = {})
    { chapter: "ch01", from: 6, to: 7, title: "[ch01] あい", body: "# 内容\nぬね\n" }.merge(extra)
  end

  def draft_files
    Dir.glob(File.join(@dir, "drafts", "*")).sort
  end

  def post_json(path, data)
    post path, JSON.generate(data), "CONTENT_TYPE" => "application/json", "HTTP_X_YOMIKURABE_TOKEN" => @services.token
  end

  def json
    JSON.parse(last_response.body)
  end

  def write_findings(chapter, list)
    FileUtils.mkdir_p(File.join(@dir, "findings"))
    File.write(File.join(@dir, "findings", "#{chapter}.json"), JSON.generate(list))
  end

  def test_index_page
    get "/"
    assert_true last_response.ok?
    assert_include last_response.body, "yomikurabe"
    assert_include last_response.body, "abc1234"
    assert_include last_response.body, "/app.js"
  end

  def test_static_assets
    get "/app.js"
    assert_true last_response.ok?
    get "/style.css"
    assert_true last_response.ok?
  end

  def test_chapter_list_with_counts
    write_findings("ch02", [{ "id" => "a", "line" => 8, "current" => "ひふへほ、", "problem" => "p", "proposals" => [], "confidence" => "low" }])
    get "/chapters"
    assert_true last_response.ok?
    body = json
    assert_equal ["pr01", "pa01", "ch01", "ch02", "ap01"], body["chapters"].map { |c| c["id"] }
    ch01 = body["chapters"].find { |c| c["id"] == "ch01" }
    ch02 = body["chapters"].find { |c| c["id"] == "ch02" }
    assert_equal [0, 1], [ch01["pending"], ch01["issue_count"]]
    assert_equal [1, 0], [ch02["pending"], ch02["issue_count"]]
    assert_equal "abc1234", body["rev"]
  end

  def test_chapter_json
    get "/chapters/ch01"
    assert_true last_response.ok?
    body = json
    assert_equal "ch01.re", body["file"]
    assert_equal 16, body["blocks"].size
    assert_equal [6, 7], body["blocks"][1]["ja"].map { |l| l["line"] }
    assert_include body["blocks"][1]["ja"][0]["html"], "ヌネノハヒフヘホマミ"
    assert_equal [45], body["issues"].map { |i| i["number"] }
    assert_equal [], body["findings"]
  end

  def test_chapter_issues_list_title_matches_first_then_marked_mentions
    @services.issues.add("number" => 51, "title" => "[ch02] ひふへ", "state" => "OPEN", "url" => "https://github.com/example/book/issues/51", "body" => "x")
    get "/chapters/ch02"
    assert_equal [[51, false], [46, true]], json["issues"].map { |i| [i["number"], i["mention"]] }
    get "/chapters"
    assert_equal 1, json["chapters"].find { |c| c["id"] == "ch02" }["issue_count"]
  end

  def test_chapter_json_unknown
    get "/chapters/ch99"
    assert_equal 404, last_response.status
  end

  def test_chapter_json_carries_the_expanded_current_and_proposals_for_every_finding
    write_findings("ch01", [
      { "id" => "a", "line" => 6, "current" => "あいう1えお。@<w>{foo bar}く", "problem" => "p", "proposals" => ["@<w>{foo bar}かきく"], "confidence" => "low" },
      { "id" => "b", "line" => 6, "current" => "ぱぴぷぺぽぱ@<w>{foo bar}ぎぐげござじ。", "problem" => "p", "proposals" => [], "confidence" => "low" }
    ])
    get "/chapters/ch01"
    all = json["findings"] + json["unlocated"]
    by_id = all.to_h { |f| [f["id"], f] }
    assert_equal ["あいう1えお。@<w>{foo bar}く", "あいう1えお。ヌネノハヒフヘホマミく"], by_id["a"].values_at("current", "current_text")
    assert_equal [["@<w>{foo bar}かきく"], ["ヌネノハヒフヘホマミかきく"]], by_id["a"].values_at("proposals", "proposals_text")
    assert_equal "ぱぴぷぺぽぱヌネノハヒフヘホマミぎぐげござじ。", by_id["b"]["current_text"]
  end

  def test_chapter_json_carries_badges_and_findings
    @services.issues.add(
      "number" => 50, "title" => "t", "state" => "OPEN", "url" => "https://github.com/example/book/issues/50",
      "body" => "# 現状\nあかさたなはまやら。ぬねのはひふへほ、まみむめもやゆよらりるれ。\n"
    )
    write_findings("ch01", [{ "id" => "ch01-035-a", "line" => 35, "current" => "あかさたなはまやら", "problem" => "p", "proposals" => ["ぬ"], "confidence" => "medium" }])
    get "/chapters/ch01"
    body = json
    assert_equal [50], body["badges"]["35"].map { |b| b["number"] }
    assert_equal ["ch01-035-a"], body["findings"].map { |f| f["id"] }
  end

  def test_quoted_fragments_that_hit_more_than_three_lines_of_the_whole_book_mark_nothing
    Dir.mktmpdir("yomikurabe-src-") do |dir|
      common = Array.new(4) { |i| "\n#@# o#{i}\nざじずぜぞだぢ、ほま#{i}。\n" }.join
      rare = Array.new(3) { |i| "\n#@# r#{i}\nづでどなにぬね、ほま#{i}。\n" }.join
      Fixtures.source_with_tail(dir, common + rare)
      config = Yomikurabe::Config.new(source: dir, repo: "example/book", branch: "main", guides: Fixtures::GUIDES, port: 4567, data_dir: @dir)
      @services = Yomikurabe::Services.build(config: config, runner: @runner, async: false)
      @app = Yomikurabe::App.with_services(@services)
      @services.issues.add("number" => 91, "title" => "「ざじずぜぞだぢ」", "state" => "OPEN", "url" => "u91", "body" => "x")
      @services.issues.add("number" => 92, "title" => "「づでどなにぬね」", "state" => "OPEN", "url" => "u92", "body" => "x")
      get "/chapters/ch02"
      marked = json["badges"].select { |_, v| v.any? }.transform_values { |v| v.map { |b| b["number"] } }
      assert_equal [92], marked.values.flatten.uniq
      assert_equal 3, marked.size
    end
  end

  def test_chapter_json_marks_lines_by_reference_and_quote_with_the_state_and_flags_candidates_with_existing_issues
    @services.issues.add("number" => 81, "title" => "[ch02] あい", "state" => "OPEN", "url" => "https://github.com/example/book/issues/81", "body" => "ch02.re:8")
    @services.issues.add("number" => 82, "title" => "「ふへほまみむめもやゆよ」", "state" => "CLOSED", "url" => "https://github.com/example/book/issues/82", "body" => "x")
    @services.issues.add("number" => 83, "title" => "ぬね", "state" => "OPEN", "url" => "https://github.com/example/book/issues/83", "body" => "ch02.re:19")
    write_findings("ch02", [
      { "id" => "a", "line" => 8, "current" => "ひふへほ、", "problem" => "p", "proposals" => [], "confidence" => "low" },
      { "id" => "b", "line" => 19, "current" => "ぎぐげござじ", "problem" => "p", "proposals" => [], "confidence" => "low" },
      { "id" => "c", "line" => 25, "current" => "ずぜそぞただぢ。", "problem" => "p", "proposals" => [], "confidence" => "low" }
    ])
    get "/chapters/ch02"
    badges = json["badges"]
    assert_equal [{ "number" => 81, "state" => "OPEN", "url" => "https://github.com/example/book/issues/81" }], badges["8"]
    assert_equal [{ "number" => 82, "state" => "CLOSED", "url" => "https://github.com/example/book/issues/82" }], badges["9"]
    by_id = json["findings"].to_h { |f| [f["id"], f["existing_issues"].map { |i| [i["number"], i["state"]] }] }
    assert_equal({ "a" => [[81, "OPEN"]], "b" => [[83, "OPEN"]], "c" => [] }, by_id)
    assert_equal "pending", json["findings"].first["status"]
  end

  def test_draft
    get "/draft", chapter: "ch01", from: 6, to: 7
    assert_true last_response.ok?
    assert_equal "[ch01] ", json["title"]
    assert_include json["body"], "（[ch01.re:6-7](https://github.com/example/book/blob/main/ch01.re#L6-L7)）\n「あいう1えお。ヌネノハヒフヘホマミくさしそ。」で始まる箇所。\n"
    assert_not_include json["body"], "abc1234"
    assert_not_include json["body"], "# 原文"
  end

  def test_draft_original_for_original_blank_translation_shape
    get "/draft", chapter: "ch02", from: 13, to: 13
    assert_not_include json["body"], "Zerp."
    get "/chapters/ch02"
    block = json["blocks"].find { |b| b["ja"].any? { |l| l["line"] == 13 } }
    assert_equal [11], block["en"].map { |l| l["line"] }
  end

  def test_draft_original_has_paragraph_without_translator_note
    get "/draft", chapter: "ch02", from: 19, to: 19
    assert_not_include json["body"], "Blorp quib."
    assert_not_include json["body"], "訳注"
  end

  def test_draft_rejects_bad_range

    get "/draft", chapter: "ch01", from: "x", to: 7
    assert_equal 400, last_response.status
    get "/draft", chapter: "ch01", from: 900, to: 901
    assert_equal 404, last_response.status
  end

  def gh_creates
    @runner.calls.select { |c| c[:argv][0, 3] == %w[gh issue create] }
  end

  def test_post_issues_writes_an_opened_draft_and_never_calls_gh_create
    post_json "/issues", issue_req(finding_id: "ch01-035-a")
    assert_true last_response.ok?
    d = json["draft"]
    assert_match(/\A\d{8}-\d{6}-ch01-6-7\z/, d["id"])
    assert_equal ["opened", 1, "ch01-035-a"], d.values_at("status", "attempts", "finding_id")
    assert_equal "# 内容\nぬね\n", File.read(File.join(@dir, "drafts", "#{d["id"]}.md"))
    assert_equal 2, draft_files.size
    assert_empty gh_creates
    assert_nil @services.findings.states["ch01-035-a"]
  end

  def test_post_issues_twice_with_the_same_content_keeps_one_draft
    post_json "/issues", issue_req
    first = json["draft"]["id"]
    post_json "/issues", issue_req
    assert_true last_response.ok?
    assert_equal [first, 2], json["draft"].values_at("id", "attempts")
    assert_equal 2, draft_files.size
  end

  def test_post_issues_of_content_already_filed_is_409_with_the_url
    post_json "/issues", issue_req
    @services.drafts.update(json["draft"]["id"], status: "filed", url: "https://github.com/example/book/issues/9", number: 9)
    post_json "/issues", issue_req
    assert_equal 409, last_response.status
    assert_equal [false, true, "https://github.com/example/book/issues/9", 9], json.values_at("ok", "duplicate", "url", "number")
    assert_equal 2, draft_files.size
    post_json "/issues", issue_req(title: "[ch01] ぬねの")
    assert_true last_response.ok?
  end

  def test_open_route_rewrites_the_draft_and_counts_the_attempt
    post_json "/issues", issue_req
    id = json["draft"]["id"]
    post_json "/drafts/#{id}/open", { title: "[ch01] まみむめ", body: "まみむめも\n" }
    assert_true last_response.ok?
    assert_equal ["opened", 2, "[ch01] まみむめ", "まみむめも\n"], json["draft"].values_at("status", "attempts", "title", "body")
    assert_equal "まみむめも\n", File.read(File.join(@dir, "drafts", "#{id}.md"))
    assert_empty gh_creates
  end

  def test_open_route_refuses_filed_discarded_and_unknown_drafts
    post_json "/issues", issue_req
    id = json["draft"]["id"]
    @services.drafts.update(id, status: "discarded")
    post_json "/drafts/#{id}/open", { title: "[ch01] t", body: "b" }
    assert_equal 409, last_response.status
    post_json "/drafts/nope/open", { title: "[ch01] t", body: "b" }
    assert_equal 404, last_response.status
  end

  def test_drafts_list_has_opened_drafts_and_the_filed_ones_apart
    post_json "/issues", issue_req
    opened = json["draft"]["id"]
    post_json "/issues", issue_req(title: "[ch01] ぬ", body: "のはひふ\n")
    @services.drafts.update(json["draft"]["id"], status: "filed", url: "u", number: 3)
    get "/drafts"
    assert_equal [opened], json["drafts"].map { |d| d["id"] }
    assert_equal [["ch01", 6, 7, "[ch01] ぬ", "のはひふ\n", "u", 3]], json["filed"].map { |d| d.values_at("chapter", "from", "to", "title", "body", "url", "number") }
  end

  def test_discard_marks_discarded_and_keeps_files
    post_json "/issues", issue_req
    id = json["draft"]["id"]
    post_json "/drafts/#{id}/discard", {}
    assert_true last_response.ok?
    assert_equal "discarded", json["draft"]["status"]
    assert_equal 2, draft_files.size
    get "/drafts"
    assert_equal [], json["drafts"]
    post_json "/drafts/#{id}/open", { title: "t", body: "b" }
    assert_equal 409, last_response.status
  end

  def test_saved_draft_text_can_be_edited_while_opened
    post_json "/issues", issue_req
    id = json["draft"]["id"]
    post_json "/drafts/#{id}", { title: "[ch01] まみむめ", body: "まみむめも\n" }
    assert_true last_response.ok?
    assert_equal ["opened", "まみむめも\n"], @services.drafts.find(id).values_at("status", "body")
  end

  def test_write_failure_returns_an_error_and_writes_no_draft
    blocker = File.join(@dir, "blocker")
    File.write(blocker, "x")
    config = Fixtures.config(data_dir: blocker)
    @services = Yomikurabe::Services.build(config: config, runner: @runner, async: false)
    @app = Yomikurabe::App.with_services(@services)
    post_json "/issues", issue_req
    assert_equal 500, last_response.status
    assert_include json["error"], "書き出しに失敗"
  end

  def build_with_issue_list
    @issue_list = []
    @runner = Fixtures::FakeRunner.new do |argv, _|
      argv[0, 3] == %w[gh issue list] ? Yomikurabe::Result.new(JSON.generate(@issue_list), "", 0) : Yomikurabe::Result.new("abc1234\n", "", 0)
    end
    build
  end

  def test_reload_marks_an_opened_draft_filed_when_the_issue_now_exists_and_files_the_finding
    build_with_issue_list
    post_json "/issues", issue_req(finding_id: "ch01-006-a")
    id = json["draft"]["id"]
    link = "[ch01.re:6-7](https://github.com/example/book/blob/main/ch01.re#L6-L7)"
    @issue_list = [{ "number" => 61, "title" => "[ch01] あい", "state" => "OPEN", "url" => "https://github.com/example/book/issues/61", "body" => "# 内容\n（#{link}）\n" }]
    post_json "/reload", {}
    assert_true last_response.ok?
    saved = @services.drafts.find(id)
    assert_equal ["filed", 61, "https://github.com/example/book/issues/61"], saved.values_at("status", "number", "url")
    assert_equal({ "status" => "filed", "issue" => 61 }, @services.findings.states["ch01-006-a"])
    get "/drafts"
    assert_equal [], json["drafts"]
  end

  def test_reload_issues_reconciles_too_so_startup_and_reload_share_one_path
    build_with_issue_list
    post_json "/issues", issue_req
    id = json["draft"]["id"]
    @issue_list = [{ "number" => 62, "title" => "[ch01] あい", "state" => "CLOSED", "url" => "u", "body" => "x /blob/main/ch01.re#L6-L7 y" }]
    @services.reload_issues!
    assert_equal ["filed", 62], @services.drafts.find(id).values_at("status", "number")
  end

  def test_source_update_reconciles_opened_drafts_as_well
    build_with_issue_list
    post_json "/issues", issue_req
    id = json["draft"]["id"]
    @issue_list = [{ "number" => 63, "title" => "[ch01] あい", "state" => "OPEN", "url" => "u", "body" => "/blob/main/ch01.re#L6-L7" }]
    @services.source.define_singleton_method(:pull_ff_only) { { ok: true, before: "a", after: "b", commits: 1 } }
    post_json "/source/update", {}
    assert_true last_response.ok?
    assert_equal "filed", @services.drafts.find(id)["status"]
  end

  def test_post_issues_requires_chapter_and_range
    post_json "/issues", { title: "t", body: "b" }
    assert_equal 404, last_response.status
    post_json "/issues", issue_req(from: "x")
    assert_equal 400, last_response.status
  end


  def test_post_issues_requires_title_and_body
    post_json "/issues", issue_req(title: "  ")
    assert_equal 400, last_response.status
  end

  def test_post_issues_rejects_non_json
    post "/issues", "not json", "CONTENT_TYPE" => "application/json", "HTTP_X_YOMIKURABE_TOKEN" => @services.token
    assert_equal 400, last_response.status
  end

  def test_finding_state_update
    post_json "/findings/ch01-035-a/state", { status: "rejected" }
    assert_true last_response.ok?
    assert_equal "rejected", @services.findings.states["ch01-035-a"]["status"]
    post_json "/findings/ch01-035-a/state", { status: "nonsense" }
    assert_equal 400, last_response.status
  end

  def test_finding_state_adopted_is_refused_and_not_saved
    post_json "/findings/ch01-035-a/state", { status: "adopted" }
    assert_equal 400, last_response.status
    assert_nil @services.findings.states["ch01-035-a"]
  end

  def test_index_page_always_explains_what_the_title_should_say
    get "/"
    assert_include last_response.body, "何をどう変えるとよいかを書きます（例: [ch02] 「A」は「B」とするほうがよい）"
  end

  def test_draft_body_has_the_four_sections_in_order
    get "/draft", chapter: "ch01", from: 6, to: 7
    assert_equal %w[内容 変更案 理由 現状], json["body"].scan(/^# (.+)$/).flatten
    assert_include json["body"], "# 変更案\n\n# 理由\n\n# 現状\n"
  end

  def test_reload_refetches_issues
    before = @runner.calls.count { |c| c[:argv][0, 3] == %w[gh issue list] }
    post_json "/reload", {}
    assert_true last_response.ok?
    assert_equal before + 1, @runner.calls.count { |c| c[:argv][0, 3] == %w[gh issue list] }
  end

  def test_ask_and_poll
    @runner = Fixtures::FakeRunner.new do |argv, _|
      case argv[0]
      when "claude" then Yomikurabe::Result.new("ぬねのは", "", 0)
      when "gh" then Yomikurabe::Result.new("[]", "", 0)
      else Yomikurabe::Result.new("abc1234\n", "", 0)
      end
    end
    build
    post_json "/ask", { chapter: "ch01", from: 6, to: 7 }
    assert_true last_response.ok?
    id = json["id"]
    get "/ask/#{id}"
    assert_equal ["done", "ぬねのは"], [json["status"], json["output"]]
    claude = @runner.calls.find { |c| c[:argv][0] == "claude" }
    assert_include claude[:argv], "-p"
    assert_true claude[:opts][:chdir].start_with?("/tmp/")
  end

  def test_chapter_json_records_base_once_and_returns_diff_rows
    File.write(File.join(@dir, "reading.json"), JSON.generate("ch02" => "0000000")) if (FileUtils.mkdir_p(@dir) || true)
    get "/chapters/ch02"
    diff = json["diff"]
    assert_equal ["0000000", "abc1234", true, [8, 19], [11]], diff.values_at("base", "head", "changed", "added", "deleted")
    get "/chapters/ch01", {}, "HTTP_X_YOMIKURABE_TOKEN" => @services.token
    assert_equal ["abc1234", false, []], json["diff"].values_at("base", "changed", "added")
    assert_equal "abc1234", JSON.parse(File.read(File.join(@dir, "reading.json")))["ch01"]
  end

  def test_mark_read_moves_base_to_current_rev
    File.write(File.join(@dir, "reading.json"), JSON.generate("ch02" => "0000000"))
    post_json "/chapters/ch02/read", {}
    assert_true last_response.ok?
    assert_equal "abc1234", JSON.parse(File.read(File.join(@dir, "reading.json")))["ch02"]
    get "/chapters/ch02"
    assert_false json["diff"]["changed"]
  end

  def test_source_update_reports_revs_and_reloads_issues
    revs = %w[aaa1111 bbb2222 bbb2222]
    @runner = Fixtures::FakeRunner.new do |argv, _|
      case Fixtures.git_sub(argv)
      when "rev-parse" then Yomikurabe::Result.new("#{revs.shift}\n", "", 0)
      when "pull" then Yomikurabe::Result.new("Fast-forward\n", "", 0)
      when "rev-list" then Yomikurabe::Result.new("3\n", "", 0)
      else Yomikurabe::Result.new(argv[2] == "list" ? "[]" : "", "", 0)
      end
    end
    build
    before = @runner.calls.count { |c| c[:argv][0, 3] == %w[gh issue list] }
    post_json "/source/update", {}
    assert_true last_response.ok?
    assert_equal ["aaa1111", "bbb2222", 3], json.values_at("before", "after", "commits")
    assert_equal before + 1, @runner.calls.count { |c| c[:argv][0, 3] == %w[gh issue list] }
  end

  def test_source_update_failure_shows_exit_status_and_stderr
    @runner = Fixtures::FakeRunner.new do |argv, _|
      Fixtures.git_sub(argv) == "pull" ? Yomikurabe::Result.new("", "error: Your local changes would be overwritten", 1) : Yomikurabe::Result.new(argv[2] == "list" ? "[]" : "abc1234\n", "", 0)
    end
    build
    post_json "/source/update", {}
    assert_equal 502, last_response.status
    assert_equal [1, "error: Your local changes would be overwritten"], json.values_at("exitstatus", "stderr")
  end

  def test_chapter_list_counts_changed_findings
    write_findings("ch02", [
      { "id" => "a", "line" => 8, "current" => "ひふへほ、", "problem" => "p", "proposals" => [], "confidence" => "low" },
      { "id" => "b", "line" => 9, "current" => "ばびぶべぼぱぴぷぺぽ。", "problem" => "p", "proposals" => [], "confidence" => "low" }
    ])
    get "/chapters"
    ch02 = json["chapters"].find { |c| c["id"] == "ch02" }
    assert_equal [2, 1], [ch02["pending"], ch02["changed"]]
  end

  def claude_runner(reply)
    Fixtures::FakeRunner.new do |argv, _|
      case argv[0]
      when "claude" then Yomikurabe::Result.new(reply, "", 0)
      when "gh" then Yomikurabe::Result.new("[]", "", 0)
      else Yomikurabe::Result.new("abc1234\n", "", 0)
      end
    end
  end

  def test_verify_single_saves_and_appears_in_chapter_json
    @runner = claude_runner('{"verdict":"wrong","reason":"ふへほま","better_proposal":""}')
    build
    write_findings("ch02", [{ "id" => "ch02-008-a", "line" => 8, "current" => "ひふへほ、", "problem" => "p", "proposals" => ["ぬ"], "confidence" => "high" }])
    post_json "/verify", { chapter: "ch02", finding_id: "ch02-008-a" }
    assert_true last_response.ok?
    job = json
    assert_equal ["done", 1, 1], job.values_at("status", "done", "total")
    get "/verify/#{job["id"]}"
    assert_equal "done", json["status"]
    get "/chapters/ch02"
    assert_equal "wrong", json["verifications"]["ch02-008-a"]["verdict"]
    assert_equal "wrong", JSON.parse(File.read(File.join(@dir, "verifications.json")))["ch02-008-a"]["verdict"]
  end

  def test_verify_chapter_and_cancel_routes
    @runner = claude_runner('{"verdict":"valid","reason":"r"}')
    build
    write_findings("ch02", [
      { "id" => "a", "line" => 8, "current" => "ひふへほ、", "problem" => "p", "proposals" => [], "confidence" => "high" },
      { "id" => "b", "line" => 9, "current" => "ふへほま", "problem" => "p", "proposals" => [], "confidence" => "high" }
    ])
    post_json "/verify_chapter", { chapter: "ch02" }
    assert_equal ["done", 2, 2], json.values_at("status", "done", "total")
    post_json "/verify/#{json["id"]}/cancel", {}
    assert_true last_response.ok?
    post_json "/verify/nope/cancel", {}
    assert_equal 404, last_response.status
  end

  def test_verify_unknown_finding_is_404
    @runner = claude_runner("{}")
    build
    post_json "/verify", { chapter: "ch02", finding_id: "nope" }
    assert_equal 404, last_response.status
  end

  def test_ask_unknown_job

    get "/ask/nope"
    assert_equal 404, last_response.status
  end
end
