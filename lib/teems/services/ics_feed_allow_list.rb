# frozen_string_literal: true

require 'ipaddr'

module Teems
  module Services
    # Which clients `teems cal serve` answers. Loopback always may; an empty list means anyone
    # who can reach the port may. A refused address is reported once (#first_refusal?), since a
    # subscribed calendar client retries every few minutes forever.
    class IcsFeedAllowList
      # Raises ArgumentError on an entry that is not an IP address or CIDR network, so a typo
      # stops the server instead of silently opening the feed to everyone
      def self.parse(spec)
        new(spec.to_s.split(/[\s,;]+/).reject(&:empty?).map { |entry| network(entry) })
      end

      def self.network(entry)
        IPAddr.new(entry)
      rescue IPAddr::Error
        raise ArgumentError, "#{entry.inspect} is not an IP address or CIDR network"
      end
      private_class_method :network

      def initialize(networks)
        @networks = networks
        @refused = {}
        @lock = Mutex.new
      end

      def open? = @networks.empty?

      def allowed?(address)
        return true if open?

        ip = client_ip(address)
        return false unless ip

        ip.loopback? || @networks.any? { |net| net.include?(ip) }
      end

      # True the first time an address is refused, false after
      def first_refusal?(address)
        @lock.synchronize { @refused.key?(address) ? false : (@refused[address] = true) }
      end

      def to_s
        return 'anyone' if open?

        ['loopback', *@networks.map { |net| "#{net}/#{net.prefix}" }].join(', ')
      end

      private

      # A dual-stack listener reports IPv4 clients as ::ffff:a.b.c.d
      def client_ip(address)
        ip = IPAddr.new(address.to_s)
        ip.ipv4_mapped? ? ip.native : ip
      rescue IPAddr::Error
        nil
      end
    end
  end
end
