# frozen_string_literal: true

module Teems
  module Services
    # Small avatar photos for deck items as data: URIs, through the avatar cache. A photo that
    # cannot be fetched or is too big is left out, and never fails the run.
    class DeckAvatars
      SIZE = AvatarCache::DEFAULT_SIZE

      def initialize(cache, users_api)
        @cache = cache
        @users_api = users_api
        @found = {}
      end

      def data_uri(user_id)
        return nil if user_id.to_s.empty?

        @found.fetch(user_id) { @found[user_id] = lookup(user_id) }
      end

      private

      def lookup(user_id)
        cache = @cache
        path = cache.fetch_unless_missing(@users_api, user_id, size: SIZE)
        path && Formatters::TriageDeck.avatar(cache.data_uri(path))
      rescue StandardError
        nil
      end
    end
  end
end
