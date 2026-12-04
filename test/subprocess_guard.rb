# frozen_string_literal: true

# Safety net: no test may run the token helper, compile it, or run AppleScript for real (any of
# them can reach Microsoft or drive Safari). Tests that need them stub Subprocess.capture3,
# which temporarily replaces this guard.
module Teems
  module Support
    # Raises instead of spawning the helper, swiftc or osascript
    module Subprocess
      FORBIDDEN_IN_TESTS = %r{(\A|/)(token_helper|swiftc|osascript)\z}

      class << self
        alias unguarded_capture3 capture3

        def capture3(*command)
          raise "test tried to spawn #{command.first}" if command.first.to_s.match?(FORBIDDEN_IN_TESTS)

          unguarded_capture3(*command)
        end
      end
    end
  end
end
