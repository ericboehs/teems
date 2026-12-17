# frozen_string_literal: true

require 'test_helper'

load File.expand_path('../bin/release', __dir__) unless defined?(TeemsRelease)

# Tests the shell's dry run and how commands are shown
class ReleaseShellTest < Minitest::Test
  def setup
    @out = StringIO.new
    @shell = TeemsRelease::Shell.new(dry_run: true, out: @out)
  end

  def test_dry_run_prints_and_does_not_run
    @shell.run('false')

    assert_equal "$ false\n", @out.string
  end

  def test_secret_arguments_are_redacted
    @shell.run('gem', 'push', 'teems-1.0.0.gem', '--otp', '123456', secret: '123456')

    assert_equal "$ gem push teems-1.0.0.gem --otp [redacted]\n", @out.string
  end

  def test_arguments_with_spaces_and_quotes_are_quoted_for_a_shell
    @shell.run('git', 'tag', '-m', "v1.0.0 - it's here")

    assert_equal "$ git tag -m 'v1.0.0 - it'\\''s here'\n", @out.string
  end

  def test_dry_run_write_changes_nothing
    @shell.write('lib/teems/version.rb', 'clobbered')

    assert_equal "write lib/teems/version.rb\n", @out.string
    refute_equal 'clobbered', File.read(File.join(TeemsRelease::ROOT, 'lib/teems/version.rb'))
  end

  def test_failed_command_raises
    shell = TeemsRelease::Shell.new(dry_run: false, out: @out)

    assert_raises(TeemsRelease::Error) { shell.run('false') }
  end

  def test_capture_returns_stdout_or_nil
    assert_equal 'hi', @shell.capture('echo', 'hi')
    assert_nil @shell.capture('false')
  end
end
