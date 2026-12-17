# frozen_string_literal: true

require 'test_helper'

load File.expand_path('../bin/release', __dir__) unless defined?(TeemsRelease)

# Tests bin/release's CHANGELOG cut and release notes
class ReleaseChangelogTest < Minitest::Test
  CHANGELOG = <<~MD
    # Changelog

    ## [Unreleased]

    ### Added
    - A thing.

    ## [0.9.0] - 2026-12-17

    ### Added
    - The last thing.
  MD

  def changelog = TeemsRelease::Changelog

  def test_cut_dates_the_unreleased_entries
    cut = changelog.cut(CHANGELOG, '0.10.0', '2027-01-05')

    assert_includes cut, "## [Unreleased]\n\n## [0.10.0] - 2027-01-05\n\n### Added\n- A thing.\n\n## [0.9.0]"
  end

  def test_cut_refuses_an_empty_unreleased_section
    empty = CHANGELOG.sub("### Added\n- A thing.\n\n", '')
    error = assert_raises(TeemsRelease::Error) { changelog.cut(empty, '0.10.0', '2027-01-05') }

    assert_includes error.message, 'Nothing under "## [Unreleased]"'
  end

  def test_cut_needs_an_unreleased_heading
    assert_raises(TeemsRelease::Error) { changelog.cut("# Changelog\n", '0.10.0', '2027-01-05') }
  end

  def test_cut_works_when_unreleased_is_the_last_section
    cut = changelog.cut("# Changelog\n\n## [Unreleased]\n- First.\n", '0.1.0', '2027-01-05')

    assert_equal "# Changelog\n\n## [Unreleased]\n\n## [0.1.0] - 2027-01-05\n\n- First.\n\n", cut
  end

  def test_notes_are_one_sections_entries
    assert_equal "### Added\n- The last thing.", changelog.notes(CHANGELOG, '0.9.0')
  end

  def test_notes_for_a_missing_version
    assert_raises(TeemsRelease::Error) { changelog.notes(CHANGELOG, '0.7.0') }
  end
end
