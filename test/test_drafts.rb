require_relative "test_helper"

class TestDrafts < Test::Unit::TestCase
  def setup
    @dir = Dir.mktmpdir("yomikurabe-test-")
    @drafts = Yomikurabe::Drafts.new(File.join(@dir, "drafts"), clock: -> { Time.new(2000, 1, 2, 3, 4, 5) })
    @source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: Fixtures.default_runner)
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def new_draft(title: "[ch02] あい", body: "# 内容\nぬねのは\n", finding_id: nil)
    @drafts.create(chapter: "ch02", from: 78, to: 79, title: title, body: body, finding_id: finding_id)
  end

  def test_create_writes_json_and_markdown_with_time_chapter_and_range_id
    d = new_draft(finding_id: "ch02-078-a")
    assert_equal "20000102-030405-ch02-78-79", d["id"]
    assert_equal "# 内容\nぬねのは\n", File.read(File.join(@dir, "drafts", "#{d["id"]}.md"))
    meta = JSON.parse(File.read(File.join(@dir, "drafts", "#{d["id"]}.json")))
    assert_equal %w[attempts chapter created_at error finding_id from id number status title to updated_at url], meta.keys.sort
    assert_equal ["pending", 0, "ch02", 78, 79, "[ch02] あい", "ch02-078-a"], meta.values_at("status", "attempts", "chapter", "from", "to", "title", "finding_id")
  end

  def test_ids_do_not_collide_within_one_second
    a = new_draft
    b = new_draft
    assert_not_equal a["id"], b["id"]
  end

  def test_update_rewrites_title_and_body
    d = new_draft
    @drafts.update(d["id"], title: "[ch02] まみむ", body: "めもやゆよ\n")
    saved = @drafts.find(d["id"])
    assert_equal ["[ch02] まみむ", "めもやゆよ\n"], saved.values_at("title", "body")
    assert_equal "めもやゆよ\n", File.read(File.join(@dir, "drafts", "#{d["id"]}.md"))
  end

  def test_discard_keeps_files_and_hides_from_open_list
    d = new_draft
    @drafts.update(d["id"], status: "discarded")
    assert_true File.exist?(File.join(@dir, "drafts", "#{d["id"]}.md"))
    assert_true File.exist?(File.join(@dir, "drafts", "#{d["id"]}.json"))
    assert_empty @drafts.open_drafts
  end

  def test_open_drafts_newest_first
    times = [Time.new(2000, 1, 2, 10, 0, 0), Time.new(2000, 1, 2, 11, 0, 0)]
    drafts = Yomikurabe::Drafts.new(File.join(@dir, "d2"), clock: -> { times.shift })
    a = drafts.create(chapter: "ch01", from: 1, to: 1, title: "a", body: "a")
    b = drafts.create(chapter: "ch01", from: 2, to: 2, title: "b", body: "b")
    assert_equal [b["id"], a["id"]], drafts.open_drafts.map { |x| x["id"] }
  end

  def test_find_rejects_path_like_ids
    assert_nil @drafts.find("../state")
  end

  def open_issue(title: "[ch02] あい", body: "# 内容\nぬねのは\n", finding_id: nil)
    @drafts.open_issue(chapter: "ch02", from: 78, to: 79, title: title, body: body, finding_id: finding_id)
  end

  def issue(number, title, body, state: "OPEN")
    { "number" => number, "title" => title, "body" => body, "state" => state, "url" => "https://github.com/example/book/issues/#{number}" }
  end

  def reconcile(*issues)
    cache = Yomikurabe::IssueCache.new(repo: "example/book", runner: Fixtures::FakeRunner.new)
    issues.each { |i| cache.add(i) }
    findings = Yomikurabe::Findings.new(@dir)
    [Yomikurabe::Reconcile.run(drafts: @drafts, issues: cache, source: @source, findings: findings), findings]
  end

  def test_open_issue_writes_both_files_as_an_opened_draft
    kind, d = open_issue(finding_id: "ch02-078-a")
    assert_equal :opened, kind
    assert_equal ["opened", 1, "ch02-078-a", nil, nil], d.values_at("status", "attempts", "finding_id", "url", "number")
    assert_equal "# 内容\nぬねのは\n", File.read(File.join(@dir, "drafts", "#{d["id"]}.md"))
    assert_true File.exist?(File.join(@dir, "drafts", "#{d["id"]}.json"))
    assert_equal [d["id"]], @drafts.open_drafts.map { |x| x["id"] }
  end

  def test_opening_the_same_content_again_reuses_the_draft_and_counts_the_attempt
    _, a = open_issue
    kind, b = open_issue
    assert_equal :opened, kind
    assert_equal a["id"], b["id"]
    assert_equal 2, b["attempts"]
    assert_equal 2, Dir.glob(File.join(@dir, "drafts", "*")).size
    _, c = open_issue(body: "のはひふ\n")
    assert_not_equal a["id"], c["id"]
  end

  def test_opening_content_that_is_already_filed_is_a_duplicate_with_the_url
    _, a = open_issue
    @drafts.update(a["id"], status: "filed", url: "https://github.com/example/book/issues/9", number: 9)
    kind, same = open_issue
    assert_equal :duplicate, kind
    assert_equal ["https://github.com/example/book/issues/9", 9], same.values_at("url", "number")
    kind, = open_issue(title: "[ch02] ぬ")
    assert_equal :opened, kind
  end

  def test_mark_opened_rewrites_the_text_and_counts_the_attempt
    d = new_draft
    @drafts.update(d["id"], status: "failed", error: { "stderr" => "x" })
    saved = @drafts.mark_opened(d["id"], title: "[ch02] まみむ", body: "まみむめも\n")
    assert_equal ["opened", 1, "[ch02] まみむ", "まみむめも\n", nil], saved.values_at("status", "attempts", "title", "body", "error")
    assert_equal "まみむめも\n", File.read(File.join(@dir, "drafts", "#{d["id"]}.md"))
  end

  def test_opened_and_the_older_statuses_are_listed_and_sending_is_recovered
    %w[pending failed dry_run opened sending filed discarded].each_with_index do |st, i|
      d = @drafts.create(chapter: "ch02", from: i + 1, to: i + 1, title: "t#{i}", body: "b")
      @drafts.update(d["id"], status: st)
    end
    @drafts.recover_interrupted
    assert_equal %w[pending failed dry_run opened failed].sort, @drafts.open_drafts.map { |d| d["status"] }.sort
    assert_equal ["filed"], @drafts.filed_drafts.map { |d| d["status"] }
  end

  def test_reconcile_marks_an_opened_draft_filed_when_title_matches_and_the_body_links_the_same_line
    _, d = open_issue(finding_id: "ch02-078-a")
    body = "# 内容\n`ch02` の「ぬ」（[ch02.re:78-79](https://github.com/example/book/blob/main/ch02.re#L78-L79)）\n"
    done, findings = reconcile(issue(31, "[ch02] あい", body, state: "CLOSED"))
    saved = @drafts.find(d["id"])
    assert_equal ["filed", "https://github.com/example/book/issues/31", 31], saved.values_at("status", "url", "number")
    assert_equal [31], done
    assert_equal({ "status" => "filed", "issue" => 31 }, findings.states["ch02-078-a"])
  end

  def test_reconcile_accepts_a_link_to_any_branch
    _, d = open_issue
    reconcile(issue(32, "[ch02] あい", "（[ch02.re:78](https://github.com/example/book/blob/zzz/ch02.re#L78)）"))
    assert_equal ["filed", 32], @drafts.find(d["id"]).values_at("status", "number")
  end

  def test_reconcile_leaves_drafts_alone_when_title_or_link_differs
    _, d = open_issue
    body = "（[ch02.re:78](https://github.com/example/book/blob/main/ch02.re#L78)）"
    reconcile(
      issue(1, "[ch02] ぬねの", body),
      issue(2, "[ch02] あい", "ぬねのはひ"),
      issue(3, "[ch02] あい", "(https://github.com/example/book/blob/main/ch02.re#L780)"),
      issue(4, "[ch02] あい", "(https://github.com/example/book/blob/main/ch01.re#L78)")
    )
    assert_equal "opened", @drafts.find(d["id"])["status"]
  end

  def test_reconcile_ignores_drafts_that_are_not_opened
    d = new_draft
    @drafts.update(d["id"], status: "failed")
    reconcile(issue(5, "[ch02] あい", "(https://github.com/example/book/blob/main/ch02.re#L78)"))
    assert_equal "failed", @drafts.find(d["id"])["status"]
  end

  def test_nothing_the_tool_writes_carries_a_signature
    d = Yomikurabe::Draft.build(@source, "ch01", 6, 7, repo: "example/book", branch: "main")
    @drafts.open_issue(chapter: "ch01", from: 6, to: 7, title: d[:title] + "ぬ", body: d[:body])
    text = Dir.glob(File.join(@dir, "drafts", "*")).map { |f| File.read(f) }.join
    ["Claude", "Generated with", "Co-Authored-By", "Claude-Session"].each { |w| assert_not_include text, w }
  end
end
