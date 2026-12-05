# frozen_string_literal: true

require 'test_helper'

# Tests for ApiClient#get_binary and its response handling
class ApiClientBinaryTest < Minitest::Test
  def test_handle_binary_response_returns_body_and_content_type_on_success
    client = exposed_client
    response = build_response('200', 'OK', 'jpgbytes', headers: { 'Content-Type' => 'image/jpeg' })

    result = client.handle_binary_response(response)

    assert_equal({ body: 'jpgbytes', content_type: 'image/jpeg' }, result)
  end

  def test_handle_binary_response_returns_nil_on_not_found
    client = exposed_client
    response = build_response('404', 'Not Found', '{"error":{"code":"ImageNotFound"}}')

    assert_nil client.handle_binary_response(response)
  end

  def test_handle_binary_response_raises_auth_error_on_unauthorized
    client = exposed_client
    response = build_response('401', 'Unauthorized', '')

    error = assert_raises(Teems::ApiError) { client.handle_binary_response(response) }

    assert error.unauthorized?
  end

  def test_handle_binary_response_raises_api_error_on_server_error
    client = exposed_client
    response = build_response('500', 'Internal Server Error', '')

    error = assert_raises(Teems::ApiError) { client.handle_binary_response(response) }

    assert_equal 500, error.status_code
  end

  def test_handle_binary_response_caps_oversized_body
    client = exposed_client
    oversized = 'x' * (Teems::Services::ApiClient::MAX_BINARY_BYTES + 1)
    response = build_response('200', 'OK', oversized, headers: { 'Content-Type' => 'image/png' })

    error = assert_raises(Teems::ApiError) { client.handle_binary_response(response) }

    assert_match(/too large/, error.message)
  end

  def test_handle_binary_response_allows_body_at_the_cap
    client = exposed_client
    max_size = 'x' * Teems::Services::ApiClient::MAX_BINARY_BYTES
    response = build_response('200', 'OK', max_size, headers: { 'Content-Type' => 'image/png' })

    result = client.handle_binary_response(response)

    assert_equal max_size.bytesize, result[:body].bytesize
  end

  def test_get_binary_sends_request_without_json_content_type
    client = StubbedBinaryClient.new
    client.get_binary(:graph, '/v1.0/me/photo/$value', account: mock_account)

    assert_nil client.last_request['Content-Type']
  end

  def test_get_binary_returns_binary_result_on_success
    client = StubbedBinaryClient.new
    result = client.get_binary(:graph, '/v1.0/me/photo/$value', account: mock_account)

    assert_equal({ body: 'binarydata', content_type: 'image/jpeg' }, result)
  end

  def test_get_binary_returns_nil_on_not_found
    client = StubbedBinaryClient.new(not_found: true)
    result = client.get_binary(:graph, '/v1.0/me/photo/$value', account: mock_account)

    assert_nil result
  end

  def test_get_binary_caps_what_it_keeps_in_memory_while_streaming
    oversized = 'x' * (Teems::Services::ApiClient::MAX_BINARY_BYTES + 1)
    client = StubbedBinaryClient.new(body: oversized)

    error = assert_raises(Teems::ApiError) { client.get_binary(:graph, '/v1.0/me/photo/$value', account: mock_account) }

    assert_match(/too large/, error.message)
  end

  private

  def exposed_client
    Class.new(Teems::Services::ApiClient) { public :handle_binary_response }.new
  end

  def build_response(code, message, body, headers: {})
    response = Net::HTTPResponse::CODE_TO_OBJ[code].new('1.1', code, message)
    response.instance_variable_set(:@body, body)
    response.instance_variable_set(:@read, true)
    headers.each { |header_name, header_value| response[header_name] = header_value }
    response
  end

  # ApiClient subclass that stubs the HTTP connection to return a canned binary response
  class StubbedBinaryClient < Teems::Services::ApiClient
    attr_reader :last_request

    def initialize(not_found: false, body: 'binarydata')
      super()
      @not_found = not_found
      @body = body
    end

    private

    def get_http_for_endpoint(_endpoint_key)
      FakeHttp.new(self, @not_found, @body)
    end

    # Minimal fake HTTP that records the request and returns a canned binary response,
    # yielding it to a block the way Net::HTTP does when streaming (get_binary relies on
    # that to read the body in capped chunks instead of all at once)
    class FakeHttp
      def initialize(client, not_found, body = 'binarydata')
        @client = client
        @not_found = not_found
        @body = body
      end

      def request(req)
        @client.instance_variable_set(:@last_request, req)
        response = @not_found ? build_not_found_response : build_ok_response
        yield response if block_given?
        response
      end

      private

      def build_ok_response
        streaming_response('200', 'OK', @body, 'Content-Type' => 'image/jpeg')
      end

      def build_not_found_response
        streaming_response('404', 'Not Found', '{"error":{"code":"ImageNotFound"}}')
      end

      # A response whose #read_body yields the whole canned body as one chunk, like a real
      # streamed response would yield chunks as they arrive off the socket
      def streaming_response(code, message, body, headers = {})
        response = Net::HTTPResponse::CODE_TO_OBJ[code].new('1.1', code, message)
        headers.each { |name, value| response[name] = value }
        response.define_singleton_method(:read_body) { |&block| block ? block.call(body) : body }
        response
      end
    end
  end
end
