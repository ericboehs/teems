# frozen_string_literal: true

module Teems
  module Commands
    # Escapes for a plain-text comment that Outlook reads as HTML (constants set inside
    # Data.define's block would land on Commands anyway)
    MAIL_HTML_ESCAPES = { '&' => '&amp;', '<' => '&lt;', '>' => '&gt;', '"' => '&quot;', "'" => '&#39;' }.freeze

    # A message about to leave: new (send, draft), or answering an original (reply,
    # reply-all, forward). draft: saved in Drafts instead of sent.
    MailOutgoing = Data.define(:action, :draft, :to, :cc, :bcc, :subject, :body, :html, :original) do
      def new_message? = !original

      def message_fields = { to: to, cc: cc, bcc: bcc, subject: subject, body: body, html: html }

      # Outlook puts a reply or forward comment above the quoted original as HTML
      def comment = html ? body : body.gsub(/[&<>"']/, MAIL_HTML_ESCAPES).gsub("\n", "<br>\n")

      # Graph's action: reply, replyAll, or forward, or createReply... for a draft
      def graph_action
        name = { 'reply' => 'reply', 'reply-all' => 'replyAll', 'forward' => 'forward' }.fetch(action)
        draft ? "create#{name[0].upcase}#{name[1..]}" : name
      end

      # Sends (or saves) it through Api::MailActions
      def deliver_with(actions)
        return actions.public_send(draft ? :create_draft : :send_mail, message_fields) if new_message?

        actions.answer(original.id, graph_action, comment: comment, to: action == 'forward' ? to : nil)
      end

      def preview_rows
        about = original && "#{original.subject} (from #{original.from_display})"
        [[action == 'forward' ? 'Forwarding' : 'Replying to', about], ['To', joined(to) || '(nobody yet)'],
         ['Cc', joined(cc)], ['Bcc', joined(bcc)], ['Subject', subject], ['Format', html ? 'HTML' : nil],
         ['Save as', draft ? 'draft (not sent)' : nil]]
      end

      def body_label = new_message? ? 'Body' : 'Comment'

      def done_message = "#{action == 'forward' ? 'Forwarded' : 'Sent'}: #{subject} to #{to.join(', ')}"

      # What --json adds once it went: sent, or the saved draft's ID and Outlook link
      def result_hash(response)
        return { sent: true } unless draft

        id, link = response.values_at('id', 'webLink')
        { sent: false, draft_id: id, web_link: link }
      end

      def to_json_hash
        { action: action, draft: draft, **message_fields,
          original: original && { id: original.id, subject: original.subject, from: original.from_display } }
      end

      private

      def joined(list) = list.empty? ? nil : list.join(', ')
    end

    # The arguments of send, draft, reply, reply-all, and forward for `teems mail`, checked before
    # anything is fetched, and the MailOutgoing they make
    module MailOutgoingBuilder
      USAGE = {
        'send' => 'teems mail send --to ADDR --subject TEXT [<body> | --stdin]',
        'draft' => 'teems mail draft [--to ADDR] [--subject TEXT] [<body> | --stdin]',
        'reply' => 'teems mail reply <id> [<body> | --stdin] [--draft]',
        'reply-all' => 'teems mail reply-all <id> [<body> | --stdin] [--draft]',
        'forward' => 'teems mail forward <id> --to ADDR [<body> | --stdin] [--draft]'
      }.freeze
      ADDRESS = /\A[^@\s,]+@[^@\s,]+\z/
      # Options each action refuses. --draft only makes sense on an action that can also send
      # (reply, reply-all, forward); mail send always sends, and mail draft always saves one,
      # so --draft on either is refused rather than silently accepted or ignored.
      REFUSED = { 'reply' => %i[to cc bcc], 'reply-all' => %i[to cc bcc], 'forward' => %i[cc bcc],
                  'send' => %i[draft], 'draft' => %i[draft] }.freeze
      BODY_REQUIRED = %w[send reply reply-all].freeze
      PREFIXES = { 'reply' => 'RE: ', 'reply-all' => 'RE: ', 'forward' => 'FW: ' }.freeze

      # To and Cc for a reply to all: the sender and everyone else on the message, but you
      # (compared by both your mail address and userPrincipalName; some senders show one or
      # the other on `from`). A blank address (a system sender, or a bad mailbox record) is
      # dropped rather than carried through as an empty recipient.
      def self.reply_all_recipients(original, signed_in_user)
        mine = [signed_in_user.email, signed_in_user.user_principal_name]
        to = compact_addresses([original.from[:address], *addresses_but(original.to, mine)].uniq)
        [to, compact_addresses(addresses_but(original.cc, mine))]
      end

      def self.addresses_but(entries, mine)
        entries.map { |entry| entry[:address] }.reject { |address| mine?(address, mine) }
      end

      def self.mine?(address, mine) = mine.any? { |own| own.to_s.casecmp?(address.to_s) }

      def self.compact_addresses(list) = list.reject { |address| address.to_s.strip.empty? }

      private

      def mail_action = positional_args.first
      def drafting? = mail_action == 'draft' || @options[:draft] || false
      def answering? = PREFIXES.key?(mail_action)
      def mail_usage = "Usage: #{USAGE.fetch(mail_action)}"

      # The body (read once: a retry after a token refresh reuses it), after the options are checked
      def outgoing_body
        @outgoing_body ||= begin
          check_outgoing_options
          inline = body_argument
          !drafting? && BODY_REQUIRED.include?(mail_action) ? compose_body(inline) : optional_body(inline)
        end
      end

      def body_argument
        args = positional_args.drop(answering? ? 2 : 1)
        raise Error, mail_usage if args.length > 1 || (answering? && !positional_args[1])

        args.first
      end

      def check_outgoing_options
        refused = REFUSED.fetch(mail_action, []).find { |key| @options.key?(key) }
        raise Error, "--#{refused} does not go with mail #{mail_action}" if refused
        raise Error, mail_usage if missing_required?
      end

      # send needs --to and --subject, forward --to
      def missing_required?
        action = mail_action
        return false unless %w[send forward].include?(action)

        addresses(:to).empty? || (action == 'send' && subject.to_s.strip.empty?)
      end

      # --to, --cc, and --bcc repeat and take comma-separated lists
      def addresses(key)
        list = Array(@options[key]).flat_map { |value| value.split(',') }.map(&:strip).reject(&:empty?)
        bad = list.find { |address| !address.match?(ADDRESS) }
        raise Error, "Not an email address: #{bad.inspect}" if bad

        list
      end

      # --subject is also a rules condition, so it is stored repeatable; the last one counts
      def subject = Array(@options[:subject]).last

      def new_outgoing
        outgoing(to: addresses(:to), cc: addresses(:cc), bcc: addresses(:bcc), subject: subject.to_s, original: nil)
      end

      def answering_outgoing
        original = mail_api.message(resolve_message_id(positional_args[1]))
        to, cc = answer_recipients(original)
        outgoing(to: to, cc: cc, bcc: [], subject: answer_subject(original.subject), original: original)
      end

      def outgoing(fields)
        MailOutgoing.new(action: mail_action, draft: drafting?, body: outgoing_body, html: @options[:html] || false,
                         **fields)
      end

      # [To, Cc]: a reply goes to the sender, a reply to all also to everyone else on it, a forward to --to
      def answer_recipients(original)
        case mail_action
        when 'forward' then [addresses(:to), []]
        when 'reply' then [MailOutgoingBuilder.compact_addresses([original.from[:address]]), []]
        else MailOutgoingBuilder.reply_all_recipients(original, runner.users_api.me)
        end
      end

      def answer_subject(original_subject)
        prefix = PREFIXES.fetch(mail_action)
        text = original_subject.to_s
        text.downcase.start_with?(prefix.downcase) ? text : "#{prefix}#{text}"
      end
    end

    # send, draft, reply, reply-all, and forward for `teems mail`. What goes out is previewed
    # (recipients, subject, body, and the original for a reply or forward) and needs a "y" at
    # the prompt or --yes; --dry-run previews it and sends nothing. Saving a draft (draft, or
    # --draft) sends nothing, so it goes ahead without asking.
    module MailSending
      include Composing
      include MailOutgoingBuilder

      SUBCOMMANDS = { 'send' => :mail_send, 'draft' => :mail_send, 'reply' => :mail_answer,
                      'reply-all' => :mail_answer, 'forward' => :mail_answer }.freeze
      QUESTIONS = { 'send' => 'Send this email', 'reply' => 'Send this reply', 'reply-all' => 'Send this reply to all',
                    'forward' => 'Forward this email' }.freeze

      private

      # Run before signing in: the arguments, the body, and whether anyone can confirm
      def prepare_sending
        outgoing_body
        check_confirmable('Sending mail') unless drafting?
      end

      def mail_send = deliver_mail(new_outgoing)
      def mail_answer = deliver_mail(answering_outgoing)

      def deliver_mail(outgoing)
        lines = preview_lines(outgoing.preview_rows, body_label: outgoing.body_label, body: outgoing.body)
        return dry_run_result(lines, outgoing.to_json_hash) if @options[:dry_run]
        return error('Cancelled; nothing sent') unless mail_confirmed?(outgoing, lines)

        mail_report(outgoing, outgoing.deliver_with(runner.mail_actions))
      end

      # Kept for the retry after a token refresh, so the question is not asked twice
      def mail_confirmed?(outgoing, lines)
        return true if outgoing.draft || @options[:yes]

        @mail_confirmed ||= previewed_and_confirmed?(lines, QUESTIONS.fetch(outgoing.action))
      end

      def mail_report(outgoing, response)
        draft = outgoing.draft
        return json_result(outgoing.to_json_hash.merge(outgoing.result_hash(response))) if @options[:json]
        return draft_saved(response) if draft

        success(outgoing.done_message)
        0
      end

      def draft_saved(response)
        success('Saved to Drafts (not sent)')
        link = response['webLink']
        info("Open it: #{link}") if link
        0
      end
    end
  end
end
