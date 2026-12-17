# frozen_string_literal: true

module Teems
  module Services
    # Whether a request's Host header could plausibly name this server. A web page can make
    # a victim's own browser ask 127.0.0.1 for the feed by rebinding a hostname there; the
    # browser's Host header then names that hostname, not 127.0.0.1, so checking it catches
    # the rebinding even though the connection itself looks like ordinary loopback traffic.
    class IcsFeedHostCheck
      # These always name this server, whatever --host is
      LOOPBACK_HOSTS = ['127.0.0.1', 'localhost', '[::1]'].freeze
      # A --host of all interfaces has no Host header value of its own; --allow is the gate
      # for that case (see CalIcsServe's non-loopback guard), so the check is skipped
      WILDCARD_HOSTS = ['0.0.0.0', '::', '*'].freeze

      def initialize(host) = @host = host

      # port is the server's actual bound port (resolved after #start, so a --port 0 test
      # server still gets this right), not necessarily --port's value
      def valid?(header, port)
        return true if WILDCARD_HOSTS.include?(@host)

        allowed_headers(port).include?(header.to_s)
      end

      private

      def allowed_headers(port)
        (LOOPBACK_HOSTS + [bracketed_host]).uniq.map { |host| "#{host}:#{port}" }
      end

      def bracketed_host
        host = @host
        host.include?(':') ? "[#{host}]" : host
      end
    end
  end
end
