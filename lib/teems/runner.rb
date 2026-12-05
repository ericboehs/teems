# frozen_string_literal: true

module Teems
  # API factory methods for Runner, extracted to keep method count manageable
  module ApiFactories
    def meetings_api = Api::Meetings.new(api_client, account)
    def channels_api = Api::Channels.new(api_client, account)
    def chats_api = Api::Chats.new(api_client, account)
    def messages_api = Api::Messages.new(api_client, account)
    def calendar_api = Api::Calendar.new(api_client, account)
    def mail_api = Api::Mail.new(api_client, account)
    def mail_actions = Api::MailActions.new(api_client, account)
    def mail_rules_api = Api::MailRules.new(api_client, account)
    def smime_decryptor = @smime_decryptor ||= Services::SmimeDecryptor.new
    def browser = @browser ||= Services::Browser.new
    def clipboard = @clipboard ||= Services::Clipboard.new
    def users_api = Api::Users.new(api_client, account)
    def files_api = Api::Files.new(api_client, account)
    def avatar_cache = @avatar_cache ||= Services::AvatarCache.new
  end

  # Dependency injection container providing services to commands
  class Runner
    include ApiFactories

    attr_reader :output, :config, :token_store

    NO_INTERACTIVE_VALUES = %w[1 true yes].freeze
    QUICK_REFRESH_TIMEOUTS = { open: 5, read: 5 }.freeze

    def self.no_interactive_env?(env = ENV)
      NO_INTERACTIVE_VALUES.include?(env['TEEMS_NO_INTERACTIVE'].to_s.strip.downcase)
    end

    def initialize(
      output: Formatters::Output.new,
      config: Services::Configuration.new,
      token_store: Services::TokenStore.new,
      api_client: nil,
      cache_store: Services::CacheStore.new
    )
      api_client ||= Services::ApiClient.new(endpoints: config['endpoints'] || {})
      @output = output
      @config = config
      @token_store = token_store
      @services = { api_client: api_client, cache_store: cache_store,
                    no_interactive: self.class.no_interactive_env? }

      wire_up_warnings
    end

    def api_client = @services[:api_client]
    def cache_store = @services[:cache_store]
    def no_interactive? = @services[:no_interactive]
    def disable_interactive = @services[:no_interactive] = true

    # Account helpers - always get fresh from token_store (important for token refresh)
    def account
      @token_store.account or raise ConfigError, 'No account configured. Run: teems auth login'
    end

    def configured?
      @token_store.configured?
    end

    # Clear any cached API instances after token refresh
    def clear_api_cache
      # API instances are not cached, but account is fetched fresh each time
      # This method exists for future extensibility
    end

    # Formatter helpers
    def message_formatter
      Formatters::MessageFormatter.new(output: @output, cache_store: cache_store)
    end

    # Safari JS runner for SharePoint automation
    def safari_js_runner
      Services::SafariJsRunner.new(output: @output)
    end

    # Token extractor for Safari automation
    def token_extractor(auth_mode: :default)
      Services::TokenExtractor.new(output: @output, auth_mode: auth_mode, unattended: no_interactive?)
    end

    # Token refresher for automatic token refresh
    def token_refresher
      timeouts = no_interactive? ? QUICK_REFRESH_TIMEOUTS : Services::TokenRefresher::DEFAULT_TIMEOUTS
      Services::TokenRefresher.new(token_store: @token_store, output: @output, timeouts: timeouts)
    end

    # Downloader for inline message images; reads the current skype token on each request
    def inline_image_downloader
      Services::InlineImageDownloader.new(token_provider: -> { account.skype_token })
    end

    # Attempt to refresh the skype_token
    def refresh_tokens
      token_refresher.refresh
    end

    private

    def wire_up_warnings
      warning_handler = ->(message) { @output.warn(message) }
      @config.register_warning_handler(warning_handler)
    end
  end
end
