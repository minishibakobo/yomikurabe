require_relative "test_helper"

class TestProgress < Test::Unit::TestCase
  def setup
    @dir = Dir.mktmpdir("yomikurabe-test-")
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def git(repo, *args)
    ok = system("git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", *args, out: File::NULL, err: File::NULL)
    raise "git #{args.join(" ")} failed" unless ok
  end

  def make_repo
    repo = File.join(@dir, "repo")
    FileUtils.mkdir_p(repo)
    git(repo, "init", "-q")
    File.write(File.join(repo, "catalog.yml"), "PREDEF:\nCHAPS:\n  - ch01.re\n")
    File.write(File.join(repo, "words.csv"), "")
    File.write(File.join(repo, "ch01.re"), "#@#= T\n= ぬ\n\n#@# a\nぬA\nぬB\nぬC\nぬD\nぬE\nぬF\n")
    git(repo, "add", ".")
    git(repo, "commit", "-q", "-m", "v1")
    base = `git -C #{repo} rev-parse --short HEAD`.strip
    File.write(File.join(repo, "ch01.re"), "#@#= T\n= ぬ\n\n#@# a\nぬA\nぬBめ\nぬC\nぬE\nぬF\nぬG\nぬH\n")
    git(repo, "commit", "-q", "-am", "v2")
    [repo, base]
  end

  def test_reading_records_base_once_and_marks_read
    reading = Yomikurabe::Reading.new(File.join(@dir, "reading.json"))
    assert_nil reading.base("ch01")
    assert_equal "aaa1111", reading.ensure_base("ch01", "aaa1111")
    assert_equal "aaa1111", reading.ensure_base("ch01", "bbb2222")
    assert_equal "bbb2222", reading.mark_read("ch01", "bbb2222")
    assert_equal({ "ch01" => "bbb2222" }, JSON.parse(File.read(File.join(@dir, "reading.json"))))
  end

  def test_changed_lines_between_two_real_commits
    repo, base = make_repo
    source = Yomikurabe::Source.new(repo, runner: Yomikurabe::SystemRunner.new)
    rows = source.chapter("ch01").blocks.flat_map { |b| (b.en + b.ja).map(&:no) }
    diff = source.changed_lines("ch01.re", base, rows)
    assert_equal [6, 10, 11], diff[:added]
    assert_equal [8], diff[:deleted]
  end

  def test_changed_lines_reports_git_failure
    repo, = make_repo
    source = Yomikurabe::Source.new(repo, runner: Yomikurabe::SystemRunner.new)
    diff = source.changed_lines("ch01.re", "deadbeef", [1, 2])
    assert_not_equal 0, diff[:error][:exitstatus]
    assert_not_empty diff[:error][:stderr]
  end

  def test_changed_lines_with_fixture_diff_text
    source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: Fixtures.default_runner)
    rows = source.chapter("ch02").blocks.flat_map { |b| (b.en + b.ja).map(&:no) }
    diff = source.changed_lines("ch02.re", "0000000", rows)
    assert_equal [8, 19], diff[:added]
    assert_equal [11], diff[:deleted]
  end

  def test_pull_ff_only_reports_revs_and_commit_count
    revs = %w[aaa1111 bbb2222]
    runner = Fixtures::FakeRunner.new do |argv, _|
      case Fixtures.git_sub(argv)
      when "rev-parse" then Yomikurabe::Result.new("#{revs.shift}\n", "", 0)
      when "pull" then Yomikurabe::Result.new("Updating aaa1111..bbb2222\n", "", 0)
      when "rev-list" then Yomikurabe::Result.new("3\n", "", 0)
      else Yomikurabe::Result.new("", "unexpected", 1)
      end
    end
    r = Yomikurabe::Source.new(Fixtures::SOURCE, runner: runner).pull_ff_only
    assert_equal [true, "aaa1111", "bbb2222", 3], [r[:ok], r[:before], r[:after], r[:commits]]
    assert_equal ["git", "-C", Fixtures::SOURCE, "pull", "--ff-only"], runner.calls.map { |c| c[:argv] }.find { |a| Fixtures.git_sub(a) == "pull" }
  end

  def test_pull_failure_returns_stderr_and_runs_nothing_else_that_writes
    runner = Fixtures::FakeRunner.new do |argv, _|
      Fixtures.git_sub(argv) == "pull" ? Yomikurabe::Result.new("", "fatal: Not possible to fast-forward, aborting.", 128) : Yomikurabe::Result.new("aaa1111\n", "", 0)
    end
    r = Yomikurabe::Source.new(Fixtures::SOURCE, runner: runner).pull_ff_only
    assert_equal [false, 128, "fatal: Not possible to fast-forward, aborting."], [r[:ok], r[:exitstatus], r[:stderr]]
    subcommands = runner.calls.map { |c| Fixtures.git_sub(c[:argv]) }
    assert_equal %w[pull rev-parse], subcommands.sort
    %w[stash reset merge checkout commit push].each { |w| assert_not_include subcommands, w }
  end

  def build_verifier(runner, findings_list)
    FileUtils.mkdir_p(File.join(@dir, "findings"))
    File.write(File.join(@dir, "findings", "ch02.json"), JSON.generate(findings_list))
    source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: Fixtures.default_runner)
    findings = Yomikurabe::Findings.new(@dir)
    store = Yomikurabe::Verifications.new(File.join(@dir, "verifications.json"))
    verifier = Yomikurabe::Verifier.new(source: source, findings: findings, store: store, runner: runner, root: "/src/book", guides: Fixtures::GUIDES, async: false)
    [verifier, store, findings]
  end

  def fnd(id, line, extra = {})
    { "id" => id, "file" => "ch02.re", "line" => line, "current" => "ひふへほ、ヤユヨラリルレロワヲンヴヵもやゆ。", "original" => "lorem ipsum dolor",
      "problem" => "ひふへほま", "proposals" => ["ぬA"], "confidence" => "high" }.merge(extra)
  end

  def json_reply(verdict = "valid")
    JSON.generate("verdict" => verdict, "reason" => "ほまみむ。", "better_proposal" => "")
  end

  def test_parse_variants
    v = build_verifier(Fixtures::FakeRunner.new, [])[0]
    assert_equal({ "verdict" => "wrong", "reason" => "ふへほま", "better_proposal" => "" }, v.parse('{"verdict":"wrong","reason":"ふへほま"}'))
    assert_equal "weak", v.parse("```json\n{\"verdict\":\"weak\",\"reason\":\"r\",\"better_proposal\":\"ぬ\"}\n```")["verdict"]
    assert_equal "ぬ", v.parse("ぬねの {\"verdict\":\"valid\",\"reason\":\"r\",\"better_proposal\":\"ぬ\"} はひ")["better_proposal"]
    bad = v.parse("ぬねのはひふへほまみむめ")
    assert_equal ["unknown", "ぬねのはひふへほまみむめ"], [bad["verdict"], bad["reason"]]
    assert_equal "unknown", v.parse('{"verdict":"great","reason":"r"}')["verdict"]
  end

  def test_prompt_carries_english_translation_problem_and_premises
    verifier, = build_verifier(Fixtures::FakeRunner.new, [fnd("ch02-008-a", 8)])
    f = verifier.send(:targets, "ch02").first
    prompt = verifier.prompt_for("ch02", f)
    assert_include prompt, "/src/book/aaa.md"
    assert_include prompt, "/src/book/bbb/ccc.md"
    assert_include prompt, "訳者ではありません"
    assert_include prompt, "蒸し返さない"
    assert_include prompt, "Qwop."
    assert_include prompt, "ひふへほ、ヤユヨラリルレロワヲンヴヵもやゆ。"
    assert_include prompt, "ひふへほま"
    assert_include prompt, "- ぬA"
    assert_include prompt, "JSONだけ"
    assert_not_include prompt, "訳注"
  end

  def test_verifier_prompt_excludes_a_note_in_the_middle_of_a_block
    Dir.mktmpdir("yomikurabe-src-") do |dir|
      Fixtures.source_with_tail(dir, Fixtures::MID_NOTE_TAIL)
      FileUtils.mkdir_p(File.join(@dir, "findings"))
      File.write(File.join(@dir, "findings", "ch02.json"), JSON.generate([fnd("n", 30, "current" => "ぬねのはひふへほ。")]))
      source = Yomikurabe::Source.new(dir, runner: Fixtures.default_runner)
      store = Yomikurabe::Verifications.new(File.join(@dir, "verifications.json"))
      verifier = Yomikurabe::Verifier.new(source: source, findings: Yomikurabe::Findings.new(@dir), store: store, runner: Fixtures::FakeRunner.new, root: "/src/book", guides: Fixtures::GUIDES, async: false)
      prompt = verifier.prompt_for("ch02", verifier.send(:targets, "ch02").first)
      assert_include prompt, "Frob gnarl."
      assert_not_include prompt, "むめも"
      assert_not_include prompt, "訳注"
    end
  end

  def test_single_verification_saves_record_and_runs_claude_in_tmp
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new(json_reply("wrong"), "", 0) }
    verifier, store, = build_verifier(runner, [fnd("ch02-008-a", 8)])
    job = verifier.start_one("ch02", "ch02-008-a")
    assert_equal ["done", 1, 1], [job.status, job.done, job.total]
    call = runner.calls.first
    assert_include call[:argv], "-p"
    assert_true call[:opts][:chdir].start_with?("/tmp/")
    assert_equal({ "ANTHROPIC_API_KEY" => nil, "CLAUDECODE" => nil }, call[:opts][:env])
    rec = store.get("ch02-008-a")
    assert_equal ["wrong", "ほまみむ。", "abc1234"], rec.values_at("verdict", "reason", "rev")
    assert_not_nil rec["verified_at"]
  end

  def test_unparsable_output_is_saved_as_unknown_with_raw_reason
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new("りるれろわをんあ", "", 0) }
    verifier, store, = build_verifier(runner, [fnd("a", 8)])
    verifier.start_one("ch02", "a")
    assert_equal ["unknown", "りるれろわをんあ"], store.get("a").values_at("verdict", "reason")
  end

  def test_verifier_keeps_only_the_latest_fifty_jobs
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new(json_reply, "", 0) }
    verifier, = build_verifier(runner, [fnd("a", 8)])
    last = 55.times.map { verifier.start_one("ch02", "a") }.last
    assert_equal 50, verifier.jobs.size
    assert_include verifier.jobs.keys, last.id
  end

  def test_unknown_finding_returns_nil
    verifier, = build_verifier(Fixtures::FakeRunner.new, [fnd("a", 8)])
    assert_nil verifier.start_one("ch02", "nope")
  end

  def test_chapter_verification_runs_pending_findings_one_at_a_time
    in_flight = 0
    max = 0
    order = []
    runner = Fixtures::FakeRunner.new do |_, opts|
      in_flight += 1
      max = [max, in_flight].max
      order << opts[:stdin_data][/## 指摘\n(.*)\n/, 1]
      in_flight -= 1
      Yomikurabe::Result.new(json_reply, "", 0)
    end
    list = [fnd("a", 8, "problem" => "ぬぬぬ"), fnd("b", 9, "problem" => "ねねね", "current" => "ふへほまみむめもやゆよ"), fnd("c", 13, "problem" => "ののの", "current" => "らりるれろ")]
    verifier, store, findings = build_verifier(runner, list)
    findings.set_state("b", "rejected")
    job = verifier.start_chapter("ch02")
    assert_equal ["done", 2, 2], [job.status, job.done, job.total]
    assert_equal ["ぬぬぬ", "ののの"], order
    assert_equal 1, max
    assert_equal %w[a c], store.all.keys.sort
  end

  def test_cancel_stops_before_the_next_finding
    verifier = nil
    runner = Fixtures::FakeRunner.new do
      verifier.cancel(verifier.jobs.values.last.id)
      Yomikurabe::Result.new(json_reply, "", 0)
    end
    verifier, store, = build_verifier(runner, [fnd("a", 8), fnd("b", 9, "current" => "ふへほま"), fnd("c", 13, "current" => "らりるれろ")])
    job = verifier.start_chapter("ch02")
    assert_equal ["cancelled", 1, 3], [job.status, job.done, job.total]
    assert_equal 1, runner.calls.size
    assert_equal ["a"], store.all.keys
  end

  def test_claude_failure_stops_the_job_and_saves_nothing
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new("", "not logged in", 1) }
    verifier, store, = build_verifier(runner, [fnd("a", 8), fnd("b", 9, "current" => "ふへほま")])
    job = verifier.start_chapter("ch02")
    assert_equal "error", job.status
    assert_equal({ exitstatus: 1, stderr: "not logged in" }, job.error)
    assert_equal 1, runner.calls.size
    assert_empty store.all
  end

  def test_reverification_overwrites_and_findings_json_is_untouched
    replies = [json_reply("valid"), json_reply("weak")]
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new(replies.shift, "", 0) }
    verifier, store, = build_verifier(runner, [fnd("a", 8)])
    path = File.join(@dir, "findings", "ch02.json")
    before = File.read(path)
    verifier.start_one("ch02", "a")
    verifier.start_one("ch02", "a")
    assert_equal "weak", store.get("a")["verdict"]
    assert_equal before, File.read(path)
  end

  def test_unlocated_finding_can_be_verified_from_its_own_text
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new(json_reply, "", 0) }
    verifier, = build_verifier(runner, [fnd("gone", 9, "current" => "ばびぶべぼぱぴぷぺぽ。")])
    verifier.start_one("ch02", "gone")
    prompt = runner.calls.first[:opts][:stdin_data]
    assert_include prompt, "lorem ipsum dolor"
    assert_include prompt, "位置を特定できていません"
  end
end
