require_relative "test_helper"

class TestManuscript < Test::Unit::TestCase
  def setup
    @source = Yomikurabe::Source.new(Fixtures::SOURCE, runner: Fixtures.default_runner)
    @ex = @source.expander
  end

  def test_catalog_order_and_kinds
    got = @source.entries.map { |e| [e.id, e.kind, e.part] }
    assert_equal [
      ["pr01", :pre, nil],
      ["pa01", :part, nil],
      ["ch01", :chap, "pa01"],
      ["ch02", :chap, "pa01"],
      ["ap01", :post, nil]
    ], got
  end

  def with_copy
    Dir.mktmpdir("yomikurabe-src-") do |dir|
      FileUtils.cp_r(File.join(Fixtures::SOURCE, "."), dir)
      yield dir
    end
  end

  def test_chapters_are_numbered_by_catalog_order_not_by_file_name
    with_copy do |dir|
      File.rename(File.join(dir, "ch01.re"), File.join(dir, "zzz.re"))
      File.rename(File.join(dir, "ch02.re"), File.join(dir, "aaa.re"))
      File.write(File.join(dir, "catalog.yml"), "PREDEF:\n  - pr01.re\nCHAPS:\n  - pa01.re:\n    - zzz.re\n  - aaa.re\n")
      source = Yomikurabe::Source.new(dir, runner: Fixtures.default_runner)
      assert_equal [1, 2, nil, nil], %w[zzz aaa pa01 pr01].map { |id| source.chapter_number(id) }
      assert_equal "第2章とpr01", source.expander.text("@<chap>{aaa}と@<chap>{pr01}")
    end
  end

  def test_catalogfile_in_config_yml_chooses_the_catalog
    with_copy do |dir|
      File.write(File.join(dir, "other.yml"), "CHAPS:\n  - ch02.re\n")
      File.write(File.join(dir, "config.yml"), "words_file: words.csv\ncatalogfile: other.yml\n")
      source = Yomikurabe::Source.new(dir, runner: Fixtures.default_runner)
      assert_equal ["ch02"], source.entries.map(&:id)
    end
  end

  def test_without_words_file_words_are_not_expanded
    with_copy do |dir|
      File.delete(File.join(dir, "config.yml"))
      source = Yomikurabe::Source.new(dir, runner: Fixtures.default_runner)
      assert_equal "[missing word: foo bar]", source.expander.text("@<w>{foo bar}")
    end
  end

  def test_config_yml_with_dates_is_readable
    with_copy do |dir|
      File.write(File.join(dir, "config.yml"), "date: 2000-01-01\nwords_file: words.csv\n")
      source = Yomikurabe::Source.new(dir, runner: Fixtures.default_runner)
      assert_equal "ヌネノハヒフヘホマミ", source.expander.text("@<w>{foo bar}")
    end
  end

  def test_catalog_of_real_form_with_empty_appendix
    assert_equal "pr01.re", @source.entry_for("pr01").file
    assert_nil @source.entry_for("ch99")
  end

  def test_book_ja_texts_are_the_expanded_translation_lines_of_every_chapter
    texts = @source.book_ja_texts
    expected = @source.entries.sum { |e| (@source.chapter(e.id)&.ja_lines || []).size }
    assert_equal expected, texts.size
    assert_include texts, "あいう1えお。ヌネノハヒフヘホマミくさしそ。"
    assert_include texts, "らりるれろ、つてとなにぬねのはひふへほま。"
    assert_same texts, @source.book_ja_texts
  end

  def test_book_ja_texts_follow_a_changed_chapter_file
    Dir.mktmpdir("yomikurabe-src-") do |dir|
      Fixtures.source_with_tail(dir, "")
      source = Yomikurabe::Source.new(dir, runner: Fixtures.default_runner)
      before = source.book_ja_texts
      path = File.join(dir, "ch02.re")
      File.write(path, File.read(path) + "\n#@# Yarp.\nぬねのはひふへほま。\n")
      File.utime(Time.now + 5, Time.now + 5, path)
      assert_equal before.size + 1, source.book_ja_texts.size
    end
  end

  def test_blocks_pair_original_and_translation_with_line_numbers
    blocks = @source.chapter("ch01").blocks
    assert_equal 16, blocks.size
    b = blocks[1]
    assert_equal [4, 5], b.en.map(&:no)
    assert_equal ["Foo bar baz.", "Qux quux corge."], b.en.map(&:raw)
    assert_equal [6, 7], b.ja.map(&:no)
  end

  def test_original_then_blank_then_translation_is_one_block
    blocks = @source.chapter("ch01").blocks
    assert_equal [12], blocks[3].en.map(&:no)
    assert_equal [14], blocks[3].ja.map(&:no)
    assert_equal [48], blocks[13].en.map(&:no)
    assert_equal [50], blocks[13].ja.map(&:no)
  end

  def test_original_only_and_translation_only_blocks_remain
    blocks = @source.chapter("ch01").blocks
    assert_equal [[46], []], [blocks[12].en.map(&:no), blocks[12].ja.map(&:no)]
    assert_equal [[], [37]], [blocks[10].en.map(&:no), blocks[10].ja.map(&:no)]
    assert_equal [[], [52]], [blocks[14].en.map(&:no), blocks[14].ja.map(&:no)]
    assert_equal [[54], []], [blocks[15].en.map(&:no), blocks[15].ja.map(&:no)]
  end

  def test_original_blank_note_translation_is_one_block_with_note_lines_marked
    blocks = @source.chapter("ch02").blocks
    assert_equal 6, blocks.size
    b = blocks[4]
    assert_equal [15, 17, 18], b.en.map(&:no)
    assert_equal [nil, true, true], b.en.map(&:note)
    assert_equal ["Blorp quib.", "[訳注：ぬねのはひ", "ふへ。]"], b.en.map(&:raw)
    assert_equal [19], b.ja.map(&:no)
  end

  def test_single_line_note_without_translation_joins_original_and_then_translation_follows
    b = @source.chapter("ch02").blocks[5]
    assert_equal [21, 23], b.en.map(&:no)
    assert_equal [nil, true], b.en.map(&:note)
    assert_equal [25], b.ja.map(&:no)
  end

  def test_note_lines_directly_after_the_original_are_marked_without_a_blank_line
    blocks = Yomikurabe::ReParser.blocks("#@# Hoom brap.\n#@# [訳注：ぬねの\n#@# はひふ。]\nほまみむめ。\n")
    assert_equal 1, blocks.size
    assert_equal ["Hoom brap.", "[訳注：ぬねの", "はひふ。]"], blocks[0].en.map(&:raw)
    assert_equal [nil, true, true], blocks[0].en.map(&:note)
    assert_equal [4], blocks[0].ja.map(&:no)
  end

  def test_single_line_note_directly_after_the_original_is_marked
    blocks = Yomikurabe::ReParser.blocks("#@# Hoom brap.\n#@# [訳注：ぬね]\nほまみむめ。\n")
    assert_equal [nil, true], blocks[0].en.map(&:note)
  end

  def test_original_after_a_note_in_the_same_block_is_not_marked
    blocks = Yomikurabe::ReParser.blocks("#@# Hoom xa.\n#@# [訳注：ぬね]\n#@# Hoom xb.\nほまみむめ。\n")
    assert_equal [nil, true, nil], blocks[0].en.map(&:note)
  end

  def test_bracket_that_never_closes_is_not_a_note
    blocks = Yomikurabe::ReParser.blocks("#@# Hoom brap.\n#@# [ぬねのはひふ\n#@# ふへほま\nほまみむめ。\n")
    assert_equal [nil, nil, nil], blocks[0].en.map(&:note)
  end

  def test_note_flag_in_chapter_json
    json = @source.chapter_blocks_json("ch02")
    assert_equal [false, true, true], json[:blocks][4][:en].map { |l| l[:note] }
  end

  def test_translation_then_original_is_not_merged
    blocks = @source.chapter("ch01").blocks
    assert_not_equal blocks[14].index, blocks[15].index
    assert_empty blocks[15].ja
  end

  def test_block_indexes_are_sequential
    assert_equal (0..15).to_a, @source.chapter("ch01").blocks.map(&:index)
  end

  def test_bare_marker_line_is_blank_original_line
    b = @source.chapter("ch01").blocks[4]
    assert_equal [16, 17, 18, 19], b.en.map(&:no)
    assert_equal ["Xyzzy:", "", " * thud a", " * thud b"], b.en.map(&:raw)
    assert_equal [20, 21], b.ja.map(&:no)
    assert_equal " * まみむ@<br>{}めも", b.ja.first.raw
  end

  def test_section_paths
    blocks = @source.chapter("ch01").blocks
    kinds = ->(b) { b.section.map(&:kind) }
    assert_equal [:chapter], kinds.(blocks[0])
    assert_equal [:chapter], kinds.(blocks[1])
    assert_equal [:chapter, :section], kinds.(blocks[2])
    assert_equal [:chapter, :section], kinds.(blocks[4])
    assert_equal [:chapter, :section, :column], kinds.(blocks[6])
    assert_equal [:chapter, :section], kinds.(blocks[7])
    assert_equal [:chapter, :section], kinds.(blocks[9])
    assert_equal %w[1 2], [blocks[2].section[1].number, blocks[9].section[1].number]
  end

  def test_section_labels_in_chapter_json
    json = @source.chapter_blocks_json("ch01")
    labels = json[:sections].map { |path| path.map { |h| h[:label] } }
    assert_include labels, ["ヌネノハヒフヘホマミかきく", "1.1 たちつて", "コラム ハヒフヘホマ"]
    assert_include labels, ["ヌネノハヒフヘホマミかきく", "1.2 なにぬねの"]
    assert_equal "1.2 なにぬねの", @source.section_label(@source.chapter("ch01"), @source.chapter("ch01").blocks[9])
  end

  def test_front_matter_has_no_section_number
    json = @source.chapter_blocks_json("pr01")
    assert_equal [["にぬ"]], json[:sections].map { |p| p.map { |h| h[:label] } }
  end

  def test_chapter_title_and_list
    assert_equal "さしすせそ", @source.chapter_title("ch02")
    titles = @source.chapter_list.map { |c| [c[:id], c[:title]] }
    assert_include titles, ["pa01", "てとな"]
    assert_include titles, ["ch01", "ヌネノハヒフヘホマミかきく"]
  end

  def test_rev_from_git
    assert_equal "abc1234", @source.rev
  end

  def test_expand_word_and_missing_word
    html = @ex.html("@<w>{foo bar}と@<w>{zzz}")
    assert_include html, '<span class="w" title="foo bar">ヌネノハヒフヘホマミ</span>'
    assert_include html, "[missing word: zzz]"
    assert_equal "ヌネノハヒフヘホマミと[missing word: zzz]", @ex.text("@<w>{foo bar}と@<w>{zzz}")
  end

  def test_disabled_word_row_is_missing_and_quoted_key_works
    assert_equal "[missing word: # xyz]", @ex.text('@<w>{# xyz}')
    assert_equal "「ぬね」", @ex.text('@<w>{qux "zap"}')
  end

  def test_expand_wb_b_href_fn_chap_br_img
    assert_equal '<b class="w" title="quux">ラリルレロワ</b>', @ex.html("@<wb>{quux}")
    assert_equal "<b>ぬね</b>", @ex.html("@<b>{ぬね}")
    assert_equal '<a href="https://e.com/x" target="_blank" rel="noopener">ひふへ</a>', @ex.html("@<href>{https://e.com/x, ひふへ}")
    assert_equal '<a href="https://e.com/x" target="_blank" rel="noopener">https://e.com/x</a>', @ex.html("@<href>{https://e.com/x}")
    assert_equal "ひふへ (https://e.com/x)", @ex.text("@<href>{https://e.com/x, ひふへ}")
    assert_equal '<sup class="fn">*note1</sup>', @ex.html("@<fn>{note1}")
    assert_equal "*note1", @ex.text("@<fn>{note1}")
    assert_equal "第1章", @ex.text("@<chap>{ch01}")
    assert_equal "第2章「さしすせそ」", @ex.text("@<chapref>{ch02}")
    assert_equal "a<br>b", @ex.html("a@<br>{}b")
    assert_equal "a\nb", @ex.text("a@<br>{}b")
    assert_equal "図img1", @ex.text("@<img>{img1}")
    assert_equal "ふへ", @ex.text("@<code>{ふへ}")
  end

  def test_html_escaping_of_plain_text
    assert_equal "a &lt;b&gt; &amp; c", @ex.html("a <b> & c")
  end

  def test_block_commands_are_dimmed
    assert_equal '<span class="cmd">//emlist</span><span class="cmd"> {</span>', @ex.html("//emlist{")
    html = @ex.html("//footnote[note1][ぬね@<br>{}ふへ]")
    assert_include html, '<span class="cmd">//footnote[note1]</span>'
    assert_include html, "ぬね<br>ふへ"
    assert_equal '<span class="cmd">//}</span>', @ex.html("//}")
    assert_equal "//footnote[note1][ぬね\nふへ]", @ex.text("//footnote[note1][ぬね@<br>{}ふへ]")
  end

  def test_list_markers_are_kept
    assert_equal " * まみ", @ex.text(" * まみ")
    assert_equal " : ゆよ", @ex.text(" : ゆよ")
  end
end
