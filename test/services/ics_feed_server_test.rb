# frozen_string_literal: true

require 'test_helper'
require_relative 'ics_feed_server_helpers'

# Tests IcsFeedServer routes, window overrides, errors, and the allow list. See
# ics_feed_server_security_test.rb for the Host header, --token and real-allow-list tests.
class IcsFeedServerTest < Minitest::Test
  include IcsFeedServerTestHelpers

  def test_health
    start
    response = get('/health')

    assert_equal '200', response.code
    assert_equal "ok\n", response.body
    assert_equal 'text/plain; charset=utf-8', response['Content-Type']
  end

  def test_feed_uses_default_window
    start
    response = get('/calendar.ics')

    assert_equal '200', response.code
    assert_equal 'BEGIN:VCALENDAR 60/7', response.body
    assert_equal 'text/calendar; charset=utf-8', response['Content-Type']
    assert_equal [[60, 7]], @calls
  end

  def test_query_overrides_window
    start
    get('/calendar.ics?days=3&days_back=0')

    assert_equal [[3, 0]], @calls
  end

  def test_window_is_clamped_so_a_client_cannot_force_a_huge_fetch
    start
    get('/calendar.ics?days=99999&days_back=99999')

    assert_equal [[366, 366]], @calls
  end

  def test_requests_are_logged
    start
    get('/health')

    assert_match(%r{\A\d{4}-\d\d-\d\d \d\d:\d\d:\d\d 127\.0\.0\.1 "GET /health" 200\z}, @log.last)
  end

  def test_head_sends_headers_only
    start
    response = http.head('/calendar.ics')

    assert_equal '200', response.code
    assert_nil response.body
    assert_equal 'BEGIN:VCALENDAR 60/7'.bytesize.to_s, response['Content-Length']
  end

  def test_other_verbs_are_refused
    start
    response = http.post('/calendar.ics', '')

    assert_equal '405', response.code
    assert_empty @calls
  end

  def test_feed_failure_is_a_generic_error_response_with_detail_logged
    start(feed: ->(_days, _back) { raise Teems::ApiError, 'HTTP 401: token expired' })
    response = get('/calendar.ics')

    assert_equal '500', response.code
    assert_equal "Error generating calendar\n", response.body
    assert_includes @log.first, 'feed error: Teems::ApiError: HTTP 401: token expired'
  end

  def test_feed_error_detail_is_one_clean_log_line
    start(feed: ->(_days, _back) { raise Timeout::Error, "execution expired\n  \e[31mretry\e[0m later" })
    get('/calendar.ics')

    assert_includes @log.first, 'feed error: Timeout::Error: execution expired [31mretry[0m later'
    refute_match(/[\n\e]/, @log.first)
  end

  def test_refused_client_gets_403_logged_once
    start(allow_list: RefuseAll.new)
    2.times { assert_equal '403', get('/calendar.ics').code }

    assert_equal 1, @log.size
    assert_includes @log.first, '127.0.0.1 refused: not in --allow'
    assert_empty @calls
  end

  # A refused client that never sends anything would hold its slot for a full request's read
  # deadline (or, before the read itself was bounded, forever) if the server read its request
  # before responding; responding first and bounding the drain frees the slot quickly instead
  def test_refused_client_connection_is_freed_quickly_even_if_it_never_sends_anything
    start(allow_list: RefuseAll.new)
    socket = TCPSocket.new('127.0.0.1', @server.port)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    response = socket.read
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    assert_includes response, '403 Forbidden'
    assert_operator elapsed, :<, 3
  ensure
    socket&.close
  end
end
