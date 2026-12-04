# frozen_string_literal: true

require_relative 'test_helper'

# TEEMS_NO_INTERACTIVE / --no-interactive: dead tokens end in exit 3, never in a sign-in. The only
# helper run allowed is --silent (prompt=none, no window); here it answers login_required (exit 4)
module NoInteractiveTests
  MockApiClient = Teems::TestHelpers::MockApiClient

  # Runs the CLI against a runner whose tokens the API rejects, counting helper spawns
  module Harness
    SIGN_IN_LINE = "teems: sign-in needed (run: teems auth login)\n"
    SIGN_IN_JSON = "{\"error\":\"sign_in_needed\"}\n"
    FAKE_HELPER = '/fake/token_helper'
    LOGIN_REQUIRED = ['{"error":"login_required","aadsts":"AADSTS50058"}', '',
                      Struct.new(:exitstatus).new(4)].freeze

    private

    def setup
      @saved_env = ENV.fetch('TEEMS_NO_INTERACTIVE', nil)
      ENV.delete('TEEMS_NO_INTERACTIVE')
      reset_streams
    end

    def reset_streams
      @out = StringIO.new
      @err = StringIO.new
      @spawns = 0
      @silent_runs = []
    end

    def teardown
      ENV['TEEMS_NO_INTERACTIVE'] = @saved_env
    end

    def output = Teems::Formatters::Output.new(io: @out, err: @err, color: false)

    def dead_token_runner(store: mock_token_store(account: mock_account))
      api = MockApiClient.new
      api.stub_error('', Teems::ApiError.new('Invalid token', status_code: 401))
      spied_runner(api, store)
    end

    def spied_runner(api, store = mock_token_store(account: mock_account))
      runner = Teems::Runner.new(output: output, token_store: store, api_client: api)
      build = runner.method(:token_extractor)
      count = -> { (@spawns += 1) && false }
      runner.define_singleton_method(:token_extractor) do |**opts|
        build.call(**opts).tap do |extractor|
          %i[sleep system].each { |name| extractor.define_singleton_method(name) { |*, **| count.call } }
          extractor.define_singleton_method(:ensure_helper_binary) { FAKE_HELPER }
        end
      end
      runner
    end

    def run_cli(argv, runner: dead_token_runner)
      without_spawning { Teems::CLI.new(argv, output: output, runner: runner).run }
    end

    # The silent helper answers login_required; any other spawn is counted and refused
    def without_spawning(&)
      spawn_counter = lambda { |*argv|
        next (@silent_runs << argv) && LOGIN_REQUIRED if argv[0] == FAKE_HELPER && argv[1] == '--silent'

        (@spawns += 1) && raise(IOError, 'helper spawned')
      }
      Teems::Support::Subprocess.stub(:capture3, spawn_counter, &)
    end

    def assert_sign_in_needed(result, json: true)
      assert_equal 3, result
      assert_equal(json ? SIGN_IN_JSON : '', @out.string)
      assert_equal SIGN_IN_LINE, @err.string
      assert_only_the_silent_helper_ran
    end

    def assert_sync_stopped(result)
      assert_equal 3, result
      assert_equal SIGN_IN_LINE, @err.string
      assert_only_the_silent_helper_ran
    end

    def assert_only_the_silent_helper_ran
      assert_equal 0, @spawns
      assert_equal [[FAKE_HELPER, '--silent', '--timeout', '20']], @silent_runs
    end
  end

  # The three commands the event hub polls, plus sync and mail's silent login
  class CommandsTest < Minitest::Test
    include Harness

    def test_chats_json_exits_3_with_the_json_error
      with_temp_config { assert_sign_in_needed(run_cli(%w[chats --json --no-interactive])) }
    end

    def test_activity_json_exits_3_with_the_json_error
      with_temp_config { assert_sign_in_needed(run_cli(%w[activity --unread --json --no-interactive])) }
    end

    def test_mail_list_json_exits_3_with_the_json_error
      with_temp_config { assert_sign_in_needed(run_cli(%w[mail list --unread --json --no-interactive])) }
    end

    def test_mail_no_login_tries_only_the_silent_helper
      with_temp_config { assert_sign_in_needed(run_cli(%w[mail list --no-login --json --no-interactive])) }
    end

    def test_without_json_only_the_stderr_line_is_written
      with_temp_config { assert_sign_in_needed(run_cli(%w[chats --no-interactive]), json: false) }
    end

    def test_the_flag_may_come_first
      with_temp_config { assert_sign_in_needed(run_cli(%w[--no-interactive chats --json])) }
    end

    def test_environment_variable_turns_it_on
      %w[1 true yes].each do |value|
        reset_streams
        ENV['TEEMS_NO_INTERACTIVE'] = value
        with_temp_config { assert_sign_in_needed(run_cli(%w[chats --json])) }
      end
    end

    def test_no_stored_tokens_is_also_sign_in_needed
      runner = dead_token_runner(store: mock_unconfigured_store)
      with_temp_config { assert_sign_in_needed(run_cli(%w[chats --json --no-interactive], runner: runner)) }
    end

    def test_sync_stops_at_the_chat_list
      with_temp_config { assert_sync_stopped(run_cli(%w[sync --no-interactive])) }
    end

    def test_sync_does_not_swallow_it_per_chat
      runner = spied_runner(per_chat_rejecting_api)
      with_temp_config { assert_sync_stopped(run_cli(%w[sync --no-interactive], runner: runner)) }
    end

    def test_sync_auth_refuses_to_open_safari
      with_temp_config { assert_sync_stopped(run_cli(%w[sync --auth --no-interactive])) }
    end

    def test_silent_refresh_still_runs
      api = MockApiClient.new
      api.stub_transient_error('', Teems::ApiError.new('Invalid token', status_code: 401))
      runner = spied_runner(api)
      runner.define_singleton_method(:refresh_tokens) { true }

      with_temp_config { assert_equal 0, run_cli(%w[chats --json --no-interactive], runner: runner) }
      assert_equal 0, @spawns
      assert_empty @silent_runs
    end

    def test_other_errors_keep_their_exit_code
      api = MockApiClient.new
      api.stub_error('', Teems::ApiError.new('HTTP 500', status_code: 500))
      runner = spied_runner(api)

      with_temp_config { assert_equal 1, run_cli(%w[chats --json --no-interactive], runner: runner) }
      refute_includes @err.string, 'sign-in needed'
    end

    def test_default_mode_still_tries_to_sign_in
      with_temp_config { assert_equal 1, run_cli(%w[chats --json]) }
      assert_operator @spawns, :>, 0
      assert_equal ['--silent'], @silent_runs.map { |argv| argv[1] }.uniq
      refute_includes @err.string, 'sign-in needed'
    end

    private

    def per_chat_rejecting_api
      MockApiClient.new.tap do |api|
        api.stub('conversations', { 'conversations' => [sync_chat] })
        api.stub_error("#{URI.encode_www_form_component(sync_chat['id'])}/messages",
                       Teems::ApiError.new('Invalid token', status_code: 401))
      end
    end

    def sync_chat
      { 'id' => '19:chat123@thread.v2',
        'threadProperties' => { 'topic' => 'Chat', 'threadType' => 'chat', 'createdat' => '2026-01-15T10:00:00Z' },
        'properties' => { 'lastimreceivedtime' => (Time.now - 60).utc.iso8601 } }
    end
  end

  # auth login and the token prompt refuse; auth status --json reports the state
  class AuthTest < Minitest::Test
    include Harness

    def test_help_documents_the_flag_and_exit_codes
      with_temp_config { assert_equal 0, run_cli(%w[help]) }
      assert_includes @out.string, '--no-interactive'
      assert_includes @out.string, '3 sign-in needed'
    end

    def test_auth_login_refuses
      runner = dead_token_runner
      runner.define_singleton_method(:token_extractor) { |**| raise 'must not build an extractor' }

      with_temp_config { assert_equal 3, run_cli(%w[auth login --no-interactive], runner: runner) }
      assert_includes @err.string, 'auth login is interactive'
      refute_includes @out.string, 'Safari'
    end

    def test_auth_set_tokens_prompt_refuses
      with_fake_stdin("token\n\n") do
        with_temp_config { assert_equal 3, run_cli(%w[auth set-tokens --no-interactive]) }
      end
      assert_includes @err.string, 'auth set-tokens without a file is interactive'
    end

    def test_auth_status_json_when_authenticated
      store = mock_token_store(account: mock_account)
      store.define_singleton_method(:token_age) { 7300 }

      with_temp_config { assert_equal 0, run_cli(%w[auth status --json], runner: dead_token_runner(store: store)) }
      assert_equal({ 'authenticated' => true, 'token_age_hours' => 2, 'sign_in_needed' => false,
                     'helper_session' => nil }, JSON.parse(@out.string))
    end

    def test_auth_status_json_when_signed_out
      runner = dead_token_runner(store: mock_unconfigured_store)

      with_temp_config { assert_equal 0, run_cli(%w[auth status --json], runner: runner) }
      assert_equal({ 'authenticated' => false, 'token_age_hours' => nil, 'sign_in_needed' => true,
                     'helper_session' => nil }, JSON.parse(@out.string))
    end
  end

  # The Runner reads the variable and hands the mode to the services it builds
  class RunnerTest < Minitest::Test
    include Harness

    def test_accepted_values
      assert(%w[1 true yes TRUE Yes].all? { |value| env_on?(value) })
      refute(['0', 'no', 'false', '', nil].any? { |value| env_on?(value) })
    end

    def env_on?(value) = Teems::Runner.no_interactive_env?('TEEMS_NO_INTERACTIVE' => value)

    def test_refresh_timeouts_are_short
      runner = dead_token_runner.tap(&:disable_interactive)

      assert_equal({ open: 5, read: 5 }, runner.token_refresher.instance_variable_get(:@timeouts))
      assert_equal({ open: 10, read: 30 }, dead_token_runner.token_refresher.instance_variable_get(:@timeouts))
    end

    def test_oidc_and_exchange_requests_use_the_short_timeouts
      store = mock_token_store(refresh_token: 'r', client_id: 'c', tenant_id: 't', skype_spaces_token: 's')
      refresher = Teems::Services::TokenRefresher.new(token_store: store, timeouts: { open: 5, read: 5 })
      seen = []
      timing_out = lambda { |*_args, **opts|
        seen << opts.slice(:open_timeout, :read_timeout)
        raise Net::OpenTimeout
      }

      Net::HTTP.stub(:start, timing_out) { refute refresher.refresh }
      assert_equal [{ open_timeout: 5, read_timeout: 5 }] * 2, seen
    end

    def test_token_extractor_is_unattended
      runner = dead_token_runner.tap(&:disable_interactive)

      with_temp_config do
        without_spawning { assert_raises(Teems::SignInNeeded) { runner.token_extractor.extract } }
      end
      assert_only_the_silent_helper_ran
    end
  end
end
