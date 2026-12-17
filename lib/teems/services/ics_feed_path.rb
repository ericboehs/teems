# frozen_string_literal: true

require 'digest'
require 'openssl'

module Teems
  module Services
    # The feed's URL path: plain /calendar.ics, or /calendar-TOKEN.ics when --token restricts
    # it to clients who know the secret path.
    class IcsFeedPath
      def initialize(token) = @token = token

      def to_s
        token = @token
        token ? "calendar-#{token}" : 'calendar'
      end

      # A digest compare, not request_path == expected: a plain == on strings of unequal
      # length returns faster than one of equal length that differs only in a later byte,
      # which can leak how many leading characters of the token a guess got right
      def valid?(request_path)
        return true unless @token

        OpenSSL.fixed_length_secure_compare(digest(request_path), digest("/#{self}.ics"))
      end

      private

      def digest(value) = Digest::SHA256.digest(value)
    end
  end
end
