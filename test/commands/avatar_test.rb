# frozen_string_literal: true

require 'test_helper'

# Tests for the avatar command
module AvatarCommandTests
  JPEG_BYTES = "\xFF\xD8\xFFjpgbytes".b.freeze
  JPEG = { body: JPEG_BYTES, content_type: 'image/jpeg' }.freeze

  # Shared helpers for running the avatar command against a temp cache dir
  module Helpers
    private

    def run_avatar(args = [], &block)
      with_temp_config { run_avatar_once(args, &block) }
    end

    # Runs the command within an already-open with_temp_config block, so the cache dir is
    # shared across multiple invocations (for testing cache hits and --refresh)
    def run_avatar_once(args)
      exit_code = nil
      result = capture_output do |output|
        runner = configured_runner(output: output)
        yield runner if block_given?
        exit_code = Teems::Commands::Avatar.new(args, runner: runner).execute
      end
      result.merge(exit_code: exit_code)
    end

    def search_result(id:, name: 'Jane Doe', email: 'jane@example.com')
      { 'value' => [{ 'id' => id, 'displayName' => name, 'mail' => email }] }
    end
  end

  # Tests for help, auth, and option validation
  class BasicTest < Minitest::Test
    include Helpers

    def test_shows_help_with_help_flag
      result = run_avatar(['--help'])

      assert_match(/teems avatar/, result[:stdout])
      assert_match(/USAGE:/, result[:stdout])
    end

    def test_requires_auth
      result = capture_output do |output|
        runner = unconfigured_runner(output: output)
        assert_equal 1, Teems::Commands::Avatar.new([], runner: runner).execute
      end
      assert_match(/Not authenticated/, result[:stderr])
    end

    def test_unknown_option_returns_error
      result = run_avatar(['--bogus'])

      assert_equal 1, result[:exit_code]
      assert_match(/Unknown option/, result[:stderr])
    end

    def test_invalid_size_returns_error
      result = run_avatar(['--size', '1000x1000'])

      assert_equal 1, result[:exit_code]
      assert_match(/Invalid --size/, result[:stderr])
    end
  end

  # Tests for resolving 'me', e-mail/UPN, UUID, and name targets
  class TargetResolutionTest < Minitest::Test
    include Helpers

    def test_defaults_to_me
      result = run_avatar([]) { |runner| runner.api_client.stub_binary('/v1.0/me/photos/48x48', JPEG) }

      assert_equal 0, result[:exit_code]
      assert_match(%r{avatars/avatar-me\.jpg\z}, result[:stdout].strip)
    end

    def test_resolves_email_target_directly
      result = run_avatar(['jane@example.com']) do |runner|
        runner.api_client.stub_binary('/v1.0/users/jane%40example.com/photos/48x48', JPEG)
      end

      assert_equal 0, result[:exit_code]
      assert_match(/avatar-jane_example\.com\.jpg\z/, result[:stdout].strip)
    end

    def test_resolves_uuid_target_directly
      uuid = '12345678-1234-1234-1234-123456789abc'
      result = run_avatar([uuid]) do |runner|
        runner.api_client.stub_binary("/v1.0/users/#{uuid}/photos/48x48", JPEG)
      end

      assert_equal 0, result[:exit_code]
      assert_match(/avatar-#{uuid}\.jpg\z/, result[:stdout].strip)
    end

    def test_resolves_name_via_search
      result = run_avatar(['jane']) do |runner|
        runner.api_client.stub('/v1.0/users', search_result(id: 'user-uuid-1'))
        runner.api_client.stub_binary('/v1.0/users/user-uuid-1/photos/48x48', JPEG)
      end

      assert_equal 0, result[:exit_code]
      assert_match(/avatar-user-uuid-1\.jpg\z/, result[:stdout].strip)
    end

    def test_no_user_found_exits_one
      result = run_avatar(['nobody']) do |runner|
        runner.api_client.stub('/v1.0/users', { 'value' => [] })
      end

      assert_equal 1, result[:exit_code]
      assert_match(/No user found/, result[:stderr])
    end

    def test_no_photo_exits_one
      result = run_avatar([])

      assert_equal 1, result[:exit_code]
      assert_match(/No photo available/, result[:stderr])
    end
  end

  # Tests for multiple targets, --data-uri, --json, and --refresh
  class OutputTest < Minitest::Test
    include Helpers

    def test_multiple_targets_print_tab_separated_lines
      result = run_avatar(%w[me jane@example.com]) do |runner|
        runner.api_client.stub_binary('/v1.0/me/photos/48x48', JPEG)
        runner.api_client.stub_binary('/v1.0/users/jane%40example.com/photos/48x48', JPEG)
      end

      lines = result[:stdout].lines.map(&:chomp)
      assert_equal 0, result[:exit_code]
      assert_equal 2, lines.length
      assert_match(/\Ame\t/, lines[0])
      assert_match(/\Ajane@example\.com\t/, lines[1])
    end

    def test_data_uri_option_prints_data_uri
      result = run_avatar(['--data-uri']) { |runner| runner.api_client.stub_binary('/v1.0/me/photos/48x48', JPEG) }

      assert_equal 0, result[:exit_code]
      assert_match(%r{\Adata:image/jpeg;base64,}, result[:stdout].strip)
    end

    def test_json_option_prints_single_object
      result = run_avatar(['--json']) { |runner| runner.api_client.stub_binary('/v1.0/me/photos/48x48', JPEG) }

      data = JSON.parse(result[:stdout])
      assert_equal 0, result[:exit_code]
      assert_equal 'me', data['user_id']
      assert_equal 'image/jpeg', data['mime']
      assert_equal JPEG_BYTES.bytesize, data['bytes']
      refute data['cached']
    end

    def test_json_option_with_multiple_targets_prints_array
      result = run_avatar(%w[me jane@example.com --json]) do |runner|
        runner.api_client.stub_binary('/v1.0/me/photos/48x48', JPEG)
        runner.api_client.stub_binary('/v1.0/users/jane%40example.com/photos/48x48', JPEG)
      end

      data = JSON.parse(result[:stdout])
      assert_equal 0, result[:exit_code]
      assert_equal 2, data.length
    end

    def test_json_option_includes_data_uri_when_requested
      result = run_avatar(%w[--json --data-uri]) do |runner|
        runner.api_client.stub_binary('/v1.0/me/photos/48x48', JPEG)
      end

      data = JSON.parse(result[:stdout])
      assert_match(%r{\Adata:image/jpeg;base64,}, data['data_uri'])
    end

    def test_second_fetch_is_cached
      result = with_temp_config do
        run_avatar_once([]) { |runner| runner.api_client.stub_binary('/v1.0/me/photos/48x48', JPEG) }
        run_avatar_once(['--json'])
      end

      assert_equal 0, result[:exit_code]
      assert JSON.parse(result[:stdout])['cached']
    end

    def test_refresh_bypasses_cache
      result = with_temp_config do
        run_avatar_once([]) { |runner| runner.api_client.stub_binary('/v1.0/me/photos/48x48', JPEG) }
        run_avatar_once(['--refresh', '--json']) do |runner|
          runner.api_client.stub_binary('/v1.0/me/photos/48x48', JPEG)
        end
      end

      assert_equal 0, result[:exit_code]
      refute JSON.parse(result[:stdout])['cached']
    end

    def test_non_default_size_gets_its_own_cache_file_and_the_default_is_untouched
      result = with_temp_config do
        run_avatar_once([]) { |runner| runner.api_client.stub_binary('/v1.0/me/photos/48x48', JPEG) }
        run_avatar_once(%w[--size 96x96]) { |runner| runner.api_client.stub_binary('/v1.0/me/photos/96x96', JPEG) }
      end

      assert_match(%r{avatars/avatar-me-96x96\.jpg\z}, result[:stdout].strip)
    end
  end
end
