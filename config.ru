require_relative "lib/yomikurabe"

services = begin
  config = Yomikurabe::Config.load(ENV.fetch("YOMIKURABE_CONFIG"), runner: Yomikurabe::SystemRunner.new)
  Yomikurabe::Services.build(config: config, lock: true)
rescue Yomikurabe::AlreadyRunning, Yomikurabe::ConfigError => e
  abort e.message
end
services.reload_issues!

run Yomikurabe::App.with_services(services)
