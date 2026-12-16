# frozen_string_literal: true

require 'test_helper'
require 'socket'

# Tests IcsFeedRequest reading a request off a socket and parsing its query
class IcsFeedRequestTest < Minitest::Test
  def read_request(raw)
    client, server = UNIXSocket.pair
    client.write(raw)
    client.close_write
    Teems::Services::IcsFeedRequest.read(server)
  ensure
    client&.close
    server&.close
  end

  def request(target) = Teems::Services::IcsFeedRequest.new('GET', target)

  def test_reads_verb_and_target_and_skips_headers
    req = read_request("GET /calendar.ics?days=3 HTTP/1.1\r\nHost: x\r\nAccept: */*\r\n\r\n")

    assert_equal 'GET', req.verb
    assert_equal '/calendar.ics?days=3', req.target
    assert_equal '/calendar.ics', req.path
    refute_predicate req, :head?
  end

  def test_head
    assert_predicate read_request("HEAD /health HTTP/1.1\r\n\r\n"), :head?
  end

  def test_nothing_sent
    assert_nil read_request('')
  end

  def test_request_line_without_target
    assert_nil read_request("GARBAGE\r\n\r\n")
  end

  def test_silent_client_times_out
    silent = Object.new
    def silent.wait_readable(_timeout) = nil

    assert_nil Teems::Services::IcsFeedRequest.read(silent)
  end

  def test_number_parses_whole_numbers
    assert_equal 3, request('/calendar.ics?days=3').number('days', 60)
    assert_equal 0, request('/calendar.ics?days_back=0').number('days_back', 7)
  end

  def test_number_falls_back_to_default
    assert_equal 60, request('/calendar.ics').number('days', 60)
    assert_equal 60, request('/calendar.ics?days=-2').number('days', 60)
    assert_equal 60, request('/calendar.ics?days=soon').number('days', 60)
    assert_equal 60, request('/calendar.ics?days=3.5').number('days', 60)
  end

  def test_unparseable_target
    req = request('/cal endar.ics?days=3')

    assert_equal '', req.path
    assert_equal 60, req.number('days', 60)
  end

  def test_unparseable_query
    assert_equal 60, request('/calendar.ics?days=%zz').number('days', 60)
  end
end
