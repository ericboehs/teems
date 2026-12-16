# frozen_string_literal: true

module Teems
  module Services
    # The feed bodies `teems cal serve` keeps for ttl seconds, one per window. A single lock
    # also serializes generation: calendar clients poll in bursts, and one Graph fetch at a
    # time is plenty.
    class IcsFeedCache
      MONOTONIC = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }

      def initialize(ttl:, clock: MONOTONIC)
        @ttl = ttl
        @clock = clock
        @entries = {}
        @lock = Mutex.new
      end

      # The cached body for key, or the block's result, kept for ttl seconds. A block that
      # raises leaves nothing behind, so the next request tries again.
      def fetch(key)
        @lock.synchronize { fresh(key) || store(key, yield) }
      end

      private

      def fresh(key)
        expires_at, body = @entries[key]
        body if expires_at && expires_at > @clock.call
      end

      def store(key, body)
        @entries[key] = [@clock.call + @ttl, body]
        body
      end
    end
  end
end
