require "json"
require "date"
require "time"
require "set"
require "monitor"
require "yaml"
require "cgi/escape"
require "open3"
require "tmpdir"
require "tempfile"
require "fileutils"
require "securerandom"

module Yomikurabe
  ROOT = File.expand_path("..", __dir__)
  LOCK = Monitor.new

  class DataError < StandardError; end
  class AlreadyRunning < StandardError; end
  class ConfigError < StandardError; end

  Config = Struct.new(:source, :repo, :branch, :guides, :port, :data_dir, keyword_init: true) do
    GITHUB_REMOTE = %r{github\.com[:/]([^/]+/[^/]+?)(?:\.git)?/?\z}

    def self.load(path, runner:)
      path = File.expand_path(path)
      raw = YAML.safe_load_file(path) || {}
      raise ConfigError, "#{path} はマッピングではありません" unless raw.is_a?(Hash)
      base = File.dirname(path)
      raise ConfigError, "#{path} に source がありません" unless raw["source"].is_a?(String) && !raw["source"].empty?
      source = File.expand_path(raw["source"], base)
      raise ConfigError, "source のディレクトリがありません: #{source}" unless File.directory?(source)
      new(
        source: source,
        repo: raw["repo"] || origin_repo(source, runner),
        branch: raw["branch"] || current_branch(source, runner),
        guides: Array(raw["guides"]).map(&:to_s),
        port: Integer(raw.fetch("port", 4567)),
        data_dir: File.expand_path(raw.fetch("data", File.basename(path, File.extname(path))), base)
      )
    rescue Errno::ENOENT
      raise ConfigError, "設定ファイルがありません: #{path}"
    rescue Psych::Exception => e
      raise ConfigError, "#{path} をYAMLとして読めません: #{e.message}"
    end

    def self.origin_repo(source, runner)
      r = runner.call(["git", "-C", source, "remote", "get-url", "origin"])
      m = r.success? && GITHUB_REMOTE.match(r.stdout.strip)
      raise ConfigError, "origin がGitHubのrepoではありません。設定ファイルに repo を書いてください" unless m
      m[1]
    end

    def self.current_branch(source, runner)
      r = runner.call(["git", "-C", source, "rev-parse", "--abbrev-ref", "HEAD"])
      name = r.stdout.strip
      raise ConfigError, "source の現在のbranchを決められません。設定ファイルに branch を書いてください" unless r.success? && !name.empty? && name != "HEAD"
      name
    end
  end
end

require_relative "yomikurabe/manuscript"
require_relative "yomikurabe/issues"
require_relative "yomikurabe/findings"
require_relative "yomikurabe/progress"
require_relative "yomikurabe/app"
