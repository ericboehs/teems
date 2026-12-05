# frozen_string_literal: true

module Teems
  module Commands
    # A chat or channel to post in, as `teems send` and `teems react` resolve it
    Conversation = Data.define(:id, :name, :kind) do
      def self.from_chat(chat)
        id = chat.id
        name = Support::ControlChars.strip(chat.display_name.to_s)
        new(id: id, name: name.empty? ? id : name, kind: chat.chat_type.to_s)
      end

      # Channel posts have reply threads; chats do not
      def channel? = kind == 'channel' || id.end_with?('@thread.tacv2', '@thread.skype')
      def label = "#{name} (#{id})"
      def to_json_hash = { id: id, name: name, kind: kind }
    end

    # Resolving `teems send` and `teems react` targets: a chat or channel ID (19:...), a Teams
    # message link, a chat or channel name as `teems chats` shows it, or a person you have a
    # 1:1 chat with. Messages are their ID or the short hash `teems messages` prints.
    module TeamsTarget
      include ChatsParsing

      CONVERSATION_ID = /\A\d+:\S+\z/
      MESSAGE_ID = /\A\d{7,}\z/
      SHORT_HASH = /\A\h{4,6}\z/
      LOOKUP_LIMIT = 200
      MAX_LISTED = 5

      # The one chat matching name, or an error saying there are none or several
      def self.only_match(matches, name)
        return matches.first if matches.one?
        raise Error, "No chat or channel matches \"#{name}\" (see teems chats; or pass an ID)" if matches.empty?

        listed = matches.first(MAX_LISTED).map { |chat| "#{chat.display_name} (#{chat.id})" }
        raise Error, "\"#{name}\" matches #{matches.length} chats: #{listed.join(', ')}; pass an ID"
      end

      def self.short_hash_prefix(ref)
        return ref.downcase if ref.match?(SHORT_HASH)

        raise Error, "Unknown message ID: #{ref} (use its ID or the hash teems messages shows)"
      end

      def self.only_message_id(ids, prefix, name)
        return ids.first if ids.one?
        raise Error, "No recent message in #{name} has hash #{prefix}" if ids.empty?

        raise Error, "Hash #{prefix} matches #{ids.length} messages; give more of it or the full ID"
      end

      private

      # A link's message ID is kept in @link_message_id
      def resolve_conversation(token)
        return conversation_from_link(token) if token.start_with?('https://')
        return conversation_by_id(token) if token.match?(CONVERSATION_ID)

        conversation_by_name(token)
      end

      def conversation_from_link(url)
        link = Services::TeamsUrlParser.parse(url) or raise Error, "Not a Teams message link: #{url}"
        @link_message_id = link.message_id
        conversation_by_id(link.conversation_id)
      end

      def conversation_by_id(id)
        data = with_token_refresh { runner.chats_api.get_chat(chat_id: id) }
        Conversation.from_chat(Models::Chat.from_api(data).with(id: id))
      rescue ApiError => e
        raise unless e.not_found?

        raise Error, "No chat or channel with ID #{id}"
      end

      def conversation_by_name(name)
        response = with_token_refresh { runner.chats_api.list(limit: LOOKUP_LIMIT) }
        chats = parse_all_chats(response['conversations'] || [])
        matches = topic_matches(chats, name.downcase)
        matches = one_on_one_matches(chats, name) if matches.empty?
        Conversation.from_chat(TeamsTarget.only_match(matches.uniq(&:id), name))
      end

      # Chats with a name: exact names first (a channel also answers to its name without the
      # team), then any name containing the one wanted
      def topic_matches(chats, wanted)
        named = named_chats(chats).select { |_chat, full, _short| full.include?(wanted) }
        exact, partial = named.partition { |_chat, full, short| [full, short].include?(wanted) }
        (exact.empty? ? partial : exact).map(&:first)
      end

      # [chat, lowercased name, the name without a team] for the chats that have a name
      def named_chats(chats)
        chats.reject { |chat| chat.topic.to_s.empty? }.map do |chat|
          name = chat.display_name.downcase
          [chat, name, name.split(' -> ').last]
        end
      end

      # 1:1 chat IDs hold both people's object IDs, so a person found in the directory finds the chat
      def one_on_one_matches(chats, name)
        people = with_token_refresh { runner.users_api.search(name) }.select(&:id)
        one_on_ones = chats.select(&:one_on_one?)
        people.flat_map { |person| chats_with(one_on_ones, person) }
      end

      def chats_with(chats, person)
        id = person.id
        topic = "1:1 with #{person.best_name}"
        chats.select { |chat| chat.id.include?(id) }.map { |chat| chat.with(topic: topic) }
      end

      def resolve_message_ref(conversation, ref)
        return ref if ref.match?(MESSAGE_ID)

        message_by_hash(conversation, TeamsTarget.short_hash_prefix(ref))
      end

      def message_by_hash(conversation, prefix)
        response = with_token_refresh do
          runner.messages_api.chat_messages(chat_id: conversation.id, limit: LOOKUP_LIMIT)
        end
        TeamsTarget.only_message_id(hash_matches(response, prefix), prefix, conversation.name)
      end

      def hash_matches(response, prefix)
        messages = Array(response['messages']).map { |data| Models::Message.from_api(data) }
        messages.select { |message| message.short_hash.start_with?(prefix) }.map(&:id).uniq
      end
    end
  end
end
