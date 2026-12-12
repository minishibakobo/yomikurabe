require "test_helper"

class TestConfig < Test::Unit::TestCase
  def setup
    @dir = Dir.mktmpdir
    @source = File.join(@dir, "src")
    FileUtils.mkdir_p(@source)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write_config(name, body)
    path = File.join(@dir, name)
    File.write(path, body)
    path
  end

  def runner(remote: "git@github.com:aaa/bbb.git", branch: "ccc")
    Fixtures::FakeRunner.new do |argv, _opts|
      if argv.include?("get-url")
        remote ? Yomikurabe::Result.new("#{remote}\n", "", 0) : Yomikurabe::Result.new("", "error: No such remote 'origin'\n", 2)
      elsif argv.include?("--abbrev-ref")
        Yomikurabe::Result.new("#{branch}\n", "", 0)
      else
        Yomikurabe::Result.new("", "unexpected: #{argv.inspect}", 1)
      end
    end
  end

  def test_explicit_values
    path = write_config("t.yml", <<~YAML)
      source: src
      repo: ddd/eee
      branch: fff
      guides:
        - ggg.md
        - hhh/iii.md
      port: 4999
      data: jjj
    YAML
    c = Yomikurabe::Config.load(path, runner: runner)
    assert_equal [@source, "ddd/eee", "fff", ["ggg.md", "hhh/iii.md"], 4999, File.join(@dir, "jjj")],
                 [c.source, c.repo, c.branch, c.guides, c.port, c.data_dir]
  end

  def test_defaults_come_from_source_and_config_name
    path = write_config("kkk.yml", "source: src\n")
    c = Yomikurabe::Config.load(path, runner: runner)
    assert_equal ["aaa/bbb", "ccc", [], 4567, File.join(@dir, "kkk")], [c.repo, c.branch, c.guides, c.port, c.data_dir]
  end

  def test_repo_from_https_remote
    path = write_config("t.yml", "source: src\n")
    c = Yomikurabe::Config.load(path, runner: runner(remote: "https://github.com/lll/mmm.git"))
    assert_equal "lll/mmm", c.repo
  end

  def test_repo_from_https_remote_without_suffix
    path = write_config("t.yml", "source: src\n")
    c = Yomikurabe::Config.load(path, runner: runner(remote: "https://github.com/lll/mmm"))
    assert_equal "lll/mmm", c.repo
  end

  def test_non_github_origin_requires_repo
    path = write_config("t.yml", "source: src\n")
    e = assert_raise(Yomikurabe::ConfigError) { Yomikurabe::Config.load(path, runner: runner(remote: "https://example.com/nnn.git")) }
    assert_include e.message, "repo"
  end

  def test_missing_origin_requires_repo
    path = write_config("t.yml", "source: src\n")
    assert_raise(Yomikurabe::ConfigError) { Yomikurabe::Config.load(path, runner: runner(remote: nil)) }
  end

  def test_detached_head_requires_branch
    path = write_config("t.yml", "source: src\nrepo: ddd/eee\n")
    e = assert_raise(Yomikurabe::ConfigError) { Yomikurabe::Config.load(path, runner: runner(branch: "HEAD")) }
    assert_include e.message, "branch"
  end

  def test_missing_source_key
    path = write_config("t.yml", "repo: ddd/eee\n")
    e = assert_raise(Yomikurabe::ConfigError) { Yomikurabe::Config.load(path, runner: runner) }
    assert_include e.message, "source"
  end

  def test_source_directory_must_exist
    path = write_config("t.yml", "source: ooo\n")
    assert_raise(Yomikurabe::ConfigError) { Yomikurabe::Config.load(path, runner: runner) }
  end

  def test_missing_config_file
    assert_raise(Yomikurabe::ConfigError) { Yomikurabe::Config.load(File.join(@dir, "ppp.yml"), runner: runner) }
  end

  def test_non_mapping_config
    path = write_config("t.yml", "- qqq\n")
    assert_raise(Yomikurabe::ConfigError) { Yomikurabe::Config.load(path, runner: runner) }
  end

  def test_broken_yaml
    path = write_config("t.yml", "source: [rrr\n")
    assert_raise(Yomikurabe::ConfigError) { Yomikurabe::Config.load(path, runner: runner) }
  end
end
