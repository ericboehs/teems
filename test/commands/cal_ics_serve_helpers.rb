# frozen_string_literal: true

# Shared FakeServer and run_serve helper for `teems cal serve` command tests: the server
# itself is faked, so these only check what the command builds and does with it.
module CalIcsServeTestHelpers
  class FakeServer
    attr_reader :settings, :feed, :allow_list, :served

    def initialize(settings, feed:, allow_list:, start_error: nil)
      @settings = settings
      @feed = feed
      @allow_list = allow_list
      @start_error = start_error
    end

    def start
      raise @start_error if @start_error

      self
    end

    def url
      path = settings.token ? "calendar-#{settings.token}" : 'calendar'
      "http://#{settings.host}:#{settings.port}/#{path}.ics"
    end

    def serve = @served = true
    def stop = nil
  end

  def run_serve(args, start_error: nil)
    @traps = []
    with_temp_config do
      result = capture_output { |output| execute_serve(args, output, start_error) }
      @stderr = result[:stderr]
    end
  end

  def execute_serve(args, output, start_error)
    @runner = configured_runner(output: output)
    @runner.api_client.stub('calendarView', { 'value' => [graph_event('a')] })
    Teems::Services::IcsFeedServer.stub(:new, fake_server_builder(start_error)) do
      Signal.stub(:trap, ->(signal, &_block) { @traps << signal }) do
        @command = Teems::Commands::Cal.new(['serve', *args], runner: @runner)
        @code = @command.execute
      end
    end
  end

  def fake_server_builder(start_error)
    lambda do |settings, feed:, allow_list:|
      @server = FakeServer.new(settings, feed: feed, allow_list: allow_list, start_error: start_error)
    end
  end
end
