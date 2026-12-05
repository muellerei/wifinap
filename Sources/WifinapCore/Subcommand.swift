public enum Subcommand: String, CaseIterable, Sendable {
    case run, install, uninstall, status, config, pause, resume

    public init?(argument: String) {
        self.init(rawValue: argument)
    }
}

public let usageText = """
usage: wifinap <command>
       wifinap --version

commands:
  run         run the service (started by the LaunchAgent)
  install     write and load the LaunchAgent
  uninstall   unload the LaunchAgent and remove its files
  status      show service, radio and saved state
  config      show or set options
  pause       leave the radios alone for a while (pause [30m|2h|1d]), or until resume
  resume      end a pause
"""
