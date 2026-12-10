# frozen_string_literal: true

module Teems
  module Formatters
    TEAMS_DECK_BADGES = { 'oneOnOne' => '1:1', 'group' => 'Group', 'meeting' => 'Meeting' }.freeze

    # What every item of one deck shares: the --workspace chip and the avatar lookup
    DeckContext = Data.define(:workspace, :avatars)

    # A Teams chat as a triage-deck item; messages are its latest, newest first, and other_name
    # (the other person in an untitled 1:1) titles it when given
    TeamsDeckItem = Data.define(:chat, :messages, :other_name, :url, :context) do
      def self.aad_id(message) = message.sender_id.to_s[/(\h{8}-\h{4}-\h{4}-\h{4}-\h{12})\z/, 1]&.downcase

      # [AAD id, name] of a chat payload member, or nil without an AAD id
      def self.member(data)
        id = (data['userId'] || data['id']).to_s[/(\h{8}-\h{4}-\h{4}-\h{4}-\h{12})\z/, 1]&.downcase
        id && [id, data['displayName'] || data['friendlyName']]
      end

      def to_deck = TriageDeck.compact(**identity, at: at, **sender, **text, **prompts)

      def title
        names = [other_name, chat.display_name, chat.chat_type_label]
        names.map { |name| TriageDeck.title(name) }.find { |name| !name.empty? } || 'Teams chat'
      end

      private

      def identity
        chat_id = chat.id
        { id: TriageDeck.item_id('teams', chat_id, latest&.id), source: 'teams', title: title, chat: chat_id,
          chatType: chat.chat_type, badge: badge, workspace: context.workspace,
          unread: chat.unread?, url: url }
      end

      def badge = TEAMS_DECK_BADGES[chat.chat_type]

      def latest = messages.first

      def at = (latest&.created_at || chat.last_updated)&.iso8601

      def sender
        message = latest
        return {} unless message

        user_id = self.class.aad_id(message)
        { from: TriageDeck.from(message.sender_name), userId: user_id, avatarData: context.avatars.data_uri(user_id) }
      end

      def text
        { summary: TriageDeck.summary(latest&.content),
          body: TriageDeck.body(messages.reverse.map { |message| line(message) }) }
      end

      def line(message)
        name = TriageDeck.from(message.sender_name)
        "#{name}: #{TriageDeck.one_line(message.content, TriageDeck::LIMITS[:body])}"
      end

      def prompts
        chat_id = chat.id
        quoted = TriageDeck.quoted(title)
        draft = "Draft a Teams reply via teems in chat #{chat_id} titled #{quoted}."
        { actions: [{ label: 'Draft reply', prompt: draft },
                    { label: 'Mark read', prompt: "Mark Teams chat #{chat_id} read via teems." }],
          reply: TriageDeck.reply(title, draft,
                                  "Send this Teams reply via teems in chat #{chat_id} titled #{quoted}: {text}") }
      end
    end

    # An Outlook message as a triage-deck item; its actions take the teems short id
    OutlookDeckItem = Data.define(:message, :context) do
      def to_deck = TriageDeck.compact(**identity, **state, **sender, **text, **prompts)

      def title
        subject = TriageDeck.title(message.subject)
        subject.empty? ? '(no subject)' : subject
      end

      private

      def identity
        { id: TriageDeck.item_id('outlook', message.id), source: 'outlook', title: title,
          workspace: context.workspace, url: TriageDeck.https(message.web_link),
          messageId: message.internet_message_id.to_s.strip[/\A<(?=[^>]*@)[!-;=?-~]{3,250}>\z/] }
      end

      def state
        { badge: message.flagged ? 'Flagged' : nil, unread: !message.read?, at: message.received_at&.iso8601 }
      end

      def sender
        address = message.from[:address].to_s.strip
        { from: TriageDeck.from(message.from_label), userId: address, email: address,
          avatarData: context.avatars.data_uri(address) }
      end

      def text
        preview = message.preview
        body = message.bodyless? ? preview : message.text_body.text
        { summary: TriageDeck.summary(preview.empty? ? body : preview), body: TriageDeck.body([body.strip]) }
      end

      def prompts
        short_id = message.short_id
        quoted = TriageDeck.quoted(title)
        draft = "Draft a reply via teems mail to message #{short_id} titled #{quoted}."
        ops = [%w[Archive outlook.archive], ['Mark read', 'outlook.read'], %w[Trash outlook.trash]]
        actions = ops.map { |label, op| { label: label, direct: { op: op, id: short_id } } }
        { actions: actions << { label: 'Draft reply', prompt: draft },
          reply: TriageDeck.reply(title, draft,
                                  "Send this reply via teems mail to message #{short_id} titled #{quoted}: {text}") }
      end
    end
  end
end
