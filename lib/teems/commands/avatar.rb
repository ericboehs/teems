# frozen_string_literal: true

module Teems
  module Commands
    # Target resolution ('me', a UUID, an email/UPN, or a name looked up via search) and
    # fetching for the avatar command
    module AvatarLookup
      UUID_RE = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i

      # user_id, local cache path, and whether it was already cached before this run
      AvatarResult = Data.define(:user_id, :path, :cached) do
        def mime = Services::AvatarCache::MIME_TYPES[File.extname(path).delete_prefix('.')]
        def bytes = File.size(path)

        def to_json_hash
          { user_id: user_id, path: path, mime: mime, bytes: bytes, cached: cached }
        end
      end

      private

      def targets
        positional_args.empty? ? ['me'] : positional_args
      end

      def process_target(target)
        user_id = resolve_user_id(target)
        return not_found_error(target) unless user_id

        fetch_avatar_result(user_id)
      rescue ApiError => e
        error("Failed to fetch avatar for #{target}: #{e.message}")
        nil
      end

      def resolve_user_id(target)
        direct_id?(target) ? target : resolve_by_search(target)
      end

      def direct_id?(target) = target == 'me' || UUID_RE.match?(target) || target.include?('@')

      def resolve_by_search(query)
        results = with_token_refresh { runner.users_api.search(query) }
        results.first&.id
      end

      def fetch_avatar_result(user_id)
        avatar_cache = runner.avatar_cache
        was_cached = !@options[:refresh] && avatar_cache.cached_path(user_id, size: @options[:size]) ? true : false
        path = with_token_refresh { fetch_path(avatar_cache, user_id) }
        path ? AvatarResult.new(user_id: user_id, path: path, cached: was_cached) : no_photo_error(user_id)
      end

      def fetch_path(avatar_cache, user_id)
        avatar_cache.fetch(runner.users_api, user_id, refresh: @options[:refresh], size: @options[:size])
      end

      def not_found_error(target)
        error("No user found matching '#{target}'")
        nil
      end

      def no_photo_error(user_id)
        error("No photo available for #{user_id}")
        nil
      end
    end

    # Rendering (text and JSON) for the avatar command
    module AvatarDisplay
      private

      def render_results(results)
        @options[:json] ? output_json(json_results(results)) : render_text(results)
      end

      def render_text(results)
        if results.length == 1
          puts display_value(results.first)
        else
          results.each { |result| puts "#{result.user_id}\t#{display_value(result)}" }
        end
      end

      def display_value(result)
        path = result.path
        @options[:data_uri] ? runner.avatar_cache.data_uri(path) : path
      end

      # :reek:FeatureEnvy (transforms the results list into its JSON shape)
      def json_results(results)
        entries = results.map { |result| json_entry(result) }
        entries.one? ? entries.first : entries
      end

      def json_entry(result)
        entry = result.to_json_hash
        entry[:data_uri] = display_value(result) if @options[:data_uri]
        entry
      end
    end

    # Fetch and locally cache a user's avatar photo
    class Avatar < Base
      include AvatarLookup
      include AvatarDisplay

      SIZES = %w[48x48 64x64 96x96 120x120 240x240].freeze

      AVATAR_OPTIONS = {
        '--refresh' => ->(opts, _args) { opts[:refresh] = true },
        '--data-uri' => ->(opts, _args) { opts[:data_uri] = true },
        '--size' => ->(opts, args) { opts[:size] = args.shift }
      }.freeze

      def initialize(args, runner:)
        @options = {}
        super
      end

      def execute
        result = validate_options
        return result if result

        auth_result = require_auth
        return auth_result if auth_result

        size_result = validate_size
        return size_result if size_result

        run_avatar
      end

      protected

      def default_options
        super.merge(size: '48x48', refresh: false, data_uri: false)
      end

      def handle_option(arg, pending)
        handler = AVATAR_OPTIONS[arg]
        return super unless handler

        handler.call(@options, pending)
      end

      def help_text
        <<~HELP
          #{output.bold('teems avatar')} - Fetch and cache a user's avatar photo

          #{output.bold('USAGE:')}
            teems avatar [target...] [options]

          #{output.bold('OPTIONS:')}
            --refresh        Bypass the local cache and re-download
            --size SIZE      Photo size: #{SIZES.join(', ')} (default: 48x48)
            --data-uri       Print a data: URI instead of a file path
            --json           Output as JSON
            -v, --verbose    Show debug output
            -q, --quiet      Suppress output
            -h, --help       Show this help

          #{output.bold('EXAMPLES:')}
            teems avatar                  # Your own avatar
            teems avatar john             # Avatar for "john" (resolved by search)
            teems avatar john@co.com      # Avatar by email
            teems avatar john jane        # Multiple targets, one path per line
            teems avatar --data-uri       # As a data: URI
            teems avatar --refresh        # Bypass the cache
        HELP
      end

      private

      def validate_size
        size = @options[:size]
        return nil if SIZES.include?(size)

        error("Invalid --size: #{size} (expected one of #{SIZES.join(', ')})")
        1
      end

      def run_avatar
        results = targets.map { |target| process_target(target) }
        return 1 if results.any?(&:nil?)

        render_results(results)
        0
      end
    end
  end
end
