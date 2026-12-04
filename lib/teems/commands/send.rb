# frozen_string_literal: true

module Teems
  module Commands
    SEND_HELP = <<~HELP
      teems send - Post a message to a Teams chat or channel

      USAGE:
        teems send <chat-or-channel> [<message>] [options]

      ARGUMENTS:
        chat-or-channel   Chat or channel ID (19:...), Teams message link, chat or channel
                          name (as teems chats shows it), or a person you have a 1:1 chat with
        message           The text to post (or --stdin)

      OPTIONS:
        --reply-to ID     Reply in a channel post's thread (its ID or the hash teems messages shows)
        --subject TEXT    Subject line for a new channel post
        --html            The message is HTML (Teams rich text), not plain text
        --stdin           Read the message from standard input (needs --yes or --dry-run)
        --dry-run         Show what would be posted, post nothing
        -y, --yes         Post without asking
        --json            JSON output
        -q, --quiet       Suppress status output

      The resolved chat or channel and the message are shown before you are asked to
      confirm. Without a terminal to ask, --yes is required.

      EXAMPLES:
        teems send "Project Discussion" "Deploy is done"
        teems send 19:abc@thread.tacv2 "Looks good" --reply-to 1712345678901
        git log -1 --format=%B | teems send "Release notes" --stdin --yes
        teems send alice@example.com "Lunch?" --dry-run
    HELP

    # A Teams message ready to post: where, in reply to what, and what
    SendPlan = Data.define(:conversation, :reply_to, :subject, :content_type, :message) do
      def preview_rows
        [['Target', conversation.label], ['Reply to', reply_to], ['Subject', subject],
         ['Format', content_type == 'html' ? 'HTML' : nil]]
      end

      # Keywords for Api::Messages#send_message
      def api_arguments
        { thread_id: conversation.id, content: message, subject: subject, reply_to: reply_to,
          content_type: content_type }
      end

      def to_json_hash
        { action: 'send', target: conversation.to_json_hash, reply_to: reply_to, subject: subject,
          content_type: content_type, message: message }
      end
    end

    # Post a message to a chat or channel (ng.msg)
    class Send < Base
      include Composing
      include TeamsTarget

      USAGE = 'Usage: teems send <chat-or-channel> [<message>] [--reply-to ID] [--stdin] (teems send --help)'
      FLAGS = { '--html' => :html, '--stdin' => :stdin, '--dry-run' => :dry_run, '--yes' => :yes,
                '-y' => :yes }.freeze
      VALUES = { '--reply-to' => :reply_to, '--subject' => :subject }.freeze

      def initialize(args, runner:)
        @options = {}
        super
      end

      def execute
        validate_options || run_send
      end

      protected

      def handle_option(arg, pending)
        return @options[FLAGS[arg]] = true if FLAGS.key?(arg)

        key = VALUES[arg]
        return super unless key

        @options[key] = pending.shift.to_s
      end

      def help_text = SEND_HELP

      private

      def run_send
        target, body = prepare_send
        auth = require_auth
        return auth if auth

        deliver(plan_message(target, body))
      rescue ApiError => e
        api_error_result('Send failed', e)
      rescue Teems::Error => e
        error(e.message)
      end

      # [target, body], checked before anything is fetched or sent
      def prepare_send
        target, inline, *extra = positional_args
        raise Error, USAGE unless target && extra.empty?
        if @options[:subject] && @options[:reply_to]
          raise Error, 'Replies have no subject; drop --subject or --reply-to'
        end

        check_confirmable('Sending a Teams message')
        [target, compose_body(inline)]
      end

      def plan_message(target, body)
        conversation = resolve_conversation(target)
        SendPlan.new(conversation: conversation, reply_to: reply_target(conversation), subject: @options[:subject],
                     content_type: @options[:html] ? 'html' : 'text', message: body)
      end

      def reply_target(conversation)
        ref = @options[:reply_to] or return
        unless conversation.channel?
          raise Error, "#{conversation.name} is a chat; only channel posts have reply threads"
        end

        resolve_message_ref(conversation, ref)
      end

      def deliver(plan)
        lines = preview_lines(plan.preview_rows, body_label: 'Message', body: plan.message)
        return dry_run_result(lines, plan.to_json_hash) if @options[:dry_run]
        unless @options[:yes] || previewed_and_confirmed?(lines, 'Send this Teams message')
          return error('Cancelled; nothing sent')
        end

        report(plan, with_token_refresh { runner.messages_api.send_message(**plan.api_arguments) })
      end

      def report(plan, response)
        if @options[:json]
          output_json(plan.to_json_hash.merge(sent: true, client_message_id: response['clientmessageid'],
                                              arrival_time: response['OriginalArrivalTime']))
        else
          success("Sent to #{plan.conversation.label}")
        end
        0
      end
    end
  end
end
