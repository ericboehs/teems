# frozen_string_literal: true

require 'test_helper'
require 'yaml'

# Tests .github/workflows/ci.yml: actions/checkout is pinned to a commit, not a movable tag,
# and jobs only get the permissions they need
class CiWorkflowTest < Minitest::Test
  PATH = File.expand_path('../.github/workflows/ci.yml', __dir__)

  def workflow = @workflow ||= YAML.safe_load_file(PATH, permitted_classes: [Symbol], aliases: true)

  def test_checkout_is_pinned_to_a_full_commit_sha_tagged_v7
    File.readlines(PATH).grep(%r{uses: actions/checkout@}).each do |line|
      assert_match(%r{uses: actions/checkout@[0-9a-f]{40} # v7\n\z}, line, line)
    end
  end

  def test_jobs_declare_read_only_permissions
    workflow.fetch('jobs').each_value do |job|
      assert_equal({ 'contents' => 'read' }, job['permissions'], job.inspect)
    end
  end
end
