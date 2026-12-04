# frozen_string_literal: true

require 'test_helper'

# PUT, DELETE with a body and query, and the empty answers (201/202/204) writes get
class ApiClientWriteTest < Minitest::Test
  # ApiClient whose connection records the request and answers with a canned response
  class RecordingClient < Teems::Services::ApiClient
    attr_reader :last_request

    def initialize(code: '200', message: 'OK', body: '{}')
      super()
      @answer = [code, message, body]
    end

    def request(req)
      @last_request = req
      code, message, body = @answer
      Net::HTTPResponse::CODE_TO_OBJ[code].new('1.1', code, message).tap do |response|
        response.instance_variable_set(:@body, body)
        response.instance_variable_set(:@read, true)
      end
    end

    private

    def get_http_for_endpoint(_endpoint_key) = self
  end

  def test_put_sends_json_body_and_query
    client = RecordingClient.new
    client.put(:msgservice, '/v1/x/properties', account: mock_account, params: { name: 'emotions' },
                                                body: { emotions: { key: 'like' } })
    request = client.last_request

    assert_instance_of Net::HTTP::Put, request
    assert_equal '/v1/x/properties?name=emotions', request.path
    assert_equal '{"emotions":{"key":"like"}}', request.body
    assert_equal mock_account.skype_auth_header, request['Authentication']
  end

  def test_delete_with_body_params_and_headers
    client = RecordingClient.new(code: '204', message: 'No Content', body: nil)
    result = client.delete(:msgservice, '/v1/x/properties', account: mock_account, params: { name: 'emotions' },
                                                            body: { emotions: { key: 'like' } },
                                                            headers: { 'X-Test' => 'yes' })
    request = client.last_request

    assert_equal({}, result)
    assert_instance_of Net::HTTP::Delete, request
    assert_equal '/v1/x/properties?name=emotions', request.path
    assert_equal '{"emotions":{"key":"like"}}', request.body
    assert_equal 'yes', request['X-Test']
  end

  def test_delete_without_body
    client = RecordingClient.new
    client.delete(:graph, '/v1.0/me/chats/1', account: mock_account)

    assert_nil client.last_request.body
    assert_equal '/v1.0/me/chats/1', client.last_request.path
  end

  def test_accepted_is_empty_even_with_a_body
    client = RecordingClient.new(code: '202', message: 'Accepted', body: 'Accepted')

    assert_equal({}, client.post(:graph, '/v1.0/me/sendMail', account: mock_account, body: {}))
  end

  def test_whitespace_body_is_empty
    client = RecordingClient.new(code: '200', body: "  \n")

    assert_equal({}, client.put(:graph, '/x', account: mock_account))
  end

  def test_created_parses_its_json
    client = RecordingClient.new(code: '201', message: 'Created', body: '{"OriginalArrivalTime":1}')

    assert_equal({ 'OriginalArrivalTime' => 1 }, client.post(:msgservice, '/x', account: mock_account))
  end

  def test_put_errors_like_other_requests
    client = RecordingClient.new(code: '404', message: 'Not Found', body: '')

    error = assert_raises(Teems::ApiError) { client.put(:graph, '/x', account: mock_account) }
    assert_predicate error, :not_found?
  end
end
