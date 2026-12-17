# frozen_string_literal: true

require 'socket'

module Teems
  module Services
    # The HTTP side of `teems cal serve`: a small threaded server, stdlib only, that answers
    #   GET /health             ok
    #   GET /<anything else>    the feed, as text/calendar (?days=N&days_back=M to override
    #                           the window), unless --token restricts it to
    #                           /calendar-<token>.ics
    # Clients outside the allow list get a 403 right after accept, before anything is read
    # from the socket, logged once per address. A request whose Host header does not match
    # this server (see IcsFeedHostCheck, via IcsFeedResponder) also gets a 403. Each
    # connection carries one request and is closed after it.
    class IcsFeedServer
      # Where to listen, the default window, an optional path token, and a callable that
      # takes one log line
      Settings = Data.define(:host, :port, :days, :days_back, :log, :token)

      REASONS = { 200 => 'OK', 403 => 'Forbidden', 405 => 'Method Not Allowed',
                  500 => 'Internal Server Error' }.freeze
      FORBIDDEN = [403, 'text/plain; charset=utf-8', "Forbidden\n"].freeze
      # The first byte of a TLS ClientHello: something tried https:// on this plain HTTP port
      TLS_HANDSHAKE = "\x16".b
      # A client that hangs up mid-response leaves nothing to fix or report
      HANGUPS = [IOError, Errno::EPIPE, Errno::ECONNRESET, Errno::ECONNABORTED, Errno::ENOTCONN].freeze
      # tls_peek: how long to wait for a TLS ClientHello's first byte, its own bound separate
      # from a request's READ_TIMEOUT so a silent allowed client cannot hold a slot for both
      # in a row. refuse_drain: how long to drain a refused client's request after already
      # sending it the 403, just enough that closing doesn't look like a reset.
      TIMEOUTS = { tls_peek: 2, refuse_drain: 1 }.freeze

      # Bundles this server's two collaborators obtained at construction and used
      # independently thereafter, so they cost one instance variable rather than two
      Collaborators = Struct.new(:allow_list, :responder)

      def initialize(settings, feed:, allow_list:)
        @settings = settings
        @collaborators = Collaborators.new(allow_list, IcsFeedResponder.new(settings, feed: feed))
        @listener = nil
        @slots = ConnectionSlots.new
      end

      def start
        @listener = TCPServer.new(@settings.host, @settings.port)
        self
      end

      def port = @listener.addr[1]

      def url = @collaborators.responder.url(port)

      # Accepts connections until #stop closes the listener
      def serve
        loop { accept_one }
      rescue IOError, Errno::EBADF
        nil
      end

      # Closing an already closed listener is a no-op
      def stop = @listener&.close

      private

      def accept_one
        client = @listener.accept
        return client.close unless @slots.reserve

        spawn_handler(client)
      end

      def spawn_handler(client)
        Thread.new(client) { |socket| handle(socket) }
      rescue ThreadError
        @slots.release
        client.close
      end

      # The allow list is checked before anything is read off the socket, so a refused
      # client cannot hold a thread open to exhaust memory or the thread cap
      def handle(socket)
        address = socket.remote_address.ip_address
        return refuse(socket, address) unless @collaborators.allow_list.allowed?(address)
        return if tls_hello?(socket)

        request = IcsFeedRequest.read(socket)
        respond(socket, address, request) if request
      rescue *HANGUPS
        nil
      ensure
        socket.close
        @slots.release
      end

      def tls_hello?(socket)
        socket.wait_readable(TIMEOUTS.fetch(:tls_peek)) && socket.recv(1, Socket::MSG_PEEK) == TLS_HANDSHAKE
      end

      # Writes the 403 and half-closes for writing immediately, instead of reading (and fully
      # parsing) the request first: a refused client's slot is freed as soon as a short,
      # bounded drain finishes, not held for a full request's read deadline (or, before the
      # read itself was bounded, indefinitely). shutdown(:WR) still lets the client read the
      # response; draining what it sent afterward (briefly) avoids a reset in its place.
      def refuse(socket, address)
        if @collaborators.allow_list.first_refusal?(address)
          log("#{address} refused: not in --allow (403; later requests from it are not logged)")
        end
        ResponseWriter.new(socket).full(FORBIDDEN)
        socket.shutdown(Socket::SHUT_WR)
        drain(socket)
      end

      def drain(socket)
        deadline = monotonic + TIMEOUTS.fetch(:refuse_drain)
        loop do
          remaining = deadline - monotonic
          break unless remaining.positive? && socket.wait_readable(remaining)

          data = socket.read_nonblock(4096, exception: false) # drain chunk size, not a parse buffer
          break unless data.is_a?(String)
        end
      end

      def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      def respond(socket, address, request)
        response = @collaborators.responder.call(request, port: port, log: method(:log))
        writer = ResponseWriter.new(socket)
        request.head? ? writer.headers_only(response) : writer.full(response)
        log("#{address} \"#{request.verb} #{sanitized_target(request)}\" #{response.first}")
      end

      # Redacts a --token path so the secret never reaches the log (stderr, or a launchd
      # StandardErrorPath file), even though it must stay in the URL the client requests
      def sanitized_target(request)
        Support::ControlChars.strip(request.target).gsub(%r{/calendar-[^/?]+\.ics}, '/calendar-***.ics')
      end

      def log(line) = @settings.log.call("#{Time.now.strftime('%F %T')} #{line}")

      # Writes one response to a socket, as headers only or headers-plus-body (a HEAD request
      # gets the former: the Content-Length a GET would have had, with no body)
      class ResponseWriter
        def initialize(socket) = @socket = socket

        def full(response)
          status, type, body = response
          @socket.write(header_lines(status, type, body))
          @socket.write(body)
        end

        def headers_only(response)
          status, type, body = response
          @socket.write(header_lines(status, type, body))
        end

        private

        def header_lines(status, type, body)
          "HTTP/1.1 #{status} #{REASONS.fetch(status)}\r\n" \
            "Content-Type: #{type}\r\nContent-Length: #{body.bytesize}\r\n" \
            "Connection: close\r\n\r\n"
        end
      end

      # A simple counting semaphore: reserves a slot before a connection is handled, capping
      # this server's own thread count independent of any OS limit. Connections beyond MAX
      # are closed immediately, unhandled: a client that holds a slot open cannot grow the
      # thread count without bound.
      class ConnectionSlots
        MAX = 50

        def initialize(max = MAX)
          @max = max
          @count = 0
          @lock = Mutex.new
        end

        def reserve
          @lock.synchronize do
            return false if @count >= @max

            @count += 1
            true
          end
        end

        def release = @lock.synchronize { @count -= 1 }
      end
    end
  end
end
