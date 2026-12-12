module Yomikurabe
  class Findings
    STATUSES = %w[pending rejected filed].freeze
    KEY_LENGTH = 20

    def initialize(dir)
      @dir = dir
    end

    def findings_path(chapter_id)
      File.join(@dir, "findings", "#{chapter_id}.json")
    end

    def state_path
      File.join(@dir, "state.json")
    end

    CONFIDENCES = %w[high medium low].freeze

    def load(chapter_id)
      path = findings_path(chapter_id)
      return [[], nil] unless File.exist?(path)
      data = JSON.parse(File.read(path))
      return [[], "#{path} は配列ではありません"] unless data.is_a?(Array)
      valid = []
      problems = []
      data.each_with_index do |f, i|
        reason = invalid_reason(f)
        if reason
          label = f.is_a?(Hash) && f["id"].is_a?(String) && !f["id"].empty? ? f["id"] : "#{i + 1}番目"
          problems << "#{label}: #{reason}"
        else
          valid << f
        end
      end
      [valid, problems.empty? ? nil : problems.join("\n")]
    rescue JSON::ParserError => e
      [[], "#{path} をJSONとして読めません: #{e.message}"]
    end

    def invalid_reason(f)
      return "オブジェクトではありません" unless f.is_a?(Hash)
      return "idが文字列ではありません" unless f["id"].is_a?(String) && !f["id"].empty?
      return "lineが整数ではありません" unless f["line"].is_a?(Integer)
      return "end_lineが整数でもnullでもありません" unless f["end_line"].nil? || f["end_line"].is_a?(Integer)
      return "end_lineがlineより小さくなっています" if f["end_line"] && f["end_line"] < f["line"]
      return "currentが文字列ではありません" unless f["current"].is_a?(String)
      return "problemが文字列ではありません" unless f["problem"].is_a?(String)
      return "proposalsが文字列の配列ではありません" unless f["proposals"].is_a?(Array) && f["proposals"].all?(String)
      return "reasonが文字列ではありません" unless f["reason"].nil? || f["reason"].is_a?(String)
      return "confidenceがhigh、medium、lowのどれでもありません" unless CONFIDENCES.include?(f["confidence"])
      nil
    end

    def states
      JsonStore.new(state_path).read
    rescue DataError
      {}
    end

    def states_error
      JsonStore.new(state_path).read
      nil
    rescue DataError => e
      e.message
    end

    def set_state(id, status, issue: nil)
      raise ArgumentError, "unknown status: #{status}" unless STATUSES.include?(status)
      result = nil
      JsonStore.new(state_path).update do |all|
        if status == "pending"
          all.delete(id)
        else
          all[id] = { "status" => status }
          all[id]["issue"] = issue if issue
        end
        result = all[id] || { "status" => "pending" }
      end
      result
    end

    def status_of(states, id)
      status = states.dig(id, "status")
      STATUSES.include?(status) ? status : "pending"
    end

    def pending_count(chapter_id)
      data, = load(chapter_id)
      st = states
      data.count { |f| status_of(st, f["id"]) == "pending" }
    end

    def counts(chapter_id, chapter, expander)
      data, = load(chapter_id)
      return { pending: 0, changed: 0 } if data.empty?
      st = states
      texts = chapter.ja_lines.map { |l| [l.no, l.raw, expander.text(l.raw)] }
      pending = data.select { |f| status_of(st, f["id"]) == "pending" }
      { pending: pending.size, changed: pending.count { |f| locate(f, texts).nil? } }
    end

    def fragments(current)
      current.to_s.split(/…|\.\.\./).map(&:strip).reject(&:empty?)
    end

    def payload(chapter_id, chapter, expander)
      data, error = load(chapter_id)
      st = states
      texts = chapter.ja_lines.map { |l| [l.no, l.raw, expander.text(l.raw)] }
      located = []
      unlocated = []
      data.each do |f|
        pos = locate(f, texts)
        s = st[f["id"]] || {}
        item = {
          id: f["id"], current: f["current"], current_text: expander.text(f["current"]), proposals_text: f["proposals"].map { |p| expander.text(p) }, original: f["original"],
          problem: f["problem"], reason: f["reason"], proposals: Array(f["proposals"]),
          confidence: f["confidence"], note: f["note"],
          status: status_of(st, f["id"]), issue: s["issue"]
        }
        if pos
          located << item.merge(line: pos[:line], end_line: pos[:end_line], moved: pos[:moved])
        else
          unlocated << item.merge(line: f["line"], end_line: f["end_line"] || f["line"], changed: true)
        end
      end
      { findings: located, unlocated: unlocated, error: [error, states_error].compact.join("\n").then { |m| m.empty? ? nil : m } }
    end

    def locate(finding, texts)
      line = finding["line"]
      end_line = finding["end_line"] || line
      frags = fragments(finding["current"])
      return { line: line, end_line: end_line, moved: false } if frags.empty?
      span = texts.select { |no, _, _| no.between?(line, end_line) }
      return { line: line, end_line: end_line, moved: false } if in_order?(frags, span.map { |t| t[1] }.join("\n")) || in_order?(frags, span.map { |t| t[2] }.join("\n"))
      key = frags.first[0, KEY_LENGTH]
      near = texts.select { |_, raw, text| raw.include?(key) || text.include?(key) }.min_by { |no, _, _| (no - line).abs }
      return nil unless near
      { line: near[0], end_line: near[0] + (end_line - line), moved: near[0] != line }
    end

    def in_order?(frags, text)
      pos = 0
      frags.all? do |f|
        i = text.index(f, pos) or next false
        pos = i + f.size
        true
      end
    end
  end
end
