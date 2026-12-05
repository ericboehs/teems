# frozen_string_literal: true

require 'test_helper'

# `teems mail send|draft|reply|reply-all|forward`: previews, confirmation, and the Graph calls.
# CLI scenarios keep stubbed Graph responses, output and request assertions together.
# rubocop:disable Metrics/MethodLength, Metrics/AbcSize, Metrics/ClassLength
class MailSendingCommandTest < Minitest::Test
  MESSAGE_PATH = "/v1.0/me/messages/#{Teems::MailSampleData::MAIL_ID}".freeze

  # Stands in for a terminal on stdin that answers the confirmation prompt
  FakeTerminal = Struct.new(:answer) do
    def tty? = true
    def gets = answer
  end

  def setup
    @saved_stdin = $stdin
    $stdin = StringIO.new
  end

  def teardown
    $stdin = @saved_stdin
  end

  def original
    sample_mail_message(
      'toRecipients' => [{ 'emailAddress' => { 'name' => 'Dana', 'address' => 'Dana@example.com' } },
                         { 'emailAddress' => { 'name' => 'Bob', 'address' => 'bob@example.com' } }],
      'ccRecipients' => [{ 'emailAddress' => { 'name' => 'Carol', 'address' => 'carol@example.com' } },
                         { 'emailAddress' => { 'name' => '', 'address' => 'dana@example.com' } }]
    )
  end

  # The message stub goes before /v1.0/me: the mock matches by substring, in order, so any
  # other extra stub (e.g. a sub-path like /createReply) stays ahead of both defaults. extra
  # can still override either default outright by repeating its key.
  def answer_stubs(extra = {})
    other = extra.except(MESSAGE_PATH, '/v1.0/me')
    { **other, MESSAGE_PATH => extra.fetch(MESSAGE_PATH, original),
               '/v1.0/me' => extra.fetch('/v1.0/me', { 'id' => 'me', 'mail' => 'dana@example.com' }) }
  end

  def run_mail(args, stubs: {}, errors: {}, no_interactive: false)
    capture = capture_output do |output|
      runner = configured_runner(output: output)
      runner.disable_interactive if no_interactive
      @api = runner.api_client
      stubs.each { |path, response| @api.stub(path, response) }
      errors.each { |path, error| @api.stub_error(path, error) }
      @code = Teems::Commands::Mail.new(args, runner: runner).execute
    end
    capture.merge(code: @code)
  end

  def writes = @api.calls.reject { |call| call[:method] == :get }
  def write = writes.first

  def test_help_lists_sending
    with_temp_config do
      stdout = run_mail(['--help'])[:stdout]

      assert_includes stdout, 'teems mail send --to ADDR --subject TEXT [<body>]'
      assert_includes stdout, 'teems mail forward <id> --to ADDR [<body>]'
    end
  end

  def test_send_dry_run_previews_and_sends_nothing
    with_temp_config do
      result = run_mail(['send', '--to', 'a@example.com,b@example.com', '--to', 'c@example.com',
                         '--cc', 'd@example.com', '--bcc', 'e@example.com', '--subject', 'Hi',
                         "Line one\nLine two", '--dry-run'])

      assert_equal 0, result[:code]
      assert_includes result[:stdout], <<~PREVIEW
        To:      a@example.com, b@example.com, c@example.com
        Cc:      d@example.com
        Bcc:     e@example.com
        Subject: Hi
        Body:
          Line one
          Line two
      PREVIEW
      assert_includes result[:stderr], 'Dry run; nothing was sent or changed'
      assert_empty writes
    end
  end

  def test_send_dry_run_json
    with_temp_config do
      data = JSON.parse(run_mail(%w[send --to a@example.com --subject Hi Body --dry-run --json])[:stdout])

      assert_equal [true, 'send', false, ['a@example.com'], [], 'Hi', 'Body', nil],
                   data.values_at('dry_run', 'action', 'draft', 'to', 'cc', 'subject', 'body', 'original')
    end
  end

  def test_send_refuses_without_a_terminal_before_any_request
    with_temp_config do
      result = run_mail(%w[send --to a@example.com --subject Hi Body])

      assert_equal 1, result[:code]
      assert_includes result[:stderr], 'Sending mail needs --yes without a terminal'
      refute_includes result[:stderr], 'Subject:'
      assert_empty result[:stdout]
      assert_empty @api.calls
    end
  end

  def test_send_refuses_in_no_interactive_mode_even_at_a_terminal
    with_temp_config do
      $stdin = FakeTerminal.new("y\n")
      result = run_mail(%w[send --to a@example.com --subject Hi Body], no_interactive: true)

      assert_equal 1, result[:code]
      assert_includes result[:stderr], 'Sending mail needs --yes in --no-interactive mode'
      assert_empty @api.calls
    end
  end

  def test_send_asks_then_sends
    with_temp_config do
      $stdin = FakeTerminal.new("y\n")
      result = run_mail(%w[send --to a@example.com --subject Hi Body])

      assert_equal 0, result[:code]
      assert_includes result[:stderr], "To:      a@example.com\nSubject: Hi\nBody:\n  Body\n"
      assert_includes result[:stderr], 'Send this email? [y/N] '
      assert_includes result[:stdout], 'Sent: Hi to a@example.com'
      assert_equal '/v1.0/me/sendMail', write[:path]
      assert_equal({ contentType: 'Text', content: 'Body' }, write[:body][:message][:body])
    end
  end

  def test_send_declined
    with_temp_config do
      $stdin = FakeTerminal.new("no\n")
      result = run_mail(%w[send --to a@example.com --subject Hi Body])

      assert_equal 1, result[:code]
      assert_includes result[:stderr], 'Cancelled; nothing sent'
      assert_empty writes
    end
  end

  def test_send_stdin_html_yes_json
    with_temp_config do
      $stdin = StringIO.new("<p>Hi</p>\n")
      result = run_mail(%w[send --to a@example.com --subject Hi --stdin --html --yes --json])
      data = JSON.parse(result[:stdout])

      assert_equal 0, result[:code]
      assert data['sent']
      assert_equal({ contentType: 'HTML', content: '<p>Hi</p>' }, write[:body][:message][:body])
    end
  end

  def test_send_stdin_needs_yes
    with_temp_config do
      $stdin = StringIO.new('Body')
      result = run_mail(%w[send --to a@example.com --subject Hi --stdin])

      assert_includes result[:stderr], 'Sending mail needs --yes when the body comes from --stdin'
      assert_empty @api.calls
    end
  end

  def test_send_argument_errors
    with_temp_config do
      usage = 'Usage: teems mail send --to ADDR --subject TEXT'

      assert_includes run_mail(%w[send --subject Hi Body --yes])[:stderr], usage
      assert_includes run_mail(%w[send --to a@example.com Body --yes])[:stderr], usage
      assert_includes run_mail(%w[send --to a@example.com --subject Hi A B --yes])[:stderr], usage
      assert_includes run_mail(['send', '--to', 'not-an-address', '--subject', 'Hi', 'Body', '--yes'])[:stderr],
                      'Not an email address: "not-an-address"'
      assert_includes run_mail(['send', '--to', "a@example.com\nb@x.com", '--subject', 'Hi', 'B', '--yes'])[:stderr],
                      'Not an email address'
      assert_includes run_mail(%w[send --to a@example.com --subject Hi --yes])[:stderr], 'Message body is empty'
      assert_empty @api.calls
    end
  end

  def test_draft_saves_without_asking
    with_temp_config do
      stubs = { '/v1.0/me/messages' => { 'id' => 'draft-1', 'webLink' => 'https://outlook/draft-1' } }
      result = run_mail(%w[draft --to a@example.com --subject Hi Body], stubs: stubs)

      assert_equal 0, result[:code]
      assert_includes result[:stdout], 'Saved to Drafts (not sent)'
      assert_includes result[:stdout], 'Open it: https://outlook/draft-1'
      assert_equal [:post, '/v1.0/me/messages'], write.values_at(:method, :path)
      assert_equal 'Hi', write[:body][:subject]
    end
  end

  def test_draft_may_be_empty_and_json
    with_temp_config do
      stubs = { '/v1.0/me/messages' => { 'id' => 'draft-1' } }
      data = JSON.parse(run_mail(%w[draft --json], stubs: stubs)[:stdout])

      assert_equal [false, true, 'draft-1', nil], data.values_at('sent', 'draft', 'draft_id', 'web_link')
      assert_equal [], write[:body][:toRecipients]
      result = run_mail(%w[draft --dry-run])

      assert_includes result[:stdout], "To:      (nobody yet)\nSubject: \nSave as: draft (not sent)\nBody:\n  (empty)"
    end
  end

  def test_draft_without_a_link
    with_temp_config do
      result = run_mail(%w[draft Body], stubs: { '/v1.0/me/messages' => { 'id' => 'draft-1' } })

      refute_includes result[:stdout], 'Open it'
    end
  end

  def test_draft_flag_does_not_go_with_send_or_draft
    with_temp_config do
      send_result = run_mail(%w[send --to a@example.com --subject Hi Body --draft])
      draft_result = run_mail(%w[draft Body --draft])

      assert_includes send_result[:stderr], '--draft does not go with mail send'
      assert_includes draft_result[:stderr], '--draft does not go with mail draft'
      assert_empty writes
    end
  end

  def test_reply_dry_run_shows_the_original
    with_temp_config do
      result = run_mail(['reply', MAIL_ID, "Thanks\n<b>!</b>", '--dry-run'], stubs: answer_stubs)

      assert_includes result[:stdout], <<~PREVIEW
        Replying to: Quarterly report: Q3 (from Alice Smith <alice@example.com>)
        To:          alice@example.com
        Subject:     RE: Quarterly report: Q3
        Comment:
          Thanks
          <b>!</b>
      PREVIEW
      assert_empty writes
    end
  end

  def test_reply_sends_the_comment_as_html
    with_temp_config do
      result = run_mail(['reply', MAIL_ID, "Thanks\n<b>!</b>", '--yes'], stubs: answer_stubs)

      assert_equal 0, result[:code]
      assert_equal ["#{MESSAGE_PATH}/reply", { comment: "Thanks<br>\n&lt;b&gt;!&lt;/b&gt;" }],
                   write.values_at(:path, :body)
      assert_includes result[:stdout], 'Sent: RE: Quarterly report: Q3 to alice@example.com'
    end
  end

  def test_reply_html_comment_is_sent_as_is
    with_temp_config do
      run_mail(['reply', MAIL_ID, '<p>Thanks</p>', '--html', '--yes'], stubs: answer_stubs)

      assert_equal({ comment: '<p>Thanks</p>' }, write[:body])
    end
  end

  def test_reply_all_leaves_you_off
    with_temp_config do
      $stdin = FakeTerminal.new("y\n")
      result = run_mail(['reply-all', MAIL_ID, 'Thanks all'], stubs: answer_stubs)

      assert_equal 0, result[:code]
      assert_includes result[:stderr],
                      "To:          alice@example.com, bob@example.com\nCc:          carol@example.com\n"
      assert_includes result[:stderr], 'Send this reply to all? [y/N] '
      assert_equal "#{MESSAGE_PATH}/replyAll", write[:path]
    end
  end

  def test_reply_all_also_excludes_you_by_user_principal_name
    with_temp_config do
      $stdin = FakeTerminal.new("y\n")
      stubs = answer_stubs('/v1.0/me' => { 'id' => 'me', 'userPrincipalName' => 'dana@example.com' })
      result = run_mail(['reply-all', MAIL_ID, 'Thanks all'], stubs: stubs)

      assert_equal 0, result[:code]
      assert_includes result[:stderr],
                      "To:          alice@example.com, bob@example.com\nCc:          carol@example.com\n"
    end
  end

  def blank_sender_message
    original.merge('from' => { 'emailAddress' => { 'name' => 'System', 'address' => '' } })
  end

  def test_reply_all_drops_a_blank_sender_address
    with_temp_config do
      $stdin = FakeTerminal.new("y\n")
      result = run_mail(['reply-all', MAIL_ID, 'Thanks all'],
                        stubs: answer_stubs(MESSAGE_PATH => blank_sender_message))

      assert_equal 0, result[:code]
      assert_includes result[:stderr], 'To:          bob@example.com'
    end
  end

  def test_reply_drops_a_blank_sender_address
    with_temp_config do
      result = run_mail(['reply', MAIL_ID, 'Thanks', '--dry-run'],
                        stubs: answer_stubs(MESSAGE_PATH => blank_sender_message))

      assert_includes result[:stdout], 'To:          (nobody yet)'
    end
  end

  def test_reply_keeps_an_existing_prefix
    with_temp_config do
      stubs = { MESSAGE_PATH => sample_mail_message('subject' => 'Re: Lunch') }
      result = run_mail(['reply', MAIL_ID, 'Yes', '--dry-run'], stubs: stubs)

      assert_includes result[:stdout], "Subject:     Re: Lunch\n"
    end
  end

  def test_reply_drafts_need_no_confirmation
    with_temp_config do
      draft = { 'id' => 'draft-2', 'webLink' => 'https://outlook/draft-2' }
      result = run_mail(['reply', MAIL_ID, '--draft', '--json'], stubs: answer_stubs('/createReply' => draft))
      data = JSON.parse(result[:stdout])

      assert_equal 0, result[:code]
      assert_equal ["#{MESSAGE_PATH}/createReply", { comment: '' }], write.values_at(:path, :body)
      assert_equal %w[draft-2 https://outlook/draft-2], data.values_at('draft_id', 'web_link')
      assert_equal Teems::MailSampleData::MAIL_ID, data.dig('original', 'id')
      run_mail(['reply-all', MAIL_ID, 'Draft', '--draft'], stubs: answer_stubs)

      assert_equal "#{MESSAGE_PATH}/createReplyAll", write[:path]
    end
  end

  def test_reply_errors
    with_temp_config do
      assert_includes run_mail(%w[reply --yes])[:stderr], 'Usage: teems mail reply <id>'
      assert_includes run_mail(['reply', MAIL_ID, 'a', 'b', '--yes'])[:stderr], 'Usage: teems mail reply <id>'
      assert_includes run_mail(['reply', MAIL_ID, '--yes'])[:stderr], 'Message body is empty'
      assert_includes run_mail(['reply', MAIL_ID, 'x', '--to', 'a@example.com', '--yes'])[:stderr],
                      '--to does not go with mail reply'
      assert_includes run_mail(['reply-all', MAIL_ID, 'x', '--cc', 'a@example.com', '--yes'])[:stderr],
                      '--cc does not go with mail reply-all'
      assert_includes run_mail(['reply', MAIL_ID, 'x', '--subject', 'S', '--yes'])[:stderr],
                      'Rule options (--from, --move-to, ...) go with rules add only'
      assert_includes run_mail(%w[reply ffff x --yes])[:stderr], 'Unknown message ID: ffff'
      assert_empty writes
    end
  end

  def test_reply_refuses_without_a_terminal
    with_temp_config do
      result = run_mail(['reply', MAIL_ID, 'Thanks'], stubs: answer_stubs)

      assert_includes result[:stderr], 'Sending mail needs --yes without a terminal'
      assert_empty @api.calls
    end
  end

  def test_reply_by_short_id_after_list
    with_temp_config do
      run_mail(%w[list], stubs: { '/messages' => { 'value' => [sample_mail_message] } })
      short = Teems::Models::MailMessage.short_id(MAIL_ID)
      result = run_mail(['reply', short, 'Thanks', '--yes'], stubs: answer_stubs)

      assert_equal 0, result[:code]
      assert_equal "#{MESSAGE_PATH}/reply", write[:path]
    end
  end

  def test_forward
    with_temp_config do
      result = run_mail(['forward', MAIL_ID, '--to', 'x@example.com, y@example.com', 'FYI', '--dry-run'],
                        stubs: answer_stubs)

      assert_includes result[:stdout], 'Forwarding: Quarterly report: Q3 (from Alice Smith <alice@example.com>)'
      assert_includes result[:stdout], "To:         x@example.com, y@example.com\nSubject:    FW: Quarterly"
      result = run_mail(['forward', MAIL_ID, '--to', 'x@example.com', '--yes'], stubs: answer_stubs)

      assert_includes result[:stdout], 'Forwarded: FW: Quarterly report: Q3 to x@example.com'
      assert_equal ["#{MESSAGE_PATH}/forward",
                    { comment: '', toRecipients: [{ emailAddress: { address: 'x@example.com' } }] }],
                   write.values_at(:path, :body)
    end
  end

  def test_forward_draft_and_errors
    with_temp_config do
      result = run_mail(['forward', MAIL_ID, '--to', 'x@example.com', 'FYI', '--draft'], stubs: answer_stubs)

      assert_equal 0, result[:code]
      assert_equal "#{MESSAGE_PATH}/createForward", write[:path]
      assert_includes run_mail(['forward', MAIL_ID, '--yes'])[:stderr], 'Usage: teems mail forward <id> --to ADDR'
      assert_includes run_mail(['forward', MAIL_ID, '--to', 'x@example.com', '--bcc', 'y@example.com'])[:stderr],
                      '--bcc does not go with mail forward'
    end
  end

  def test_a_refreshed_token_does_not_ask_twice
    with_temp_config do
      $stdin = FakeTerminal.new("y\n")
      capture = capture_output do |output|
        runner = configured_runner(output: output)
        @api = runner.api_client
        @api.stub_transient_error('/sendMail', Teems::ApiError.new('expired', status_code: 401))
        runner.define_singleton_method(:refresh_tokens) { true }
        @code = Teems::Commands::Mail.new(%w[send --to a@example.com --subject Hi Body], runner: runner).execute
      end

      assert_equal 0, @code
      assert_equal 2, writes.length
      assert_equal 1, capture[:stderr].scan('Send this email?').length
    end
  end

  def test_move_still_takes_one_folder
    with_temp_config do
      folders = { 'value' => [sample_mail_folder('Inbox'), sample_mail_folder('Projects')] }
      result = run_mail(['move', MAIL_ID, '--to', 'Projects'], stubs: { '/v1.0/me/mailFolders' => folders })

      assert_equal 0, result[:code]
      assert_includes result[:stdout], 'Moved 1 message to Projects'
    end
  end
end
# rubocop:enable Metrics/MethodLength, Metrics/AbcSize, Metrics/ClassLength
