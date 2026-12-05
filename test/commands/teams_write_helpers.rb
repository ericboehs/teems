# frozen_string_literal: true

# Conversations, a fake terminal, and a runner for `teems send` and `teems react` tests
module TeamsWriteHelpers
  CHAT = '19:abc@thread.v2'
  CHAT_PATH = '/v1/users/ME/conversations/19%3Aabc%40thread.v2'
  CHANNEL = '19:chan@thread.tacv2'
  CHANNEL_PATH = '/v1/users/ME/conversations/19%3Achan%40thread.tacv2'
  LIST_PATH = '/v1/users/ME/conversations'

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

  def conversation(id, topic, thread_type = 'chat', **extra)
    { 'id' => id, 'threadProperties' => { 'topic' => topic, 'threadType' => thread_type, **extra },
      'properties' => {} }
  end

  def chat_data = conversation(CHAT, 'Project Discussion')
  def channel_data = conversation(CHANNEL, 'General', 'topic')

  def one_on_one(id) = conversation(id, nil, 'chat', 'productThreadType' => 'OneToOneChat')

  # Runs the command against stubbed responses: { path => response } is matched in order (the
  # mock matches by substring, so put longer paths first); errors: { path => error }
  def run_command(klass, args, stubs: {}, errors: {}, no_interactive: false)
    capture = capture_output do |output|
      runner = configured_runner(output: output)
      runner.disable_interactive if no_interactive
      @api = runner.api_client
      stubs.each { |path, response| @api.stub(path, response) }
      errors.each { |path, error| @api.stub_error(path, error) }
      @code = klass.new(args, runner: runner).execute
    end
    capture.merge(code: @code)
  end

  def writes = @api.calls.reject { |call| call[:method] == :get }
end
