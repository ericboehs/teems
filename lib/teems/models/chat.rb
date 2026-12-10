# frozen_string_literal: true

module Teems
  module Models
    CHAT_TYPE_LABELS = {
      'oneOnOne' => '1:1 Chat', 'group' => 'Group Chat', 'meeting' => 'Meeting Chat',
      'channel' => 'Channel', 'space' => 'Space'
    }.freeze

    # Represents a chat (1:1, group, or meeting chat)
    Chat = Data.define(:id, :topic, :chat_type, :created_at, :last_updated, :unread, :favorite, :pinned) do
      def self.from_api(data)
        # Handle both Graph API format and ng.msg format
        if data['threadProperties']
          from_ngmsg(data)
        else
          from_graph(data)
        end
      end

      def self.from_graph(data)
        new(
          id: data['id'],
          topic: data['topic'],
          chat_type: data['chatType'],
          created_at: parse_time(data['createdDateTime']),
          last_updated: parse_time(data['lastUpdatedDateTime']),
          unread: false, favorite: false, pinned: false
        )
      end

      def self.from_ngmsg(data)
        id = data['id']
        props = data['properties'] || {}
        new(
          id: id,
          last_updated: parse_time(props['lastimreceivedtime']),
          **ngmsg_thread(id, data['threadProperties'] || {}),
          **ngmsg_status(props, data['lastMessage'])
        )
      end

      def self.ngmsg_thread(id, thread_props)
        { topic: thread_props['topic'] || thread_props['spaceThreadTopic'],
          chat_type: ngmsg_chat_type(id, thread_props),
          created_at: parse_time(thread_props['createdat']) }
      end

      def self.ngmsg_status(props, last_message)
        horizon = props['consumptionhorizon']
        last_msg_id = last_message&.dig('id')
        {
          unread: horizon && last_msg_id ? horizon.split(';').first.to_i < last_msg_id.to_i : false,
          favorite: props['favorite'] == 'true',
          pinned: props['ispinned'] == 'true'
        }
      end

      # ng.msg reports 1:1 chats with threadType 'chat', like group chats. They are marked by
      # productThreadType 'OneToOneChat' and a "19:<user>_<user>@unq.gbl.spaces" ID.
      def self.ngmsg_chat_type(id, thread_props)
        one_on_one = thread_props['productThreadType'] == 'OneToOneChat' || id.to_s.end_with?('@unq.gbl.spaces')
        one_on_one ? 'oneOnOne' : normalize_chat_type(thread_props['threadType'])
      end

      # Normalize ng.msg threadType to a consistent chat type.
      # ng.msg uses: 'chat' (group), 'meeting', 'topic' (channel), 'space'
      # Normalized to: 'group', 'meeting', 'channel', 'space'
      def self.normalize_chat_type(type)
        case type&.downcase
        when 'chat' then 'group'
        when 'meeting' then 'meeting'
        when 'topic' then 'channel'
        when 'space' then 'space'
        else type
        end
      end

      def self.parse_time(time_str)
        return nil unless time_str

        Time.parse(time_str)
      rescue ArgumentError
        nil
      end

      def display_name
        topic.to_s.empty? ? chat_type_label : topic
      end

      def chat_type_label = CHAT_TYPE_LABELS.fetch(chat_type, chat_type)

      # What sync uses to name and place the chat's directory
      def sync_identity = { chat_id: id, display_name: display_name, chat_type: chat_type }

      def unread? = unread
      def favorite? = favorite
      def pinned? = pinned

      def one_on_one?
        chat_type == 'oneOnOne'
      end

      def untitled_one_on_one? = one_on_one? && topic.to_s.strip.empty?

      def group?
        chat_type == 'group'
      end

      def meeting?
        chat_type == 'meeting'
      end

      def channel?
        chat_type == 'channel'
      end

      def space?
        chat_type == 'space'
      end

      def to_s
        display_name
      end
    end
  end
end
