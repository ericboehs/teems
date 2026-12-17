# frozen_string_literal: true

require 'securerandom'

module Teems
  module Commands
    # `cal serve`'s command-line option parsing, split out so CalIcsServe stays focused on
    # starting and running the server itself.
    module CalIcsServeOptions
      # Valid ranges for --port and --ttl, keyed the same as @options: a bad value (not an
      # integer or out of range) stops the server instead of silently falling back to 0 (a
      # bad --port binds a random port; a bad --ttl turns off caching)
      RANGES = { port: (1..65_535), ttl: (0..86_400) }.freeze

      def self.set_bounded_integer(opts, key, raw)
        value = Integer(raw, 10, exception: false)
        range = RANGES.fetch(key)
        return opts[key] = value if value && range.cover?(value)

        (opts[:option_errors] ||= []) << "--#{key} must be an integer in #{range.first}..#{range.last}, " \
                                         "got #{raw.inspect}"
      end

      # With no value (or another option follows), a random token is generated so --token
      # alone still works
      def self.token_argument(args)
        peek = args.first
        peek && !peek.start_with?('-') ? [args.shift, false] : [SecureRandom.hex(16), true]
      end

      # A missing/unreadable file is an option error, not a silent no-token
      def self.set_token_from_file(opts, path)
        opts[:token] = Services::IcsFeedTokenSource.from_file(path)
      rescue SystemCallError, ArgumentError => e
        (opts[:option_errors] ||= []) << "--token-file: #{e}"
      end
    end
  end
end
