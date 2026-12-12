require_relative "test_helper"

class TestFrontend < Test::Unit::TestCase
  RUNNER = File.expand_path("js/run.js", __dir__)

  def self.scenario_names
    out, status = Open3.capture2("node", RUNNER, "--list")
    raise "node #{RUNNER} --list failed" unless status.success?
    out.split
  end

  scenario_names.each do |name|
    define_method("test_#{name}") do
      out, err, status = Open3.capture3("node", RUNNER, name)
      assert_true status.success?, "#{name}\n#{out}#{err}"
    end
  end
end
