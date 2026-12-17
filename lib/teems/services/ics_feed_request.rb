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

      # nil when the client sends nothing usable within READ_TIMEOUT seconds total
      def self.read(socket)
        deadline = monotonic + READ_TIMEOUT
        verb, target = next_line(socket, deadline).to_s.split
        return unless target

        host = read_headers(socket, deadline)
        new(verb, target, host)
      end

      # Returns the Host header's value, or nil if the client sent none
      def self.read_headers(socket, deadline)
        host = nil
        MAX_HEADER_LINES.times do
          line = next_line(socket, deadline).to_s.strip
          break if line.empty?

          host ||= header_value(line, 'host')
        end
        host
      end

      def self.header_value(line, name)
        key, value = line.split(':', 2)
        value.strip if value && key.strip.casecmp(name).zero?
      end

      # nil once the deadline has passed, so one slow client cannot hold a thread forever
      def self.next_line(socket, deadline)
        remaining = deadline - monotonic
        return nil if remaining <= 0

        socket.wait_readable(remaining) && socket.gets("\n", MAX_LINE_BYTES)
      end

      def self.monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      private_class_method :read_headers, :header_value, :next_line, :monotonic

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
