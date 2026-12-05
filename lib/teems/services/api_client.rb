# frozen_string_literal: true

module Teems
  module Services
    # HTTP connection pool management for API endpoints
    module ConnectionPool
      DEFAULT_ENDPOINTS = {
        graph: 'https://graph.microsoft.com',
        teams: 'https://teams.microsoft.com',
        msgservice: 'https://amer.ng.msg.teams.microsoft.com',
        presence: 'https://presence.teams.microsoft.com'
      }.freeze

      TIMEOUTS = { open_timeout: 10, read_timeout: 30, keep_alive_timeout: 30 }.freeze

      private

      def get_http_for_endpoint(endpoint_key)
        uri = URI(resolve_endpoint(endpoint_key))
        cache_key = "#{uri.host}:#{uri.port}"
        (http = @http_cache[cache_key])&.started? ? http : @http_cache[cache_key] = start_http(uri)
      end

      def start_http(uri)
        build_http(uri.host, uri.port, ssl_scheme?(uri)).tap(&:start)
      end

      def ssl_scheme?(uri) = uri.scheme == 'https'

      def build_http(host, port, use_ssl)
        http = Net::HTTP.new(host, port)
        apply_timeouts(http)
        http.use_ssl = use_ssl
        configure_ssl(http) if use_ssl
        http
      end

      def apply_timeouts(http)
        TIMEOUTS.each { |attr, val| http.send(:"#{attr}=", val) }
      end

      def configure_ssl(http)
        http.verify_mode = OpenSSL::SSL::VERIFY_PEER
        http.cert_store = OpenSSL::X509::Store.new.tap(&:set_default_paths)
      end
    end

    # POST/PATCH/PUT/DELETE request methods, extracted to manage class size
    module WriteRequests
      VERBS = { post: Net::HTTP::Post, patch: Net::HTTP::Patch, put: Net::HTTP::Put,
                delete: Net::HTTP::Delete }.freeze

      # post(endpoint_key, path, account:, ...) and the rest take optionally body: (sent as
      # JSON), headers:, and params: (query string). A DELETE may carry a body too: ng.msg names
      # the reaction to remove in one.
      VERBS.each do |verb, request_class|
        define_method(verb) do |endpoint_key, path, **options|
          send_body(request_class, options.merge(endpoint: endpoint_key, path: path))
        end
      end

      private

      def send_body(request_class, request)
        endpoint_key, path, body = request.values_at(:endpoint, :path, :body)
        req = request_class.new(build_request_uri(resolve_endpoint(endpoint_key), path, request[:params]))
        apply_headers(req, request.fetch(:headers, {}))
        apply_auth(req, request[:account], endpoint_key)
        req.body = JSON.generate(body) if body
        run_request(path, get_http_for_endpoint(endpoint_key)) { |http| http.request(req) }
      end
    end

    # HTTP response handling for API client
    module ResponseHandler
      # Graph answers sendMail, reply, and forward with 202 and no body; deletes often get 204
      EMPTY_SUCCESS = [Net::HTTPAccepted, Net::HTTPNoContent].freeze

      private

      def handle_response(response)
        return parse_json_body(response) if response.is_a?(Net::HTTPSuccess)

        raise_http_error(response)
      end

      # Like handle_response, but for a raw binary body (an avatar photo): no JSON parsing,
      # a missing photo (404 ImageNotFound) answers nil instead of raising, and an oversized
      # body is rejected rather than held in memory
      def handle_binary_response(response)
        return nil if response.is_a?(Net::HTTPNotFound)
        return binary_body(response) if response.is_a?(Net::HTTPSuccess)

        raise_http_error(response)
      end

      # :reek:FeatureEnvy (just reads the raw response)
      def binary_body(response)
        body = response.body.to_s
        max = ApiClient::MAX_BINARY_BYTES
        raise ApiError, "Response too large (max #{max} bytes)" if body.bytesize > max

        { body: body, content_type: response['Content-Type'].to_s }
      end

      def raise_http_error(response)
        case response
        when Net::HTTPUnauthorized   then raise ApiError.new('Invalid token or session expired', status_code: 401)
        when Net::HTTPForbidden      then raise ApiError.new('Access forbidden', status_code: 403)
        when Net::HTTPTooManyRequests then raise_rate_limit(response)
        else
          code = response.code
          raise ApiError.new("HTTP #{code}: #{response.message}",
                             status_code: code.to_i, error_code: error_code(response.body))
        end
      end

      # Graph explains a 4xx as {"error": {"code": ...}}; other services may not
      def error_code(body)
        text = body.to_s
        error = JSON.parse(text)['error'] if text.start_with?('{')
        error['code'] if error.is_a?(Hash)
      rescue JSON::ParserError
        nil
      end

      def raise_rate_limit(response)
        retry_after = response['Retry-After']
        suffix = retry_after ? "retry after #{retry_after} seconds" : 'please wait and try again'
        raise ApiError.new("Rate limited - #{suffix}", status_code: 429)
      end

      def parse_json_body(response)
        no_content?(response) ? {} : JSON.parse(response.body)
      rescue JSON::ParserError
        raise ApiError, 'Invalid JSON response from Teams API'
      end

      def no_content?(response)
        EMPTY_SUCCESS.any? { |klass| response.is_a?(klass) } || response.body.to_s.strip.empty?
      end
    end

    # HTTP client for Teams API with connection pooling and multi-endpoint support
    # :reek:DataClump (request/account/endpoint_key together select and sign one HTTP request)
    class ApiClient
      include ConnectionPool
      include ResponseHandler
      include WriteRequests

      NETWORK_ERRORS = [
        SocketError, Errno::ECONNREFUSED, Errno::ECONNRESET, Errno::ETIMEDOUT,
        Errno::EHOSTUNREACH, Net::OpenTimeout, Net::ReadTimeout, OpenSSL::SSL::SSLError
      ].freeze

      # A photo should never be more than a couple hundred KB; this keeps a misbehaving
      # server from parking an enormous body in memory
      MAX_BINARY_BYTES = 256 * 1024

      AUTH_HEADERS = {
        msgservice: ->(account) { ['Authentication', account.skype_auth_header] },
        teams: ->(account) { ['Authorization', "Bearer #{account.skype_token}"] },
        presence: ->(account) { ['Authorization', "Bearer #{account.presence_token}"] }
      }.freeze
      DEFAULT_AUTH_HEADER = ->(account) { ['Authorization', account.teams_auth_header] }

      attr_reader :call_count

      def initialize(on_request: nil, on_response: nil, endpoints: {})
        @call_count = 0
        @callbacks = { on_request: on_request, on_response: on_response }
        @http_cache = {}
        @endpoints = DEFAULT_ENDPOINTS.merge(endpoints.transform_keys(&:to_sym))
      end

      def on_request = @callbacks[:on_request]
      def on_response = @callbacks[:on_response]

      def on_request=(callback)
        close_idle_connections
        @callbacks[:on_request] = callback
      end

      def on_response=(callback)
        close_idle_connections
        @callbacks[:on_response] = callback
      end

      def close
        @http_cache.each_value do |http|
          http.finish if http.started?
        rescue IOError
          nil
        end
        @http_cache.clear
      end

      def get(endpoint_key, path, **options)
        account = options.delete(:account)
        base_url = resolve_endpoint(endpoint_key)
        uri = build_request_uri(base_url, path, options.fetch(:params, {}))
        req = Net::HTTP::Get.new(uri)
        apply_headers(req, options.fetch(:headers, {}))
        apply_auth(req, account, endpoint_key)
        run_request(path, get_http_for_endpoint(endpoint_key)) { |http| http.request(req) }
      end

      # Like get, but for a raw binary body (an avatar photo): no JSON content-type on the
      # request, no JSON parsing of the response, and nil (not an error) on 404
      def get_binary(endpoint_key, path, **options)
        account = options.delete(:account)
        base_url = resolve_endpoint(endpoint_key)
        uri = build_request_uri(base_url, path, options.fetch(:params, {}))
        req = Net::HTTP::Get.new(uri)
        apply_headers(req, options.fetch(:headers, {}))
        apply_binary_auth(req, account, endpoint_key)
        run_request(path, get_http_for_endpoint(endpoint_key), handler: method(:handle_binary_response)) do |http|
          http.request(req)
        end
      end

      private

      def close_idle_connections
        @http_cache.select! { |_key, http| http.started? }
      end

      def apply_headers(request, headers)
        headers.each { |key, value| request[key] = value }
      end

      def build_request_uri(base_url, path, params)
        URI(path.start_with?('http') ? path : "#{base_url}#{path}").tap do |uri|
          uri.query = URI.encode_www_form(params) if params&.any?
        end
      end

      def resolve_endpoint(key) = @endpoints[key] || raise(ArgumentError, "Unknown endpoint: #{key}")

      def apply_auth(request, account, endpoint_key)
        request['Content-Type'] = 'application/json'
        set_auth_header(request, account, endpoint_key)
      end

      # Like apply_auth, but without forcing a JSON request Content-Type (a binary GET has none)
      def apply_binary_auth(request, account, endpoint_key)
        set_auth_header(request, account, endpoint_key)
      end

      def set_auth_header(request, account, endpoint_key)
        header, value = AUTH_HEADERS.fetch(endpoint_key, DEFAULT_AUTH_HEADER).call(account)
        request[header] = value
      end

      def run_request(path, http, handler: method(:handle_response))
        track_request(path)
        response = yield(http)
        process_response(path, response, handler)
      rescue *NETWORK_ERRORS => e
        raise ApiError, "Network error: #{e.message}"
      end

      def track_request(path)
        @call_count += 1
        @callbacks[:on_request]&.call(path, @call_count)
      end

      def process_response(path, response, handler = method(:handle_response))
        @callbacks[:on_response]&.call(path, response.code)
        handler.call(response)
      end
    end
  end
end
