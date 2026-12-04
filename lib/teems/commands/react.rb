# frozen_string_literal: true

module Teems
  module Commands
    REACT_HELP = <<~HELP
      teems react - Add or remove a reaction on a Teams message

      USAGE:
        teems react <chat-or-channel> <message-id> <reaction> [options]
        teems react <teams-message-link> <reaction> [options]

      ARGUMENTS:
        chat-or-channel   Chat or channel ID (19:...), chat or channel name, or a person
                          you have a 1:1 chat with
        message-id        The message ID, or the hash teems messages shows
        reaction          like, heart, laugh, surprised, sad, angry, an emoji
                          (👍 ❤️ 😂 😮 😢 😠), or a Teams reaction key (e.g. 1f440_eyes)

      OPTIONS:
        -r, --remove      Remove your reaction instead of adding it
        --dry-run         Show what would change, change nothing
        -y, --yes         Go ahead without asking
        --json            JSON output
        -q, --quiet       Suppress status output

      EXAMPLES:
        teems react "Project Discussion" 1712345678901 like
        teems react 19:abc@thread.v2 3f9a2c 👍 --yes
        teems react 19:abc@thread.v2 3f9a2c heart --remove
    HELP

    # Reaction names and emoji, as the Teams emotion keys ng.msg stores
    module Reactions
      ALIASES = {
        'thumbsup' => 'like', '+1' => 'like', "\u{1F44D}" => 'like', "\u{2764}" => 'heart',
        "\u{1F602}" => 'laugh', "\u{1F604}" => 'laugh', "\u{1F62E}" => 'surprised',
        "\u{1F622}" => 'sad', "\u{1F620}" => 'angry'
      }.freeze
      EMOJI_KEYS = MessagesDisplay::REACTION_EMOJI.to_h { |key, emoji| [emoji.delete("\u{FE0F}"), key] }
                                                  .merge(ALIASES).freeze
      KEY = /\A[a-z0-9][a-z0-9_-]*\z/

      def self.normalize(text)
        word = text.to_s.strip.delete("\u{FE0F}")
        key = EMOJI_KEYS.fetch(word) { word.downcase }
        return key if key.match?(KEY)

        raise Error, "Unknown reaction: #{text} (use like, heart, laugh, surprised, sad, angry, " \
                     'an emoji, or a Teams reaction key)'
      end

      def self.emoji(key) = MessagesDisplay::REACTION_EMOJI[key]
    end

    # A reaction to add to (or, remove: true, take off) one message
    ReactionPlan = Data.define(:conversation, :message_id, :reaction, :remove) do
      def verb = remove ? 'remove' : 'add'
      def question = "#{verb.capitalize} #{reaction} reaction"
      def api_method = :"#{verb}_reaction"
      def api_arguments = { thread_id: conversation.id, message_id: message_id, key: reaction }

      def preview_lines
        action = [verb, reaction, Reactions.emoji(reaction)].compact.join(' ')
        [['Target', conversation.label], ['Message ID', message_id], ['Action', action]]
          .map { |label, value| "#{label}:".ljust(12) + value }
      end

      def done_message
        "#{verb.capitalize.delete_suffix('e')}ed #{reaction} on message #{message_id} in #{conversation.label}"
      end

      def to_json_hash
        { action: verb, target: conversation.to_json_hash, message_id: message_id, reaction: reaction }
      end
    end

    # Add or remove a reaction on a chat or channel message (ng.msg emotions)
    class React < Base
      include Composing
      include TeamsTarget

      USAGE = 'Usage: teems react <chat-or-channel> <message-id> <reaction> [--remove] (teems react --help)'
      FLAGS = { '--remove' => :remove, '-r' => :remove, '--dry-run' => :dry_run, '--yes' => :yes,
                '-y' => :yes }.freeze

      def initialize(args, runner:)
        @options = {}
        super
      end

      def execute
        validate_options || run_react
      end

      protected

      def handle_option(arg, pending)
        return super unless FLAGS.key?(arg)

        @options[FLAGS[arg]] = true
      end

      def help_text = REACT_HELP

      private

      def run_react
        target, ref, key = prepare_react
        auth = require_auth
        return auth if auth

        apply(plan_reaction(target, ref, key))
      rescue ApiError => e
        api_error_result('Reaction failed', e)
      rescue Teems::Error => e
        error(e.message)
      end

      # [target, message ref (nil when the target is a message link), reaction key]
      def prepare_react
        target, *refs, reaction = positional_args
        raise Error, USAGE unless target && reaction && refs.length <= 1

        key = Reactions.normalize(reaction)
        check_confirmable('Changing a reaction')
        [target, refs.first, key]
      end

      def plan_reaction(target, ref, key)
        conversation = resolve_conversation(target)
        ref ||= @link_message_id or raise Error, USAGE
        ReactionPlan.new(conversation: conversation, message_id: resolve_message_ref(conversation, ref),
                         reaction: key, remove: @options[:remove] || false)
      end

      def apply(plan)
        lines = plan.preview_lines
        return dry_run_result(lines, plan.to_json_hash) if @options[:dry_run]

        confirmed = @options[:yes] || previewed_and_confirmed?(lines, plan.question)
        return error('Cancelled; nothing changed') unless confirmed

        with_token_refresh { runner.messages_api.public_send(plan.api_method, **plan.api_arguments) }
        report(plan)
      end

      def report(plan)
        if @options[:json]
          output_json(plan.to_json_hash.merge(done: true))
        else
          success(plan.done_message)
        end
        0
      end
    end
  end
end
