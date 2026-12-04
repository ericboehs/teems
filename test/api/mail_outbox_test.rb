# frozen_string_literal: true

require 'test_helper'

# Sending, replying, forwarding, and drafts through Graph (Api::MailOutbox in MailActions)
class MailOutboxApiTest < Minitest::Test
  ID = 'id/with+chars'
  PATH = '/v1.0/me/messages/id%2Fwith%2Bchars'

  def setup
    @client = MockApiClient.new
    @api = Teems::Api::MailActions.new(@client, mock_account)
  end

  def call = @client.calls.last

  def new_message(**overrides)
    { to: ['a@example.com'], cc: ['c@example.com'], bcc: [], subject: 'Hi', body: 'Hello', html: false,
      **overrides }
  end

  def test_send_mail
    @api.send_mail(**new_message)

    assert_equal [:post, '/v1.0/me/sendMail'], call.values_at(:method, :path)
    sent = call[:body]

    assert sent[:saveToSentItems]
    assert_equal({ subject: 'Hi', body: { contentType: 'Text', content: 'Hello' },
                   toRecipients: [{ emailAddress: { address: 'a@example.com' } }],
                   ccRecipients: [{ emailAddress: { address: 'c@example.com' } }], bccRecipients: [] },
                 sent[:message])
  end

  def test_send_mail_html_with_missing_lists
    @api.send_mail(to: ['a@example.com'], subject: 'Hi', body: '<p>Hi</p>', html: true)
    sent = call[:body][:message]

    assert_equal 'HTML', sent[:body][:contentType]
    assert_empty sent[:ccRecipients]
    assert_empty sent[:bccRecipients]
  end

  def test_create_draft
    @client.stub('/v1.0/me/messages', { 'id' => 'draft-1', 'webLink' => 'https://outlook/x' })
    result = @api.create_draft(**new_message(bcc: ['b@example.com']))

    assert_equal [:post, '/v1.0/me/messages'], call.values_at(:method, :path)
    assert_equal [{ emailAddress: { address: 'b@example.com' } }], call[:body][:bccRecipients]
    assert_equal 'IdType="ImmutableId"', call[:headers]['Prefer']
    assert_equal 'draft-1', result['id']
  end

  def test_reply_and_reply_all
    @api.reply(ID, comment: 'Thanks')

    assert_equal ["#{PATH}/reply", { comment: 'Thanks' }], call.values_at(:path, :body)
    @api.reply_all(ID, comment: 'Thanks all')

    assert_equal ["#{PATH}/replyAll", { comment: 'Thanks all' }], call.values_at(:path, :body)
  end

  def test_reply_drafts
    @api.create_reply_draft(ID, comment: 'Draft')

    assert_equal "#{PATH}/createReply", call[:path]
    @api.create_reply_all_draft(ID, comment: 'Draft')

    assert_equal ["#{PATH}/createReplyAll", { comment: 'Draft' }], call.values_at(:path, :body)
  end

  def test_forward_and_forward_draft
    @api.forward(ID, to: ['x@example.com'], comment: 'FYI')

    recipients = [{ emailAddress: { address: 'x@example.com' } }]

    assert_equal ["#{PATH}/forward", { comment: 'FYI', toRecipients: recipients }],
                 call.values_at(:path, :body)
    @api.create_forward_draft(ID, to: ['x@example.com'])

    assert_equal "#{PATH}/createForward", call[:path]
    assert_equal '', call[:body][:comment]
  end
end
