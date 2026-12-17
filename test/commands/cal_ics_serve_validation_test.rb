# frozen_string_literal: true

require 'test_helper'
require_relative 'cal_ics_helpers'
require_relative 'cal_ics_serve_helpers'

# Tests `teems cal serve`'s option validation: --token, bad/out-of-range --port and --ttl,
# --allow, and the non-loopback --host guard. See cal_ics_serve_test.rb for the rest.
class CalIcsServeValidationTest < Minitest::Test
  include CalIcsTestHelpers
  include CalIcsServeTestHelpers

  def test_token_option_sets_an_explicit_token
    run_serve(%w[--token secret123])

    assert_equal 'secret123', @server.settings.token
    assert_includes @stderr, 'listening on http://127.0.0.1:8842/calendar-***.ics'
    refute_includes @stderr, 'secret123'
  end

  def test_token_with_no_value_generates_one
    run_serve(['--token'])
    token = @server.settings.token

    assert_match(/\A[0-9a-f]{32}\z/, token)
    assert_includes @stderr, "calendar-#{token}.ics"
  end

  def test_token_with_no_value_does_not_swallow_the_next_option
    run_serve(['--token', '--days', '5'])

    assert_match(/\A[0-9a-f]{32}\z/, @server.settings.token)
    assert_equal 5, @server.settings.days
  end

  def test_token_file_option_reads_the_token_from_a_file
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'token')
      File.write(path, "secret-from-file\n")
      run_serve(['--token-file', path])

      assert_equal 'secret-from-file', @server.settings.token
    end
  end

  def test_token_file_missing_is_an_option_error_not_a_silent_no_token
    run_serve(['--token-file', '/nonexistent/path/does-not-exist'])

    assert_equal 1, @code
    assert_nil @server
    assert_includes @stderr, '--token-file:'
  end

  def test_token_env_var_is_used_when_no_token_option_is_given
    with_teems_ics_token('from-env') { run_serve([]) }

    assert_equal 'from-env', @server.settings.token
  end

  def test_token_option_overrides_the_env_var_so_ps_is_not_the_only_way_to_tell
    with_teems_ics_token('from-env') { run_serve(%w[--token explicit]) }

    assert_equal 'explicit', @server.settings.token
  end

  def with_teems_ics_token(value)
    saved = ENV.fetch('TEEMS_ICS_TOKEN', nil)
    ENV['TEEMS_ICS_TOKEN'] = value
    yield
  ensure
    saved ? ENV['TEEMS_ICS_TOKEN'] = saved : ENV.delete('TEEMS_ICS_TOKEN')
  end

  def test_bad_allow_entry_fails_closed
    run_serve(%w[--allow 192.0.2.300])

    assert_equal 1, @code
    assert_nil @server
    assert_includes @stderr, '--allow: "192.0.2.300" is not an IP address or CIDR network'
  end

  def test_bad_port_value_is_rejected
    run_serve(%w[--port abc])

    assert_equal 1, @code
    assert_nil @server
    assert_includes @stderr, '--port must be an integer in 1..65535, got "abc"'
  end

  def test_out_of_range_port_is_rejected
    run_serve(%w[--port 0])

    assert_equal 1, @code
    assert_nil @server
    assert_includes @stderr, '--port must be an integer in 1..65535, got "0"'
  end

  def test_bad_ttl_value_is_rejected
    run_serve(%w[--ttl abc])

    assert_equal 1, @code
    assert_nil @server
    assert_includes @stderr, '--ttl must be an integer in 0..86400, got "abc"'
  end

  def test_non_loopback_host_without_allow_is_refused
    run_serve(%w[--host 0.0.0.0])

    assert_equal 1, @code
    assert_nil @server
    assert_includes @stderr, '--host 0.0.0.0 needs --allow (or --allow any to accept the world)'
  end

  def test_non_loopback_host_with_allow_any_is_accepted
    run_serve(%w[--host 0.0.0.0 --allow any])

    assert_equal 0, @code
    assert_predicate @server.allow_list, :open?
  end

  def test_non_loopback_host_with_specific_allow_is_accepted
    run_serve(%w[--host 0.0.0.0 --allow 192.0.2.195])

    assert_equal 0, @code
    assert @server.served
  end
end
