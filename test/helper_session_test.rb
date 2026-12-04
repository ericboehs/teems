# frozen_string_literal: true

require_relative 'test_helper'

# The helper's own Microsoft session: `auth login --helper` (--interactive window), silent
# renewal (--silent, exit 4 = login_required), the offline marker and auth status --json.
# The helper is never run: Subprocess.capture3 and the helper path are faked and every spawn
# is recorded.
module HelperSessionTests
  FAKE_HELPER = '/fake/token_helper'
  Status = Struct.new(:exitstatus)
  TOKENS_JSON = '{"auth_token":"fake-graph","skype_spaces_token":"fake-spaces","tenant_id":"fake-tenant"}'

  # Fakes the helper binary and records each run
  module Harness
    private

    def setup
      @saved_env = ENV.fetch('TEEMS_NO_INTERACTIVE', nil)
      ENV.delete('TEEMS_NO_INTERACTIVE')
      @out = StringIO.new
      @err = StringIO.new
      @runs = []
    end

    def teardown
      ENV['TEEMS_NO_INTERACTIVE'] = @saved_env
    end

    def output = Teems::Formatters::Output.new(io: @out, err: @err, color: false)

    # A runner whose extractors use the fake helper and fake Skype exchange, never Safari
    def helper_runner(store: RecordingStore.new, out: output)
      runner = Teems::Runner.new(output: out, token_store: store, api_client: Teems::TestHelpers::MockApiClient.new)
      build = runner.method(:token_extractor)
      fake = method(:fake_helper_environment)
      runner.define_singleton_method(:token_extractor) { |**opts| build.call(**opts).tap(&fake) }
      runner
    end

    def fake_helper_environment(extractor)
      extractor.define_singleton_method(:ensure_helper_binary) { FAKE_HELPER }
      extractor.define_singleton_method(:exchange_skype_via_http) { |_spaces| 'fake-skype' }
      extractor.define_singleton_method(:run_applescript) { |_script| raise 'must not run AppleScript' }
      extractor.define_singleton_method(:system) { |*, **| raise 'must not run system' }
      extractor.define_singleton_method(:sleep) { |*| raise 'must not sleep' }
    end

    def with_helper(response, &)
      fake = lambda { |*argv|
        @runs << argv
        response
      }
      Teems::Support::Subprocess.stub(:capture3, fake, &)
    end

    def run_cli(argv, response, runner: helper_runner)
      with_helper(response) { Teems::CLI.new(argv, output: output, runner: runner).run }
    end

    def marker = Teems::Services::HelperSessionMarker.new
  end

  # Token store that records what was saved
  class RecordingStore < Teems::TestHelpers::MockTokenStore
    attr_reader :saved

    def initialize(**)
      super(account: Teems::Models::Account.new(name: 'default', auth_token: 'a', skype_token: 's'))
      @saved = []
    end

    def save(**kwargs) = @saved << kwargs
  end

  # teems auth login --helper
  class AuthLoginHelperTest < Minitest::Test
    include Harness

    def test_runs_the_interactive_helper_once_and_saves_its_tokens
      store = RecordingStore.new
      result = with_temp_config do
        run_cli(%w[auth login --helper], [TOKENS_JSON, '', Status.new(0)], runner: helper_runner(store: store))
      end

      assert_equal 0, result
      assert_equal [[FAKE_HELPER, '--interactive', '--timeout', '600']], @runs
      assert_equal 1, store.saved.size
      assert_equal %w[fake-graph fake-skype fake-tenant],
                   store.saved.first.values_at(:auth_token, :skype_token, :tenant_id)
      assert_includes @out.string, 'teems sign-in'
    end

    def test_a_successful_sign_in_marks_the_helper_session
      with_temp_config do
        run_cli(%w[auth login --helper], [TOKENS_JSON, '', Status.new(0)])
        assert_equal true, marker.state
      end
    end

    def test_closing_the_window_fails_without_saving
      store = RecordingStore.new
      result = with_temp_config do
        run_cli(%w[auth login --helper], ['{"error":"cancelled"}', '', Status.new(1)],
                runner: helper_runner(store: store))
      end

      assert_equal 1, result
      assert_empty store.saved
      assert_equal 1, @runs.size
      assert_includes @err.string, 'Failed to extract tokens'
    end

    def test_refused_under_no_interactive
      runner = helper_runner
      runner.define_singleton_method(:token_extractor) { |**| raise 'must not build an extractor' }

      result = with_temp_config do
        run_cli(%w[auth login --helper --no-interactive], ['', '', Status.new(0)], runner: runner)
      end
      assert_equal 3, result
      assert_empty @runs
    end

    def test_plain_auth_login_does_not_open_the_helper_window
      runner = helper_runner
      runner.define_singleton_method(:token_extractor) do |**|
        Object.new.tap do |extractor|
          extractor.define_singleton_method(:extract) { nil }
          extractor.define_singleton_method(:extract_interactively) { raise 'must not open the window' }
        end
      end

      assert_equal(1, with_temp_config { run_cli(%w[auth login], ['', '', Status.new(0)], runner: runner) })
      assert_empty @runs
    end

    def test_help_documents_the_flag
      with_temp_config { run_cli(%w[auth --help], ['', '', Status.new(0)]) }
      assert_includes @out.string, '--helper'
      assert_includes @out.string, 'sign-in frequency'
    end
  end

  # Silent renewal when the stored tokens are dead and the OIDC refresh fails
  class SilentRenewalTest < Minitest::Test
    include Harness

    LOGIN_REQUIRED = ['{"error":"login_required","aadsts":"AADSTS50058"}', '', Status.new(4)].freeze

    def test_no_interactive_renews_silently
      store = RecordingStore.new
      result = with_temp_config do
        run_cli(%w[chats --json --no-interactive], [TOKENS_JSON, '', Status.new(0)], runner: dead_runner(store))
      end

      assert_equal 0, result
      assert_equal 1, store.saved.size
      assert_equal 'fake-graph', store.saved.first[:auth_token]
      assert_equal [[FAKE_HELPER, '--silent', '--timeout', '20']], @runs
      refute_includes @err.string, 'sign-in needed'
    end

    def test_no_interactive_login_required_is_exit_three
      result = with_temp_config { run_cli(%w[chats --json --no-interactive], LOGIN_REQUIRED, runner: dead_runner) }

      assert_equal 3, result
      assert_equal 1, @runs.size
      assert_equal "{\"error\":\"sign_in_needed\"}\n", @out.string
    end

    def test_verbose_shows_the_aadsts_code
      runner = dead_runner(RecordingStore.new, out: output.with_verbose)
      with_temp_config { run_cli(%w[chats --json --no-interactive -v], LOGIN_REQUIRED, runner: runner) }
      assert_includes @err.string, 'login_required, AADSTS50058'
    end

    def test_login_required_marks_the_session_gone
      with_temp_config do
        run_cli(%w[chats --json --no-interactive], LOGIN_REQUIRED, runner: dead_runner)
        assert_equal false, marker.state
        assert_equal 'AADSTS50058', JSON.parse(File.read(marker_path))['aadsts']
      end
    end

    private

    def marker_path = Teems::Support::XdgPaths.new.data_file('helper_session.json')

    # The first request is rejected and the OIDC refresh fails; after a renewal requests work
    def dead_runner(store = RecordingStore.new, out: output)
      helper_runner(store: store, out: out).tap do |runner|
        runner.api_client.stub_transient_error('', Teems::ApiError.new('Invalid token', status_code: 401))
        runner.define_singleton_method(:refresh_tokens) { false }
      end
    end
  end

  # auth status --json reports the marker offline
  class StatusTest < Minitest::Test
    include Harness

    def test_reports_the_marker
      with_temp_config do
        assert_nil status_json['helper_session']
        marker.record(true)
        assert_equal true, status_json['helper_session']
        marker.record(false, aadsts: 'AADSTS50058')
        assert_equal false, status_json['helper_session']
      end
      assert_empty @runs
    end

    private

    def status_json
      @out = StringIO.new
      run_cli(%w[auth status --json], ['', '', Status.new(0)])
      JSON.parse(@out.string)
    end
  end

  # The marker file itself
  class MarkerTest < Minitest::Test
    def test_missing_unreadable_or_odd_markers_are_nil
      with_temp_config do
        assert_nil marker_with(nil)
        ['not json', '{"ok":"yes"}', '[1]'].each { |content| assert_nil marker_with(content) }
      end
    end

    def marker_with(content)
      path = Teems::Support::XdgPaths.new.data_file('helper_session.json')
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, content) if content
      Teems::Services::HelperSessionMarker.new.state
    end

    def test_records_outcome_without_tokens
      with_temp_config do
        marker = Teems::Services::HelperSessionMarker.new
        marker.record(false, aadsts: 'AADSTS50058')
        data = JSON.parse(File.read(Teems::Support::XdgPaths.new.data_file('helper_session.json')))
        assert_equal %w[aadsts at ok], data.keys.sort
      end
    end

    def test_a_failed_write_is_ignored
      with_temp_config do |dir|
        File.write(File.join(dir, 'data'), 'a file where the data dir should be')
        assert_nil Teems::Services::HelperSessionMarker.new.record(true)
      end
    end
  end

  # The silent and interactive helper runs at the module level
  class HelperModeTest < Minitest::Test
    include Harness

    def test_hints_from_the_stored_tokens_are_passed
      with_temp_config do |dir|
        write_tokens_file(dir, auth_token: fake_jwt('upn' => 'someone@example.test'), tenant_id: 'fake-tenant')
        with_helper(['', '', Status.new(1)]) { extractor.send(:run_helper_mode, :silent) }
      end
      assert_equal [[FAKE_HELPER, '--silent', '--timeout', '20', '--login-hint', 'someone@example.test',
                     '--tenant-id', 'fake-tenant']], @runs
    end

    def test_no_binary_means_no_run
      ex = extractor
      ex.define_singleton_method(:ensure_helper_binary) { nil }
      assert_nil(with_temp_config { with_helper(['', '', Status.new(0)]) { ex.send(:run_helper_mode, :silent) } })
      assert_empty @runs
    end

    def test_spawn_errors_are_nil
      raising = ->(*) { raise Errno::ENOENT, 'gone' }
      result = with_temp_config do
        Teems::Support::Subprocess.stub(:capture3, raising) { extractor.send(:run_helper_mode, :silent) }
      end
      assert_nil result
    end

    def test_login_required_without_a_code
      result = with_temp_config do
        with_helper(['{"error":"login_required","aadsts":""}', '', Status.new(4)]) do
          extractor.send(:run_helper_mode, :silent)
        end
      end
      assert_equal :login_required, result
    end

    def test_login_required_with_unparseable_output
      ex = extractor
      assert_nil ex.send(:aadsts_from, 'not json')
      assert_nil ex.send(:aadsts_from, nil)
    end

    def test_unparseable_success_is_nil_and_unmarked
      with_temp_config do
        assert_nil(with_helper(['garbage', '', Status.new(0)]) { extractor.send(:run_helper_mode, :silent) })
        assert_nil marker.state
      end
    end

    private

    def extractor
      Teems::Services::TokenExtractor.new.tap { |ex| fake_helper_environment(ex) }
    end

    def fake_jwt(claims)
      body = [JSON.generate(claims)].pack('m0').tr('+/', '-_').delete('=')
      "e30.#{body}.sig"
    end
  end

  # The test suite itself refuses to run the helper, swiftc or osascript for real
  class SafetyNetTest < Minitest::Test
    def test_capture3_refuses_the_helper_swiftc_and_osascript
      ['/x/support/token_helper', 'swiftc', 'osascript'].each do |command|
        error = assert_raises(RuntimeError) { Teems::Support::Subprocess.capture3(command, '--silent') }
        assert_includes error.message, 'test tried to spawn'
      end
    end
  end
end
