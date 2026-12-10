# frozen_string_literal: true

module Teems
  module Commands
    # list, read, folders, and search for `teems mail`
    module MailReading
      DEFAULT_COUNT = 20

      private

      def list_messages
        folder, count = list_args
        return error('Count must be a positive number') unless count&.positive?
        return show_mail_deck(folder, count) if @options[:deck]

        show_messages(mail_api.messages(folder: mail_folders.resolve_id(folder), count: count, only: only_filters))
      end

      # --unread and --flagged limit a listing (both: unread and flagged)
      def only_filters = Api::Mail::FILTERS.keys.select { |key| @options[key] }

      # [folder] [count]; a lone number is the count
      def list_args
        folder, count = positional_args.drop(1)
        return ['Inbox', Integer(folder)] if !count && folder.to_s.match?(/\A\d+\z/)

        [folder || 'Inbox', Integer(count || @options[:limit] || DEFAULT_COUNT, exception: false)]
      end

      def search_messages
        query = positional_args[1]
        return error('Usage: teems mail search <query> [folder]') if query.to_s.strip.empty?

        count = (@options[:limit] || DEFAULT_COUNT).clamp(1, 1000)
        show_messages(mail_api.search(query: query, count: count, folder: search_folder))
      end

      def search_folder
        name = @options[:folders]&.last || positional_args[2]
        name && mail_folders.resolve_id(name)
      end

      def show_messages(messages)
        id_cache.remember(messages)
        return json_result(messages.map(&:to_json_hash)) if @options[:json]
        return print_lines(messages.map(&:tsv_row)) if @options[:tsv]

        rows = mail_formatter.message_rows(messages)
        rows.empty? ? print_lines([output.gray('No messages found')]) : print_lines(rows)
      end

      def read_message
        token = positional_args[1]
        return error('Usage: teems mail read <id>') unless token

        show_message(mail_api.message(resolve_message_id(token)))
      end

      def show_message(message)
        return show_purview(message) if message.protection == 'purview'

        id = message.id
        envelope = message.bodyless? && envelope_attachment(id)
        return show_encrypted(message, envelope) if envelope

        warn('Not S/MIME encrypted; nothing to decrypt') if @options[:decrypt]
        return print_lines([message.body]) if @options[:html]

        render_message(message, message.attachment_names_from(mail_api))
      end

      # encryption: nil for plain mail, else { type:, decrypted:, signed: } (see MailDecrypting)
      def render_message(message, names, encryption = nil)
        return print_lines([message.body]) if @options[:html]

        if @options[:json]
          return json_result(message.full_json_hash(attachments: names).merge(encryption ? { encryption: } : {}))
        end

        notes = Models::MailEncryption.notes(encryption, web_link: message.web_link)
        print_lines([message.to_text(attachments: names, notes: notes)])
      end

      # Outlook on the web, which opens what teems cannot (Purview protected mail); --print
      # prints the address instead
      def open_message
        token = positional_args[1] or raise Error, 'Usage: teems mail open <id> [--print]'
        link = mail_api.web_link(resolve_message_id(token)) or raise Error, 'Graph gave no web link for that message'
        return print_lines([link]) if @options[:print]

        runner.browser.open(link)
        success('Opened in Outlook on the web')
        0
      end

      def list_folders
        all = mail_folders.all
        return json_result(all.map(&:to_json_hash)) if @options[:json]
        return print_lines(all.map(&:tsv_row)) if @options[:tsv]

        print_lines(mail_formatter.folder_rows(all))
      end

      def json_result(data)
        output_json(data)
        0
      end

      # Data output goes straight to stdout so --quiet only silences status messages
      def print_lines(lines)
        lines.each { |line| output.puts(line) }
        0
      end
    end

    # Outlook mail via Microsoft Graph: list, read, folders, search, local sync, triage (read
    # state, flags, and moves), and sending (send, reply, reply-all, forward, drafts; see MailSending)
    class Mail < Base
      include MailReading
      include MailDeck
      include MailDecrypting
      include MailThread
      include MailSyncing
      include MailTriage
      include MailRules
      include MailSending
      include Confirmation
      include Support::Timezone

      HELP = MailHelp::TEXT

      SUBCOMMANDS = {
        'list' => :list_messages, 'recent' => :list_messages, 'read' => :read_message, 'thread' => :show_thread,
        'open' => :open_message, 'folders' => :list_folders, 'search' => :search_messages, 'sync' => :sync_mail,
        **MailTriage::ACTIONS.transform_values { :triage }, 'rules' => :mail_rules, **MailSending::SUBCOMMANDS
      }.freeze

      FLAGS = { '--unread' => :unread, '--flagged' => :flagged, '--html' => :html, '--tsv' => :tsv,
                '--attachments' => :attachments, '--no-login' => :no_login, '--dry-run' => :dry_run,
                '--yes' => :yes, '-y' => :yes, '--decrypt' => :decrypt,
                '--full' => :full, '--thread' => :thread, '--print' => :print, '--stdin' => :stdin,
                '--draft' => :draft, '--deck' => :deck, **MailRuleOptions::FLAGS }.freeze
      VALUES = { '--since' => :since, '--dir' => :dir, '--folder' => :folders, '--search' => :search,
                 '--to' => :to, '--cc' => :cc, '--bcc' => :bcc, '--due' => :due, '--workspace' => :workspace,
                 **MailRuleOptions::VALUES }.freeze
      REPEATABLE = [:folders, :to, :cc, :bcc, *MailRuleOptions::REPEATABLE].freeze

      def initialize(args, runner:)
        @options = {}
        super
      end

      def execute
        validation = validate_options
        return validation if validation

        handler = SUBCOMMANDS[positional_args.first]
        return error("Usage: teems mail <#{SUBCOMMANDS.keys.join('|')}> (teems mail --help)") unless handler
        return error('Rule options (--from, --move-to, ...) go with rules add only') if misplaced_rule_options?

        run_authenticated(handler)
      end

      protected

      # No default -n: list and search show 20, a triage selection up to 1,000
      def default_options = super.merge(limit: nil)

      def handle_option(arg, pending)
        return @options[FLAGS[arg]] = true if FLAGS.key?(arg)

        key = VALUES[arg]
        return super unless key

        store_value(key, pending.shift.to_s)
      end

      # --folder repeats (sync takes several), as do --to/--cc/--bcc, rule conditions, and
      # categories; other values keep the last one given
      def store_value(key, value)
        REPEATABLE.include?(key) ? (@options[key] ||= []) << value : @options[key] = value
      end

      def help_text = HELP

      private

      def run_authenticated(handler)
        prepare_sending if MailSending::SUBCOMMANDS.value?(handler)
        auth = require_auth
        return auth if auth

        with_token_refresh { fresh_attempt(handler) }
      rescue ApiError => e
        api_error_result('Mail request failed', e)
      rescue Teems::Error => e
        error(e.message)
      end

      # The folder tree is cached for one attempt: a retry after a token refresh starts over
      # with the new token
      def fresh_attempt(handler)
        @mail_folders = nil
        send(handler)
      end

      def mail_api = runner.mail_api
      def mail_folders = @mail_folders ||= Services::MailFolders.new(mail_api)
      def mail_formatter = Formatters::MailFormatter.new(output: output)
      def id_cache = Services::MailIdCache.new
    end
  end
end
