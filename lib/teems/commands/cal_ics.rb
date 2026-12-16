# frozen_string_literal: true

module Teems
  module Commands
    # `teems cal ics`: events from days-back days ago to days ahead as an ICS calendar, for a
    # subscription server (`teems cal serve`, or any other) to hand to a calendar client
    module CalIcsExport
      ICS_DEFAULTS = { days: 60, days_back: 7, name: 'Outlook (teems)' }.freeze
      DAY_SECONDS = 86_400

      private

      def export_ics
        # The calendar is the command's result, so -q does not silence it
        output.print(ics_body)
        0
      rescue ApiError => e
        api_error_result('Failed to fetch calendar', e)
      end

      # The calendar for a window, as ICS text; raises ApiError when Graph fails
      def ics_body(days: ics_option(:days), days_back: ics_option(:days_back))
        now = Time.now
        range = { from: now - (days_back * DAY_SECONDS), to: now + (days * DAY_SECONDS) }
        events = with_token_refresh { fetch_feed_events(**range) }
        excluded = excluded_addresses
        kept = events.reject { |event| event.involves?(excluded) }
        Formatters::IcsFormat.calendar(kept, name: ics_option(:name), stamp: now)
      end

      # With --all-calendars, a shared calendar that cannot be read is warned about and left
      # out, so one calendar does not take down the feed
      def fetch_feed_events(**range)
        api = runner.calendar_api
        return api.feed_events(**range) unless @options[:all_calendars]

        api.feed_events(**range, views: api.calendar_views) do |name, error|
          warn("Skipped calendar #{name.inspect}: #{error.message}")
        end
      end

      def ics_option(key) = @options[key] || ICS_DEFAULTS.fetch(key)

      # Comma, semicolon or space separated, compared without case
      def excluded_addresses = @options[:exclude_attendee].to_s.downcase.split(/[\s,;]+/).reject(&:empty?)
    end
  end
end
