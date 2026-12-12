module Yomikurabe
  Line = Struct.new(:no, :raw, :note)
  Heading = Struct.new(:level, :kind, :number, :ja, :en)
  Block = Struct.new(:index, :en, :ja, :section)
  Chapter = Struct.new(:id, :blocks) do
    def ja_lines
      blocks.flat_map(&:ja)
    end

    def title_heading
      blocks.each { |b| b.section.each { |h| return h if h.kind == :chapter } }
      nil
    end
  end
  Entry = Struct.new(:id, :file, :kind, :part, keyword_init: true)

  class Words
    ROW = /\A"((?:[^"]|"")*)","((?:[^"]|"")*)"/

    def initialize(table = {})
      @table = table
    end

    def self.load(path)
      table = {}
      File.foreach(path, chomp: true) do |line|
        m = ROW.match(line) or next
        key = m[1].gsub('""', '"')
        next if key.start_with?("#")
        table[key] = m[2].gsub('""', '"')
      end
      new(table)
    end

    def [](key)
      @table[key]
    end
  end

  module ReParser
    HEADING = /\A(={1,6})(\[\/?column\])?(?:[ \t]+(.*))?\z/

    module_function

    def blocks(text)
      blocks = []
      cur = nil
      text.each_line.with_index(1) do |l, no|
        line = l.chomp
        if line.strip.empty?
          cur = nil
          next
        end
        if line.start_with?("#@#")
          cur = new_block(blocks) if cur.nil? || !cur.ja.empty?
          cur.en << Line.new(no, line.sub(/\A#@# ?/, ""))
        else
          cur = new_block(blocks) if cur.nil?
          cur.ja << Line.new(no, line)
        end
      end
      blocks = merge_split_pairs(blocks)
      assign_sections(blocks)
      blocks
    end

    def merge_split_pairs(blocks)
      blocks.each { |b| mark_notes(b) }
      merged = []
      blocks.each do |b|
        prev = merged.last
        if prev && prev.ja.empty? && !prev.en.empty? && b.en.empty? && !b.ja.empty?
          prev.ja.concat(b.ja)
        elsif prev && prev.ja.empty? && !note_block?(prev) && note_block?(b)
          prev.en.concat(b.en)
          prev.ja.concat(b.ja)
        else
          merged << b
        end
      end
      merged.each_with_index { |b, i| b.index = i }
    end

    def mark_notes(block)
      lines = block.en
      i = 0
      while i < lines.size
        close = lines[i].raw.lstrip.start_with?("[") ? (i...lines.size).find { |j| lines[j].raw.rstrip.end_with?("]") } : nil
        if close
          lines[i..close].each { |l| l.note = true }
          i = close + 1
        else
          i += 1
        end
      end
    end

    def note_block?(block)
      !block.en.empty? && block.en.all?(&:note)
    end

    def new_block(blocks)
      b = Block.new(blocks.size, [], [], [])
      blocks << b
      b
    end

    def find_heading(lines)
      lines.each do |l|
        m = HEADING.match(l.raw) and return m
      end
      nil
    end

    def assign_sections(blocks)
      stack = {}
      sec_count = 0
      blocks.each do |b|
        en_h = find_heading(b.en)
        ja_h = find_heading(b.ja)
        if en_h || ja_h
          marker = (ja_h || en_h)
          level = [marker[1].size, 3].min
          if marker[2] == "[/column]"
            stack.delete_if { |lv, h| lv >= 3 && h.kind == :column }
          else
            kind = heading_kind(level, marker[2])
            sec_count += 1 if kind == :section
            number = kind == :section ? "#{sec_count}" : nil
            stack.delete_if { |lv, _| lv >= level }
            stack[level] = Heading.new(level, kind, number, ja_h && ja_h[3].to_s, en_h && en_h[3].to_s)
          end
        end
        b.section = stack.keys.sort.map { |k| stack[k] }
      end
    end

    def heading_kind(level, marker)
      return :column if marker == "[column]"
      { 1 => :chapter, 2 => :section }.fetch(level, :subsection)
    end
  end

  class Expander
    TAG = /@<(\w+)>\{((?:\\.|[^}\\])*)\}/m
    ARG = /\A\[((?:\\.|[^\]\\])*)\]/m

    def initialize(words:, titles:, numbers:)
      @words = words
      @titles = titles
      @numbers = numbers
    end

    def html(raw)
      line(raw, :html)
    end

    def text(raw)
      line(raw, :text)
    end

    private

    def line(raw, mode)
      cmd = split_cmd(raw)
      return inline(raw, mode) unless cmd
      name, args, rest = cmd
      if mode == :text
        "//#{name}" + args.map { |a| "[#{inline(a, :text)}]" }.join + rest
      else
        command_html(name, args, rest)
      end
    end

    def command_html(name, args, rest)
      dim_first = %w[footnote image].include?(name)
      head = +"//#{name}"
      head << "[#{CGI.escapeHTML(args[0])}]" if dim_first && args[0]
      parts = +"<span class=\"cmd\">#{head}</span>"
      body_args = dim_first ? args.drop(1) : args
      body_args.each { |a| parts << " " << inline(a, :html) }
      parts << "<span class=\"cmd\"> #{CGI.escapeHTML(rest)}</span>" unless rest.empty?
      parts
    end

    def split_cmd(raw)
      m = raw.match(/\A\/\/(\}|\w+)/) or return nil
      rest = m.post_match
      args = []
      while (a = ARG.match(rest))
        args << a[1].gsub(/\\([\\\]])/, '\1')
        rest = a.post_match
      end
      [m[1], args, rest]
    end

    def inline(raw, mode)
      out = +""
      pos = 0
      while (m = TAG.match(raw, pos))
        out << esc(raw[pos...m.begin(0)], mode)
        out << tag(m[1], m[2].gsub(/\\([\\}])/, '\1'), mode)
        pos = m.end(0)
      end
      out << esc(raw[pos..], mode)
    end

    def esc(str, mode)
      mode == :html ? CGI.escapeHTML(str) : str
    end

    def tag(name, arg, mode)
      html = mode == :html
      case name
      when "w", "wb"
        word = @words[arg]
        label = word || "[missing word: #{arg}]"
        return label unless html
        cls = word ? "w" : "w missing"
        el = name == "wb" ? "b" : "span"
        "<#{el} class=\"#{cls}\" title=\"#{CGI.escapeHTML(arg)}\">#{CGI.escapeHTML(label)}</#{el}>"
      when "b"
        html ? "<b>#{CGI.escapeHTML(arg)}</b>" : arg
      when "href"
        url, label = arg.split(/,\s*/, 2)
        if html
          "<a href=\"#{CGI.escapeHTML(url)}\" target=\"_blank\" rel=\"noopener\">#{CGI.escapeHTML(label || url)}</a>"
        else
          label ? "#{label} (#{url})" : url
        end
      when "fn"
        html ? "<sup class=\"fn\">*#{CGI.escapeHTML(arg)}</sup>" : "*#{arg}"
      when "chap"
        chap_label(arg, esc_mode: mode)
      when "chapref"
        title = @titles.call(arg)
        label = chap_label(arg, esc_mode: :text)
        full = title ? "#{label}「#{title}」" : label
        esc(full, mode)
      when "br"
        html ? "<br>" : "\n"
      when "img"
        esc("図#{arg}", mode)
      else
        esc(arg, mode)
      end
    end

    def chap_label(id, esc_mode:)
      number = @numbers.call(id)
      esc(number ? "第#{number}章" : id, esc_mode)
    end
  end

  class Source
    KINDS = { "PREDEF" => :pre, "APPENDIX" => :appendix, "POSTDEF" => :post }.freeze

    attr_reader :root

    def initialize(root, runner:)
      @root = root
      @runner = runner
      @chapters = {}
      @words = nil
      @words_mtime = nil
    end

    def reload!
      @chapters.clear
      @words = nil
      @book_texts = nil
    end

    def fresh_rev
      r = @runner.call(["git", "-C", @root, "rev-parse", "--short", "HEAD"])
      r.success? ? r.stdout.strip : "unknown (#{r.stderr.strip})"
    end

    def rev
      fresh_rev
    end

    def pull_ff_only
      before = fresh_rev
      r = @runner.call(["git", "-C", @root, "pull", "--ff-only"], env: { "GIT_TERMINAL_PROMPT" => "0" }, timeout: 120)
      unless r.success?
        return { ok: false, before: before, exitstatus: r.exitstatus, stderr: r.stderr, stdout: r.stdout }
      end
      reload!
      after = rev
      { ok: true, before: before, after: after, commits: commit_count(before, after), stdout: r.stdout }
    end

    def commit_count(before, after)
      return 0 if before == after
      r = @runner.call(["git", "-C", @root, "rev-list", "--count", "#{before}..#{after}"])
      r.success? ? r.stdout.strip.to_i : nil
    end

    def changed_lines(file, base, rows)
      r = @runner.call(["git", "-C", @root, "-c", "color.ui=never", "diff", "--no-ext-diff", "--no-color", "--unified=0", base, "HEAD", "--", file])
      return { error: { exitstatus: r.exitstatus, stderr: r.stderr } } unless r.success?
      row_set = rows.to_set
      sorted = rows.sort
      added = []
      deleted = []
      r.stdout.each_line do |l|
        m = l.match(/\A@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@/) or next
        start = m[1].to_i
        len = m[2] ? m[2].to_i : 1
        if len.zero?
          mark = sorted.find { |n| n >= start + 1 } || sorted.reverse.find { |n| n <= start }
          deleted << mark if mark
        else
          added.concat((start...start + len).select { |n| row_set.include?(n) })
        end
      end
      { added: added.uniq.sort, deleted: deleted.uniq.sort }
    end

    def entries
      cat = YAML.safe_load_file(catalog_path)
      list = []
      Array(cat["PREDEF"]).each { |f| list << entry(f, :pre) }
      Array(cat["CHAPS"]).each do |item|
        if item.is_a?(Hash)
          item.each do |part, chaps|
            list << entry(part, :part)
            Array(chaps).each { |f| list << entry(f, :chap, part: File.basename(part, ".re")) }
          end
        else
          list << entry(item, :chap)
        end
      end
      Array(cat["APPENDIX"]).each { |f| list << entry(f, :appendix) }
      Array(cat["POSTDEF"]).each { |f| list << entry(f, :post) }
      list
    end

    def entry(file, kind, part: nil)
      Entry.new(id: File.basename(file, ".re"), file: file, kind: kind, part: part)
    end

    def entry_for(id)
      entries.find { |e| e.id == id }
    end

    def chapter(id)
      e = entry_for(id) or return nil
      path = File.join(@root, e.file)
      mtime = File.mtime(path)
      cached = @chapters[id]
      return cached[1] if cached && cached[0] == mtime
      ch = Chapter.new(id, ReParser.blocks(File.read(path)))
      @chapters[id] = [mtime, ch]
      ch
    end

    def book_ja_texts
      list = entries
      key = list.map { |e| [e.id, File.mtime(File.join(@root, e.file))] } << words_mtime
      return @book_texts if @book_texts && @book_texts_key == key
      ex = expander
      @book_texts_key = key
      @book_texts = list.flat_map { |e| (chapter(e.id)&.ja_lines || []).map { |l| ex.text(l.raw) } }
    end

    def book_config
      path = File.join(@root, "config.yml")
      return {} unless File.exist?(path)
      YAML.safe_load_file(path, aliases: true, permitted_classes: [Date, Time]) || {}
    end

    def catalog_path
      File.join(@root, book_config.fetch("catalogfile", "catalog.yml"))
    end

    def words_path
      file = book_config["words_file"] or return nil
      File.join(@root, file)
    end

    def words_mtime
      path = words_path
      path && File.mtime(path)
    end

    def words
      mtime = words_mtime
      return @words if @words && @words_mtime == mtime
      @words_mtime = mtime
      @words = mtime ? Words.load(words_path) : Words.new
    end

    def expander
      Expander.new(words: words, titles: ->(id) { chapter_title(id) }, numbers: ->(id) { chapter_number(id) })
    end

    def chapter_number(id)
      index = entries.select { |e| e.kind == :chap }.index { |e| e.id == id }
      index && index + 1
    end

    def chapter_title(id)
      ch = chapter(id) or return nil
      heading_title(ch.title_heading, expander)
    end

    def heading_title(h, ex = expander)
      return nil unless h
      raw = h.ja.to_s.strip.empty? ? h.en.to_s : h.ja
      ex.text(raw.strip)
    end

    def heading_label(h, chapter_id, ex = expander)
      title = heading_title(h, ex)
      num = chapter_number(chapter_id) && h.number ? "#{chapter_number(chapter_id)}.#{h.number} " : ""
      "#{num}#{title}"
    end

    def section_label(chapter, block)
      ex = expander
      sec = block.section.find { |h| h.kind == :section }
      sub = block.section.find { |h| h.level == 3 }
      base = sec || block.section.find { |h| h.kind == :chapter }
      return chapter.id unless base
      label = heading_label(base, chapter.id, ex)
      label += " ＞ #{heading_title(sub, ex)}" if sub && base.kind == :section
      label
    end

    def chapter_list
      ex = expander
      entries.map do |e|
        ch = chapter(e.id)
        {
          id: e.id, file: e.file, kind: e.kind, part: e.part,
          number: chapter_number(e.id),
          title: ch ? heading_title(ch.title_heading, ex) : nil
        }
      end
    end

    def chapter_blocks_json(id)
      ch = chapter(id) or return nil
      ex = expander
      sections = []
      seen = {}
      blocks = ch.blocks.map do |b|
        key = b.section.map(&:object_id)
        sec = seen[key] ||= begin
          sections << b.section.map { |h| section_json(h, id, ex) }
          sections.size - 1
        end
        {
          index: b.index, sec: sec,
          en: b.en.map { |l| { line: l.no, html: ex.html(l.raw), note: l.note ? true : false } },
          ja: b.ja.map { |l| { line: l.no, html: ex.html(l.raw) } }
        }
      end
      { id: id, title: heading_title(ch.title_heading, ex), sections: sections, blocks: blocks }
    end

    def section_json(h, chapter_id, ex)
      label = heading_label(h, chapter_id, ex)
      label = "コラム #{label}" if h.kind == :column
      { level: h.level, kind: h.kind, label: label }
    end
  end
end
