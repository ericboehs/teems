# frozen_string_literal: true

require 'test_helper'
require_relative 'release_helpers'

# Tests bin/release's three ways a rerun carries on: the tag already exists, the bump commit
# exists but the tag doesn't (a failed "git tag -s"), and everything is already published.
# Also covers a failed "git commit" restoring the bumped files.
class ReleaseResumeTest < Minitest::Test
  include ReleaseTestDoubles

  def setup
    @shell = RecordingShell.new
    @repo = FakeRepo.new(@shell)
  end

  def release(version = '0.10.0', headline = 'Big things', skip_checks: false)
    TeemsRelease::Release.new(version, headline, shell: @shell, repo: @repo, skip_checks: skip_checks).call
  end

  def ran?(*prefix) = @shell.commands.any? { |cmd| cmd.first(prefix.size) == prefix }

  def bumped_changelog = "## [Unreleased]\n\n## [0.10.0] - 2026-12-18\n\n- New.\n"

  def stub_bumped_head
    @repo.current_version = '0.10.0'
    @repo.head_subject = 'Bump version to 0.10.0'
    changelog = bumped_changelog
    @repo.define_singleton_method(:read) do |path|
      path == 'CHANGELOG.md' ? changelog : FakeRepo::FILES.fetch(path)
    end
  end

  def test_resumes_a_committed_bump_whose_tag_was_never_created
    stub_bumped_head
    release('0.10.0', 'Big things')
    firsts = @shell.commands.map { |cmd| cmd.first(3).join(' ') }

    assert_equal ['git tag -s', 'git push --quiet', 'git push --quiet', 'git worktree add',
                  'gem build teems.gemspec', 'gem push teems-0.10.0.gem', 'git worktree remove',
                  'gh release create'], firsts
    assert ran?('git', 'tag', '-s', 'v0.10.0', '-m', 'v0.10.0 - Big things')
    assert_empty @shell.writes
  end

  def test_refuses_a_committed_bump_that_is_not_directly_on_origin_main
    stub_bumped_head
    @repo.head_parent = 'unpushed'
    error = assert_raises(TeemsRelease::Error) { release('0.10.0', 'Big things') }

    assert_includes error.message, 'not directly on origin/main'
    refute ran?('git', 'tag')
  end

  def test_restores_bumped_files_when_git_add_fails
    @shell = RecordingShell.new(fail_on: %w[git add])
    @repo = FakeRepo.new(@shell)

    assert_raises(TeemsRelease::Error) { release }

    assert_restored_originals
  end

  def test_resuming_a_committed_bump_still_requires_a_headline
    @repo.current_version = '0.10.0'
    @repo.head_subject = 'Bump version to 0.10.0'
    error = assert_raises(TeemsRelease::Error) { release('0.10.0', ' ') }

    assert_includes error.message, 'A headline is required'
  end

  def test_restores_bumped_files_when_the_commit_fails
    @shell = RecordingShell.new(fail_on: %w[git commit])
    @repo = FakeRepo.new(@shell)

    assert_raises(TeemsRelease::Error) { release }

    assert_restored_originals
    assert ran?('git', 'reset', '--quiet')
    refute ran?('git', 'tag')
  end

  def assert_restored_originals
    assert_equal "  VERSION = '0.9.0'\n", @shell.writes['lib/teems/version.rb']
    assert_equal "    teems (0.9.0)\n", @shell.writes['Gemfile.lock']
    assert_equal FakeRepo::FILES['CHANGELOG.md'], @shell.writes['CHANGELOG.md']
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

  def test_refuses_to_resume_a_tag_that_is_not_head
    @repo.tag_commit_value = 'old'
    error = assert_raises(TeemsRelease::Error) { release }

    assert_includes error.message, 'v0.10.0 exists but is not HEAD'
  end
end
