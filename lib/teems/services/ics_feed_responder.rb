# frozen_string_literal: true

module Teems
  module Services
    # Decides the status, content type and body for one parsed request: the Host check, the
    # feed path (plain or token-secured), the health check, and the feed itself, clamped and
    # with a generic error body (the detail goes to the log, not the client).
    class IcsFeedResponder
      TEXT = 'text/plain; charset=utf-8'
      ICS = 'text/calendar; charset=utf-8'
      # ?days=/?days_back= are clamped to this so a client cannot force a huge Graph fetch
      MAX_WINDOW_DAYS = 366

      # A request and where to log a feed failure (the detail isn't sent to the client),
      # bundled since they travel together through #call's private helpers
      Turn = Struct.new(:request, :log)

      # feed: called with (days, days_back), returns the ICS body or raises
      def initialize(settings, feed:)
        @settings = settings
        @feed = feed
        @host_check = IcsFeedHostCheck.new(settings.host)
        @feed_path = IcsFeedPath.new(settings.token)
      end

      def url(port) = "http://#{@settings.host}:#{port}/#{@feed_path}.ics"

      # port is the server's actual bound port, which may differ from settings.port (0 means
      # "pick one"), so the Host check compares against where it is really listening
      def call(request, port:, log:)
        turn = Turn.new(request, log)
        return [403, TEXT, "Forbidden\n"] unless @host_check.valid?(request.host, port)
        return [405, TEXT, "Method Not Allowed\n"] unless %w[GET HEAD].include?(request.verb)

        route(turn)
      end

      private

      def route(turn)
        path = turn.request.path
        return [200, TEXT, "ok\n"] if path == '/health'
        return [403, TEXT, "Forbidden\n"] unless @feed_path.valid?(path)

        feed_response(turn)
      end

      def feed_response(turn)
        request = turn.request
        days = clamp_window(request.number('days', @settings.days))
        days_back = clamp_window(request.number('days_back', @settings.days_back))
        [200, ICS, @feed.call(days, days_back)]
      rescue StandardError => e
        turn.log.call("feed error: #{error_detail(e)}")
        [500, TEXT, "Error generating calendar\n"]
      end

      # The class tells an expired sign-in (Teems::ApiError) from a timeout or a bug, and the
      # message is kept to one line, free of control characters, so it reads in a launchd log
      def error_detail(error)
        message = Support::ControlChars.strip(error.message).gsub(/\s+/, ' ').strip
        "#{error.class}: #{message}"
      end

      def clamp_window(value) = value.clamp(0, MAX_WINDOW_DAYS)
    end
  end
end
