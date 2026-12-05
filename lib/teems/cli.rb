# frozen_string_literal: true

module Teems
  # Verbose mode and logging helpers for CLI
  module CLIVerbose
    private

    def verbose_mode? = @argv.include?('-v') || @argv.include?('--verbose')

    def build_runner
      return @runner_override if @runner_override

      out = verbose_mode? ? @output.with_verbose : @output
      Runner.new(output: out).tap { |new_runner| setup_verbose_logging(new_runner, out) if out.verbose? }
    end

    def setup_verbose_logging(runner, out)
      runner.api_client.on_request = lambda { |method, count|
        out.debug("[API ##{count}] #{method}")
      }
    end

    def execute_command(command_class, args, runner)
      command = command_class.new(args, runner: runner)
      result = command.execute
      out = runner.output || @output
      log_api_call_count(out, runner.api_client.call_count) if out.verbose?
      result
    end

    def log_api_call_count(output, count)
      output.debug("Total API calls: #{count}") if @output && count.positive?
    end

    def log_error(error) = Support::ErrorLogger.log(error)
  end

  # Command-line interface entry point that dispatches to commands
  class CLI
    include CLIVerbose

    ERROR_LABELS = { AuthError => 'Auth error', ApiError => 'API error' }.freeze
    SIGN_IN_NEEDED_MESSAGE = 'teems: sign-in needed (run: teems auth login)'
    SIGN_IN_NEEDED_JSON = '{"error":"sign_in_needed"}'

    COMMANDS = {
      'activity' => Commands::Activity,
      'auth' => Commands::Auth,
      'cal' => Commands::Cal,
      'channels' => Commands::Channels,
      'chats' => Commands::Chats,
      'meeting' => Commands::Meeting,
      'meet' => Commands::Meet,
      'transcripts' => Commands::Transcripts,
      'messages' => Commands::Messages,
      'send' => Commands::Send,
      'react' => Commands::React,
      'mail' => Commands::Mail,
      'sync' => Commands::Sync,
      'who' => Commands::Who,
      'avatar' => Commands::Avatar,
      'org' => Commands::Org,
      'ooo' => Commands::Ooo,
      'status' => Commands::Status,
      'help' => Commands::Help
    }.freeze

    def initialize(argv, output: Formatters::Output.new, runner: nil)
      @argv = argv.dup
      @no_interactive = @argv.include?('--no-interactive')
      @argv.delete('--no-interactive')
      @output = output
      @runner_override = runner
    end

    def run
      command_name, *args = @argv
      route_command(command_name, args)
    rescue Interrupt
      handle_interrupt
    rescue SignInNeeded
      handle_sign_in_needed
    rescue StandardError => e
      handle_error(e)
    end

    def route_command(command_name, args)
      return show_help if help_requested?
      return show_version if version_requested?

      dispatch_command(command_name, args)
    end

    private

    def help_requested? = @argv.empty? || ['-h', '--help'].include?(@argv.first)
    def version_requested? = ['--version', '-V', 'version'].include?(@argv.first)

    def show_help = run_command('help', [])

    def show_version
      @output.puts "teems v#{VERSION}"
      0
    end

    def dispatch_command(command_name, args)
      COMMANDS[command_name] ? run_command(command_name, args) : show_unknown_command(command_name)
    rescue ConfigError, AuthError, ApiError => e
      handle_known_error(e)
    end

    def show_unknown_command(command_name)
      @output.error("Unknown command: #{command_name}")
      @output.puts
      @output.puts "Run 'teems help' for available commands."
      1
    end

    def handle_known_error(err)
      label = ERROR_LABELS[err.class]
      @output.error([label, err.message].compact.join(': '))
      log_error(err)
      1
    end

    def handle_interrupt
      @output.puts
      @output.puts 'Interrupted.'
      130
    end

    def handle_sign_in_needed
      @output.puts SIGN_IN_NEEDED_JSON if @argv.include?('--json')
      @output.plain_error(SIGN_IN_NEEDED_MESSAGE)
      SIGN_IN_NEEDED_EXIT
    end

    def handle_error(error)
      @output.error("Unexpected error: #{error.message}")
      log_path = log_error(error)
      @output.puts "Details logged to: #{log_path}" if log_path
      1
    end

    def run_command(name, args)
      command_class = COMMANDS[name]
      return 1 unless command_class

      runner = build_runner
      runner.disable_interactive if @no_interactive
      execute_command(command_class, args, runner)
    ensure
      runner&.api_client&.close
    end
  end
end
