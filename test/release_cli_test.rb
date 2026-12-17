# frozen_string_literal: true

require 'test_helper'

load File.expand_path('../bin/release', __dir__) unless defined?(TeemsRelease)

# Tests the command line parsing and exit codes
class ReleaseCLITest < Minitest::Test
  def run_cli(*argv)
    out = StringIO.new
    err = StringIO.new
    code = TeemsRelease::CLI.run(argv, out: out, err: err)
    [code, out.string, err.string]
  end

  def test_help
    code, out, = run_cli('--help')

    assert_equal 0, code
    assert_includes out, 'Usage: bin/release VERSION'
  end

  def test_rejects_bad_arguments
    [[], ['0.9'], ['v0.9.1'], ['0.9.1', 'a', 'b'], ['0.9.1', '--force']].each do |argv|
      code, _, err = run_cli(*argv)

      assert_equal 1, code, argv.inspect
      assert_includes err, 'Usage:'
    end
  end

  def test_errors_are_reported_without_a_backtrace
    release = Object.new
    def release.call = raise(TeemsRelease::Error, 'Commit or stash your changes first')
    TeemsRelease::Release.stub(:new, ->(*, **) { release }) do
      code, _, err = run_cli('0.9.1', 'Headline', '--dry-run')

      assert_equal 1, code
      assert_equal "release: Commit or stash your changes first\n", err
    end
  end
end
