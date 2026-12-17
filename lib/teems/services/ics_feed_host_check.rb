# frozen_string_literal: true

require 'ipaddr'

module Teems
  module Services
    # Whether a request's Host header could plausibly name this server. A web page can make
    # a victim's own browser ask 127.0.0.1 for the feed by rebinding a hostname there; the
    # browser's Host header then names that hostname, not 127.0.0.1, so checking it catches
    # the rebinding even though the connection itself looks like ordinary loopback traffic.
    class IcsFeedHostCheck
      # These always name this server, whatever --host is
      LOOPBACK_HOSTS = ['127.0.0.1', 'localhost', '[::1]'].freeze
      # A --host of all interfaces has no Host header value of its own to compare against,
      # so an IP literal or localhost (not some other DNS name) is required instead: a
      # rebinding attack's Host header names the attacker's hostname, never a bare address
      WILDCARD_HOSTS = ['0.0.0.0', '::', '*'].freeze
      # Browsers omit the port when it is the protocol default, so a server on port 80 must
      # accept a Host header with no port at all
      DEFAULT_HTTP_PORT = 80

      def initialize(host) = @host = host

      # port is the server's actual bound port (resolved after #start, so a --port 0 test
      # server still gets this right), not necessarily --port's value
      def valid?(header, port)
        parsed = HostHeader.parse(header)
        return false unless parsed
        return false unless port_matches?(parsed.port, port)

        host_part = parsed.host
        return wildcard_valid?(host_part) if WILDCARD_HOSTS.include?(@host)

        allowed_hosts.include?(host_part)
      end

      private

      def port_matches?(header_port, port)
        header_port == port.to_s || (!header_port && port == DEFAULT_HTTP_PORT)
      end

      # Any IP literal is accepted (a numeric Host header cannot be a rebound DNS name),
      # plus localhost by name; any other hostname is refused
      def wildcard_valid?(host_part)
        host_part == 'localhost' || ip_literal?(host_part)
      end

      def allowed_hosts
        (LOOPBACK_HOSTS + [bracketed_host]).uniq.map(&:downcase)
      end

      def bracketed_host
        host = @host
        host.include?(':') ? "[#{host}]" : host
      end

      def ip_literal?(host_part)
        candidate = host_part.start_with?('[') ? host_part[1..-2] : host_part
        IPAddr.new(candidate)
        true
      rescue IPAddr::Error
        false
      end

      # A Host header value split into [host, port] (port nil if absent), lower-cased for a
      # case-insensitive compare; its own class, not an IcsFeedHostCheck method, since the
      # parsing cares only about the raw header text, not this server's host or port
      HostHeader = Struct.new(:host, :port) do
        def self.parse(raw)
          return nil unless raw

          raw = raw.to_s.downcase
          return parse_bracketed(raw) if raw.start_with?('[')

          host, sep, port = raw.rpartition(':')
          sep.empty? ? new(raw, nil) : new(host, port)
        end

        def self.parse_bracketed(raw)
          match = raw.match(/\A(?<host>\[[^\]]+\])(?::(?<port>\d+))?\z/)
          match && new(match[:host], match[:port])
        end
      end
      private_constant :HostHeader
    end
  end
end
