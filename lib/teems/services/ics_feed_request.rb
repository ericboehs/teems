# frozen_string_literal: true

require 'io/wait'
require 'uri'

module Teems
  module Services
    # The request line of one HTTP request to `teems cal serve`, read off a client socket.
    # Headers are read and dropped: the feed needs only the verb, the path and the query.
    class IcsFeedRequest
      READ_TIMEOUT = 10
      MAX_HEADER_LINES = 100

      attr_reader :verb, :target

      # nil when the client sends nothing usable within READ_TIMEOUT seconds
      def self.read(socket)
        verb, target = next_line(socket).to_s.split
        return unless target

        skip_headers(socket)
        new(verb, target)
      end

      def self.skip_headers(socket)
        MAX_HEADER_LINES.times { break if next_line(socket).to_s.strip.empty? }
      end

      def self.next_line(socket) = socket.wait_readable(READ_TIMEOUT) && socket.gets
      private_class_method :skip_headers, :next_line

      def initialize(verb, target)
        @verb = verb
        @target = target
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
