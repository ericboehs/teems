# frozen_string_literal: true

require 'test_helper'
require_relative 'release_helpers'

# Tests bin/release's steps against a fake repo and a recording shell: a new release, a
# resumed one, a finished one, and each preflight refusal
class ReleaseStepsTest < Minitest::Test
  include ReleaseTestDoubles

  def setup
    @shell = RecordingShell.new
    @repo = FakeRepo.new(@shell)
  end

  def release(version = '0.10.0', headline = 'Big things', skip_checks: false)
    TeemsRelease::Release.new(version, headline, shell: @shell, repo: @repo, skip_checks: skip_checks).call
  end

  def ran?(*prefix) = @shell.commands.any? { |cmd| cmd.first(prefix.size) == prefix }

  def test_new_release_runs_every_step_in_order
    release
    firsts = @shell.commands.map { |cmd| cmd.first(3).join(' ') }

    assert_equal ['bundle exec rake', 'bundle exec rubocop', 'bundle exec reek', 'git add lib/teems/version.rb',
                  'git commit --quiet', 'git tag -s', 'git push --quiet', 'git push --quiet',
                  'gh release create', 'git worktree add', 'gem build teems.gemspec', 'gem push teems-0.10.0.gem',
                  'git worktree remove'], firsts
  end

  def test_new_release_bumps_files_and_tags_with_the_headline
    release

    assert_equal "  VERSION = '0.10.0'\n", @shell.writes['lib/teems/version.rb']
    assert_equal "    teems (0.10.0)\n", @shell.writes['Gemfile.lock']
    assert_match(/## \[Unreleased\]\n\n## \[0\.10\.0\] - \d{4}-\d\d-\d\d\n\n- New\.\n/, @shell.writes['CHANGELOG.md'])
    assert ran?('git', 'tag', '-s', 'v0.10.0', '-m', 'v0.10.0 - Big things')
    assert ran?('git', 'commit', '--quiet', '-m', 'Bump version to 0.10.0')
  end

  def test_github_release_title_and_notes
    release

    assert ran?('gh', 'release', 'create', 'v0.10.0', '--verify-tag', '--title', 'v0.10.0 - Big things')
    assert_equal "- New.\n", @shell.notes
  end

  def test_gem_push_uses_the_one_time_code
    release

    assert ran?('gem', 'push', 'teems-0.10.0.gem', '--otp', '[otp]')
  end

  def test_without_a_code_gem_push_asks_for_it
    @shell = RecordingShell.new(otp: nil)
    @repo = FakeRepo.new(@shell)
    release

    assert ran?('gem', 'push', 'teems-0.10.0.gem')
    refute ran?('gem', 'push', 'teems-0.10.0.gem', '--otp')
    assert(@shell.lines.any? { |line| line.include?('gem push will ask') })
  end

  def test_skip_checks
    release(skip_checks: true)

    refute ran?('bundle')
  end

  def test_resume_skips_what_is_done
    @repo.tag_commit_value = 'abc'
    @repo.tag_subject_value = 'v0.10.0 - Big things'
    @repo.tag_pushed = true
    @repo.release = true
    release('0.10.0', nil)

    expected = [['git', 'worktree', 'add'], %w[gem build teems.gemspec], ['gem', 'push', 'teems-0.10.0.gem'],
                %w[git worktree remove]]

    assert_equal(expected, @shell.commands.map { |cmd| cmd.first(3) })
    assert_includes @shell.lines, 'Resuming v0.10.0 (Big things)'
    assert_empty @shell.writes
  end

  def test_finished_release_changes_nothing
    @repo.tag_commit_value = 'abc'
    @repo.tag_subject_value = 'v0.10.0 - Big things'
    @repo.tag_pushed = @repo.release = @repo.published = true
    release('0.10.0', nil)

    assert_empty @shell.commands
    assert_includes @shell.lines, 'teems 0.10.0 is already on RubyGems'
  end

  def assert_refused(message, version = '0.10.0', headline = 'Big things')
    error = assert_raises(TeemsRelease::Error) { release(version, headline) }

    assert_includes error.message, message
    assert_empty @shell.commands
    assert_empty @shell.writes
  end

  def test_refuses_another_branch
    @repo.branch = 'feat/x'

    assert_refused('Release from main, not feat/x')
  end

  def test_refuses_a_dirty_tree
    @repo.clean = false

    assert_refused('Commit or stash')
  end

  def test_refuses_when_out_of_sync_with_origin
    @repo.origin_main = 'def'

    assert_refused('not in sync with origin/main')
  end

  def test_refuses_an_older_version
    assert_refused('0.8.5 is not newer than the current 0.9.0', '0.8.5')
  end

  def test_refuses_a_new_release_without_a_headline
    assert_refused('A headline is required', '0.10.0', ' ')
  end

  def test_refuses_an_empty_unreleased_section_before_writing
    @repo.define_singleton_method(:read) do |path|
      path == 'CHANGELOG.md' ? "## [Unreleased]\n\n## [0.9.0] - 2026-12-17\n" : FakeRepo::FILES.fetch(path)
    end

    assert_refused('Nothing under "## [Unreleased]"')
  end

  def test_refuses_to_resume_a_tag_that_is_not_head
    @repo.tag_commit_value = 'old'

    assert_refused('v0.10.0 exists but is not HEAD')
  end
end
