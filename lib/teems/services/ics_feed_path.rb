# frozen_string_literal: true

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

      def valid?(request_path) = !@token || request_path == "/#{self}.ics"
    end
  end
end
