# frozen_string_literal: true

require_relative '../test_helper'

# An unattended TokenExtractor raises SignInNeeded before the helper, AppleScript or Safari run
class TokenExtractorUnattendedTest < Minitest::Test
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
    def ensure_helper_binary = (@calls << :helper_binary) && '/bin/false'
  end

  def setup
    @spawns = 0
  end

  def test_extract_raises_before_anything_runs
    extractor = unattended

    without_spawning { assert_raises(Teems::SignInNeeded) { extractor.extract } }
    assert_empty extractor.calls
    assert_equal 0, @spawns
  end

  def test_extract_silently_never_spawns_the_helper
    extractor = unattended

    without_spawning { assert_raises(Teems::SignInNeeded) { extractor.extract_silently } }
    assert_empty extractor.calls
    assert_equal 0, @spawns
  end

  def test_headless_path_is_gated_on_its_own
    extractor = unattended

    without_spawning { assert_raises(Teems::SignInNeeded) { extractor.send(:try_headless_extract) } }
    assert_empty extractor.calls
    assert_equal 0, @spawns
  end

  def test_certauth_is_gated_too
    extractor = SpyExtractor.new(auth_mode: :certauth, unattended: true)

    without_spawning { assert_raises(Teems::SignInNeeded) { extractor.extract } }
    assert_empty extractor.calls
  end

  def test_safari_paths_are_gated_even_when_the_helper_is_skipped
    extractor = unattended
    extractor.define_singleton_method(:try_headless_extract) { (@calls << :headless) && nil }

    without_spawning { assert_raises(Teems::SignInNeeded) { extractor.extract } }
    assert_empty extractor.calls
    assert_equal 0, @spawns
  end

  def test_attended_extractor_still_runs_the_helper_then_safari
    extractor = SpyExtractor.new

    without_spawning { extractor.extract }
    assert_equal %i[helper_binary safari_oauth system], extractor.calls.first(3)
    assert_equal 1, @spawns
  end

  private

  def unattended = SpyExtractor.new(unattended: true)

  def without_spawning(&)
    counter = ->(*) { (@spawns += 1) && raise(IOError, 'spawned') }
    Teems::Support::Subprocess.stub(:capture3, counter, &)
  end
end
