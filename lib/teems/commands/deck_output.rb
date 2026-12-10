# frozen_string_literal: true

module Teems
  module Commands
    # Shared by `teems chats --deck` and `teems mail list --deck`: prints the triage-deck spec
    # as the only stdout, with warnings on stderr
    module DeckOutput
      private

      def print_deck(title, items)
        max = Formatters::TriageDeck::MAX_ITEMS
        count = items.size
        warn("--deck shows the newest #{max} of #{count} items") if count > max
        output.puts(JSON.generate(Formatters::TriageDeck.spec(title, items)))
        0
      end

      def deck_context
        @deck_context ||= Formatters::DeckContext.new(
          workspace: deck_workspace(@options[:workspace]),
          avatars: Services::DeckAvatars.new(runner.avatar_cache, runner.users_api)
        )
      end

      def deck_workspace(name)
        return nil unless name

        label = Formatters::TriageDeck.workspace(name)
        label || warn("Ignoring --workspace #{name.inspect}: use 1-40 letters, digits, spaces, dots, dashes " \
                      'or underscores')
        label
      end
    end
  end
end
