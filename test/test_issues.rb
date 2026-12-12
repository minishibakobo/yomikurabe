require_relative "test_helper"

class TestIssues < Test::Unit::TestCase
  def setup
    @runner = Fixtures.default_runner
    @source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: @runner)
  end

  def test_title_has_chapter_prefix
    assert_equal "[ch02] ", Yomikurabe::Draft.title("ch02")
    assert_equal "[ch02] あい", Yomikurabe::Draft.title("ch02", "あい")
  end

  def test_body_has_four_sections_and_no_original
    body = Yomikurabe::Draft.body(
      chapter_id: "ch02", section: "2.1 ぬねのはひふ", file: "ch02.re", from: 117, to: 119, repo: "o/r", branch: "main",
      current: "ぬ1\nぬ2"
    )
    expected = <<~MD
      # 内容
      `ch02` の「2.1 ぬねのはひふ」（[ch02.re:117-119](https://github.com/o/r/blob/main/ch02.re#L117-L119)）
      「ぬ1」で始まる箇所。

      # 変更案

      # 理由

      # 現状
      ぬ1
      ぬ2
    MD
    assert_equal expected, body
  end

  def test_body_puts_proposals_and_reason_before_the_current_text
    body = Yomikurabe::Draft.body(
      chapter_id: "ch02", section: "s", file: "ch02.re", from: 5, to: 6, repo: "o/r", branch: "main",
      current: "ぬ", proposals: %w[ぬ1 ぬ2], reason: "ふへほまみむめもや。"
    )
    expected = <<~MD
      # 内容
      `ch02` の「s」（[ch02.re:5-6](https://github.com/o/r/blob/main/ch02.re#L5-L6)）
      「ぬ」で始まる箇所。

      # 変更案
      - ぬ1
      - ぬ2

      # 理由
      ふへほまみむめもや。

      # 現状
      ぬ
    MD
    assert_equal expected, body
  end

  def body_for(current, focus: nil, from: 48, to: 49)
    Yomikurabe::Draft.body(
      chapter_id: "ch02", section: "ぬ", file: "ch02.re", from: from, to: to, repo: "o/r", branch: "main",
      current: current, focus: focus
    ).lines[1..2].join
  end

  def test_content_names_the_sentence_and_the_part_for_a_candidate
    text = "ふへほまみ。なにぬねのはひふへほ、ヌネノハヒフヘホマミみむめもや。ゆよらりる。"
    assert_equal "「なにぬねのはひふへほ、ヌネノハヒフヘホマミみむめもや。」の文のうち、「なにぬねのはひふへほ、」の箇所。\n",
                 body_for(text, focus: "なにぬねのはひふへほ、").lines[1]
    assert_equal "`ch02` の「ぬ」（[ch02.re:48-49](https://github.com/o/r/blob/main/ch02.re#L48-L49)）\n",
                 body_for(text, focus: "なにぬねのはひふへほ、").lines[0]
  end

  def test_content_for_a_candidate_equal_to_the_whole_sentence_is_short
    assert_equal "「ぬねのは、」の文。\n", body_for("ふへほまみ。ぬねのは、", focus: "ぬねのは、").lines[1]
    assert_equal "「ゆよらりる。」の文。\n", body_for("ふ。ゆよらりる。", focus: "ゆよらりる。").lines[1]
  end

  def test_content_cuts_long_sentence_at_40_and_long_focus_at_25
    sentence = "あ" * 45 + "。"
    focus = "あ" * 30
    assert_equal "「#{"あ" * 40}…」の文のうち、「#{"あ" * 25}…」の箇所。\n", body_for(sentence, focus: focus).lines[1]
    exact = "い" * 40
    assert_equal "「#{exact}」の文のうち、「い」の箇所。\n", body_for(exact, focus: "い").lines[1]
  end

  def test_content_for_a_candidate_picks_the_line_that_holds_it_and_turns_newlines_into_spaces
    text = "あいう。\nえおか。ぷぺぽぱぴぷぺ。"
    assert_equal "「ぷぺぽぱぴぷぺ。」の文のうち、「ぷぺ」の箇所。\n", body_for(text, focus: "ぷぺ").lines[1]
    spanning = "あいう。\nえおか。"
    assert_equal "「あいう。」の文のうち、「あいう。 えおか。」の箇所。\n", body_for(spanning, focus: "あいう。\nえおか。").lines[1]
  end

  def test_content_for_a_candidate_with_an_ellipsis_uses_the_first_fragment_to_find_the_sentence
    text = "ひふへほ、ヤユヨラリルレロワヲンヴヵもやゆよ。"
    assert_equal "「ひふへほ、ヤユヨラリルレロワヲンヴヵもやゆよ。」の文のうち、「ひふへほ、…ヤユヨラリルレロワヲンヴヵ…」の箇所。\n",
                 body_for(text, focus: "ひふへほ、…ヤユヨラリルレロワヲンヴヵ…").lines[1]
  end

  def test_content_without_a_candidate_starts_from_the_first_japanese_line
    assert_equal "「ぐげござじず。」で始まる箇所。\n", body_for("ぐげござじず。\nえおか").lines[1]
    assert_equal "「#{"あ" * 40}…」で始まる箇所。\n", body_for("あ" * 41).lines[1]
    assert_equal "「あいう」で始まる箇所。\n", body_for("あいう\nえおか").lines[1]
  end

  def test_content_has_no_second_line_without_a_japanese_line
    out = Yomikurabe::Draft.body(chapter_id: "ch02", section: "ぬ", file: "ch02.re", from: 1, to: 1, repo: "o/r", branch: "main", current: "")
    assert_equal "# 内容\n`ch02` の「ぬ」（[ch02.re:1](https://github.com/o/r/blob/main/ch02.re#L1)）\n\n# 変更案", out[0, out.index("\n\n# 理由")]
  end

  def test_content_for_a_candidate_not_found_in_the_selection_falls_back_to_the_first_line
    assert_equal "「ぐげござじず。」で始まる箇所。\n", body_for("ぐげござじず。", focus: "ぱぴぷぺぽぱ").lines[1]
  end

  def test_content_does_not_mention_the_revision
    assert_not_include body_for("ぬ"), "原稿 "
  end

  def test_body_single_line_range_links_to_one_line
    body = Yomikurabe::Draft.body(
      chapter_id: "ch02", section: "s", file: "ch02.re", from: 5, to: 5, repo: "o/r", branch: "main",
      current: "ぬ", proposals: %w[ぬ1 ぬ2]
    )
    assert_include body, "（[ch02.re:5](https://github.com/o/r/blob/main/ch02.re#L5)）"
    assert_include body, "# 変更案\n- ぬ1\n- ぬ2\n"
    assert_equal "# 現状\nぬ\n", body[/# 現状.*\z/m]
  end

  def test_build_puts_the_empty_proposal_and_reason_sections_between_the_content_and_the_current_text
    d = Yomikurabe::Draft.build(@source, "ch01", 6, 7, repo: "example/book", branch: "main")
    assert_equal %w[内容 変更案 理由 現状], d[:body].scan(/^# (.+)$/).flatten
    assert_include d[:body], "# 変更案\n\n# 理由\n\n# 現状\n"
    assert_not_include d[:body], "原文"
  end

  def test_build_from_japanese_selection_uses_expanded_text_and_block_original
    d = Yomikurabe::Draft.build(@source, "ch01", 6, 7, repo: "example/book", branch: "main")
    assert_equal "[ch01] ", d[:title]
    assert_equal "abc1234", d[:rev]
    assert_equal "ヌネノハヒフヘホマミかきく", d[:section]
    assert_equal "あいう1えお。ヌネノハヒフヘホマミくさしそ。\nあいう2えお。第2章「さしすせそ」く第2章けこさ。*note1", d[:current]
    assert_equal "Foo bar baz.\nQux quux corge.", d[:original]
    assert_include d[:body], "（[ch01.re:6-7](https://github.com/example/book/blob/main/ch01.re#L6-L7)）\n「あいう1えお。ヌネノハヒフヘホマミくさしそ。」で始まる箇所。\n"
    assert_not_include d[:body], "Foo bar baz"
  end

  def test_build_section_label_with_number
    d = Yomikurabe::Draft.build(@source, "ch01", 35, 35, repo: "example/book", branch: "main")
    assert_equal "1.2 なにぬねの", d[:section]
  end

  def test_build_from_english_selection_takes_whole_translation_of_block
    d = Yomikurabe::Draft.build(@source, "ch01", 4, 4, repo: "example/book", branch: "main")
    assert_equal "Foo bar baz.", d[:original]
    assert_include d[:current], "あいう2えお"
  end

  def test_build_for_original_blank_translation_shape_includes_original
    d = Yomikurabe::Draft.build(@source, "ch02", 13, 13, repo: "example/book", branch: "main")
    assert_equal "Zerp.", d[:original]
    assert_equal "らりるれろ、つてとなにぬねのはひふへほま。", d[:current]
    assert_not_include d[:body], "Zerp."
    en = Yomikurabe::Draft.build(@source, "ch02", 11, 11, repo: "example/book", branch: "main")
    assert_equal "Zerp.", en[:original]
    assert_equal "らりるれろ、つてとなにぬねのはひふへほま。", en[:current]
  end

  def test_build_original_excludes_translator_notes
    d = Yomikurabe::Draft.build(@source, "ch02", 19, 19, repo: "example/book", branch: "main")
    assert_equal "Blorp quib.", d[:original]
    assert_not_include d[:body], "訳注"
    assert_equal "ぎぐげござじ。", d[:current]
    d2 = Yomikurabe::Draft.build(@source, "ch02", 25, 25, repo: "example/book", branch: "main")
    assert_equal "Narf zoot.", d2[:original]
    assert_not_include d2[:body], "ひふへほまみ"
  end

  def test_note_in_the_middle_of_a_block_stays_out_of_the_draft_and_the_ask_prompt_but_stays_on_screen
    Dir.mktmpdir("yomikurabe-src-") do |dir|
      Fixtures.source_with_tail(dir, Fixtures::MID_NOTE_TAIL)
      source = Yomikurabe::Source.new(dir, runner: @runner)
      d = Yomikurabe::Draft.build(source, "ch02", 30, 30, repo: "example/book", branch: "main")
      assert_equal "Frob gnarl.", d[:original]
      assert_not_include d[:body], "むめも"
      assert_not_include d[:body], "訳注"
      assert_equal [nil, true, true], source.chapter("ch02").blocks.last.en.map(&:note)
      assert_equal [false, true, true], source.chapter_blocks_json("ch02")[:blocks].last[:en].map { |l| l[:note] }
      runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new("ok", "", 0) }
      Yomikurabe::Asker.new(source: source, source_root: "/src/book", guides: Fixtures::GUIDES, runner: runner, async: false).start("ch02", 30, 30)
      prompt = runner.calls.first[:opts][:stdin_data]
      assert_include prompt, "Frob gnarl."
      assert_not_include prompt, "むめも"
      assert_not_include prompt, "訳注"
    end
  end

  def test_build_from_note_line_selection_still_gives_paragraph_original
    d = Yomikurabe::Draft.build(@source, "ch02", 17, 18, repo: "example/book", branch: "main")
    assert_equal "Blorp quib.", d[:original]
    assert_equal "ぎぐげござじ。", d[:current]
  end

  def test_build_returns_nil_when_nothing_selected
    assert_nil Yomikurabe::Draft.build(@source, "ch01", 900, 901, repo: "example/book", branch: "main")
  end

  def test_issue_cache_reload_and_chapter_lists
    cache = Yomikurabe::IssueCache.new(repo: "example/book", runner: @runner)
    cache.reload!
    assert_nil cache.error
    assert_equal [45, 46], cache.issues.map { |i| i["number"] }
    argv = @runner.calls.last[:argv]
    assert_equal %w[gh issue list --repo example/book --state all --limit 500 --json number,title,state,body,url], argv
    assert_equal [45], cache.for_chapter("ch01").map { |i| i["number"] }
    assert_equal [], cache.for_chapter("ch02")
    assert_equal [46], cache.mentions_for("ch02").map { |i| i["number"] }
    assert_equal [], cache.mentions_for("ch01")
  end

  def test_chapter_issues_need_the_chapter_tag_in_the_title_and_mentions_are_separate
    cache = Yomikurabe::IssueCache.new(repo: "example/book", runner: Fixtures::FakeRunner.new)
    cache.add("number" => 1, "title" => "[ch02] ひふへ", "body" => "x")
    cache.add("number" => 2, "title" => "へほまみ", "body" => "ch02 ぬねの")
    cache.add("number" => 3, "title" => "[ch02] ひふへほ ch02", "body" => "ch02 ch02")
    cache.add("number" => 4, "title" => "[ch020] ぬねの", "body" => "x")
    assert_equal [1, 3], cache.for_chapter("ch02").map { |i| i["number"] }
    assert_equal [2], cache.mentions_for("ch02").map { |i| i["number"] }
  end

  def test_issue_cache_keeps_error_on_failure
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new("", "gh: not logged in", 4) }
    cache = Yomikurabe::IssueCache.new(repo: "example/book", runner: runner)
    cache.reload!
    assert_equal({ exitstatus: 4, stderr: "gh: not logged in" }, cache.error)
    assert_empty cache.issues
  end

  def test_badges_match_lines_contained_in_issue_body
    cache = Yomikurabe::IssueCache.new(repo: "example/book", runner: @runner)
    cache.reload!
    lines = [
      [10, "ぬねのはひふへほまみむめもやゆよ、らりるれろわをんあいうえおかき。"],
      [11, "ぬねの"],
      [12, "ぱぴぷぺぽぱぴぷぺぽぱ、ぎぐげござじずぜぞた。"]
    ]
    assert_equal({ 10 => [45] }, cache.badges(lines))
  end

  def test_badge_on_translation_of_original_blank_translation_shape
    cache = Yomikurabe::IssueCache.new(repo: "example/book", runner: Fixtures::FakeRunner.new)
    cache.add("number" => 60, "title" => "t", "body" => "# 現状\nらりるれろ、つてとなにぬねのはひふへほま。\n")
    lines = @source.chapter("ch02").ja_lines.map { |l| [l.no, @source.expander.text(l.raw)] }
    assert_equal({ 13 => [60] }, cache.badges(lines))
  end

  def test_badges_ignore_lines_shorter_than_twelve_characters
    cache = Yomikurabe::IssueCache.new(repo: "example/book", runner: @runner)
    cache.reload!
    assert_equal({}, cache.badges([[1, "ch02"], [2, "ひふへほ"]]))
  end

  def mk_issue(number, title, body, state: "OPEN")
    { "number" => number, "title" => title, "body" => body, "state" => state, "url" => "https://github.com/example/book/issues/#{number}" }
  end

  def mark(number, state = "OPEN")
    { "number" => number, "state" => state, "url" => "https://github.com/example/book/issues/#{number}" }
  end

  def cache_with(*issues)
    cache = Yomikurabe::IssueCache.new(repo: "example/book", runner: Fixtures::FakeRunner.new)
    issues.each { |i| cache.add(i) }
    cache
  end

  def ch02_marks(*issues)
    lines = @source.chapter("ch02").ja_lines.map { |l| [l.no, @source.expander.text(l.raw)] }
    cache_with(*issues).line_marks("ch02.re", lines, book_texts: lines.map(&:last))
  end

  def test_line_marks_from_line_references_in_the_title_and_the_body
    marks = ch02_marks(
      mk_issue(1, "[ch02] まみむも (ch02.re:8-9)", ""),
      mk_issue(2, "t", "ぬね: https://github.com/example/book/blob/main/ch02.re#L13", state: "CLOSED"),
      mk_issue(3, "t", "ch01.re:8 ぬ ch01.re#L9"),
      mk_issue(4, "t", "ch02.re#L19-L25")
    )
    assert_equal({ 8 => [mark(1)], 9 => [mark(1)], 13 => [mark(2, "CLOSED")], 19 => [mark(4)], 25 => [mark(4)] }, marks)
  end

  def test_the_issue_this_tool_writes_marks_its_own_range_once
    body = "（[ch02.re:8-9](https://github.com/example/book/blob/main/ch02.re#L8-L9)）"
    assert_equal({ 8 => [mark(1)], 9 => [mark(1)] }, ch02_marks(mk_issue(1, "t", body)))
  end

  def test_line_marks_from_quoted_fragments_of_six_or_more_characters
    marks = ch02_marks(
      mk_issue(5, "「ヤユヨラリルレロワヲンヴヵ」ふへほまみむ", ""),
      mk_issue(6, "t", "「ふへほま」ひ「みむめもや」ひ「ずぜそぞ」"),
      mk_issue(7, "t", "ほま「らりるれろ、つて」むめ", state: "CLOSED")
    )
    assert_equal({ 8 => [mark(5)], 13 => [mark(7, "CLOSED")] }, marks)
  end

  def test_a_quoted_fragment_that_hits_more_than_three_book_lines_marks_nothing
    cache = cache_with(mk_issue(1, "t", "「ガギグゲゴザ」むめ"), mk_issue(2, "t", "ch02.re:2"))
    lines = [[1, "ガギグゲゴザぬねの"], [2, "ガギグゲゴザぬねは"], [3, "ぢづでどなにぬ"]]
    four = Array.new(4) { |i| "ぬ#{i}のガギグゲゴザのね" }
    assert_equal({ 2 => [mark(2)] }, cache.line_marks("ch02.re", lines, book_texts: four))
  end

  def test_a_quoted_fragment_that_hits_three_book_lines_or_fewer_marks_those_lines
    cache = cache_with(mk_issue(1, "t", "「ガギグゲゴザ」むめ"))
    lines = [[1, "ガギグゲゴザぬねの"], [2, "ガギグゲゴザぬねは"], [3, "ぢづでどなにぬ"]]
    three = ["ぬ0のガギグゲゴザのね", "ぬ1のガギグゲゴザのね", "ぬ2のガギグゲゴザのね", "ぢづで"]
    assert_equal({ 1 => [mark(1)], 2 => [mark(1)] }, cache.line_marks("ch02.re", lines, book_texts: three))
  end

  def test_the_book_count_is_taken_per_fragment_and_a_rare_fragment_of_the_same_issue_still_marks
    cache = cache_with(mk_issue(1, "t", "「ガギグゲゴザ」ひ「ヤユヨラリルレロワヲンヴヵ」"))
    lines = [[8, "ガギグゲゴザぬヤユヨラリルレロワヲンヴヵねのは"]]
    book = Array.new(5) { "ガギグゲゴザぬねのは" } + ["ガギグゲゴザぬヤユヨラリルレロワヲンヴヵねのは"]
    assert_equal({ 8 => [mark(1)] }, cache.line_marks("ch02.re", lines, book_texts: book))
  end

  def test_the_exact_line_text_match_and_line_references_are_not_limited_by_the_book_count
    text = "らりるれろ、つてとなにぬねのはひふへほま。"
    cache = cache_with(mk_issue(1, "t", "#{text} ch02.re:2"))
    lines = [[1, text], [2, "ぬねの"]]
    assert_equal({ 1 => [mark(1)], 2 => [mark(1)] }, cache.line_marks("ch02.re", lines, book_texts: Array.new(9) { text }))
  end

  def test_candidate_matching_by_current_is_not_limited_by_the_book_count
    cache = cache_with(mk_issue(1, "t", "ヤユヨラリルレロワヲンヴヵ"))
    assert_equal [mark(1)], cache.existing_for("ch02.re", "ヤユヨラリルレロワヲンヴヵ", 8, 8)
  end

  def test_nested_quotes_give_the_inner_and_the_outer_fragment
    assert_equal ["ぬねのはひふへ", "ほま「ぬねのはひふへ」みむめ"], Yomikurabe::IssueCache.quotes("「ほま「ぬねのはひふへ」みむめ」")
    assert_equal ["もやゆよ"], Yomikurabe::IssueCache.quotes("「ほ「もやゆよ」")
  end

  def test_line_marks_keep_the_exact_text_match_and_list_each_issue_once_in_number_order
    body = "らりるれろ、つてとなにぬねのはひふへほま。 ch02.re:13 「らりるれろ、つて」"
    marks = ch02_marks(mk_issue(20, "t", body), mk_issue(10, "t", "ch02.re#L13"))
    assert_equal({ 13 => [mark(10), mark(20)] }, marks)
  end

  def test_an_issue_without_a_reference_or_a_quoted_fragment_marks_nothing
    assert_equal({}, ch02_marks(mk_issue(8, "へほまみ", "ch02 ぬねのはひふへほ。「よら」りる。")))
  end

  def test_existing_issues_for_a_candidate_by_current_in_the_title_or_the_body
    cache = cache_with(
      mk_issue(1, "t", "ぬね: ヤユヨラリルレロワヲンヴヵもやゆ"),
      mk_issue(2, "ヤユヨラリルレロワヲンヴヵ ほま", "x", state: "CLOSED"),
      mk_issue(3, "t", "ぺぽぱぴぷぺ")
    )
    assert_equal [mark(1), mark(2, "CLOSED")], cache.existing_for("ch02.re", "ヤユヨラリルレロワヲンヴヵ", 8, 8)
    assert_equal [], cache.existing_for("ch02.re", "ワヲンヴ", 8, 8)
    assert_equal [], cache.existing_for("ch02.re", "ばびぶべぼぱぴぷぺぽ。", 8, 8)
  end

  def test_existing_issues_for_a_candidate_by_overlapping_line_reference
    cache = cache_with(
      mk_issue(1, "t", "ch02.re:9-12"),
      mk_issue(2, "t", "ch02.re:10"),
      mk_issue(3, "t", "ch01.re:8"),
      mk_issue(4, "t", "ch02.re#L7-L8", state: "CLOSED")
    )
    assert_equal [mark(1), mark(4, "CLOSED")], cache.existing_for("ch02.re", "ぱぴぷぺぽぱぎぐげござ", 8, 9)
  end

  def test_asker_runs_claude_p_in_tmp_without_api_key
    captured = {}
    runner = Fixtures::FakeRunner.new do |argv, opts|
      captured[:dir_exists] = File.directory?(opts[:chdir])
      Yomikurabe::Result.new("ぬねのはひふへほまみむめ", "", 0)
    end
    asker = Yomikurabe::Asker.new(source: @source, source_root: "/src/book", guides: Fixtures::GUIDES, runner: runner, async: false)
    job = asker.start("ch01", 6, 7)
    call = runner.calls.first
    assert_equal "claude", call[:argv][0]
    assert_include call[:argv], "-p"
    assert_true call[:opts][:chdir].start_with?("/tmp/")
    assert_true captured[:dir_exists]
    assert_false File.exist?(call[:opts][:chdir])
    assert_equal({ "ANTHROPIC_API_KEY" => nil, "CLAUDECODE" => nil }, call[:opts][:env])
    assert_equal 600, call[:opts][:timeout]
    prompt = call[:opts][:stdin_data]
    assert_include prompt, "/src/book/aaa.md"
    assert_include prompt, "/src/book/bbb/ccc.md"
    assert_include prompt, "蒸し返さない"
    assert_include prompt, "Foo bar baz."
    assert_include prompt, "あいう1えお"
    assert_equal "done", job.status
    assert_equal "ぬねのはひふへほまみむめ", asker.payload(job)[:output]
  end

  def test_asker_prompt_without_guides_names_no_files
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new("ぬ", "", 0) }
    Yomikurabe::Asker.new(source: @source, source_root: "/src/book", guides: [], runner: runner, async: false).start("ch01", 6, 7)
    prompt = runner.calls.first[:opts][:stdin_data]
    assert_not_include prompt, "/src/book/"
    assert_not_include prompt, "ガイド"
    assert_include prompt, "訳者ではありません"
  end

  def test_draft_links_the_configured_branch
    d = Yomikurabe::Draft.build(@source, "ch01", 6, 7, repo: "example/book", branch: "zzz")
    assert_include d[:body], "（[ch01.re:6-7](https://github.com/example/book/blob/zzz/ch01.re#L6-L7)）"
  end

  def test_asker_reports_failure
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new("", "boom", 2) }
    asker = Yomikurabe::Asker.new(source: @source, source_root: "/src/book", guides: Fixtures::GUIDES, runner: runner, async: false)
    job = asker.start("ch01", 6, 7)
    assert_equal "error", job.status
    assert_equal({ exitstatus: 2, stderr: "boom" }, job.error)
  end

  def test_system_runner_reports_missing_command
    r = Yomikurabe::SystemRunner.new.call(["yomikurabe-no-such-command"])
    assert_equal 127, r.exitstatus
    assert_include r.stderr, "command not found"
  end

  def test_system_runner_passes_env_and_chdir
    runner = Yomikurabe::SystemRunner.new
    assert_equal "1\n", runner.call(["/usr/bin/printenv", "YOMIKURABE_X"], env: { "YOMIKURABE_X" => "1" }).stdout
    assert_match(%r{\A(/private)?/tmp\n\z}, runner.call(["/bin/pwd"], chdir: "/tmp").stdout)
  end

  def test_system_runner_unsets_env_with_nil
    ENV["YOMIKURABE_Y"] = "set"
    r = Yomikurabe::SystemRunner.new.call(["/usr/bin/printenv", "YOMIKURABE_Y"], env: { "YOMIKURABE_Y" => nil })
    assert_equal 1, r.exitstatus
    assert_equal "", r.stdout
  ensure
    ENV.delete("YOMIKURABE_Y")
  end

  def test_system_runner_times_out
    r = Yomikurabe::SystemRunner.new.call(["/bin/sleep", "5"], timeout: 0.2)
    assert_equal 124, r.exitstatus
    assert_include r.stderr, "timeout"
  end

  def elapsed
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    [yield, Process.clock_gettime(Process::CLOCK_MONOTONIC) - t]
  end

  def test_system_runner_times_out_even_when_a_grandchild_holds_the_pipes
    r, sec = elapsed { Yomikurabe::SystemRunner.new.call(["sh", "-c", "sleep 8 & sleep 8"], timeout: 1) }
    assert_equal 124, r.exitstatus
    assert_operator sec, :<, 5
  end

  def test_system_runner_returns_the_output_read_so_far_and_kills_the_whole_group_on_timeout
    r, sec = elapsed { Yomikurabe::SystemRunner.new.call(["sh", "-c", "sleep 20 & echo $!; sleep 20"], timeout: 1) }
    pid = r.stdout.to_i
    assert_equal 124, r.exitstatus
    assert_operator sec, :<, 5
    assert_operator pid, :>, 1
    sleep 0.3
    assert_raise(Errno::ESRCH) { Process.kill(0, pid) }
  ensure
    Process.kill("KILL", pid) if pid && pid > 1 && (Process.kill(0, pid) rescue false)
  end

  def test_system_runner_gives_up_waiting_for_pipes_a_leaked_grandchild_still_holds
    r, sec = elapsed { Yomikurabe::SystemRunner.new.call(["sh", "-c", "sleep 8 & echo hi"], timeout: 30) }
    assert_equal ["hi\n", 0], [r.stdout, r.exitstatus]
    assert_operator sec, :<, 6
  end

  def test_system_runner_reports_a_killed_process_with_no_exit_status
    r = Yomikurabe::SystemRunner.new.call(["sh", "-c", "kill -9 $$"])
    assert_nil r.exitstatus
    assert_include r.stderr, "signal"
  end

  def test_system_runner_scrubs_invalid_utf8
    r = Yomikurabe::SystemRunner.new.call(["/usr/bin/printf", "a\\377b"])
    assert_true r.stdout.valid_encoding?
    assert_equal "a�b", r.stdout
  end

  def gated_asker(async: true)
    gate = Queue.new
    runner = Fixtures::FakeRunner.new do
      gate.pop(timeout: 5)
      Yomikurabe::Result.new("ok", "", 0)
    end
    [Yomikurabe::Asker.new(source: @source, source_root: "/src/book", guides: Fixtures::GUIDES, runner: runner, async: async), gate]
  end

  def test_asker_refuses_a_second_ask_while_one_is_running
    asker, gate = gated_asker
    first = asker.start("ch01", 6, 7)
    assert_equal :busy, asker.start("ch01", 6, 7)
    gate << :go
    first.thread.join
    again = asker.start("ch01", 6, 7)
    assert_kind_of Yomikurabe::Asker::Job, again
    gate << :go
    again.thread.join
  end

  def test_asker_keeps_only_the_latest_fifty_jobs
    runner = Fixtures::FakeRunner.new { Yomikurabe::Result.new("ok", "", 0) }
    asker = Yomikurabe::Asker.new(source: @source, source_root: "/src/book", guides: Fixtures::GUIDES, runner: runner, async: false)
    last = 55.times.map { asker.start("ch01", 6, 7) }.last
    assert_equal 50, asker.jobs.size
    assert_include asker.jobs.keys, last.id
  end
end
