require "sinatra/base"

module Yomikurabe
  module DataLock
    module_function

    def acquire(dir)
      FileUtils.mkdir_p(dir)
      file = File.open(File.join(dir, ".lock"), File::RDWR | File::CREAT, 0o644)
      unless file.flock(File::LOCK_EX | File::LOCK_NB)
        file.close
        raise AlreadyRunning, "別のyomikurabeが同じdataで動いています: #{file.path}"
      end
      file
    end
  end

  Services = Struct.new(:config, :runner, :source, :issues, :findings, :drafts, :asker, :reading, :verifications, :verifier, :token, :lock, keyword_init: true) do
    def self.build(config:, runner: SystemRunner.new, async: true, lock: false)
      data_lock = DataLock.acquire(config.data_dir) if lock
      source = Source.new(config.source, runner: runner)
      drafts = Drafts.new(File.join(config.data_dir, "drafts"))
      drafts.recover_interrupted
      findings = Findings.new(config.data_dir)
      verifications = Verifications.new(File.join(config.data_dir, "verifications.json"))
      new(
        config: config, runner: runner, source: source, token: SecureRandom.hex(32), lock: data_lock,
        issues: IssueCache.new(repo: config.repo, runner: runner),
        findings: findings,
        reading: Reading.new(File.join(config.data_dir, "reading.json")),
        verifications: verifications,
        verifier: Verifier.new(source: source, findings: findings, store: verifications, runner: runner, root: config.source, guides: config.guides, async: async),
        drafts: drafts,
        asker: Asker.new(source: source, source_root: config.source, guides: config.guides, runner: runner, async: async)
      )
    end

    def reconcile!
      Reconcile.run(drafts: drafts, issues: issues, source: source, findings: findings)
    end

    def reload_issues!
      issues.reload!
      reconcile!
    end
  end

  class App < Sinatra::Base
    set :root, ROOT
    set :views, File.join(ROOT, "views")
    set :public_folder, File.join(ROOT, "public")
    set :show_exceptions, false
    set :raise_errors, false
    set :dump_errors, false
    set :services, nil

    def self.with_services(services)
      Class.new(self) { set :services, services }
    end

    before do
      port = sv.config.port
      hosts = ["127.0.0.1:#{port}", "localhost:#{port}"]
      forbid("Hostが許可されていません") unless hosts.include?(request.env["HTTP_HOST"].to_s)
      if request.post?
        origin = request.env["HTTP_ORIGIN"]
        forbid("Originが許可されていません") unless origin.nil? || hosts.map { |h| "http://#{h}" }.include?(origin)
        forbid("Content-Typeはapplication/jsonにしてください") unless request.media_type == "application/json"
        forbid("トークンが一致しません") unless token_ok?
      end
    end

    error do
      e = env["sinatra.error"]
      content_type "application/json"
      JSON.generate(ok: false, error: "#{e.class}: #{e.message}")
    end

    helpers do
      def sv
        settings.services
      end

      def forbid(message)
        halt 403, { "content-type" => "application/json" }, JSON.generate(ok: false, error: message)
      end

      def soft(default)
        [yield, nil]
      rescue DataError => e
        [default, e.message]
      end

      def json(obj, status = 200)
        halt status, { "content-type" => "application/json" }, JSON.generate(obj)
      end

      def json_body
        body = JSON.parse(request.body.read)
        json({ ok: false, error: "リクエストはJSONオブジェクトにしてください" }, 400) unless body.is_a?(Hash)
        body
      rescue JSON::ParserError => e
        json({ ok: false, error: "リクエストがJSONではありません: #{e.message}" }, 400)
      end

      def token_ok?
        Rack::Utils.secure_compare(request.env["HTTP_X_YOMIKURABE_TOKEN"].to_s, sv.token)
      end

      def int_value(value, name)
        return value if value.is_a?(Integer)
        return Integer(value, 10) if value.is_a?(String) && value.match?(/\A\s*-?\d+\s*\z/)
        json({ ok: false, error: "#{name} は整数で指定してください" }, 400)
      end

      def int_param(name)
        int_value(params[name], name)
      end

      def chapter_diff(id, chapter)
        head = sv.source.rev
        return nil if head.start_with?("unknown")
        base = token_ok? ? sv.reading.ensure_base(id, head) : sv.reading.base(id)
        return nil unless base
        return { base: base, head: head, changed: false, added: [], deleted: [] } if base == head
        rows = chapter.blocks.flat_map { |b| (b.en + b.ja).map(&:no) }
        file = sv.source.entry_for(id).file
        sv.source.changed_lines(file, base, rows).merge(base: base, head: head, changed: true)
      end

      def chapter_issues(id)
        pick = ->(i, mention) { i.slice("number", "title", "state", "url").merge("mention" => mention) }
        sv.issues.for_chapter(id).map { |i| pick.(i, false) } + sv.issues.mentions_for(id).map { |i| pick.(i, true) }
      end

      def open_draft!(id)
        draft = sv.drafts.find(id) or json({ ok: false, error: "unknown draft: #{id}" }, 404)
        unless Drafts::OPEN.include?(draft["status"])
          json({ ok: false, error: "この下書きは #{draft["status"]} のため操作できません" }, 409)
        end
        draft
      end

      def known_chapter!(id)
        sv.source.entry_for(id) or json({ ok: false, error: "unknown chapter: #{id}" }, 404)
      end
    end

    get "/" do
      erb :index, locals: { rev: sv.source.rev, repo: sv.config.repo, token: sv.token }
    end

    get "/chapters" do
      ex = sv.source.expander
      list = sv.source.chapter_list.map do |c|
        counts = sv.findings.counts(c[:id], sv.source.chapter(c[:id]), ex)
        c.merge(pending: counts[:pending], changed: counts[:changed], issue_count: sv.issues.for_chapter(c[:id]).size)
      end
      json(
        rev: sv.source.rev, repo: sv.config.repo,
        issues_error: sv.issues.error, chapters: list, busy: sv.verifier.busy?
      )
    end

    get "/chapters/:id" do
      id = params[:id]
      known_chapter!(id)
      data = sv.source.chapter_blocks_json(id)
      ex = sv.source.expander
      chapter = sv.source.chapter(id)
      lines = chapter.ja_lines.map { |l| [l.no, ex.text(l.raw)] }
      f = sv.findings.payload(id, chapter, ex)
      file = sv.source.entry_for(id).file
      (f[:findings] + f[:unlocated]).each do |x|
        x[:existing_issues] = sv.issues.existing_for(file, x[:current], x[:line], x[:end_line] || x[:line])
      end
      diff, diff_error = soft(nil) { chapter_diff(id, chapter) }
      verifications, verifications_error = soft({}) { sv.verifications.all.slice(*(f[:findings] + f[:unlocated]).map { |x| x[:id] }) }
      problems = [f[:error], diff_error, verifications_error].compact.join("\n")
      json data.merge(
        file: sv.source.entry_for(id).file,
        rev: sv.source.rev,
        findings: f[:findings], unlocated: f[:unlocated], findings_error: problems.empty? ? nil : problems,
        issues: chapter_issues(id),
        badges: sv.issues.line_marks(sv.source.entry_for(id).file, lines, book_texts: sv.source.book_ja_texts),
        issues_error: sv.issues.error,
        verifications: verifications,
        diff: diff
      )
    end

    post "/chapters/:id/read" do
      id = params[:id]
      known_chapter!(id)
      json ok: true, base: sv.reading.mark_read(id, sv.source.rev)
    end

    post "/source/update" do
      result = sv.source.pull_ff_only
      json result, 502 unless result[:ok]
      sv.reload_issues!
      json result.merge(issue_count: sv.issues.issues.size, issues_error: sv.issues.error)
    end

    get "/verifications" do
      json sv.verifications.all
    end

    post "/verify" do
      req = json_body
      id = req["chapter"].to_s
      known_chapter!(id)
      job = sv.verifier.start_one(id, req["finding_id"].to_s)
      json({ ok: false, error: "照合の実行中です" }, 409) if job == :busy
      job or json({ ok: false, error: "unknown finding" }, 404)
      json sv.verifier.payload(job)
    end

    post "/verify_chapter" do
      req = json_body
      id = req["chapter"].to_s
      known_chapter!(id)
      job = sv.verifier.start_chapter(id)
      json({ ok: false, error: "照合の実行中です" }, 409) if job == :busy
      json sv.verifier.payload(job)
    end

    get "/verify/:job" do
      job = sv.verifier.jobs[params[:job]] or json({ ok: false, error: "unknown job" }, 404)
      json sv.verifier.payload(job)
    end

    post "/verify/:job/cancel" do
      job = sv.verifier.cancel(params[:job]) or json({ ok: false, error: "unknown job" }, 404)
      json sv.verifier.payload(job)
    end

    get "/draft" do
      id = params[:chapter]
      known_chapter!(id)
      draft = Draft.build(sv.source, id, int_param(:from), int_param(:to), repo: sv.config.repo, branch: sv.config.branch)
      draft or json({ ok: false, error: "指定の行に対応するブロックがありません" }, 404)
      json draft
    end

    post "/issues" do
      req = json_body
      title = req["title"].to_s
      body = req["body"].to_s
      chapter = req["chapter"].to_s
      known_chapter!(chapter)
      from = int_value(req["from"], "from")
      to = int_value(req["to"], "to")
      json({ ok: false, error: "タイトルと本文は必須です" }, 400) if title.strip.empty? || body.strip.empty?
      kind, draft = begin
        sv.drafts.open_issue(chapter: chapter, from: from, to: to, title: title, body: body, finding_id: req["finding_id"])
      rescue SystemCallError => e
        json({ ok: false, error: "下書きの書き出しに失敗しました: #{e.message}" }, 500)
      end
      json({ ok: false, duplicate: true, error: "起票済みです", url: draft["url"], number: draft["number"] }, 409) if kind == :duplicate
      json ok: true, draft: draft
    end

    get "/drafts" do
      json drafts: sv.drafts.open_drafts, filed: sv.drafts.filed_drafts, errors: sv.drafts.unreadable
    end

    post "/drafts/:id" do
      draft = open_draft!(params[:id])
      req = json_body
      title = req["title"].to_s
      body = req["body"].to_s
      json({ ok: false, error: "タイトルと本文は必須です" }, 400) if title.strip.empty? || body.strip.empty?
      json ok: true, draft: sv.drafts.update(draft["id"], title: title, body: body)
    end

    post "/drafts/:id/open" do
      draft = open_draft!(params[:id])
      req = json_body
      title = req["title"].to_s
      body = req["body"].to_s
      json({ ok: false, error: "タイトルと本文は必須です" }, 400) if title.strip.empty? || body.strip.empty?
      json ok: true, draft: sv.drafts.mark_opened(draft["id"], title: title, body: body)
    end

    post "/drafts/:id/discard" do
      draft = open_draft!(params[:id])
      json ok: true, draft: sv.drafts.update(draft["id"], status: "discarded")
    end

    post "/reload" do
      sv.source.reload!
      sv.reload_issues!
      json ok: true, rev: sv.source.rev, issues_error: sv.issues.error, issue_count: sv.issues.issues.size
    end

    post "/findings/:id/state" do
      req = json_body
      status = req["status"].to_s
      unless Findings::STATUSES.include?(status)
        json({ ok: false, error: "status は #{Findings::STATUSES.join(" / ")} のいずれかです" }, 400)
      end
      state = sv.findings.set_state(params[:id], status, issue: req["issue"])
      json ok: true, id: params[:id], state: state
    end

    post "/ask" do
      req = json_body
      id = req["chapter"].to_s
      known_chapter!(id)
      job = sv.asker.start(id, int_value(req["from"], "from"), int_value(req["to"], "to"))
      json({ ok: false, error: "Claudeに問い合わせ中です" }, 409) if job == :busy
      job or json({ ok: false, error: "指定の行に対応するブロックがありません" }, 404)
      json sv.asker.payload(job)
    end

    get "/ask/:job" do
      job = sv.asker.jobs[params[:job]] or json({ ok: false, error: "unknown job" }, 404)
      json sv.asker.payload(job)
    end
  end
end
