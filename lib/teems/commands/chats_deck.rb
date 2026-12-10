# frozen_string_literal: true

module Teems
  module Commands
    # `teems chats --deck`: one triage-deck item per chat, built from its latest messages.
    # Read-only: nothing is marked read.
    module ChatsDeck
      include DeckOutput

      DECK_MESSAGES = 5

      private

      def render_chat_deck(chats, raw_chats)
        web_urls = raw_chats.to_h { |data| [data['id'], data['webUrl']] }
        items = deck_chats(chats).map { |chat| chat_deck_item(chat, web_urls[chat.id]).to_deck }
        print_deck('teems unread', items.sort_by { |item| -deck_time(item[:at]) })
      end

      def deck_chats(chats) = chats.select { |chat| Formatters::TEAMS_DECK_BADGES.key?(chat.chat_type) }

      def deck_time(iso) = iso ? Time.iso8601(iso).to_f : 0.0

      def chat_deck_item(chat, web_url)
        chat_id = chat.id
        messages = deck_chat_messages(chat_id)
        other = deck_other_person(messages) if chat.untitled_one_on_one?
        url = Formatters::TriageDeck.https(web_url) || "https://teams.microsoft.com/l/chat/#{chat_id}/0"
        Formatters::TeamsDeckItem.new(chat: chat, messages: messages, other_name: other, url: url,
                                      context: deck_context)
      end

      def deck_chat_messages(chat_id)
        response = with_token_refresh { runner.messages_api.chat_messages(chat_id: chat_id, limit: DECK_MESSAGES) }
        deck_newest(response['messages'] || response['value'] || [])
      rescue ApiError => e
        warn("Could not fetch messages for chat #{chat_id}: #{e.message}")
        []
      end

      def deck_newest(data)
        messages = data.map { |item| Models::Message.from_api(item) }.reject(&:system_message?)
        messages.sort_by { |message| -message.created_at.to_f }.first(DECK_MESSAGES)
      end

      def deck_other_person(messages)
        me = deck_my_id
        messages.find { |message| Formatters::TeamsDeckItem.aad_id(message) != me }&.sender_name
      end

      def deck_my_id
        return @deck_my_id if defined?(@deck_my_id)

        @deck_my_id = begin
          with_token_refresh { runner.users_api.me }.id.to_s.downcase
        rescue ApiError
          nil
        end
      end
    end
  end
end
