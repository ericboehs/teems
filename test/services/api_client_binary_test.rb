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

  CHUNK = 64 * 1024

  def test_get_binary_keeps_a_body_at_the_cap_sent_in_chunks
    at_cap = 'x' * Teems::Services::ApiClient::MAX_BINARY_BYTES
    client = StubbedBinaryClient.new(body: at_cap, chunk: CHUNK)
    result = client.get_binary(:graph, '/v1.0/me/photo/$value', account: mock_account)

    assert_equal 4, client.chunks_read
    assert_equal at_cap.bytesize, result[:body].bytesize
  end

  def test_get_binary_stops_reading_chunks_once_past_the_cap
    oversized = 'x' * (Teems::Services::ApiClient::MAX_BINARY_BYTES * 4)
    client = StubbedBinaryClient.new(body: oversized, chunk: CHUNK)

    error = assert_raises(Teems::ApiError) { client.get_binary(:graph, '/v1.0/me/photo/$value', account: mock_account) }

    assert_match(/too large/, error.message)
    assert_equal 5, client.chunks_read
  end

  def test_get_binary_refuses_an_oversized_content_length_before_reading
    length = (Teems::Services::ApiClient::MAX_BINARY_BYTES + 1).to_s
    client = StubbedBinaryClient.new(chunk: CHUNK, headers: { 'Content-Length' => length })

    error = assert_raises(Teems::ApiError) { client.get_binary(:graph, '/v1.0/me/photo/$value', account: mock_account) }

    assert_match(/too large/, error.message)
    assert_predicate error, :too_large?
    assert_equal 0, client.chunks_read
  end

  def test_get_binary_does_not_refuse_an_error_reply_for_its_size
    length = (Teems::Services::ApiClient::MAX_BINARY_BYTES * 2).to_s
    client = StubbedBinaryClient.new(not_found: true, chunk: CHUNK, headers: { 'Content-Length' => length })

    assert_nil client.get_binary(:graph, '/v1.0/me/photo/$value', account: mock_account)
  end

  class ChunkedErrorTest < Minitest::Test
    def test_get_binary_drains_a_chunked_error_but_retains_only_the_capped_prefix
      prefix = 'x' * Teems::Services::ApiClient::MAX_BINARY_BYTES
      client = StubbedBinaryClient.new(not_found: true, body: "#{prefix}overflow", chunk: CHUNK + 1)

      assert_nil client.get_binary(:graph, '/v1.0/me/photo/$value', account: mock_account)
      assert_equal 5, client.chunks_read
      assert_equal prefix.bytesize, client.retained_body.bytesize
      assert_equal prefix, client.retained_body
    end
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
    attr_reader :last_request, :retained_body
    attr_accessor :chunks_read

    def initialize(not_found: false, body: 'binarydata', chunk: nil, headers: {})
      super()
      @not_found = not_found
      @body = body
      @chunk = chunk
      @headers = headers
      @chunks_read = 0
    end

    private

    def handle_binary_response(response, body:)
      @retained_body = body
      super
    end

    def get_http_for_endpoint(_endpoint_key)
      FakeHttp.new(self, @not_found, @body, chunk: @chunk, headers: @headers)
    end

    # Minimal fake HTTP that records the request and returns a canned binary response,
    # yielding it to a block the way Net::HTTP does when streaming (get_binary relies on
    # that to read the body in capped chunks instead of all at once)
    class FakeHttp
      def initialize(client, not_found, body = 'binarydata', chunk: nil, headers: {})
        @client = client
        @not_found = not_found
        @body = body
        @chunk = chunk || [body.bytesize, 1].max
        @headers = headers
      end

      def request(req)
        @client.instance_variable_set(:@last_request, req)
        response = @not_found ? build_not_found_response : build_ok_response
        yield response if block_given?
        response
      end

      private

      def build_ok_response
        streaming_response('200', 'OK', @body, { 'Content-Type' => 'image/jpeg' }.merge(@headers))
      end

      def build_not_found_response
        streaming_response('404', 'Not Found', @body, @headers)
      end

      # A response whose #read_body yields the canned body in chunks (one by default), like a
      # real streamed response would yield chunks as they arrive off the socket
      def streaming_response(code, message, body, headers = {})
        response = Net::HTTPResponse::CODE_TO_OBJ[code].new('1.1', code, message)
        headers.each { |name, value| response[name] = value }
        stream_chunks(response, body)
      end

      def stream_chunks(response, body)
        client = @client
        chunks = (0...body.bytesize).step(@chunk).map { |start| body.byteslice(start, @chunk) }
        response.define_singleton_method(:read_body) do |&block|
          return body unless block

          chunks.each do |chunk|
            client.chunks_read += 1
            block.call(chunk)
          end
        end
        response
      end
    end
  end
end
