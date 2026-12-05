# frozen_string_literal: true

require 'test_helper'
require_relative 'teams_write_helpers'

# `teems react`: reaction names, previewing, confirming, adding, and removing
# rubocop:disable Metrics/ClassLength
class ReactCommandTest < Minitest::Test
  include TeamsWriteHelpers

  MESSAGE = '1712345678901'
  PROPERTIES = "#{CHAT_PATH}/messages/#{MESSAGE}/properties".freeze

  def run_react(args, stubs: { CHAT_PATH => chat_data }, **)
    run_command(Teems::Commands::React, args, stubs: stubs, **)
  end

  def test_help_and_usage
    assert_includes run_react(['--help'])[:stdout], 'teems react <chat-or-channel> <message-id> <reaction>'
    assert_includes run_react([CHAT])[:stderr], 'Usage: teems react'
    assert_includes run_react([CHAT, '1', '2', 'like'])[:stderr], 'Usage: teems react'
    assert_equal 1, run_react(['--bogus'])[:code]
  end

  def test_reaction_names_and_emoji
    normalize = ->(text) { Teems::Commands::Reactions.normalize(text) }

    assert_equal %w[like like like like heart heart laugh laugh surprised sad angry],
                 ['like', 'LIKE', "\u{1F44D}", 'thumbsup', 'heart', "\u{2764}\u{FE0F}", "\u{1F602}", "\u{1F604}",
                  "\u{1F62E}", "\u{1F622}", "\u{1F620}"].map(&normalize)
    assert_equal %w[1f440_eyes yes-tone1 thumbsdown custom_key2],
                 ["\u{1F440}", "\u{1F44D}\u{1F3FB}", "\u{1F44E}", 'custom_key2'].map(&normalize)
  end

  def test_invalid_reactions
    ['', '  ', "\u{1F9C0}", 'two words', '-dash'].each do |bad|
      error = assert_raises(Teems::Error) { Teems::Commands::Reactions.normalize(bad) }

      assert_includes error.message, 'Unknown reaction'
    end
    result = run_react([CHAT, MESSAGE, "\u{1F9C0}"])

    assert_equal 1, result[:code]
    assert_includes result[:stderr], 'Unknown reaction'
    assert_empty @api.calls
  end

  def test_refuses_without_a_terminal_before_any_request
    result = run_react([CHAT, MESSAGE, 'like'])

    assert_equal 1, result[:code]
    assert_includes result[:stderr], 'Changing a reaction needs --yes without a terminal'
    refute_includes result[:stderr], 'Target:'
    assert_empty @api.calls
  end

  def test_refuses_in_no_interactive_mode_even_at_a_terminal
    $stdin = FakeTerminal.new("y\n")
    result = run_react([CHAT, MESSAGE, 'like'], no_interactive: true)

    assert_equal 1, result[:code]
    assert_includes result[:stderr], 'Changing a reaction needs --yes in --no-interactive mode'
    assert_empty @api.calls
  end

  def test_dry_run
    result = run_react([CHAT, MESSAGE, "\u{1F44D}", '--dry-run'])

    assert_equal 0, result[:code]
    assert_includes result[:stdout], "Target:     Project Discussion (#{CHAT})\n"
    assert_includes result[:stdout], "Message ID: #{MESSAGE}\n"
    assert_includes result[:stdout], "Action:     add like \u{1F44D}\n"
    assert_empty writes
  end

  def test_dry_run_json_remove
    data = JSON.parse(run_react([CHAT, MESSAGE, 'custom_key', '-r', '--dry-run', '--json'])[:stdout])

    assert_equal [true, 'remove', 'custom_key', MESSAGE], data.values_at('dry_run', 'action', 'reaction', 'message_id')
    assert_empty writes
  end

  def test_asks_then_adds
    $stdin = FakeTerminal.new("y\n")
    result = run_react([CHAT, MESSAGE, 'heart'])

    assert_equal 0, result[:code]
    assert_includes result[:stderr], 'Add heart reaction? [y/N] '
    assert_includes result[:stdout], "Added heart on message #{MESSAGE} in Project Discussion"
    call = writes.first

    assert_equal [:put, PROPERTIES, 'heart'], [call[:method], call[:path], call[:body][:emotions][:key]]
  end

  def test_declining_changes_nothing
    $stdin = FakeTerminal.new("\n")
    result = run_react([CHAT, MESSAGE, 'like', '--remove'])

    assert_equal 1, result[:code]
    assert_includes result[:stderr], 'Remove like reaction? [y/N] '
    assert_includes result[:stderr], 'Cancelled; nothing changed'
    assert_empty writes
  end

  def test_remove_with_yes_and_json
    result = run_react([CHAT, MESSAGE, 'like', '--remove', '--yes', '--json'])
    data = JSON.parse(result[:stdout])

    assert_equal [true, 'remove'], data.values_at('done', 'action')
    assert_equal [:delete, PROPERTIES, { emotions: { key: 'like' } }], writes.first.values_at(:method, :path, :body)
  end

  def test_remove_text_report
    assert_includes run_react([CHAT, MESSAGE, 'like', '-r', '-y'])[:stdout], 'Removed like on message'
  end

  def test_message_by_short_hash
    message = sample_ng_msg_message
    hash = Teems::Models::Message.from_api(message).short_hash
    stubs = { "#{CHAT_PATH}/messages" => { 'messages' => [message] }, CHAT_PATH => chat_data }
    result = run_react([CHAT, hash.upcase, 'like', '--yes'], stubs: stubs)

    assert_equal 0, result[:code]
    assert_includes writes.first[:path], '/messages/1768935087318/properties'
  end

  def test_message_link
    link = "https://teams.microsoft.com/l/message/#{URI.encode_www_form_component(CHAT)}/#{MESSAGE}"
    result = run_react([link, 'like', '--yes'])

    assert_equal 0, result[:code]
    assert_equal PROPERTIES, writes.first[:path]
    assert_includes run_react([CHAT, 'like', '--yes'])[:stderr], 'Usage: teems react'
  end

  def test_api_errors
    gone = Teems::ApiError.new('HTTP 500: Server Error', status_code: 500)
    result = run_react([CHAT, MESSAGE, 'like', '--yes'], errors: { '/properties' => gone })

    assert_equal 1, result[:code]
    assert_includes result[:stderr], 'Reaction failed: HTTP 500'
  end

  def test_not_signed_in
    capture = capture_output do |output|
      @code = Teems::Commands::React.new([CHAT, MESSAGE, 'like', '-y'], runner: unconfigured_runner(output: output))
                                    .execute
    end

    assert_equal 1, @code
    assert_includes capture[:stderr], 'Not authenticated'
  end
end
# rubocop:enable Metrics/ClassLength
