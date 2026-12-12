require_relative "test_helper"

class TestFindings < Test::Unit::TestCase
  def setup
    @dir = Dir.mktmpdir("yomikurabe-test-")
    @findings = Yomikurabe::Findings.new(@dir)
    @source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: Fixtures.default_runner)
    @chapter = @source.chapter("ch02")
    @ex = @source.expander
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def write_findings(chapter, list)
    FileUtils.mkdir_p(File.join(@dir, "findings"))
    File.write(File.join(@dir, "findings", "#{chapter}.json"), JSON.generate(list))
  end

  def finding(id, line, current, extra = {})
    {
      "id" => id, "file" => "ch02.re", "line" => line, "current" => current, "original" => "lorem ipsum dolor",
      "problem" => "ひふへほま", "proposals" => ["ぬA"], "confidence" => "high"
    }.merge(extra)
  end

  def test_no_file_means_no_findings
    r = @findings.payload("ch02", @chapter, @ex)
    assert_equal [], r[:findings]
    assert_equal [], r[:unlocated]
    assert_nil r[:error]
  end

  def test_loads_and_locates_finding_with_ellipsis_excerpt
    write_findings("ch02", [finding("ch02-008-a", 8, "ひふへほ、…ヤユヨラリルレロワヲンヴヵ…")])
    r = @findings.payload("ch02", @chapter, @ex)
    f = r[:findings].first
    assert_equal "ch02-008-a", f[:id]
    assert_equal [8, 8, false], [f[:line], f[:end_line], f[:moved]]
    assert_equal ["ぬA"], f[:proposals]
    assert_equal "pending", f[:status]
  end

  def test_reason_is_returned_with_the_finding_and_may_be_omitted
    write_findings("ch02", [
      finding("a", 8, "ひふへほ、", "reason" => "「ぬA」めもや、ぬねのはひふへほまみむ。"),
      finding("b", 8, "ひふへほ、")
    ])
    r = @findings.payload("ch02", @chapter, @ex)
    assert_equal ["「ぬA」めもや、ぬねのはひふへほまみむ。", nil], r[:findings].map { |f| f[:reason] }
    assert_nil r[:error]
  end

  def test_a_non_string_reason_excludes_the_finding_with_a_message
    write_findings("ch02", [finding("ok", 8, "ひふへほ、", "reason" => "r"), finding("bad", 8, "ひふへほ、", "reason" => 3)])
    r = @findings.payload("ch02", @chapter, @ex)
    assert_equal ["ok"], r[:findings].map { |f| f[:id] }
    assert_include r[:error], "bad:"
    assert_include r[:error], "reason"
  end

  def test_payload_carries_the_expanded_current_and_proposals_next_to_the_raw_ones
    write_findings("ch02", [finding("ch02-008-a", 8, "ひふへほ、", "proposals" => ["@<w>{foo bar}かきく", "@<b>{ぬ}2", "ねのぬ"])])
    f = @findings.payload("ch02", @chapter, @ex)[:findings].first
    assert_equal ["@<w>{foo bar}かきく", "@<b>{ぬ}2", "ねのぬ"], f[:proposals]
    assert_equal ["ヌネノハヒフヘホマミかきく", "ぬ2", "ねのぬ"], f[:proposals_text]
    assert_equal "ひふへほ、", f[:current_text]
  end

  def test_current_text_is_the_expanded_current_and_current_stays_raw
    write_findings("ch02", [finding("ch02-008-a", 8, "ひふへほ、")])
    ids = [["ほまみ@<w>{foo bar}むめ", "ほまみヌネノハヒフヘホマミむめ"], ["@<w>{foo bar}…@<b>{さし}", "ヌネノハヒフヘホマミ…さし"]]
    ids.each_with_index do |(raw, text), i|
      write_findings("ch02", [finding("x#{i}", 8, raw)])
      f = (@findings.payload("ch02", @chapter, @ex)[:findings] + @findings.payload("ch02", @chapter, @ex)[:unlocated]).first
      assert_equal [raw, text], f.values_at(:current, :current_text)
    end
  end

  def test_unlocated_findings_carry_the_expanded_texts_too
    write_findings("ch02", [finding("u", 9, "ばびぶべぼ@<w>{foo bar}ぱぴ。", "proposals" => ["@<w>{foo bar}"])])
    f = @findings.payload("ch02", @chapter, @ex)[:unlocated].first
    assert_equal ["ばびぶべぼヌネノハヒフヘホマミぱぴ。", ["ヌネノハヒフヘホマミ"]], f.values_at(:current_text, :proposals_text)
  end

  def test_relocates_when_line_drifted
    write_findings("ch02", [finding("ch02-020-a", 20, "らりるれろ、つてとなにぬね")])
    f = @findings.payload("ch02", @chapter, @ex)[:findings].first
    assert_equal [13, 13, true], [f[:line], f[:end_line], f[:moved]]
  end

  def test_relocation_keeps_range_length
    write_findings("ch02", [finding("ch02-010-a", 15, "ひふへほ、ヤユヨラリ", "end_line" => 16)])
    f = @findings.payload("ch02", @chapter, @ex)[:findings].first
    assert_equal [8, 9, true], [f[:line], f[:end_line], f[:moved]]
  end

  def test_finding_on_translation_after_blank_line_stays_in_place
    write_findings("ch02", [finding("ch02-013-a", 13, "らりるれろ、…のはひふへほま")])
    f = @findings.payload("ch02", @chapter, @ex)[:findings].first
    assert_equal [13, 13, false], [f[:line], f[:end_line], f[:moved]]
  end

  def test_unlocated_when_text_is_gone
    write_findings("ch02", [finding("ch02-009-a", 9, "ばびぶべぼぱぴぷぺぽ。")])
    r = @findings.payload("ch02", @chapter, @ex)
    assert_empty r[:findings]
    assert_equal ["ch02-009-a"], r[:unlocated].map { |f| f[:id] }
    assert_equal 9, r[:unlocated].first[:line]
  end

  def test_state_is_saved_and_applied
    write_findings("ch02", [finding("ch02-008-a", 8, "ひふへほ、")])
    @findings.set_state("ch02-008-a", "rejected")
    assert_equal({ "ch02-008-a" => { "status" => "rejected" } }, JSON.parse(File.read(File.join(@dir, "state.json"))))
    assert_equal "rejected", @findings.payload("ch02", @chapter, @ex)[:findings].first[:status]
  end

  def test_statuses_are_pending_rejected_and_filed
    assert_equal %w[pending rejected filed], Yomikurabe::Findings::STATUSES
    assert_raise(ArgumentError) { @findings.set_state("a", "adopted") }
  end

  def test_adopted_left_in_state_json_is_treated_as_pending_and_the_file_is_untouched
    write_findings("ch02", [finding("a", 8, "ひふへほ、"), finding("b", 9, "ふへほま")])
    raw = JSON.generate("a" => { "status" => "adopted" }, "b" => { "status" => "rejected" })
    File.write(File.join(@dir, "state.json"), raw)
    assert_equal %w[pending rejected], @findings.payload("ch02", @chapter, @ex)[:findings].map { |f| f[:status] }
    assert_equal 1, @findings.pending_count("ch02")
    assert_equal({ pending: 1, changed: 0 }, @findings.counts("ch02", @chapter, @ex))
    assert_equal raw, File.read(File.join(@dir, "state.json"))
  end

  def test_filed_state_keeps_issue_number
    write_findings("ch02", [finding("ch02-008-a", 8, "ひふへほ、")])
    @findings.set_state("ch02-008-a", "filed", issue: 77)
    f = @findings.payload("ch02", @chapter, @ex)[:findings].first
    assert_equal ["filed", 77], [f[:status], f[:issue]]
  end

  def test_pending_count_counts_only_pending
    write_findings("ch02", [finding("a", 8, "ひふへほ、"), finding("b", 9, "ふへほま"), finding("c", 12, "らりるれ")])
    assert_equal 3, @findings.pending_count("ch02")
    @findings.set_state("a", "filed", issue: 9)
    @findings.set_state("b", "rejected")
    assert_equal 1, @findings.pending_count("ch02")
    @findings.set_state("a", "pending")
    assert_equal 2, @findings.pending_count("ch02")
  end

  def test_rewriting_findings_file_does_not_touch_state
    write_findings("ch02", [finding("a", 8, "ひふへほ、")])
    @findings.set_state("a", "rejected")
    before = File.read(File.join(@dir, "state.json"))
    write_findings("ch02", [finding("a", 8, "ひふへほ、"), finding("b", 9, "ふへほま")])
    assert_equal before, File.read(File.join(@dir, "state.json"))
    assert_equal %w[rejected pending], @findings.payload("ch02", @chapter, @ex)[:findings].map { |f| f[:status] }
  end

  def test_unlocated_items_are_marked_changed
    write_findings("ch02", [finding("ch02-009-a", 9, "ばびぶべぼぱぴぷぺぽ。")])
    assert_true @findings.payload("ch02", @chapter, @ex)[:unlocated].first[:changed]
  end

  def test_counts_separate_pending_and_changed
    write_findings("ch02", [finding("a", 8, "ひふへほ、"), finding("b", 9, "ばびぶべぼぱぴぷぺぽ。"), finding("c", 9, "ぱぴぷぺぽぱぴぷぺ、ぽぱぴ")])
    assert_equal({ pending: 3, changed: 2 }, @findings.counts("ch02", @chapter, @ex))
    @findings.set_state("b", "rejected")
    assert_equal({ pending: 2, changed: 1 }, @findings.counts("ch02", @chapter, @ex))
    assert_equal({ pending: 0, changed: 0 }, @findings.counts("ch01", @source.chapter("ch01"), @ex))
  end

  def test_unknown_status_is_rejected
    assert_raise(ArgumentError) { @findings.set_state("a", "done") }
  end

  def test_broken_json_is_reported
    FileUtils.mkdir_p(File.join(@dir, "findings"))
    File.write(File.join(@dir, "findings", "ch02.json"), "{oops")
    r = @findings.payload("ch02", @chapter, @ex)
    assert_empty r[:findings]
    assert_include r[:error], "ch02.json"
  end
end
