# frozen_string_literal: true

require 'io/wait'
require 'uri'

module Teems
  module Services
    # The request line of one HTTP request to `teems cal serve`, read off a client socket.
    # Headers are read and dropped, except Host (checked against DNS rebinding by the
    # server). A request has READ_TIMEOUT seconds total to arrive, not per line, and no
    # line (request line or header) may exceed MAX_LINE_BYTES.
    class IcsFeedRequest
      READ_TIMEOUT = 10
      MAX_HEADER_LINES = 100
      MAX_LINE_BYTES = 8192

      attr_reader :verb, :target, :host

      # nil when the client sends nothing usable within timeout seconds total. Reads with
      # read_nonblock/wait_readable into a buffer and splits lines itself (see LineReader):
      # plain `gets` only waits for the first byte, then blocks solid until a newline, EOF or
      # MAX_LINE_BYTES, however long that takes, which bypasses this deadline entirely for a
      # client that trickles bytes with no newline (and refuse's drain reuses this same read,
      # so that path was exposed too)
      def self.read(socket, timeout: READ_TIMEOUT)
        reader = LineReader.new(socket)
        deadline = monotonic + timeout
        verb, target = reader.next_line(deadline, MAX_LINE_BYTES).to_s.split
        return unless target

        host = read_headers(reader, deadline)
        new(verb, target, host)
      end

      # Returns the Host header's value, or nil if the client sent none
      def self.read_headers(reader, deadline)
        host = nil
        MAX_HEADER_LINES.times do
          line = reader.next_line(deadline, MAX_LINE_BYTES).to_s.strip
          break if line.empty?

          host ||= header_value(line, 'host')
        end
        host
      end

      def self.header_value(line, name)
        key, value = line.split(':', 2)
        value.strip if value && key.strip.casecmp(name).zero?
      end

      def self.monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      private_class_method :read_headers, :header_value, :monotonic

      # Buffers bytes off a socket with read_nonblock, handing back one line at a time, so an
      # overall deadline can be enforced across the whole read instead of gets' per-call wait.
      # A line longer than max_bytes with no newline in sight is cut at max_bytes, same as
      # IO#gets(sep, limit), instead of waiting indefinitely for one that may never arrive.
      class LineReader
        CHUNK_BYTES = 4096

        def initialize(socket)
          @socket = socket
          @buffer = +''.b
          @eof = false
        end

        # nil once the deadline has passed with nothing left to give
        def next_line(deadline, max_bytes)
          loop do
            line = extract_line(max_bytes)
            return line if line
            return take(max_bytes) if @eof
            return nil unless fill(deadline)
          end
        end

        private

        def extract_line(max_bytes)
          index = @buffer.index("\n")
          return @buffer.slice!(0..index) if index && index < max_bytes
          return take(max_bytes) if @buffer.bytesize >= max_bytes

          nil
        end

        def take(max_bytes)
          return nil if @buffer.empty?

          @buffer.slice!(0, max_bytes)
        end

        # false once the deadline has passed or the client disconnects with nothing queued
        def fill(deadline)
          remaining = deadline - monotonic
          return false if remaining <= 0
          return false unless @socket.wait_readable(remaining)

          @buffer << @socket.read_nonblock(CHUNK_BYTES)
          true
        rescue IO::WaitReadable
          true
        rescue EOFError
          @eof = true
          true
        end

        def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def initialize(verb, target, host)
        @verb = verb
        @target = target
        @host = host
      end

      def head? = verb == 'HEAD'

      def path = uri&.path.to_s

      # The query parameter as a whole number, or the default when it is missing, negative or
      # not a number
      def number(name, default)
        value = Integer(params.fetch(name, ''), 10)
        value.negative? ? default : value
      rescue ArgumentError
        default
      end

      private

      def uri
        @uri ||= URI.parse(target)
      rescue URI::InvalidURIError
        nil
      end

      # A target URI.parse accepts always decodes
      def params = @params ||= URI.decode_www_form(uri&.query.to_s).to_h
    end
  end
end
