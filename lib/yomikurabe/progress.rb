module Yomikurabe
  class JsonStore
    def initialize(path)
      @path = path
    end

    def read
      return {} unless File.exist?(@path)
      data = JSON.parse(File.read(@path))
      raise DataError, "#{@path} がオブジェクトではありません" unless data.is_a?(Hash)
      data
    rescue JSON::ParserError => e
      raise DataError, "#{@path} をJSONとして読めません: #{e.message}"
    end

    def update
      LOCK.synchronize do
        data = read
        yield data
        write(data)
        data
      end
    end

    def write(data)
      LOCK.synchronize do
        FileUtils.mkdir_p(File.dirname(@path))
        tmp = "#{@path}.#{SecureRandom.hex(4)}.tmp"
        File.write(tmp, JSON.pretty_generate(data))
        File.rename(tmp, @path)
      end
    end
  end

  class Reading
    def initialize(path)
      @store = JsonStore.new(path)
    end

    def base(chapter_id)
      @store.read[chapter_id]
    end

    def ensure_base(chapter_id, rev)
      LOCK.synchronize do
        data = @store.read
        return data[chapter_id] if data.key?(chapter_id)
        @store.update { |d| d[chapter_id] = rev }
        rev
      end
    end

    def mark_read(chapter_id, rev)
      @store.update { |d| d[chapter_id] = rev }
      rev
    end
  end

  class Verifications
    def initialize(path)
      @store = JsonStore.new(path)
    end

    def all
      @store.read
    end

    def get(finding_id)
      all[finding_id]
    end

    def set(finding_id, record)
      @store.update { |d| d[finding_id] = record }
      record
    end
  end

  class Verifier
    include JobStore

    VERDICTS = %w[valid weak wrong].freeze
    Job = Struct.new(:id, :kind, :chapter, :status, :done, :total, :current, :results, :error, :cancel, :thread)

    attr_reader :jobs

    def initialize(source:, findings:, store:, runner:, root:, guides:, async: true)
      @source = source
      @findings = findings
      @store = store
      @runner = runner
      @root = root
      @guides = guides
      @async = async
      @jobs = {}
    end

    def busy?
      @jobs.values.any? { |j| j.status == "running" }
    end

    def start_one(chapter_id, finding_id)
      LOCK.synchronize do
        return :busy if busy?
        f = targets(chapter_id).find { |t| t[:id] == finding_id } or return nil
        launch("one", chapter_id, [f])
      end
    end

    def start_chapter(chapter_id)
      LOCK.synchronize do
        return :busy if busy?
        launch("chapter", chapter_id, targets(chapter_id).select { |t| t[:status] == "pending" })
      end
    end

    def cancel(job_id)
      job = @jobs[job_id] or return nil
      job.cancel = true
      job
    end

    def payload(job)
      {
        id: job.id, kind: job.kind, chapter: job.chapter, status: job.status, done: job.done, total: job.total,
        current: job.current, results: job.results, error: job.error
      }
    end

    def prompt_for(chapter_id, f)
      ex = @source.expander
      sel = !f[:changed] && f[:line] && Draft.selection(@source, chapter_id, f[:line], f[:end_line] || f[:line])
      file = @source.entry_for(chapter_id).file
      original = sel ? sel[:original] : f[:original].to_s
      shown = sel ? sel[:ja].map { |l| ex.text(l.raw) }.join("\n") : f[:current].to_s
      raw = sel ? sel[:ja].map(&:raw).join("\n") : f[:current].to_s
      range = sel ? "#{sel[:from]}-#{sel[:to]}" : "#{f[:line]}（原稿が変わり、位置を特定できていません）"
      proposals = f[:proposals].map { |p| "- #{p}" }.join("\n")
      <<~PROMPT
        #{Claude.preamble(@root, @guides)}

        レビュワーが次の指摘（レビュー候補）を挙げました。この指摘が妥当かを、原文と訳文に照らして判定してください。

        対象: #{file} の #{range} 行

        ## 英語の原文
        #{original}

        ## 日本語訳（@<w>などを展開した表示）
        #{shown}

        ## 日本語訳（原稿の記述）
        #{raw}

        ## 指摘
        #{f[:problem]}

        ## 変更案
        #{proposals}

        次の形式のJSONだけを返してください。前後に説明やコードフェンスを付けないでください。
        {"verdict": "valid か weak か wrong", "reason": "1〜3文", "better_proposal": "変更案に直すべき点があれば。なければ空文字"}

        verdictの意味:
        - valid: 指摘は妥当
        - weak: 好みの範囲、または根拠が弱い
        - wrong: 指摘が誤り、またはガイドで決定済み
      PROMPT
    end

    def parse(output)
      data = try_json(output.strip) || try_json(output[/\{.*\}/m])
      if data.is_a?(Hash) && VERDICTS.include?(data["verdict"])
        { "verdict" => data["verdict"], "reason" => data["reason"].to_s, "better_proposal" => data["better_proposal"].to_s }
      else
        { "verdict" => "unknown", "reason" => output.strip, "better_proposal" => "" }
      end
    end

    private

    def try_json(str)
      return nil if str.nil?
      JSON.parse(str)
    rescue JSON::ParserError
      nil
    end

    def targets(chapter_id)
      chapter = @source.chapter(chapter_id) or return []
      payload = @findings.payload(chapter_id, chapter, @source.expander)
      payload[:findings] + payload[:unlocated]
    end

    def launch(kind, chapter_id, items)
      job = remember(Job.new(SecureRandom.hex(8), kind, chapter_id, "running", 0, items.size, nil, {}, nil, false))
      if @async
        job.thread = Thread.new { run_guarded(job, chapter_id, items) }
      else
        run_guarded(job, chapter_id, items)
      end
      job
    end

    def run_guarded(job, chapter_id, items)
      run(job, chapter_id, items)
    rescue StandardError => e
      job.error = { exitstatus: nil, stderr: "#{e.class}: #{e.message}" }
      job.status = "error"
    end

    def run(job, chapter_id, items)
      items.each do |f|
        break if job.cancel
        job.current = f[:id]
        r, = Claude.call(@runner, @root, prompt_for(chapter_id, f))
        unless r.success?
          job.error = { exitstatus: r.exitstatus, stderr: r.stderr }
          job.status = "error"
          return
        end
        record = parse(r.stdout).merge("verified_at" => Time.now.iso8601, "rev" => @source.rev)
        @store.set(f[:id], record)
        job.results[f[:id]] = record["verdict"]
        job.done += 1
      end
      job.current = nil
      job.status = job.cancel ? "cancelled" : "done"
    end
  end
end
