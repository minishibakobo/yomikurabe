ENV["APP_ENV"] = "test"
ENV["RACK_ENV"] = "test"

require "bundler/setup"
require "test/unit"
require "rack/test"
require "tmpdir"
require_relative "../lib/yomikurabe"

module Fixtures
  SOURCE = File.expand_path("fixtures/source", __dir__)
  GUIDES = ["aaa.md", "bbb/ccc.md"].freeze

  class FakeRunner
    attr_reader :calls

    def initialize(&handler)
      @calls = []
      @handler = handler
    end

    def call(argv, **opts)
      @calls << { argv: argv, opts: opts }
      @handler ? @handler.call(argv, opts) : Yomikurabe::Result.new("", "", 0)
    end
  end

  MID_NOTE_TAIL = "\n#@# Frob gnarl.\n#@# [訳注：ぬねの\n#@# むめも。]\nぬねのはひふへほ。\n".freeze

  def self.source_with_tail(dir, tail)
    FileUtils.cp_r(File.join(SOURCE, "."), dir)
    path = File.join(dir, "ch02.re")
    File.write(path, File.read(path) + tail)
    dir
  end

  def self.git_sub(argv)
    argv.find { |a| %w[diff pull rev-parse rev-list].include?(a) }
  end

  def self.default_runner
    FakeRunner.new do |argv, _opts|
      if argv[0, 2] == ["git", "-C"]
        case git_sub(argv)
        when "diff" then Yomikurabe::Result.new(DIFF_TEXT, "", 0)
        when "rev-list" then Yomikurabe::Result.new("2\n", "", 0)
        else Yomikurabe::Result.new("abc1234\n", "", 0)
        end
      elsif argv[0, 3] == %w[gh issue list]
        Yomikurabe::Result.new(JSON.generate(ISSUES), "", 0)
      else
        Yomikurabe::Result.new("", "unexpected: #{argv.inspect}", 1)
      end
    end
  end

  DIFF_TEXT = "diff --git a/ch02.re b/ch02.re\n--- a/ch02.re\n+++ b/ch02.re\n@@ -8 +8 @@\n-ぬ\n+ね\n@@ -10 +9,0 @@\n-のはひふ\n@@ -19 +19,2 @@\n+ふへほま1\n+ふへほま2\n"

  ISSUES = [
    {
      "number" => 45, "title" => "[ch01] あい", "state" => "OPEN", "url" => "https://github.com/example/book/issues/45",
      "body" => "# 現状\nぬねのはひふへほまみむめもやゆよ、らりるれろわをんあいうえおかき。\n"
    },
    {
      "number" => 46, "title" => "へほまみ", "state" => "CLOSED", "url" => "https://github.com/example/book/issues/46",
      "body" => "ch02 ぬねのはひふへほ"
    }
  ].freeze

  def self.config(data_dir:)
    Yomikurabe::Config.new(source: SOURCE, repo: "example/book", branch: "main", guides: GUIDES, port: 4567, data_dir: data_dir)
  end
end
