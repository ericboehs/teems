# frozen_string_literal: true

module Teems
  module Api
    # Sending mail through Graph. A new message is a hash of to:, cc:, bcc: (address lists),
    # subject:, body:, and html: (the body is HTML, not text). A reply or forward takes a
    # comment, which Outlook puts above the quoted original as HTML. Graph answers sendMail,
    # reply, replyAll, and forward with 202 and no body; the create* calls return the draft
    # (id, webLink) they saved in Drafts.
    # :reek:DataClump (each method is one Graph endpoint taking a message ID and a comment)
    module MailOutbox
      # Sends a new message and keeps it in Sent Items
      def send_mail(message)
        post('/v1.0/me/sendMail', body: { message: graph_message(message), saveToSentItems: true })
      end

      # Saves a new message in Drafts without sending it
      def create_draft(message)
        post('/v1.0/me/messages', body: graph_message(message), headers: prefer_header)
      end

      def reply(message_id, comment:) = answer(message_id, 'reply', comment: comment)
      def reply_all(message_id, comment:) = answer(message_id, 'replyAll', comment: comment)
      def create_reply_draft(message_id, comment:) = answer(message_id, 'createReply', comment: comment)
      def create_reply_all_draft(message_id, comment:) = answer(message_id, 'createReplyAll', comment: comment)

      def forward(message_id, to:, comment: '') = answer(message_id, 'forward', comment: comment, to: to)

      def create_forward_draft(message_id, to:, comment: '')
        answer(message_id, 'createForward', comment: comment, to: to)
      end

      # One of Graph's message actions: reply, replyAll, forward, or a create* draft of one.
      # fields: comment:, and to: (the recipients, for a forward)
      def answer(message_id, action, **fields)
        to = fields[:to]
        body = { comment: fields[:comment].to_s }
        body[:toRecipients] = recipients(to) if to
        post("#{message_path(message_id)}/#{action}", body: body, headers: prefer_header)
      end

      private

      def graph_message(message)
        to, cc, bcc, subject, body, html = message.values_at(:to, :cc, :bcc, :subject, :body, :html)
        { subject: subject, body: { contentType: html ? 'HTML' : 'Text', content: body },
          toRecipients: recipients(to), ccRecipients: recipients(cc), bccRecipients: recipients(bcc) }
      end

      def recipients(addresses) = Array(addresses).map { |address| { emailAddress: { address: address } } }
    end

    # Changes to Microsoft Graph mail messages: read state, flags, and moves between folders
    # (deleting is a move to Deleted Items, where Outlook still shows it). Sending, replying,
    # forwarding, and drafts come from MailOutbox.
    class MailActions < Client
      include MailPaths
      include MailOutbox

      # Sets message properties, e.g. { isRead: true } or { flag: { flagStatus: 'flagged' } }
      def update(message_id, changes)
        patch(message_path(message_id), body: changes, headers: prefer_header)
      end

      # Moves a message to a folder ID or well-known name ('archive', 'deleteditems')
      def move(message_id, destination)
        post("#{message_path(message_id)}/move", body: { destinationId: destination }, headers: prefer_header)
      end
    end
  end
end
