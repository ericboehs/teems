# frozen_string_literal: true

module Teems
  module Commands
    # `teems mail list --deck`: one triage-deck item per message. Read-only: nothing is marked read.
    module MailDeck
      include DeckOutput

      DECK_FIELDS = (Api::Mail::LIST_FIELDS + %w[bodyPreview webLink internetMessageId]).freeze

      private

      def show_mail_deck(folder, count)
        count = [count, Formatters::TriageDeck::MAX_ITEMS].min
        messages = mail_api.messages(folder: mail_folders.resolve_id(folder), count: count, only: only_filters,
                                     fields: DECK_FIELDS)
        id_cache.remember(messages)
        context = deck_context
        items = messages.map { |message| Formatters::OutlookDeckItem.new(message, context).to_deck }
        print_deck('teems mail unread', items)
      end
    end
  end
end
