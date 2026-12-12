require_relative "test_helper"

class TestReview < Test::Unit::TestCase
  include Rack::Test::Methods

  HOST = "127.0.0.1:4567".freeze

  def setup
    @dir = Dir.mktmpdir("yomikurabe-test-")
    @runner = Fixtures.default_runner
    build
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def build(async: false)
    config = Fixtures.config(data_dir: @dir)
    @services = Yomikurabe::Services.build(config: config, runner: @runner, async: async)
    @services.issues.reload!
    @app = Yomikurabe::App.with_services(@services)
  end

  def app
    @app
  end

  def token
    @services.token
  end

  def post_api(path, data, headers = {})
    env = { "CONTENT_TYPE" => "application/json", "HTTP_HOST" => HOST, "HTTP_X_YOMIKURABE_TOKEN" => token }.merge(headers)
    post path, data.is_a?(String) ? data : JSON.generate(data), env
  end

  def get_api(path, params = {}, headers = {})
    get path, params, { "HTTP_HOST" => HOST }.merge(headers)
  end

  def json
    JSON.parse(last_response.body)
  end

  def issue_req(extra = {})
    { chapter: "ch01", from: 6, to: 7, title: "[ch01] ぬ", body: "# 内容\nぬね\n" }.merge(extra)
  end

  def creates
    @runner.calls.select { |c| c[:argv][0, 3] == %w[gh issue create] }
  end

  def draft_files
    Dir.glob(File.join(@dir, "drafts", "*"))
  end

  def write_findings(chapter, list)
    FileUtils.mkdir_p(File.join(@dir, "findings"))
    File.write(File.join(@dir, "findings", "#{chapter}.json"), JSON.generate(list))
  end

  def test_cross_origin_text_plain_post_is_rejected_and_has_no_effect
    post "/issues", JSON.generate(issue_req), { "CONTENT_TYPE" => "text/plain", "HTTP_ORIGIN" => "http://evil.example", "HTTP_HOST" => HOST }
    assert_equal 403, last_response.status
    assert_empty draft_files
    assert_empty creates
  end

  def test_text_plain_with_valid_token_is_rejected
    post_api "/issues", issue_req, { "CONTENT_TYPE" => "text/plain" }
    assert_equal 403, last_response.status
    assert_empty draft_files
  end

  def test_missing_and_wrong_token_are_rejected
    post_api "/issues", issue_req, { "HTTP_X_YOMIKURABE_TOKEN" => nil }
    assert_equal 403, last_response.status
    post_api "/issues", issue_req, { "HTTP_X_YOMIKURABE_TOKEN" => "wrong" }
    assert_equal 403, last_response.status
    assert_empty draft_files
  end

  def test_foreign_origin_with_valid_token_is_rejected
    post_api "/issues", issue_req, { "HTTP_ORIGIN" => "http://evil.example" }
    assert_equal 403, last_response.status
    post_api "/issues", issue_req, { "HTTP_ORIGIN" => "http://127.0.0.1:9999" }
    assert_equal 403, last_response.status
  end

  def test_same_origin_with_token_is_accepted
    post_api "/issues", issue_req, { "HTTP_ORIGIN" => "http://127.0.0.1:4567" }
    assert_equal 200, last_response.status
    post_api "/issues", issue_req, { "HTTP_ORIGIN" => "http://localhost:4567", "HTTP_HOST" => "localhost:4567" }
    assert_equal 200, last_response.status
  end

  def test_host_mismatch_is_rejected_for_get_and_post
    get "/chapters", {}, { "HTTP_HOST" => "evil.example:4567" }
    assert_equal 403, last_response.status
    get "/", {}, { "HTTP_HOST" => "127.0.0.1:9999" }
    assert_equal 403, last_response.status
    post_api "/issues", issue_req, { "HTTP_HOST" => "rebind.example" }
    assert_equal 403, last_response.status
  end

  def test_index_embeds_the_token
    get_api "/"
    assert_include last_response.body, token
  end

  def test_every_state_changing_route_requires_the_token
    routes = [
      "/issues", "/drafts/x", "/drafts/x/open", "/drafts/x/discard", "/source/update", "/verify", "/verify_chapter",
      "/verify/x/cancel", "/ask", "/findings/x/state", "/chapters/ch01/read", "/reload"
    ]
    routes.each do |path|
      post path, "{}", { "CONTENT_TYPE" => "application/json", "HTTP_HOST" => HOST }
      assert_equal 403, last_response.status, path
    end
    assert_empty @runner.calls.select { |c| %w[pull create claude].any? { |w| c[:argv].include?(w) } }
  end

  def test_unexpected_exception_is_returned_as_json
    @runner = Fixtures::FakeRunner.new do |argv, _|
      raise "boom" if argv[0, 3] == %w[gh issue list] && @armed
      Fixtures.default_runner.call(argv)
    end
    build
    @armed = true
    post_api "/reload", {}
    assert_equal 500, last_response.status
    assert_match(%r{\Aapplication/json}, last_response.content_type)
    assert_equal [false, "RuntimeError: boom"], [json["ok"], json["error"]]
  end

  def test_non_hash_json_body_is_400
    post_api "/issues", "[1,2]"
    assert_equal 400, last_response.status
    post_api "/findings/a/state", "\"str\""
    assert_equal 400, last_response.status
  end


  def test_corrupt_state_file_does_not_break_chapter_pages
    File.write(File.join(@dir, "state.json"), "{broken")
    write_findings("ch01", [{ "id" => "a", "line" => 6, "current" => "あいう1えお", "proposals" => [], "confidence" => "low" }])
    get_api "/chapters"
    assert_equal 200, last_response.status
    get_api "/chapters/ch01"
    assert_equal 200, last_response.status
    assert_include json["findings_error"], "state.json"
  end

  def test_corrupt_reading_and_verifications_files_do_not_break_chapter_pages
    File.write(File.join(@dir, "reading.json"), "{broken")
    File.write(File.join(@dir, "verifications.json"), "{broken")
    get_api "/chapters/ch01"
    assert_equal 200, last_response.status
    assert_include json["findings_error"], "reading.json"
    assert_include json["findings_error"], "verifications.json"
  end

  def test_asker_and_verifier_threads_end_in_error_state_when_the_runner_raises
    runner = Fixtures::FakeRunner.new { raise "kaboom" }
    source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: Fixtures.default_runner)
    asker = Yomikurabe::Asker.new(source: source, source_root: "/src/book", guides: Fixtures::GUIDES, runner: runner, async: true)
    job = asker.start("ch01", 6, 7)
    job.thread.join
    assert_equal ["error", "RuntimeError: kaboom"], [job.status, job.error[:stderr]]

    write_findings("ch02", [{ "id" => "a", "line" => 8, "current" => "ひふへほ、", "problem" => "p", "proposals" => [], "confidence" => "high" }])
    findings = Yomikurabe::Findings.new(@dir)
    store = Yomikurabe::Verifications.new(File.join(@dir, "verifications.json"))
    verifier = Yomikurabe::Verifier.new(source: source, findings: findings, store: store, runner: runner, root: "/src/book", guides: Fixtures::GUIDES, async: true)
    vjob = verifier.start_chapter("ch02")
    vjob.thread.join
    assert_equal ["error", "RuntimeError: kaboom"], [vjob.status, vjob.error[:stderr]]
    assert_false verifier.busy?
  end

  def assert_restricted_claude_call(call)
    argv = call[:argv]
    assert_equal "claude", argv[0]
    assert_include argv, "-p"
    assert_equal "Read", argv[argv.index("--tools") + 1]
    deny = argv[(argv.index("--disallowedTools") + 1)..].take_while { |a| !a.start_with?("--") }
    assert_equal %w[Bash Edit MultiEdit NotebookEdit WebFetch WebSearch Write], deny.sort
    assert_equal "project,local", argv[argv.index("--setting-sources") + 1]
    %w[--restricted --strict-mcp-config --no-session-persistence].each { |flag| assert_include argv, flag }
    assert_equal "Read", argv[argv.index("--allowedTools") + 1]
    assert_equal "/src/book", argv[argv.index("--add-dir") + 1]
    assert_empty argv.select { |a| a.include?("aaa.md") || a.include?("レビュワー") }
    assert_include call[:opts][:stdin_data], "/src/book/aaa.md"
    assert_equal({ "ANTHROPIC_API_KEY" => nil, "CLAUDECODE" => nil }, call[:opts][:env])
  end

  def test_claude_for_ask_is_restricted_and_gets_the_prompt_on_stdin
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new("ok", "", 0) }
    source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: Fixtures.default_runner)
    Yomikurabe::Asker.new(source: source, source_root: "/src/book", guides: Fixtures::GUIDES, runner: runner, async: false).start("ch01", 6, 7)
    assert_restricted_claude_call(runner.calls.first)
  end

  def test_claude_for_verification_is_restricted_and_gets_the_prompt_on_stdin
    write_findings("ch02", [{ "id" => "a", "line" => 8, "current" => "ひふへほ、", "problem" => "p", "proposals" => [], "confidence" => "high" }])
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new('{"verdict":"valid","reason":"r"}', "", 0) }
    source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: Fixtures.default_runner)
    store = Yomikurabe::Verifications.new(File.join(@dir, "verifications.json"))
    verifier = Yomikurabe::Verifier.new(source: source, findings: Yomikurabe::Findings.new(@dir), store: store, runner: runner, root: "/src/book", guides: Fixtures::GUIDES, async: false)
    verifier.start_one("ch02", "a")
    assert_restricted_claude_call(runner.calls.first)
  end

  def test_system_runner_turns_any_system_call_error_into_a_result
    r = Yomikurabe::SystemRunner.new.call(["/etc/hosts"])
    assert_equal 126, r.exitstatus
    assert_include r.stderr, "EACCES"
  end

  def test_system_runner_passes_stdin
    r = Yomikurabe::SystemRunner.new.call(["/bin/cat"], stdin_data: "ぬねのはひ\n" * 20000)
    assert_equal "ぬねのはひ\n" * 20000, r.stdout
  end

  def test_rev_is_read_fresh_every_time
    revs = %w[aaa1111 bbb2222]
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new("#{revs.shift || "ccc3333"}\n", "", 0) }
    source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: runner)
    assert_equal %w[aaa1111 bbb2222 ccc3333], [source.rev, source.rev, source.rev]
  end

  def test_concurrent_draft_creation_gives_distinct_ids_and_intact_bodies
    drafts = Yomikurabe::Drafts.new(File.join(@dir, "d"), clock: -> { Time.new(2026, 11, 7, 12, 0, 0) })
    made = 12.times.map { |i| Thread.new { drafts.create(chapter: "ch01", from: 1, to: 1, title: "t#{i}", body: "ぬね#{i}\n") } }.map(&:value)
    assert_equal 12, made.map { |d| d["id"] }.uniq.size
    made.each { |d| assert_equal "ぬね#{d["title"][1..]}\n", File.read(drafts.md_path(d["id"])) }
  end

  def test_concurrent_store_writes_lose_nothing
    store = Yomikurabe::Verifications.new(File.join(@dir, "v.json"))
    16.times.map { |i| Thread.new { store.set("f#{i}", { "verdict" => "valid" }) } }.each(&:join)
    assert_equal 16, store.all.size
    reading = Yomikurabe::Reading.new(File.join(@dir, "r.json"))
    16.times.map { |i| Thread.new { reading.ensure_base("ch#{i}", "abc") } }.each(&:join)
    assert_equal 16, JSON.parse(File.read(File.join(@dir, "r.json"))).size
  end

  def test_second_chapter_verification_while_one_is_running_is_refused
    write_findings("ch02", [{ "id" => "a", "line" => 8, "current" => "ひふへほ、", "problem" => "p", "proposals" => [], "confidence" => "high" }])
    gate = Queue.new
    runner = Fixtures::FakeRunner.new do
      gate.pop
      Yomikurabe::Result.new('{"verdict":"valid","reason":"r"}', "", 0)
    end
    source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: Fixtures.default_runner)
    store = Yomikurabe::Verifications.new(File.join(@dir, "verifications.json"))
    verifier = Yomikurabe::Verifier.new(source: source, findings: Yomikurabe::Findings.new(@dir), store: store, runner: runner, root: "/src/book", guides: Fixtures::GUIDES, async: true)
    first = verifier.start_chapter("ch02")
    assert_equal :busy, verifier.start_chapter("ch02")
    assert_equal :busy, verifier.start_one("ch02", "a")
    gate << :go
    first.thread.join
    assert_equal "done", first.status
  end

  def test_invalid_findings_are_excluded_and_reported
    write_findings("ch02", [
      { "id" => "ok", "line" => 8, "current" => "ひふへほ、", "problem" => "p", "proposals" => ["ぬ"], "confidence" => "high" },
      { "id" => "bad-line", "line" => "8", "current" => "ひふへほ、", "proposals" => [], "confidence" => "high" },
      { "id" => "bad-conf", "line" => 8, "current" => "ひふへほ、", "proposals" => [], "confidence" => "urgent" },
      { "id" => "bad-props", "line" => 8, "current" => "ひふへほ、", "proposals" => "ぬ", "confidence" => "low" },
      { "id" => "bad-end", "line" => 8, "end_line" => "9", "current" => "ひふへほ、", "proposals" => [], "confidence" => "low" },
      { "line" => 8, "current" => "ひふへほ、", "proposals" => [], "confidence" => "low" },
      "not an object"
    ])
    get_api "/chapters"
    assert_equal 200, last_response.status
    assert_equal 1, json["chapters"].find { |c| c["id"] == "ch02" }["pending"]
    get_api "/chapters/ch02"
    assert_equal 200, last_response.status
    assert_equal ["ok"], json["findings"].map { |f| f["id"] }
    %w[bad-line bad-conf bad-props bad-end].each { |id| assert_include json["findings_error"], "#{id}:" }
  end


  def test_git_commands_ignore_user_gitconfig
    runner = Fixtures::FakeRunner.new { |argv, _| Yomikurabe::Result.new("", "", 0) }
    source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: runner)
    source.changed_lines("ch01.re", "abc1234", [1])
    diff = runner.calls.find { |c| c[:argv].include?("diff") }[:argv]
    assert_include diff, "--no-ext-diff"
    assert_include diff, "--no-color"
    assert_include diff, "color.ui=never"
    source.pull_ff_only
    pull = runner.calls.find { |c| c[:argv].include?("pull") }
    assert_equal "0", pull[:opts][:env]["GIT_TERMINAL_PROMPT"]
  end

  def test_issue_list_at_the_limit_warns
    full = Array.new(500) { |i| { "number" => i + 1, "title" => "t", "state" => "OPEN", "url" => "u", "body" => "b" } }
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new(JSON.generate(full), "", 0) }
    cache = Yomikurabe::IssueCache.new(repo: "example/book", runner: runner)
    cache.reload!
    assert_equal 500, cache.issues.size
    assert_not_nil cache.error
    assert_include cache.error[:stderr], "500"
  end


  def test_server_saves_exactly_what_the_client_sent_and_never_calls_gh_create
    req = issue_req(title: "[ch01] ふへほま", body: "ふへほみむ\nえおか\n")
    post_api "/issues", req
    assert_equal 200, last_response.status
    draft = @services.drafts.find(json["draft"]["id"])
    assert_equal ["[ch01] ふへほま", "ふへほみむ\nえおか\n", "opened"], draft.values_at("title", "body", "status")
    assert_equal "ふへほみむ\nえおか\n", File.read(File.join(@dir, "drafts", "#{draft["id"]}.md"))
    assert_empty creates
  end

  def test_a_corrupt_state_file_does_not_stop_reconciliation_from_filing_the_draft
    post_api "/issues", issue_req(finding_id: "ch01-006-a")
    id = json["draft"]["id"]
    File.write(File.join(@dir, "state.json"), "{broken")
    issue = { "number" => 71, "title" => "[ch01] ぬ", "state" => "OPEN", "url" => "u", "body" => "/blob/main/ch01.re#L6-L7" }
    @services.issues.add(issue)
    assert_nothing_raised { @services.reconcile! }
    assert_equal ["filed", 71], @services.drafts.find(id).values_at("status", "number")
  end

  def test_a_draft_left_in_the_old_sending_state_is_still_readable_and_not_resent
    d = @services.drafts.create(chapter: "ch01", from: 6, to: 7, title: "t", body: "b")
    @services.drafts.update(d["id"], status: "sending")
    get_api "/drafts"
    assert_equal [d["id"]], json["drafts"].map { |x| x["id"] }
    assert_empty creates
  end

  def test_chapter_get_without_the_token_writes_nothing_and_with_it_records_the_base
    get_api "/chapters/ch01"
    assert_equal 200, last_response.status
    assert_nil json["diff"]
    assert_false File.exist?(File.join(@dir, "reading.json"))
    get_api "/chapters/ch01", {}, { "HTTP_X_YOMIKURABE_TOKEN" => "wrong" }
    assert_nil json["diff"]
    assert_false File.exist?(File.join(@dir, "reading.json"))
    get_api "/chapters/ch01", {}, { "HTTP_X_YOMIKURABE_TOKEN" => token }
    assert_equal "abc1234", json["diff"]["base"]
    assert_equal "abc1234", JSON.parse(File.read(File.join(@dir, "reading.json")))["ch01"]
    get_api "/chapters/ch01"
    assert_equal "abc1234", json["diff"]["base"]
  end

  def test_second_ask_while_one_is_running_is_409
    gate = Queue.new
    @runner = Fixtures::FakeRunner.new do |argv, _|
      next Fixtures.default_runner.call(argv) unless argv[0] == "claude"
      gate.pop(timeout: 5)
      Yomikurabe::Result.new("ok", "", 0)
    end
    build(async: true)
    post_api "/ask", { chapter: "ch01", from: 6, to: 7 }
    assert_equal 200, last_response.status
    job = @services.asker.jobs.values.first
    post_api "/ask", { chapter: "ch01", from: 6, to: 7 }
    assert_equal 409, last_response.status
    gate << :go
    job.thread.join
    post_api "/ask", { chapter: "ch01", from: 6, to: 7 }
    assert_equal 200, last_response.status
    gate << :go
    @services.asker.jobs.values.last.thread.join
  end

  def test_second_instance_on_the_same_data_dir_is_refused_before_it_touches_drafts
    config = Fixtures.config(data_dir: @dir)
    first = Yomikurabe::Services.build(config: config, runner: @runner, async: false, lock: true)
    d = first.drafts.create(chapter: "ch01", from: 6, to: 7, title: "t", body: "b")
    first.drafts.update(d["id"], status: "sending")
    err = assert_raise(Yomikurabe::AlreadyRunning) { Yomikurabe::Services.build(config: config, runner: @runner, async: false, lock: true) }
    assert_include err.message, "別のyomikurabeが同じdataで動いています"
    assert_equal "sending", first.drafts.find(d["id"])["status"]
    assert_true File.exist?(File.join(@dir, ".lock"))
  end

  def test_lock_is_free_for_other_data_dirs
    Dir.mktmpdir("yomikurabe-other-") do |other|
      a = Yomikurabe::Services.build(config: Fixtures.config(data_dir: @dir), runner: @runner, async: false, lock: true)
      b = Yomikurabe::Services.build(config: Fixtures.config(data_dir: other), runner: @runner, async: false, lock: true)
      assert_not_equal a.lock.path, b.lock.path
    end
  end

  def test_line_numbers_must_be_integers
    post_api "/issues", issue_req(from: 9.7)
    assert_equal 400, last_response.status
    post_api "/issues", issue_req(to: 7.5)
    assert_equal 400, last_response.status
    post_api "/issues", issue_req(from: "0x6")
    assert_equal 400, last_response.status
    post_api "/ask", { chapter: "ch01", from: 6.2, to: 7 }
    assert_equal 400, last_response.status
    get_api "/draft", { chapter: "ch01", from: "9.7", to: "10" }
    assert_equal 400, last_response.status
    assert_empty draft_files
    assert_empty @runner.calls.select { |c| c[:argv][0] == "claude" }
    post_api "/issues", issue_req(from: "6", to: 7)
    assert_equal 200, last_response.status
  end

  def test_findings_with_a_reversed_range_or_a_missing_problem_are_excluded_with_reasons
    write_findings("ch02", [
      { "id" => "ok", "line" => 8, "end_line" => 9, "current" => "ひふへほ、", "problem" => "p", "proposals" => [], "confidence" => "high" },
      { "id" => "reversed", "line" => 9, "end_line" => 8, "current" => "ひふへほ、", "problem" => "p", "proposals" => [], "confidence" => "high" },
      { "id" => "no-problem", "line" => 8, "current" => "ひふへほ、", "proposals" => [], "confidence" => "high" },
      { "id" => "num-problem", "line" => 8, "current" => "ひふへほ、", "problem" => 3, "proposals" => [], "confidence" => "high" }
    ])
    get_api "/chapters/ch02"
    assert_equal ["ok"], json["findings"].map { |f| f["id"] }
    %w[reversed no-problem num-problem].each { |id| assert_include json["findings_error"], "#{id}:" }
    assert_include json["findings_error"], "end_line"
    assert_include json["findings_error"], "problem"
  end


  def test_drafts_left_sending_become_failed_at_startup_with_a_notice
    d = @services.drafts.create(chapter: "ch01", from: 6, to: 7, title: "t", body: "b")
    @services.drafts.update(d["id"], status: "sending", attempts: 1)
    build
    saved = @services.drafts.find(d["id"])
    assert_equal "failed", saved["status"]
    assert_equal "送信中に中断。GitHubで起票済みか確かめてから再送すること", saved["error"]["stderr"]
    assert_empty creates
    get_api "/drafts"
    assert_equal ["failed"], json["drafts"].map { |x| x["status"] }
  end

end
