# frozen_string_literal: true

require 'test_helper'

# Posting messages and reacting to them through ng.msg
# rubocop:disable Metrics/MethodLength, Metrics/AbcSize
class MessagesWriteApiTest < Minitest::Test
  CHAT = '19:abc@thread.v2'
  CHANNEL = '19:chan@thread.tacv2'

  def setup
    @client = MockApiClient.new
    @api = Teems::Api::Messages.new(@client, mock_account)
  end

  def call = @client.calls.last

  def test_send_plain_text
    @client.stub('/messages', { 'OriginalArrivalTime' => 1_712_345_678_901 })
    result = @api.send_message(thread_id: CHAT, content: "Hello\nthere")
    body = call[:body]

    assert_equal :post, call[:method]
    assert_equal '/v1/users/ME/conversations/19%3Aabc%40thread.v2/messages', call[:path]
    assert_equal "Hello\nthere", body[:content]
    assert_equal 'Text', body[:messagetype]
    assert_equal 'text', body[:contenttype]
    assert_match(/\A\d+\z/, body[:clientmessageid])
    refute body.key?(:properties)
    assert_equal body[:clientmessageid], result['clientmessageid']
    assert_equal 1_712_345_678_901, result['OriginalArrivalTime']
  end

  def test_send_html_with_subject
    @api.send_message(thread_id: CHANNEL, content: '<b>Hi</b>', subject: 'News', content_type: 'html')

    assert_equal 'RichText/Html', call[:body][:messagetype]
    assert_equal({ subject: 'News' }, call[:body][:properties])
  end

  def test_send_reply_posts_to_the_thread
    @api.send_message(thread_id: CHANNEL, content: 'Agreed', reply_to: '1712345678901')

    assert_equal '/v1/users/ME/conversations/19%3Achan%40thread.tacv2%3Bmessageid%3D1712345678901/messages',
                 call[:path]
  end

  def test_send_rejects_unknown_content_type
    assert_raises(ArgumentError) { @api.send_message(thread_id: CHAT, content: 'x', content_type: 'md') }
    assert_empty @client.calls
  end

  def test_add_reaction
    before = (Time.now.to_f * 1000).to_i
    @api.add_reaction(thread_id: CHAT, message_id: '1712345678901', key: 'like')
    emotions = call[:body][:emotions]

    assert_equal :put, call[:method]
    assert_equal '/v1/users/ME/conversations/19%3Aabc%40thread.v2/messages/1712345678901/properties', call[:path]
    assert_equal({ name: 'emotions' }, call[:params])
    assert_equal 'like', emotions[:key]
    assert_operator emotions[:value].to_i, :>=, before
    assert_kind_of String, emotions[:value]
  end

  def test_remove_reaction
    @api.remove_reaction(thread_id: CHAT, message_id: '1712345678901', key: 'heart')

    assert_equal :delete, call[:method]
    assert_equal '/v1/users/ME/conversations/19%3Aabc%40thread.v2/messages/1712345678901/properties', call[:path]
    assert_equal({ name: 'emotions' }, call[:params])
    assert_equal({ emotions: { key: 'heart' } }, call[:body])
  end
end
# rubocop:enable Metrics/MethodLength, Metrics/AbcSize
