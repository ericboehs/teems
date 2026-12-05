# frozen_string_literal: true

require 'test_helper'
require_relative 'teams_write_helpers'

# `teems send`: resolving the target, previewing, confirming, and posting.
# CLI scenarios keep stubbed responses, output and request assertions together.
# rubocop:disable Metrics/MethodLength, Metrics/AbcSize, Metrics/ClassLength
class SendCommandTest < Minitest::Test
  include TeamsWriteHelpers

  def run_send(args, stubs: { CHAT_PATH => chat_data }, **)
    run_command(Teems::Commands::Send, args, stubs: stubs, **)
  end

  def posts = writes.select { |call| call[:method] == :post }

  def test_help
    result = run_send(['--help'])

    assert_equal 0, result[:code]
    assert_includes result[:stdout], 'teems send <chat-or-channel> [<message>]'
  end

  def test_usage_errors
    assert_includes run_send([])[:stderr], 'Usage: teems send'
    assert_includes run_send([CHAT, 'a', 'b'])[:stderr], 'Usage: teems send'
    assert_equal 1, run_send(['--bogus'])[:code]
  end

  def test_refuses_without_a_terminal_before_any_request_or_preview
    result = run_send([CHAT, 'Hello'])

    assert_equal 1, result[:code]
    assert_includes result[:stderr], 'Sending a Teams message needs --yes without a terminal'
    refute_includes result[:stderr], 'Target:'
    assert_empty result[:stdout]
    assert_empty @api.calls
  end

  def test_refuses_in_no_interactive_mode_even_at_a_terminal
    $stdin = FakeTerminal.new("y\n")
    result = run_send([CHAT, 'Hello'], no_interactive: true)

    assert_equal 1, result[:code]
    assert_includes result[:stderr], 'Sending a Teams message needs --yes in --no-interactive mode'
    assert_empty @api.calls
  end

  def test_stdin_body_needs_yes
    $stdin = StringIO.new('Hello')
    result = run_send([CHAT, '--stdin'])

    assert_equal 1, result[:code]
    assert_includes result[:stderr], 'needs --yes when the body comes from --stdin'
    assert_empty @api.calls
  end

  def test_dry_run_previews_and_posts_nothing
    result = run_send([CHAT, "Hello\nworld", '--dry-run'])

    assert_equal 0, result[:code]
    assert_includes result[:stdout], 'Target: Project Discussion (19:abc@thread.v2)'
    assert_includes result[:stdout], "Message:\n  Hello\n  world\n"
    assert_includes result[:stderr], 'Dry run; nothing was sent or changed'
    assert_empty writes
  end

  def test_dry_run_json
    result = run_send([CHAT, 'Hello', '--dry-run', '--json', '--subject', 'News'])
    data = JSON.parse(result[:stdout])

    assert data['dry_run']
    assert_equal({ 'id' => CHAT, 'name' => 'Project Discussion', 'kind' => 'group' }, data['target'])
    assert_equal %w[send Hello News text], data.values_at('action', 'message', 'subject', 'content_type')
    assert_empty writes
  end

  def test_asks_and_posts_on_yes
    $stdin = FakeTerminal.new("y\n")
    result = run_send([CHAT, 'Hello'])

    assert_equal 0, result[:code]
    assert_includes result[:stderr], "Target: Project Discussion (19:abc@thread.v2)\nMessage:\n  Hello\n"
    assert_includes result[:stderr], 'Send this Teams message? [y/N] '
    assert_includes result[:stdout], 'Sent to Project Discussion (19:abc@thread.v2)'
    assert_equal(["#{CHAT_PATH}/messages"], posts.map { |call| call[:path] })
    assert_equal %w[Hello Text], posts.first[:body].values_at(:content, :messagetype)
  end

  def test_declining_posts_nothing
    $stdin = FakeTerminal.new("n\n")
    result = run_send([CHAT, 'Hello'])

    assert_equal 1, result[:code]
    assert_includes result[:stderr], 'Cancelled; nothing sent'
    assert_empty writes
  end

  def test_yes_json_reports_the_post
    stubs = { "#{CHAT_PATH}/messages" => { 'OriginalArrivalTime' => 1_712_345_678_901 }, CHAT_PATH => chat_data }
    result = run_send([CHAT, 'Hello', '-y', '--json'], stubs: stubs)
    data = JSON.parse(result[:stdout])

    assert_equal 0, result[:code]
    assert data['sent']
    assert_equal 1_712_345_678_901, data['arrival_time']
    assert_equal posts.first[:body][:clientmessageid], data['client_message_id']
  end

  def test_stdin_body_with_yes_and_html
    $stdin = StringIO.new("<b>Hi</b>\n")
    result = run_send([CHAT, '--stdin', '--yes', '--html'])

    assert_equal 0, result[:code]
    assert_equal ['<b>Hi</b>', 'RichText/Html'], posts.first[:body].values_at(:content, :messagetype)
  end

  def test_html_preview_shows_the_format
    assert_includes run_send([CHAT, '<b>Hi</b>', '--html', '--dry-run'])[:stdout], 'Format: HTML'
  end

  def test_body_errors
    assert_includes run_send([CHAT, '   ', '--yes'])[:stderr], 'Message body is empty'
    $stdin = StringIO.new('text')

    assert_includes run_send([CHAT, 'inline', '--stdin', '--yes'])[:stderr],
                    'Give the body inline or with --stdin, not both'
    assert_empty @api.calls
  end

  def test_reply_in_a_channel_thread
    result = run_send([CHANNEL, 'Agreed', '--reply-to', '1712345678901', '--yes'],
                      stubs: { CHANNEL_PATH => channel_data })

    assert_equal 0, result[:code]
    assert_equal "#{CHANNEL_PATH}%3Bmessageid%3D1712345678901/messages", posts.first[:path]
  end

  def test_reply_to_a_short_hash
    message = sample_ng_msg_message
    hash = Teems::Models::Message.from_api(message).short_hash
    stubs = { "#{CHANNEL_PATH}/messages" => { 'messages' => [message] }, CHANNEL_PATH => channel_data }
    result = run_send([CHANNEL, 'Agreed', '--reply-to', hash, '--dry-run'], stubs: stubs)

    assert_equal 0, result[:code]
    assert_includes result[:stdout], 'Reply to: 1768935087318'
  end

  def test_reply_to_errors
    channel = { CHANNEL_PATH => channel_data }

    assert_includes run_send([CHAT, 'x', '--reply-to', '1712345678901', '--dry-run'])[:stderr],
                    'Project Discussion is a chat; only channel posts have reply threads'
    assert_includes run_send([CHANNEL, 'x', '--reply-to', 'nope!', '--dry-run'], stubs: channel)[:stderr],
                    'Unknown message ID: nope!'
    stubs = { "#{CHANNEL_PATH}/messages" => { 'messages' => [] }, CHANNEL_PATH => channel_data }

    assert_includes run_send([CHANNEL, 'x', '--reply-to', 'abcdef', '--dry-run'], stubs: stubs)[:stderr],
                    'No recent message in General has hash abcdef'
  end

  def test_reply_to_an_ambiguous_hash
    first = sample_ng_msg_message
    prefix = Teems::Models::Message.from_api(first).short_hash[0, 4]
    second = first.merge('id' => (1..).lazy.map { |n| "17#{n}" }.find do |id|
      Teems::Models::Message.from_api(first.merge('id' => id)).short_hash.start_with?(prefix)
    end)
    stubs = { "#{CHANNEL_PATH}/messages" => { 'messages' => [first, second] }, CHANNEL_PATH => channel_data }

    assert_includes run_send([CHANNEL, 'x', '--reply-to', prefix, '--dry-run'], stubs: stubs)[:stderr],
                    "Hash #{prefix} matches 2 messages"
  end

  def test_subject_for_a_new_post_only
    run_send([CHANNEL, 'Body', '--subject', 'Title', '--yes'], stubs: { CHANNEL_PATH => channel_data })

    assert_equal({ subject: 'Title' }, posts.first[:body][:properties])
    assert_includes run_send([CHANNEL, 'x', '--subject', 'T', '--reply-to', '1712345678901'])[:stderr],
                    'Replies have no subject'
  end

  def test_target_by_name
    list = { LIST_PATH => { 'conversations' => [chat_data, conversation('19:other@thread.v2', 'Other team')] } }
    result = run_send(['project discussion', 'Hi', '--dry-run'], stubs: list)

    assert_includes result[:stdout], 'Project Discussion (19:abc@thread.v2)'
    assert_includes run_send(%w[proj Hi --dry-run], stubs: list)[:stdout], 'Project Discussion'
  end

  def test_channel_by_name_without_its_team
    space = conversation('19:team@thread.tacv2', nil, 'space', 'spaceThreadTopic' => 'Engineering')
    channel = conversation(CHANNEL, 'Releases', 'topic', 'spaceId' => '19:team@thread.tacv2')
    others = conversation('19:x@thread.v2', 'Releases planning')
    list = { LIST_PATH => { 'conversations' => [space, channel, others] } }
    result = run_send(%w[releases Hi --dry-run], stubs: list)

    assert_includes result[:stdout], "Engineering -> Releases (#{CHANNEL})"
  end

  def test_target_name_errors
    list = { LIST_PATH => { 'conversations' => [chat_data, conversation('19:p2@thread.v2', 'Project Two')] } }

    assert_includes run_send(%w[project Hi --dry-run], stubs: list)[:stderr],
                    '"project" matches 2 chats: Project Discussion (19:abc@thread.v2), Project Two (19:p2@thread.v2)'
    assert_includes run_send(%w[nothing Hi --dry-run], stubs: list)[:stderr],
                    'No chat or channel matches "nothing"'
  end

  def test_target_person_with_a_one_on_one_chat
    person_id = '11111111-2222-3333-4444-555555555555'
    chat_id = "19:#{person_id}_99999999-0000-0000-0000-000000000000@unq.gbl.spaces"
    stubs = { LIST_PATH => { 'conversations' => [chat_data, one_on_one(chat_id), one_on_one('19:z_y@unq.gbl.spaces')] },
              '/v1.0/users' => { 'value' => [{ 'id' => person_id, 'displayName' => 'Alice Smith' },
                                             { 'displayName' => 'No ID' }] } }
    result = run_send(['alice@example.com', 'Lunch?', '--dry-run'], stubs: stubs)

    assert_equal 0, result[:code]
    assert_includes result[:stdout], "1:1 with Alice Smith (#{chat_id})"
  end

  def test_target_from_a_teams_link
    link = "https://teams.microsoft.com/l/message/#{URI.encode_www_form_component(CHAT)}/1712345678901"
    result = run_send([link, 'Hi', '--dry-run'])

    assert_includes result[:stdout], 'Project Discussion (19:abc@thread.v2)'
    assert_includes run_send(['https://example.com/x', 'Hi', '--dry-run'])[:stderr], 'Not a Teams message link'
  end

  def test_unknown_conversation_id
    missing = Teems::ApiError.new('HTTP 404: Not Found', status_code: 404)
    result = run_send(['19:gone@thread.v2', 'Hi', '--dry-run'], stubs: {}, errors: { '19%3Agone' => missing })

    assert_includes result[:stderr], 'No chat or channel with ID 19:gone@thread.v2'
  end

  def test_conversation_without_a_name_uses_its_id
    result = run_send(['19:bare@thread.v2', 'Hi', '--dry-run'], stubs: {})

    assert_includes result[:stdout], 'Target: 19:bare@thread.v2 (19:bare@thread.v2)'
  end

  def test_conversation_name_has_control_characters_stripped
    dirty = conversation(CHAT, "Evil\e]52;c;aGk=\atopic")
    result = run_send([CHAT, 'Hi', '--dry-run'], stubs: { CHAT_PATH => dirty })

    assert_includes result[:stdout], 'Target: Evil]52;c;aGk=topic (19:abc@thread.v2)'
    refute_includes result[:stdout], "\e"
    refute_includes result[:stdout], "\a"
  end

  def test_api_errors
    denied = Teems::ApiError.new('Access forbidden', status_code: 403)
    result = run_send([CHAT, 'Hi', '--yes'], errors: { "#{CHAT_PATH}/messages" => denied })

    assert_equal 1, result[:code]
    assert_includes result[:stderr], 'Send failed: Access forbidden'
    assert_includes run_send(['19:x@thread.v2', 'Hi', '--yes'], stubs: {}, errors: { '19%3Ax' => denied })[:stderr],
                    'Send failed: Access forbidden'
  end

  def test_not_signed_in
    capture = capture_output do |output|
      @code = Teems::Commands::Send.new([CHAT, 'Hi', '--yes'], runner: unconfigured_runner(output: output)).execute
    end

    assert_equal 1, @code
    assert_includes capture[:stderr], 'Not authenticated'
  end

  def test_a_refreshed_token_does_not_ask_twice
    $stdin = FakeTerminal.new("y\n")
    capture = capture_output do |output|
      runner = configured_runner(output: output)
      @api = runner.api_client
      @api.stub(CHAT_PATH, chat_data)
      @api.stub_transient_error("#{CHAT_PATH}/messages", Teems::ApiError.new('expired', status_code: 401))
      runner.define_singleton_method(:refresh_tokens) { true }
      @code = Teems::Commands::Send.new([CHAT, 'Hi'], runner: runner).execute
    end

    assert_equal 0, @code
    assert_equal 2, posts.length
    assert_equal 1, capture[:stderr].scan('Send this Teams message?').length
  end

  def test_cli_routes_send
    assert_equal Teems::Commands::Send, Teems::CLI::COMMANDS['send']
    assert_equal Teems::Commands::React, Teems::CLI::COMMANDS['react']
  end
end
# rubocop:enable Metrics/MethodLength, Metrics/AbcSize, Metrics/ClassLength
