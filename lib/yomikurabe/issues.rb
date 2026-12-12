module Yomikurabe
  Result = Struct.new(:stdout, :stderr, :exitstatus) do
    def initialize(stdout = "", stderr = "", exitstatus = nil)
      super(Result.clean(stdout), Result.clean(stderr), exitstatus)
    end

    def self.clean(text)
      text.to_s.dup.force_encoding(Encoding::UTF_8).scrub
    end

    def success?
      exitstatus == 0
    end
  end

  class SystemRunner
    TIMEOUT_STATUS = 124
    TERM_GRACE = 5
    READ_GRACE = 2

    def call(argv, chdir: nil, env: {}, timeout: 120, stdin_data: nil)
      opts = { pgroup: true }
      opts[:chdir] = chdir if chdir
      Open3.popen3(env, *argv, **opts) do |stdin, stdout, stderr, thr|
        writer = Thread.new { write_stdin(stdin, stdin_data) }
        out, out_buf = drain(stdout)
        err, err_buf = drain(stderr)
        timed_out = !thr.join(timeout)
        terminate(thr) if timed_out
        leaked = !join_within([out, err, writer], READ_GRACE)
        signal_group("KILL", thr.pid) if leaked
        [writer, out, err].each { |t| t.kill if t.alive? }
        status = thr.value
        stderr_text = Result.clean(err_buf)
        if timed_out
          Result.new(out_buf, "#{stderr_text}timeout after #{timeout}s\n", TIMEOUT_STATUS)
        elsif status.exitstatus.nil?
          Result.new(out_buf, "#{stderr_text}terminated by signal #{status.termsig}\n", nil)
        else
          Result.new(out_buf, stderr_text, status.exitstatus)
        end
      end
    rescue Errno::ENOENT
      Result.new("", "command not found: #{argv.first}\n", 127)
    rescue SystemCallError => e
      Result.new("", "#{e.class}: #{e.message}\n", 126)
    end

    private

    def drain(io)
      buf = String.new(encoding: Encoding::BINARY)
      thread = Thread.new do
        loop { buf << io.readpartial(65536) }
      rescue EOFError, IOError
        nil
      end
      [thread, buf]
    end

    def join_within(threads, seconds)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
      threads.all? { |t| t.join([deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC), 0].max) }
    end

    def terminate(thr)
      signal_group("TERM", thr.pid)
      thr.join(TERM_GRACE)
      signal_group("KILL", thr.pid)
      thr.join
    end

    def signal_group(signal, pid)
      Process.kill(signal, -pid)
    rescue Errno::ESRCH, Errno::EPERM
      nil
    end

    def write_stdin(stdin, data)
      stdin.write(data) if data
      stdin.close
    rescue Errno::EPIPE
      nil
    end
  end

  module Draft
    module_function

    def title(chapter_id, rest = "")
      "[#{chapter_id}] #{rest}"
    end

    def range_label(file, from, to)
      from == to ? "#{file}:#{from}" : "#{file}:#{from}-#{to}"
    end

    def section_text(heading, content)
      content.to_s.empty? ? "# #{heading}\n" : "# #{heading}\n#{content}\n"
    end

    SENTENCE_LIMIT = 40
    FOCUS_LIMIT = 25

    def clip(text, limit)
      chars = text.to_s.gsub(/\r?\n/, " ").chars
      chars.size > limit ? "#{chars.first(limit).join}…" : chars.join
    end

    def range_link(repo, branch, file, from, to)
      anchor = from == to ? "L#{from}" : "L#{from}-L#{to}"
      "[#{range_label(file, from, to)}](https://github.com/#{repo}/blob/#{branch}/#{file}##{anchor})"
    end

    def sentences(line)
      line.scan(/[^。]*。|[^。]+\z/)
    end

    def locate_sentence(current_text, focus)
      keys = [focus, focus.split(/…|\.\.\./).map(&:strip).reject(&:empty?).first, focus.split("\n").first].compact.reject(&:empty?)
      lines = current_text.split("\n")
      keys.each do |key|
        line = lines.find { |l| l.include?(key) } or next
        sentence = sentences(line).find { |s| s.include?(key) } or next
        return sentence
      end
      nil
    end

    def locate_line(current_text, focus)
      return nil if focus.to_s.empty?
      sentence = locate_sentence(current_text, focus) or return nil
      if focus.delete_suffix("。") == sentence.delete_suffix("。")
        "「#{clip(focus, FOCUS_LIMIT)}」の文。"
      else
        "「#{clip(sentence, SENTENCE_LIMIT)}」の文のうち、「#{clip(focus, FOCUS_LIMIT)}」の箇所。"
      end
    end

    def content_locator(current_text, focus)
      locate_line(current_text, focus) || begin
        first = current_text.to_s.split("\n").find { |l| !l.strip.empty? }
        first && "「#{clip(first, SENTENCE_LIMIT)}」で始まる箇所。"
      end
    end

    def body(chapter_id:, section:, file:, from:, to:, repo:, branch:, current:, proposals: [], reason: "", focus: nil)
      parts = []
      head = "# 内容\n`#{chapter_id}` の「#{section}」（#{range_link(repo, branch, file, from, to)}）\n"
      locator = content_locator(current, focus)
      head += "#{locator}\n" if locator
      parts << head
      parts << section_text("変更案", proposals.map { |p| "- #{p}" }.join("\n"))
      parts << section_text("理由", reason)
      parts << section_text("現状", current)
      parts.join("\n")
    end

    def selection(source, chapter_id, from, to)
      ch = source.chapter(chapter_id) or return nil
      from, to = [from, to].minmax
      ex = source.expander
      touched = ch.blocks.select do |b|
        (b.en + b.ja).any? { |l| l.no.between?(from, to) }
      end
      return nil if touched.empty?
      ja_in = touched.flat_map(&:ja).select { |l| l.no.between?(from, to) }
      en_all = touched.flat_map(&:en).reject(&:note)
      en_in = en_all.select { |l| l.no.between?(from, to) }
      ja = ja_in.empty? ? touched.flat_map(&:ja) : ja_in
      en = en_in.any? && ja_in.empty? ? en_in : en_all
      {
        chapter: ch, block: touched.first, from: from, to: to,
        ja: ja, en: en,
        current: ja.map { |l| ex.text(l.raw) }.join("\n"),
        original: en.map(&:raw).join("\n")
      }
    end

    def build(source, chapter_id, from, to, repo:, branch:, proposals: [], reason: "", focus: nil)
      sel = selection(source, chapter_id, from, to) or return nil
      file = source.entry_for(chapter_id).file
      section = source.section_label(sel[:chapter], sel[:block])
      body = body(
        chapter_id: chapter_id, section: section, file: file, from: sel[:from], to: sel[:to],
        repo: repo, branch: branch, current: sel[:current],
        proposals: proposals, reason: reason, focus: focus
      )
      {
        chapter: chapter_id, file: file, from: sel[:from], to: sel[:to],
        title: title(chapter_id), section: section, rev: source.rev,
        current: sel[:current], original: sel[:original], body: body
      }
    end
  end

  class Drafts
    OPEN = %w[pending failed dry_run opened sending].freeze
    INTERRUPTED = "送信中に中断。GitHubで起票済みか確かめてから再送すること".freeze

    def initialize(dir, clock: -> { Time.now })
      @dir = dir
      @clock = clock
    end

    def json_path(id)
      File.join(@dir, "#{id}.json")
    end

    def md_path(id)
      File.join(@dir, "#{id}.md")
    end

    def create(chapter:, from:, to:, title:, body:, finding_id: nil)
      LOCK.synchronize do
        FileUtils.mkdir_p(@dir)
        now = @clock.call
        id = unique_id("#{now.strftime("%Y%m%d-%H%M%S")}-#{chapter}-#{from}-#{to}")
        meta = {
          "id" => id, "created_at" => now.iso8601, "updated_at" => now.iso8601,
          "chapter" => chapter, "from" => from, "to" => to, "title" => title,
          "finding_id" => finding_id, "status" => "pending", "url" => nil, "number" => nil,
          "error" => nil, "attempts" => 0
        }
        File.write(md_path(id), body)
        write_meta(meta)
        view(meta)
      end
    end

    def find(id)
      return nil unless id.match?(/\A[\w-]+\z/) && File.exist?(json_path(id))
      view(read_meta(id))
    end

    def update(id, **fields)
      LOCK.synchronize do
        d = find(id) or return nil
        body = fields.delete(:body)
        File.write(md_path(id), body) if body
        meta = d.reject { |k, _| %w[body path].include?(k) }
        fields.each { |k, v| meta[k.to_s] = v }
        meta["updated_at"] = @clock.call.iso8601
        write_meta(meta)
        view(meta)
      end
    end

    def open_drafts
      readable.select { |d| OPEN.include?(d["status"]) }.sort_by { |d| d["id"] }.reverse
    end

    def filed_drafts
      readable.select { |d| d["status"] == "filed" }.sort_by { |d| d["id"] }.reverse
    end

    def opened
      readable.select { |d| d["status"] == "opened" }
    end

    def open_issue(chapter:, from:, to:, title:, body:, finding_id: nil)
      LOCK.synchronize do
        same = readable.select { |d| d["chapter"] == chapter && d["from"] == from && d["to"] == to && d["title"] == title && d["body"] == body }
        filed = same.find { |d| d["status"] == "filed" }
        return [:duplicate, filed] if filed
        again = same.find { |d| OPEN.include?(d["status"]) }
        return [:opened, mark_opened(again["id"], title: title, body: body)] if again
        d = create(chapter: chapter, from: from, to: to, title: title, body: body, finding_id: finding_id)
        [:opened, mark_opened(d["id"], title: title, body: body)]
      end
    end

    def mark_opened(id, title:, body:)
      LOCK.synchronize do
        d = find(id) or return nil
        update(id, title: title, body: body, status: "opened", attempts: d["attempts"] + 1, error: nil)
      end
    end

    def recover_interrupted
      LOCK.synchronize do
        readable.select { |d| d["status"] == "sending" }.each do |d|
          update(d["id"], status: "failed", error: { "exitstatus" => nil, "stderr" => INTERRUPTED, "uncertain" => true })
        end
      end
    end

    def unreadable
      Dir.glob(File.join(@dir, "*.json")).filter_map do |f|
        read_meta(File.basename(f, ".json"))
        nil
      rescue DataError => e
        e.message
      end
    end

    private

    def readable
      Dir.glob(File.join(@dir, "*.json")).filter_map do |f|
        find(File.basename(f, ".json"))
      rescue DataError
        nil
      end
    end

    def read_meta(id)
      JSON.parse(File.read(json_path(id)))
    rescue JSON::ParserError => e
      raise DataError, "#{json_path(id)} をJSONとして読めません: #{e.message}"
    end

    def unique_id(base)
      id = base
      n = 1
      id = "#{base}-#{n += 1}" while File.exist?(json_path(id))
      id
    end

    def write_meta(meta)
      tmp = "#{json_path(meta["id"])}.#{SecureRandom.hex(4)}.tmp"
      File.write(tmp, JSON.pretty_generate(meta))
      File.rename(tmp, json_path(meta["id"]))
    end

    def view(meta)
      meta.merge("body" => File.read(md_path(meta["id"])), "path" => md_path(meta["id"]))
    end
  end

  module Reconcile
    module_function

    def run(drafts:, issues:, source:, findings:)
      done = []
      drafts.opened.each do |d|
        file = source.entry_for(d["chapter"])&.file or next
        link = %r{/blob/[^/\s]+/#{Regexp.escape(file)}#L#{d["from"]}(?!\d)}
        issue = issues.issues.find { |i| i["title"] == d["title"] && i["body"].to_s.match?(link) } or next
        drafts.update(d["id"], status: "filed", url: issue["url"], number: issue["number"], error: nil)
        done << issue["number"]
        next unless d["finding_id"]
        begin
          findings.set_state(d["finding_id"], "filed", issue: issue["number"])
        rescue DataError
          nil
        end
      end
      done
    end
  end

  class IssueCache
    LIST_FIELDS = "number,title,state,body,url".freeze
    LIMIT = 500
    MIN_MATCH = 12
    MIN_QUOTE = 6
    MIN_CURRENT = 6
    MAX_QUOTE_LINES = 3
    REF_COLON = /([\w.\-]+\.re):(\d+)(?:-(\d+))?/
    REF_ANCHOR = /([\w.\-]+\.re)#L(\d+)(?:-L(\d+))?/

    def self.quotes(text)
      out = []
      stack = []
      text.each_char.with_index do |c, i|
        if c == "「"
          stack.push(i)
        elsif c == "」" && (start = stack.pop)
          out << text[(start + 1)...i]
        end
      end
      out
    end

    def self.refs(text)
      [REF_COLON, REF_ANCHOR].flat_map do |re|
        text.scan(re).map { |file, from, to| [file, from.to_i, (to || from).to_i] }
      end.uniq
    end

    attr_reader :error, :version, :issues

    def initialize(repo:, runner:)
      @repo = repo
      @runner = runner
      @issues = []
      @error = nil
      @version = 0
    end

    def reload!
      r = @runner.call(["gh", "issue", "list", "--repo", @repo, "--state", "all", "--limit", LIMIT.to_s, "--json", LIST_FIELDS], timeout: 60)
      if r.success?
        @issues = JSON.parse(r.stdout)
        @error = @issues.size >= LIMIT ? { exitstatus: 0, stderr: "取得件数が上限（#{LIMIT}件）に達しました。古いissueが一覧に含まれていない可能性があります" } : nil
      else
        @error = { exitstatus: r.exitstatus, stderr: r.stderr }
      end
    rescue JSON::ParserError => e
      @error = { exitstatus: r.exitstatus, stderr: "gh issue list の出力をJSONとして読めません: #{e.message}" }
    ensure
      @version += 1
    end

    def add(issue)
      @issues = @issues.reject { |i| i["number"] == issue["number"] } + [issue]
      @version += 1
    end

    def for_chapter(chapter_id)
      @issues.select { |i| titled?(i, chapter_id) }
    end

    def mentions_for(chapter_id)
      @issues.select { |i| !titled?(i, chapter_id) && i["body"].to_s.include?(chapter_id) }
    end

    def badges(lines)
      bodies = @issues.map { |i| [i["number"], i["body"].to_s.gsub("\r\n", "\n")] }
      big = +""
      offsets = []
      bodies.each do |num, body|
        offsets << [big.size, num]
        big << body << "\0"
      end
      result = {}
      lines.each do |line_no, text|
        t = text.strip
        next if t.size < MIN_MATCH
        nums = matching_numbers(big, offsets, t)
        result[line_no] = nums unless nums.empty?
      end
      result
    end

    def line_marks(file, lines, book_texts:)
      marks = Hash.new { |h, k| h[k] = {} }
      badges(lines).each { |no, nums| nums.each { |n| marks[no][n] = true } }
      index.each do |e|
        e[:refs].each do |ref_file, from, to|
          next unless ref_file == file
          lines.each { |no, _| marks[no][e[:number]] = true if no.between?(from, to) }
        end
        e[:quotes].each do |q|
          next unless rare_in_book?(q, book_texts)
          lines.each { |no, text| marks[no][e[:number]] = true if text.include?(q) }
        end
      end
      marks.to_h { |no, nums| [no, nums.keys.sort.map { |n| entry(n) }] }
    end

    def existing_for(file, current, from, to)
      numbers = index.select do |e|
        (current.to_s.size >= MIN_CURRENT && e[:text].include?(current)) ||
          e[:refs].any? { |ref_file, a, b| ref_file == file && a <= to && from <= b }
      end.map { |e| e[:number] }
      numbers.sort.map { |n| entry(n) }
    end

    private

    def rare_in_book?(quote, book_texts)
      key = [@version, book_texts.object_id]
      unless @quote_counts_key == key
        @quote_counts_key = key
        @quote_counts = {}
      end
      @quote_counts[quote] ||= book_texts.lazy.select { |t| t.include?(quote) }.first(MAX_QUOTE_LINES + 1).size
      @quote_counts[quote] <= MAX_QUOTE_LINES
    end

    def entry(number)
      i = @issues.find { |x| x["number"] == number }
      { "number" => number, "state" => i["state"], "url" => i["url"] }
    end

    def index
      return @index if @index_version == @version
      @index_version = @version
      @index = @issues.map do |i|
        text = "#{i["title"]}\n#{i["body"]}".gsub("\r\n", "\n")
        { number: i["number"], text: text, refs: self.class.refs(text), quotes: self.class.quotes(text).select { |q| q.size >= MIN_QUOTE } }
      end
    end

    def titled?(issue, chapter_id)
      issue["title"].to_s.include?("[#{chapter_id}]")
    end

    def matching_numbers(big, offsets, text)
      nums = []
      pos = 0
      while (i = big.index(text, pos))
        owner = offsets.reverse_each.find { |off, _| off <= i }
        nums << owner[1] unless nums.include?(owner[1])
        pos = i + 1
      end
      nums
    end
  end

  module Claude
    TIMEOUT = 600
    DENIED_TOOLS = %w[Bash Edit Write MultiEdit NotebookEdit WebFetch WebSearch].freeze
    ENV_UNSET = { "ANTHROPIC_API_KEY" => nil, "CLAUDECODE" => nil }.freeze

    module_function

    def preamble(root, guides)
      lines = [
        "あなたは、英語の本の邦訳を読む日本語レビュワーの相談相手です。",
        "訳者ではありません。原稿の編集、ビルド、検査コマンドの実行を申し出たり行ったりしないでください。"
      ]
      return lines.join("\n") if guides.empty?
      lines << "判断の前に、次のガイドを必ず読んでください。ガイドは、訳文のルールと決定済みの判断を知るためだけに使います。"
      guides.each { |g| lines << "- #{File.join(root, g)}" }
      lines << "ガイドに決定済みと書かれた事項は蒸し返さないでください。"
      lines.join("\n")
    end

    def argv(root)
      ["claude", "-p", "--restricted", "--strict-mcp-config", "--no-session-persistence",
       "--tools", "Read", "--allowedTools", "Read", "--disallowedTools", *DENIED_TOOLS,
       "--setting-sources", "project,local", "--add-dir", root]
    end

    def call(runner, root, prompt)
      Dir.mktmpdir("yomikurabe-ask-", "/tmp") do |dir|
        argv = argv(root)
        r = runner.call(argv, chdir: dir, env: ENV_UNSET, timeout: TIMEOUT, stdin_data: prompt)
        [r, argv, dir]
      end
    end
  end

  module JobStore
    MAX_JOBS = 50

    def remember(job)
      @jobs[job.id] = job
      @jobs.shift while @jobs.size > MAX_JOBS
      job
    end
  end

  class Asker
    include JobStore

    Job = Struct.new(:id, :status, :output, :error, :argv, :chdir, :thread)

    attr_reader :jobs

    def initialize(source:, source_root:, guides:, runner:, async: true)
      @source = source
      @root = source_root
      @guides = guides
      @runner = runner
      @async = async
      @jobs = {}
    end

    def busy?
      @jobs.values.any? { |j| j.status == "running" }
    end

    def start(chapter_id, from, to)
      LOCK.synchronize do
        sel = Draft.selection(@source, chapter_id, from, to) or return nil
        return :busy if busy?
        prompt = prompt_for(chapter_id, sel)
        job = remember(Job.new(SecureRandom.hex(8), "running", nil, nil))
        if @async
          job.thread = Thread.new { run_guarded(job, prompt) }
        else
          run_guarded(job, prompt)
        end
        job
      end
    end

    def run_guarded(job, prompt)
      run(job, prompt)
    rescue StandardError => e
      job.error = { exitstatus: nil, stderr: "#{e.class}: #{e.message}" }
      job.status = "error"
    end

    def prompt_for(chapter_id, sel)
      ex = @source.expander
      file = @source.entry_for(chapter_id).file
      <<~PROMPT
        #{Claude.preamble(@root, @guides)}

        次の原文と訳文を読み、日本語として引っかかる点と、その変更案を示してください。
        レビュワーはこれを読んで、訳者へのissueを自分で書きます。点ごとに「何が引っかかるか（読者がどう読み違えるか）」と「変更案」を書いてください。
        引っかかる点がなければ、なしと答えてください。

        対象: #{file} の #{sel[:from]}-#{sel[:to]} 行

        ## 英語の原文
        #{sel[:original]}

        ## 日本語訳（@<w>などを展開した表示）
        #{sel[:ja].map { |l| ex.text(l.raw) }.join("\n")}

        ## 日本語訳（原稿の記述）
        #{sel[:ja].map(&:raw).join("\n")}
      PROMPT
    end

    def run(job, prompt)
      r, argv, dir = Claude.call(@runner, @root, prompt)
      job.argv = argv
      job.chdir = dir
      job.output = r.stdout
      if r.success?
        job.status = "done"
      else
        job.status = "error"
        job.error = { exitstatus: r.exitstatus, stderr: r.stderr }
      end
    end

    def payload(job)
      { id: job.id, status: job.status, output: job.output, error: job.error }
    end
  end
end
