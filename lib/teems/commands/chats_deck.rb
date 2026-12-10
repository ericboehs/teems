# frozen_string_literal: true

module Teems
  module Commands
    # `teems chats --deck`: one triage-deck item per chat, built from its latest messages.
    # Read-only: nothing is marked read.
    module ChatsDeck
      include DeckOutput

      DECK_MESSAGES = 5
      DECK_CHAT_ID = /\A19:[A-Za-z0-9_.:@-]+\z/

      private

      def render_chat_deck(chats, raw_chats)
        eligible = deck_chats(chats)
        print_deck(chat_deck_title, chat_deck_items(eligible, raw_chats), total: eligible.size)
      end

      def chat_deck_items(eligible, raw_chats)
        raw = raw_chats.to_h { |data| [data['id'], data] }
        items = eligible.first(Formatters::TriageDeck::MAX_ITEMS).map do |chat|
          chat_deck_item(chat, raw[chat.id] || {}).to_deck
        end
        items.sort_by { |item| -deck_time(item[:at]) }
      end

      def chat_deck_title
        filters = { unread: 'unread', favorites: 'favorite', pinned: 'pinned' }.filter_map do |key, word|
          word if @options[key]
        end
        ['teems', *filters, 'chats'].join(' ')
      end

      def deck_chats(chats)
        chats.select { |chat| Formatters::TEAMS_DECK_BADGES.key?(chat.chat_type) && DECK_CHAT_ID.match?(chat.id) }
             .sort_by { |chat| -chat.last_updated.to_f }
      end

      def deck_time(iso) = iso ? Time.iso8601(iso).to_f : 0.0

      def chat_deck_item(chat, data)
        chat_id = chat.id
        messages = deck_chat_messages(chat_id)
        other = deck_other_person(messages, data['members']) if chat.untitled_one_on_one?
        url = Formatters::TriageDeck.https(data['webUrl']) || "https://teams.microsoft.com/l/chat/#{chat_id}/0"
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

      def deck_other_person(messages, members)
        me = deck_my_id
        return nil if me.to_s.empty?

        deck_people(messages, members).find { |id, name| id != me && !name.to_s.strip.empty? }&.last
      end

      # [AAD id, name] of the senders, newest first, then of the chat's members
      def deck_people(messages, members)
        messages.map { |message| [Formatters::TeamsDeckItem.aad_id(message), message.sender_name] } +
          Array(members).filter_map { |member| Formatters::TeamsDeckItem.member(member) }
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
