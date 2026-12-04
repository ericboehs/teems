# frozen_string_literal: true

require_relative 'test_helper'

module SubprocessGuardTests
  # The guard in subprocess_guard.rb: no test can reach Microsoft or drive Safari by accident
  class SafetyNetTest < Minitest::Test
    def test_capture3_refuses_the_helper_swiftc_and_osascript
      ['/x/support/token_helper', 'swiftc', 'osascript', '/usr/bin/osascript'].each do |command|
        error = assert_raises(RuntimeError) { Teems::Support::Subprocess.capture3(command, '-e', 'x') }
        assert_includes error.message, 'test tried to spawn'
      end
    end

    def test_capture3_still_runs_other_commands
      out, _err, status = Teems::Support::Subprocess.capture3('echo', 'ok')
      assert_predicate status, :success?
      assert_equal "ok\n", out
    end
  end
end
