# frozen_string_literal: true

require 'test_helper'
require_relative 'cal_ics_helpers'

# Tests `teems cal serve` wiring: settings and allow list handed to the server, the cached
# feed, signal handling, and the --allow and listen failures. The server itself is faked.
class CalIcsServeCommandTest < Minitest::Test
  include CalIcsTestHelpers

  # Records what the command builds and does with it, without opening a socket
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

    def url = "http://#{settings.host}:#{settings.port}/calendar.ics"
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

  def test_defaults
    run_serve([])

    assert_equal 0, @code
    assert @server.served
    settings = @server.settings

    assert_equal ['127.0.0.1', 8842, 60, 7], [settings.host, settings.port, settings.days, settings.days_back]
    assert_predicate @server.allow_list, :open?
  end

  def test_options
    run_serve(%w[--host 0.0.0.0 --port 9000 --ttl 60 --days 30 --days-back 0 --allow 10.0.1.195])
    settings = @server.settings

    assert_equal ['0.0.0.0', 9000, 30, 0], [settings.host, settings.port, settings.days, settings.days_back]
    assert_equal 'loopback, 10.0.1.195/32', @server.allow_list.to_s
  end

  def test_announces_where_it_listens
    run_serve(%w[--allow 10.0.1.195])

    assert_includes @stderr, 'teems cal serve listening on http://127.0.0.1:8842/calendar.ics'
    assert_includes @stderr, 'ttl=300s, days=60, days_back=7, allow=loopback, 10.0.1.195/32'
  end

  def test_log_lines_go_to_stderr
    run_serve([])
    @server.settings.log.call('a log line')

    assert_includes @runner.output.instance_variable_get(:@err).string, 'a log line'
  end

  def test_feed_returns_the_calendar_and_is_cached
    run_serve([])
    first = @server.feed.call(60, 7)
    second = @server.feed.call(60, 7)

    assert_includes first, 'BEGIN:VCALENDAR'
    assert_includes first, 'Meeting a'
    assert_same first, second
    assert_equal 1, @runner.api_client.calls.size
  end

  def test_feed_window_reaches_graph
    run_serve([])
    Time.stub(:now, Time.utc(2026, 10, 20, 12)) { @server.feed.call(3, 0) }
    params = @runner.api_client.calls.first[:params]

    assert_equal '2026-10-20T12:00:00Z', params[:startDateTime] || params['startDateTime']
  end

  def test_never_opens_safari
    run_serve([])

    assert @command.instance_variable_get(:@options)[:no_login]
  end

  def test_traps_int_and_term
    run_serve([])

    assert_equal %w[INT TERM], @traps
  end

  def test_bad_allow_entry_fails_closed
    run_serve(%w[--allow 10.0.1.300])

    assert_equal 1, @code
    assert_nil @server
    assert_includes @stderr, '--allow: "10.0.1.300" is not an IP address or CIDR network'
  end

  def test_port_in_use
    run_serve([], start_error: Errno::EADDRINUSE.new('bind(2)'))

    assert_equal 1, @code
    assert_includes @stderr, 'Cannot listen on 127.0.0.1:8842: Address already in use'
  end

  def test_help_lists_serve
    output = test_output
    Teems::Commands::Cal.new(['--help'], runner: test_runner(output: output)).execute
    help = output.instance_variable_get(:@io).string

    assert_includes help, 'teems cal serve [opts]'
    assert_includes help, 'SERVE OPTIONS'
    assert_includes help, '--allow ADDRS'
  end
end
