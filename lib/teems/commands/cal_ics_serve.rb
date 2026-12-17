# frozen_string_literal: true

module Teems
  module Commands
    # `teems cal serve`: the `cal ics` feed over HTTP, for Calendar.app or another machine to
    # subscribe to. Runs until interrupted, typically under launchd. It never opens Safari:
    # expired tokens are renewed silently from the cached sign-in, or the request gets a 500
    # until someone runs `teems auth login`. See CalIcsServeOptions for its CLI option parsing.
    module CalIcsServe
      SERVE_DEFAULTS = { host: '127.0.0.1', port: 8842, ttl: 300 }.freeze
      LOOPBACK_HOSTS = ['127.0.0.1', 'localhost', '::1'].freeze

      # Merged into the cal command's options
      OPTIONS = {
        '--host' => ->(opts, args) { opts[:host] = args.shift },
        '--port' => ->(opts, args) { CalIcsServeOptions.set_bounded_integer(opts, :port, args.shift) },
        '--ttl' => ->(opts, args) { CalIcsServeOptions.set_bounded_integer(opts, :ttl, args.shift) },
        '--allow' => ->(opts, args) { opts[:allow] = args.shift },
        '--token' => ->(opts, args) { opts[:token], opts[:token_generated] = CalIcsServeOptions.token_argument(args) },
        '--token-file' => ->(opts, args) { CalIcsServeOptions.set_token_from_file(opts, args.shift) }
      }.freeze

      # Part of `teems cal --help`, between the ICS and CREATE options
      HELP_SECTION = <<~HELP.chomp
        SERVE OPTIONS (also takes the ICS options; never opens Safari):
          --host ADDR          Address to listen on (default: 127.0.0.1). 0.0.0.0
                               lets other machines subscribe, so pair it with --allow
          --port N             Port, 1-65535 (default: 8842)
          --ttl SECONDS        Reuse a generated feed this long, 0-86400 (default: 300)
          --allow ADDRS        Only answer these IPs or CIDR networks (comma
                               separated); loopback always may, others get a 403.
                               A non-loopback --host refuses to start without this
                               (pass "any" to explicitly allow the world)
          --token [TOKEN]      Serve at /calendar-TOKEN.ics instead of /calendar.ics,
                               a second check beyond the Host header and --allow.
                               With no TOKEN, one is generated and printed at startup.
                               Shows up in `ps` and a launchd plist; prefer --token-file
                               or TEEMS_ICS_TOKEN under launchd
          --token-file PATH    Read the token from PATH instead (its first line, trimmed)

          TEEMS_ICS_TOKEN env  Token source when neither --token nor --token-file is given

          Subscribe to the printed URL; GET /health answers "ok" without a token.
          ?days=N&days_back=M in the URL overrides the window. Requests whose Host
          header does not name this server (127.0.0.1, localhost, [::1], or --host,
          each with the port) get a 403: a web page cannot read your calendar by
          rebinding a hostname to 127.0.0.1. For example:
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
        option_errors = @options[:option_errors]
        return error(option_errors.join('; ')) if option_errors

        guard = non_loopback_host_guard
        return error(guard) if guard

        start_serving
      rescue ArgumentError => e
        error("--allow: #{e}")
      rescue SystemCallError, SocketError => e
        error("Cannot listen on #{serve_option(:host)}:#{serve_option(:port)}: #{e}")
      end

      def start_serving
        allow_list = Services::IcsFeedAllowList.parse(@options[:allow])
        server = Services::IcsFeedServer.new(feed_settings, feed: cached_feed, allow_list: allow_list).start
        announce(server, allow_list)
        stop_on_signals(server)
        server.serve
        0
      end

      # A non-loopback --host with no --allow at all would serve VA calendar data in plain
      # HTTP to anyone who can reach the port; --allow any is the explicit way to accept that
      def non_loopback_host_guard
        host = serve_option(:host)
        return nil if LOOPBACK_HOSTS.include?(host) || !@options[:allow].to_s.empty?

        "--host #{host} needs --allow (or --allow any to accept the world)"
      end

      def feed_settings
        Services::IcsFeedServer::Settings.new(
          host: serve_option(:host), port: serve_option(:port),
          days: ics_option(:days), days_back: ics_option(:days_back),
          log: ->(line) { output.plain_error(line) }, token: resolved_token
        )
      end

      # --token / --token-file take priority; otherwise TEEMS_ICS_TOKEN (see IcsFeedTokenSource)
      def resolved_token
        @options[:token] || Services::IcsFeedTokenSource.from_env
      end

      def cached_feed
        cache = Services::IcsFeedCache.new(ttl: serve_option(:ttl))
        ->(days, back) { cache.fetch([days, back]) { ics_body(days: days, days_back: back) } }
      end

      def announce(server, allow_list)
        output.plain_error("teems cal serve listening on #{announced_url(server.url)} (ttl=#{serve_option(:ttl)}s, " \
                           "days=#{ics_option(:days)}, days_back=#{ics_option(:days_back)}, " \
                           "allow=#{allow_list})")
      end

      # Only a generated token is printed in full (there's no other way to learn it)
      def announced_url(url)
        return url if @options[:token_generated]

        url.sub(%r{/calendar-[^/?]+\.ics}, '/calendar-***.ics')
      end

      def stop_on_signals(server)
        %w[INT TERM].each { |signal| Signal.trap(signal) { server.stop } }
      end

      def serve_option(key) = @options[key] || SERVE_DEFAULTS.fetch(key)
    end
  end
end
