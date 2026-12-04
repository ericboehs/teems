# frozen_string_literal: true

require 'securerandom'

module Teems
  module Api
    # API wrapper for messages endpoints
    # Uses Teams ng.msg service for reading, posting, and reacting to messages
    # Requires skypeToken from authsvc exchange (not the JWT from localStorage)
    # :reek:DataClump (ng.msg addresses a message by its thread and its ID)
    class Messages < Client
      ENDPOINT = :msgservice
      EMOTIONS_PARAMS = { name: 'emotions' }.freeze
      MESSAGE_TYPES = { 'text' => 'Text', 'html' => 'RichText/Html' }.freeze

      # Get messages from a channel using ng.msg API
      def channel_messages(channel_id:, limit: 50)
        # The ng.msg API uses /v1/users/ME/conversations/{threadId}/messages
        encoded_id = URI.encode_www_form_component(channel_id)
        get("/v1/users/ME/conversations/#{encoded_id}/messages",
            params: { pageSize: limit, view: 'msnp24Equivalent|supportsMessageProperties' })
      end

      # Get messages from a chat using ng.msg API
      def chat_messages(chat_id:, limit: 50)
        encoded_id = URI.encode_www_form_component(chat_id)
        get("/v1/users/ME/conversations/#{encoded_id}/messages",
            params: { pageSize: limit, view: 'msnp24Equivalent|supportsMessageProperties' })
      end

      # Get a page of messages for sync, with pagination support.
      # Returns the full response hash including _metadata for pagination.
      #
      # When backward_link is provided, follows it directly to get older messages.
      # Otherwise builds a request with startTime for time-range filtering.
      #
      # The ng.msg API returns newest-first with _metadata.backwardLink for older pages.
      def chat_messages_page(chat_id:, limit: 200, **pagination)
        backward_link = pagination[:backward_link]
        return get(backward_link, params: {}) if backward_link

        encoded_id = URI.encode_www_form_component(chat_id)
        params = messages_page_params(limit, pagination[:start_time])
        get("/v1/users/ME/conversations/#{encoded_id}/messages", params: params)
      end

      # Get a single message by ID
      def message(thread_id:, message_id:)
        encoded_id = URI.encode_www_form_component(thread_id)
        get("/v1/users/ME/conversations/#{encoded_id}/messages/#{message_id}")
      end

      # Get replies to a message
      def replies(thread_id:, message_id:, limit: 50)
        encoded_id = URI.encode_www_form_component(thread_id)
        get("/v1/users/ME/conversations/#{encoded_id}/messages/#{message_id}/replies",
            params: { pageSize: limit })
      end

      # Posts a message to a chat or channel. reply_to (a channel post's message ID) puts it in
      # that post's thread, which ng.msg addresses as "<thread>;messageid=<post>". content_type
      # 'html' sends content as Teams rich text (RichText/Html), 'text' (the default) as plain
      # text; subject: titles a new channel post. Returns ng.msg's answer (OriginalArrivalTime)
      # plus the clientmessageid sent.
      def send_message(thread_id:, content:, **options)
        reply_to = options[:reply_to]
        conversation = reply_to ? "#{thread_id};messageid=#{reply_to}" : thread_id
        body = message_body(content, options.fetch(:content_type, 'text'), options[:subject])
        response = post("#{conversation_path(conversation)}/messages", body: body)
        { 'clientmessageid' => body[:clientmessageid] }.merge(response)
      end

      # Adds a reaction (emotion key such as 'like' or 'heart') to a message
      def add_reaction(thread_id:, message_id:, key:)
        put(emotions_path(thread_id, message_id), params: EMOTIONS_PARAMS,
                                                  body: { emotions: { key: key, value: now_ms.to_s } })
      end

      # Removes your reaction: ng.msg takes a DELETE naming the key in the body
      def remove_reaction(thread_id:, message_id:, key:)
        delete(emotions_path(thread_id, message_id), params: EMOTIONS_PARAMS, body: { emotions: { key: key } })
      end

      private

      def conversation_path(thread_id) = "/v1/users/ME/conversations/#{URI.encode_www_form_component(thread_id)}"

      def emotions_path(thread_id, message_id)
        "#{conversation_path(thread_id)}/messages/#{URI.encode_www_form_component(message_id)}/properties"
      end

      def message_body(content, content_type, subject)
        type = MESSAGE_TYPES.fetch(content_type) { raise ArgumentError, "Unknown content type: #{content_type}" }
        body = { content: content, messagetype: type, contenttype: 'text', clientmessageid: client_message_id }
        subject ? body.merge(properties: { subject: subject }) : body
      end

      # Teams' web client sends a random numeric ID so a retried post is not shown twice
      def client_message_id = SecureRandom.random_number(10**18).to_s

      def now_ms = (Time.now.to_f * 1000).to_i

      def messages_page_params(limit, start_time)
        { pageSize: limit, view: 'msnp24Equivalent|supportsMessageProperties' }.tap do |params|
          params[:startTime] = (start_time.to_f * 1000).to_i if start_time
        end
      end
    end
  end
end
