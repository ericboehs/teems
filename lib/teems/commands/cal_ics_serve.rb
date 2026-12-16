# frozen_string_literal: true

module Teems
  module Commands
    # `teems cal serve`: the `cal ics` feed over HTTP, for Calendar.app or another machine to
    # subscribe to. Runs until interrupted, typically under launchd. It never opens Safari:
    # expired tokens are renewed silently from the cached sign-in, or the request gets a 500
    # until someone runs `teems auth login`.
    module CalIcsServe
      SERVE_DEFAULTS = { host: '127.0.0.1', port: 8842, ttl: 300 }.freeze

      # Merged into the cal command's options
      OPTIONS = {
        '--host' => ->(opts, args) { opts[:host] = args.shift },
        '--port' => ->(opts, args) { opts[:port] = args.shift.to_i },
        '--ttl' => ->(opts, args) { opts[:ttl] = args.shift.to_i },
        '--allow' => ->(opts, args) { opts[:allow] = args.shift }
      }.freeze

      # Part of `teems cal --help`, between the ICS and CREATE options
      HELP_SECTION = <<~HELP.chomp
        SERVE OPTIONS (also takes the ICS options; never opens Safari):
          --host ADDR          Address to listen on (default: 127.0.0.1). 0.0.0.0
                               lets other machines subscribe, so pair it with --allow
          --port N             Port (default: 8842)
          --ttl SECONDS        Reuse a generated feed this long (default: 300)
          --allow ADDRS        Only answer these IPs or CIDR networks (comma
                               separated); loopback always may, others get a 403.
                               Unset: anyone who can reach the port

          Subscribe to http://HOST:PORT/calendar.ics; GET /health answers "ok".
          ?days=N&days_back=M in the URL overrides the window. For example:
          teems cal serve                # Feed for this Mac's Calendar.app
          teems cal serve --host 0.0.0.0 --allow 192.168.1.20 --exclude-attendee me@corp.example
      HELP

      private

      def parse_serve_subcommand(remaining)
        @subcommand = 'serve'
        @options[:no_login] = true
        remaining.shift
      end

      def serve_ics
        allow_list = Services::IcsFeedAllowList.parse(@options[:allow])
        server = Services::IcsFeedServer.new(feed_settings, feed: cached_feed, allow_list: allow_list).start
        announce(server, allow_list)
        stop_on_signals(server)
        server.serve
        0
      rescue ArgumentError => e
        error("--allow: #{e}")
      rescue SystemCallError, SocketError => e
        error("Cannot listen on #{serve_option(:host)}:#{serve_option(:port)}: #{e}")
      end

      def feed_settings
        Services::IcsFeedServer::Settings.new(
          host: serve_option(:host), port: serve_option(:port),
          days: ics_option(:days), days_back: ics_option(:days_back),
          log: ->(line) { output.plain_error(line) }
        )
      end

      def cached_feed
        cache = Services::IcsFeedCache.new(ttl: serve_option(:ttl))
        ->(days, back) { cache.fetch([days, back]) { ics_body(days: days, days_back: back) } }
      end

      def announce(server, allow_list)
        output.plain_error("teems cal serve listening on #{server.url} (ttl=#{serve_option(:ttl)}s, " \
                           "days=#{ics_option(:days)}, days_back=#{ics_option(:days_back)}, " \
                           "allow=#{allow_list})")
      end

      def stop_on_signals(server)
        %w[INT TERM].each { |signal| Signal.trap(signal) { server.stop } }
      end

      def serve_option(key) = @options[key] || SERVE_DEFAULTS.fetch(key)
    end
  end
end
