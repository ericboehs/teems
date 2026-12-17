# frozen_string_literal: true

require 'test_helper'
require_relative 'ics_feed_server_helpers'

# Tests IcsFeedServer's Host header check (DNS rebinding), --token path, the real
# IcsFeedAllowList exercised through the server, and logged-target sanitizing. See
# ics_feed_server_test.rb for routes, window overrides and errors.
class IcsFeedServerSecurityTest < Minitest::Test
  include IcsFeedServerTestHelpers

  def test_real_allow_list_refuses_a_stubbed_non_allowed_remote_address
    start(allow_list: Teems::Services::IcsFeedAllowList.parse('198.51.100.0/24'))
    stub_remote_address('203.0.113.9')
    response = get('/calendar.ics')

    assert_equal '403', response.code
    assert_includes @log.first, '203.0.113.9 refused: not in --allow'
    assert_empty @calls
  end

  def test_real_allow_list_allows_a_stubbed_listed_remote_address
    start(allow_list: Teems::Services::IcsFeedAllowList.parse('198.51.100.0/24'))
    stub_remote_address('198.51.100.9')
    response = get('/calendar.ics')

    assert_equal '200', response.code
  end

  def test_matching_host_header_is_served
    start
    response = raw_request('GET /calendar.ics HTTP/1.1', 'Host' => "127.0.0.1:#{@server.port}")

    assert_includes response, '200 OK'
  end

  def test_rebound_host_header_is_refused
    start
    response = raw_request('GET /calendar.ics HTTP/1.1', 'Host' => 'evil.example:1234')

    assert_includes response, '403 Forbidden'
    assert_empty @calls
  end

  def test_missing_host_header_is_refused
    start
    response = raw_request('GET /calendar.ics HTTP/1.1')

    assert_includes response, '403 Forbidden'
  end

  def test_localhost_host_header_is_served
    start
    response = raw_request('GET /health HTTP/1.1', 'Host' => "localhost:#{@server.port}")

    assert_includes response, '200 OK'
  end

  def test_bracketed_ipv6_loopback_host_header_is_served
    start
    response = raw_request('GET /health HTTP/1.1', 'Host' => "[::1]:#{@server.port}")

    assert_includes response, '200 OK'
  end

  def test_health_does_not_require_a_matching_host_to_be_refused_differently
    start
    response = raw_request('GET /health HTTP/1.1', 'Host' => 'evil.example:1')

    assert_includes response, '403 Forbidden'
  end

  # 0.0.0.0/:: has no Host header value of its own to compare against; without the wildcard
  # check, --allow would be the only gate, so a web page could still rebind a hostname to
  # 127.0.0.1 and read the feed over this server's loopback interface
  def test_wildcard_host_refuses_a_dns_name_host_header
    start(host: '0.0.0.0')
    response = raw_request('GET /calendar.ics HTTP/1.1', 'Host' => 'evil.example:1234')

    assert_includes response, '403 Forbidden'
    assert_empty @calls
  end

  def test_wildcard_host_accepts_an_ip_literal_host_header
    start(host: '0.0.0.0')
    response = raw_request('GET /calendar.ics HTTP/1.1', 'Host' => "127.0.0.1:#{@server.port}")

    assert_includes response, '200 OK'
  end

  def test_wildcard_host_accepts_localhost_host_header
    start(host: '0.0.0.0')
    response = raw_request('GET /health HTTP/1.1', 'Host' => "localhost:#{@server.port}")

    assert_includes response, '200 OK'
  end

  def test_token_restricts_the_feed_path
    start(token: 'secret123')

    assert_equal '403', get('/calendar.ics').code
    assert_equal '200', get('/calendar-secret123.ics').code
    assert_equal '200', get('/health').code
  end

  def test_wrong_token_is_refused
    start(token: 'secret123')

    assert_equal '403', get('/calendar-wrong.ics').code
  end

  def test_the_token_is_redacted_from_the_logged_target
    start(token: 'secret123')
    get('/calendar-secret123.ics?days=3')

    refute_includes @log.last, 'secret123'
    assert_includes @log.last, '/calendar-***.ics?days=3'
  end

  def test_the_token_is_redacted_from_an_absolute_form_target
    start(token: 'secret123')
    raw_request("GET http://127.0.0.1:#{@server.port}/calendar-secret123.ics HTTP/1.1",
                'Host' => "127.0.0.1:#{@server.port}")

    refute_includes @log.last, 'secret123'
  end

  def test_control_characters_are_stripped_from_the_logged_target
    start
    target = "/calendar.ics?x=1\e[31minjected"
    response = raw_request("GET #{target} HTTP/1.1", 'Host' => "127.0.0.1:#{@server.port}")

    assert_includes response, '200 OK'
    refute_match(/\e/, @log.last)
    assert_includes @log.last, 'injected'
  end
end
