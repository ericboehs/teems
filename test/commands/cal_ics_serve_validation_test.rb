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
    assert_includes @stderr, 'listening on http://127.0.0.1:8842/calendar-secret123.ics'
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
