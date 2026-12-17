# frozen_string_literal: true

module Teems
  module Services
    # The feed bodies `teems cal serve` keeps for ttl seconds, one per window. A single lock
    # also serializes generation: calendar clients poll in bursts, and one Graph fetch at a
    # time is plenty. Expired entries are evicted on every fetch, and the number of distinct
    # windows kept is capped, so a client varying ?days=/?days_back= cannot grow this forever.
    class IcsFeedCache
      MONOTONIC = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      MAX_KEYS = 16

      def initialize(ttl:, clock: MONOTONIC)
        @ttl = ttl
        @clock = clock
        @entries = {}
        @lock = Mutex.new
      end

      # The cached body for key, or the block's result, kept for ttl seconds. A block that
      # raises leaves nothing behind, so the next request tries again.
      def fetch(key)
        @lock.synchronize do
          evict_expired
          fresh(key) || store(key, yield)
        end
      end

      private

      def evict_expired
        now = @clock.call
        @entries.delete_if { |_key, (expires_at, _body)| expires_at <= now }
      end

      def fresh(key)
        expires_at, body = @entries[key]
        body if expires_at && expires_at > @clock.call
      end

      def store(key, body)
        make_room(key)
        @entries[key] = [@clock.call + @ttl, body]
        body
      end

      # Evicts the entry expiring soonest to make room for a new key, once MAX_KEYS is reached
      def make_room(key)
        return if @entries.size < MAX_KEYS || @entries.key?(key)

        oldest_key, = @entries.min_by { |_key, (expires_at, _body)| expires_at }
        @entries.delete(oldest_key)
      end
    end
  end
end
