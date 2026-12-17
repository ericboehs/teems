# frozen_string_literal: true

require 'test_helper'
require_relative 'cal_ics_helpers'
require_relative 'cal_ics_serve_helpers'

# Tests `teems cal serve --token-file`: an empty file is an option error, only the first line
# is used, and a token read from a file is never printed in the announced URL.
class CalIcsServeTokenFileTest < Minitest::Test
  include CalIcsTestHelpers
  include CalIcsServeTestHelpers

  def test_token_file_empty_is_an_option_error
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'token')
      File.write(path, "\n")
      run_serve(['--token-file', path])

      assert_equal 1, @code
      assert_includes @stderr, '--token-file:'
    end
  end

  def test_token_file_uses_only_the_first_line_and_is_not_announced
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'token')
      File.write(path, "first-line\nsecond-line\n")
      run_serve(['--token-file', path])

      assert_equal 'first-line', @server.settings.token
      refute_includes @stderr, 'first-line'
    end
  end
end
