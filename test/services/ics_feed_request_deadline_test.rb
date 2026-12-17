# frozen_string_literal: true

require 'test_helper'
require 'socket'
require 'timeout'

# Tests IcsFeedRequest's overall read deadline over real sockets with slow or incomplete
# input, not a fake that hands back whole lines: see ics_feed_request_test.rb for parsing.
class IcsFeedRequestDeadlineTest < Minitest::Test
  def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # A real client that floods complete header lines (real newlines, never the blank line
  # that ends headers) cannot hold this open for MAX_HEADER_LINES * timeout: the budget is
  # for the whole request, so the deadline ends the read long before the 100-line cap would
  def flood_header_lines(client)
    Thread.new do
      client.write("GET /x HTTP/1.1\r\n")
      loop { client.write("X-Pad: pad\r\n") }
    rescue IOError, Errno::EPIPE
      nil
    end
  end

  def test_overall_deadline_is_not_reset_per_header_line
    client, server = UNIXSocket.pair
    writer = flood_header_lines(client)
    started = monotonic

    Teems::Services::IcsFeedRequest.read(server, timeout: 0.3)

    assert_operator monotonic - started, :<, 2
  ensure
    server&.close
    client&.close
    writer&.join(1)
  end

  # A client that sends bytes with no newline, ever, and never closes: plain `gets` only
  # waits for the first byte, then blocks solid until a newline, EOF or the 8 KB cap, so the
  # old implementation hung here past any deadline. Timeout.timeout turns that hang into a
  # fast, deterministic failure instead of wedging the whole test run.
  def test_deadline_is_not_bypassed_by_a_client_with_no_newline
    client, server = UNIXSocket.pair
    client.write('GET /x')
    request = nil

    Timeout.timeout(2) { request = Teems::Services::IcsFeedRequest.read(server, timeout: 0.3) }

    assert_nil request
  ensure
    server&.close
    client&.close
  end

  # The line cap still holds for a client that never sends a newline at all, not just for one
  # that eventually does: it must not wait out the whole deadline just to get there
  def test_line_cap_holds_even_without_a_newline
    long_target = "/#{'a' * 9000}"
    client, server = UNIXSocket.pair
    writer = Thread.new { client.write("GET #{long_target}") and client.close_write }

    request = Teems::Services::IcsFeedRequest.read(server)
    writer.join

    assert_operator request.target.bytesize, :<=, Teems::Services::IcsFeedRequest::MAX_LINE_BYTES
    refute_equal long_target, request.target
  ensure
    server&.close
    client&.close
  end
end
