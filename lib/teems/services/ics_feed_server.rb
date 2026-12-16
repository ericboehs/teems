# frozen_string_literal: true

require 'socket'

module Teems
  module Services
    # The HTTP side of `teems cal serve`: a small threaded server, stdlib only, that answers
    #   GET /health             ok
    #   GET /<anything else>    the feed, as text/calendar (?days=N&days_back=M to override
    #                           the window)
    # Clients outside the allow list get a 403, logged once per address. Each connection
    # carries one request and is closed after it.
    class IcsFeedServer
      # Where to listen, the default window, and a callable that takes one log line
      Settings = Data.define(:host, :port, :days, :days_back, :log)

      TEXT = 'text/plain; charset=utf-8'
      ICS = 'text/calendar; charset=utf-8'
      REASONS = { 200 => 'OK', 403 => 'Forbidden', 405 => 'Method Not Allowed',
                  500 => 'Internal Server Error' }.freeze
      # The first byte of a TLS ClientHello: something tried https:// on this plain HTTP port
      TLS_HANDSHAKE = "\x16".b
      # A client that hangs up mid-response leaves nothing to fix or report
      HANGUPS = [IOError, Errno::EPIPE, Errno::ECONNRESET, Errno::ECONNABORTED, Errno::ENOTCONN].freeze

      # feed: called with (days, days_back), returns the ICS body or raises
      def initialize(settings, feed:, allow_list:)
        @settings = settings
        @feed = feed
        @allow_list = allow_list
        @listener = nil
      end

      def start
        @listener = TCPServer.new(@settings.host, @settings.port)
        self
      end

      def port = @listener.addr[1]

      def url = "http://#{@settings.host}:#{port}/calendar.ics"

      # Accepts connections until #stop closes the listener
      def serve
        loop { Thread.new(@listener.accept) { |client| handle(client) } }
      rescue IOError, Errno::EBADF
        nil
      end

      # Closing an already closed listener is a no-op
      def stop = @listener&.close

      private

      def handle(socket)
        return if tls_hello?(socket)

        request = IcsFeedRequest.read(socket)
        respond(socket, request) if request
      rescue *HANGUPS
        nil
      ensure
        socket.close
      end

      def tls_hello?(socket)
        socket.wait_readable(IcsFeedRequest::READ_TIMEOUT) && socket.recv(1, Socket::MSG_PEEK) == TLS_HANDSHAKE
      end

      def respond(socket, request)
        address = socket.remote_address.ip_address
        response = answer(address, request)
        write(socket, request, response)
        status = response.first
        log("#{address} \"#{request.verb} #{request.target}\" #{status}") unless status == 403
      end

      def answer(address, request)
        return refuse(address) unless @allow_list.allowed?(address)
        return [405, TEXT, "Method Not Allowed\n"] unless %w[GET HEAD].include?(request.verb)
        return [200, TEXT, "ok\n"] if request.path == '/health'

        feed_response(request)
      end

      def refuse(address)
        if @allow_list.first_refusal?(address)
          log("#{address} refused: not in --allow (403; later requests from it are not logged)")
        end
        [403, TEXT, "Forbidden\n"]
      end

      def feed_response(request)
        days = request.number('days', @settings.days)
        days_back = request.number('days_back', @settings.days_back)
        [200, ICS, @feed.call(days, days_back)]
      rescue StandardError => e
        [500, TEXT, "Error generating calendar: #{e.message}\n"]
      end

      # response: [status, content type, body]
      def write(socket, request, response)
        status, type, body = response
        socket.write("HTTP/1.1 #{status} #{REASONS.fetch(status)}\r\n" \
                     "Content-Type: #{type}\r\nContent-Length: #{body.bytesize}\r\n" \
                     "Connection: close\r\n\r\n")
        socket.write(body) unless request.head?
      end

      def log(line) = @settings.log.call("#{Time.now.strftime('%F %T')} #{line}")
    end
  end
end
