# frozen_string_literal: true

require 'test_helper'
require_relative 'ics_feed_server_helpers'

# Tests IcsFeedServer's connection handling: TLS hellos, hang-ups, the URL, and stopping
class IcsFeedServerConnectionTest < Minitest::Test
  include IcsFeedServerTestHelpers

  # Closing with the handshake unread may surface as a reset instead of an EOF; either way
  # nothing comes back
  def reply_to(raw)
    socket = TCPSocket.new('127.0.0.1', @server.port)
    socket.write(raw)
    socket.read
  rescue Errno::ECONNRESET
    ''
  ensure
    socket&.close
  end

  def test_tls_hello_is_closed_without_a_reply
    start

    assert_equal '', reply_to("\x16\x03\x01\x02\x00".b)
    assert_empty @log
  end

  def test_garbage_request_is_closed_without_a_reply
    start

    assert_equal '', reply_to("GARBAGE\r\n\r\n")
    assert_empty @log
  end

  def test_client_hanging_up_does_not_stop_the_server
    start
    socket = TCPSocket.new('127.0.0.1', @server.port)
    socket.write("GET /calendar.ics HTTP/1.1\r\n\r\n")
    socket.close

    assert_equal '200', get('/health').code
  end

  def test_url_reports_the_bound_port
    start

    assert_equal "http://127.0.0.1:#{@server.port}/calendar.ics", @server.url
  end

  def test_stop_before_start_is_harmless
    server = Teems::Services::IcsFeedServer.new(settings, feed: ->(*) { '' }, allow_list: RefuseAll.new)

    assert_nil server.stop
  end

  def test_stop_twice_is_harmless
    start
    @server.stop

    assert_nil @server.stop
  end

  # A client whose connection drops while the response is written
  class DroppedSocket
    attr_reader :closed

    def wait_readable(_timeout) = self
    def recv(_length, _flags) = 'G'

    def read_nonblock(_length, *_args)
      return "GET /health HTTP/1.1\r\n\r\n" unless @sent

      raise EOFError
    ensure
      @sent = true
    end

    def remote_address = Addrinfo.tcp('127.0.0.1', 50_000)
    def write(_data) = raise(Errno::EPIPE)

    def close
      @closed = true
      nil
    end
  end

  def test_client_dropping_mid_response_is_ignored
    start
    socket = DroppedSocket.new
    @server.send(:handle, socket)

    assert socket.closed
    assert_empty @log
  end

  def test_serve_returns_once_stopped
    start
    @server.stop

    assert @thread.join(2), 'serve should return after stop'
  end

  # The cap itself: a client that holds its slot open cannot grow this server's thread
  # count without bound (the acceptance half of this is exercised live in
  # ics_feed_server_security_test.rb-adjacent flows; this is the capacity logic in isolation)
  def test_connection_slots_caps_concurrent_reservations
    slots = Teems::Services::IcsFeedServer::ConnectionSlots.new(2)

    assert slots.reserve
    assert slots.reserve
    refute slots.reserve

    slots.release

    assert slots.reserve
  end
end
