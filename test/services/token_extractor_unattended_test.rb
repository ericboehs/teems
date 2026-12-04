# frozen_string_literal: true

require_relative '../test_helper'

# An unattended TokenExtractor runs only the silent helper (prompt=none, no window), then
# raises SignInNeeded before the old headless attempt, AppleScript or Safari run
class TokenExtractorUnattendedTest < Minitest::Test
  FakeStatus = Struct.new(:exitstatus)
  LOGIN_REQUIRED = ['{"error":"login_required","aadsts":"AADSTS50058"}', '', FakeStatus.new(4)].freeze
  HELPER_FAILED = ['{"error":"Timeout after 20s"}', '', FakeStatus.new(1)].freeze
  HELPER_TOKENS = ['{"auth_token":"fake-graph","skype_spaces_token":"fake-spaces"}', '', FakeStatus.new(0)].freeze

  # Records every interactive entry point instead of running it
  class SpyExtractor < Teems::Services::TokenExtractor
    attr_reader :calls

    def initialize(**)
      super
      @calls = []
    end

    private

    def run_applescript(_script) = (@calls << :applescript) && nil
    def system(*, **) = (@calls << :system) && false
    def sleep(_seconds) = @calls << :sleep
    def try_safari_oauth = (@calls << :safari_oauth) && nil
    def ensure_helper_binary = (@calls << :helper_binary) && '/fake/token_helper'
    def exchange_skype_via_http(_spaces_token) = 'fake-skype'
  end

  def setup
    @spawns = []
  end

  def test_extract_runs_only_the_silent_helper
    extractor = unattended

    with_helper(LOGIN_REQUIRED) { assert_raises(Teems::SignInNeeded) { extractor.extract } }
    assert_equal [:helper_binary], extractor.calls
    assert_equal [['/fake/token_helper', '--silent', '--timeout', '20']], @spawns
  end

  def test_extract_silently_runs_the_silent_helper_once
    extractor = unattended

    with_helper(LOGIN_REQUIRED) { assert_raises(Teems::SignInNeeded) { extractor.extract_silently } }
    assert_equal [:helper_binary], extractor.calls
    assert_equal(['--silent'], @spawns.map { |argv| argv[1] })
  end

  def test_any_silent_failure_is_sign_in_needed
    extractor = unattended

    with_helper(HELPER_FAILED) { assert_raises(Teems::SignInNeeded) { extractor.extract } }
    assert_equal [:helper_binary], extractor.calls
    assert_equal 1, @spawns.size
  end

  def test_silent_success_returns_tokens_unattended
    tokens = with_helper(HELPER_TOKENS) { unattended.extract }

    assert_equal %w[fake-graph fake-skype], tokens.values_at(:auth_token, :skype_token)
    assert_equal 1, @spawns.size
  end

  def test_headless_path_is_gated_on_its_own
    extractor = unattended

    with_helper(LOGIN_REQUIRED) { assert_raises(Teems::SignInNeeded) { extractor.send(:try_headless_extract) } }
    assert_empty extractor.calls
    assert_empty @spawns
  end

  def test_certauth_is_gated_too
    extractor = SpyExtractor.new(auth_mode: :certauth, unattended: true)

    with_helper(LOGIN_REQUIRED) { assert_raises(Teems::SignInNeeded) { extractor.extract } }
    assert_equal [:helper_binary], extractor.calls
    assert_equal [['/fake/token_helper', '--silent', '--timeout', '20']], @spawns
  end

  def test_the_sign_in_window_is_refused
    extractor = unattended

    with_helper(HELPER_TOKENS) { assert_raises(Teems::SignInNeeded) { extractor.extract_interactively } }
    assert_empty extractor.calls
    assert_empty @spawns
  end

  def test_attended_login_required_skips_the_old_headless_attempt
    extractor = SpyExtractor.new

    with_helper(LOGIN_REQUIRED) { extractor.extract }
    assert_equal %i[helper_binary safari_oauth system], extractor.calls.first(3)
    assert_equal(['--silent'], @spawns.map { |argv| argv[1] })
  end

  def test_attended_other_failure_still_tries_the_old_headless_attempt
    extractor = SpyExtractor.new

    with_helper(HELPER_FAILED) { extractor.extract }
    assert_equal %i[helper_binary helper_binary safari_oauth system], extractor.calls.first(4)
    assert_equal([%w[--silent --timeout 20], %w[--timeout 15]], @spawns.map { |argv| argv[1..] })
  end

  def test_attended_certauth_still_presents_the_card_after_login_required
    extractor = SpyExtractor.new(auth_mode: :certauth)

    with_helper(LOGIN_REQUIRED) { extractor.extract }
    assert_equal([%w[--silent --timeout 20], %w[--timeout 15 --certauth]], @spawns.map { |argv| argv[1..] })
  end

  private

  def unattended = SpyExtractor.new(unattended: true)

  def with_helper(response, &)
    fake = lambda { |*argv|
      @spawns << argv
      response
    }
    # A temp config dir keeps the real tokens file (login hint) and helper marker out of it
    with_temp_config { Teems::Support::Subprocess.stub(:capture3, fake, &) }
  end
end
