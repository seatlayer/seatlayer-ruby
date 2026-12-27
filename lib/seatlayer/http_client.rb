# frozen_string_literal: true

require "json"
require "net/http"
require "securerandom"
require "uri"
require_relative "connection_pool"
require_relative "retry"

module SeatLayer
  # The transport: auth, idempotency, retry, and error mapping.
  #
  # Built on net/http from the standard library rather than Faraday or HTTParty.
  # A server SDK that drags in an HTTP stack becomes a supply-chain surface for
  # every customer who installs it, and can conflict with whatever the host
  # application already uses.
  #
  # @api private
  class HTTPClient
    DEFAULT_BASE_URL = "https://api.seatlayer.io"
    # The most times one call is sent, the first included.
    DEFAULT_MAX_RETRIES = 5
    # The time limit of one try, in seconds. The first try of a read gets at most 5.
    DEFAULT_TIMEOUT = 30.0
    # The time limit of the whole call, with every try and wait, in seconds.
    DEFAULT_TOTAL_TIMEOUT = 60.0

    # The API's own charset for Idempotency-Key.
    IDEMPOTENCY_KEY_PATTERN = /\A[A-Za-z0-9._:-]{1,128}\z/

    # @return [String] "live", "test", or "unknown", derived from the key prefix.
    attr_reader :mode
    attr_reader :base_url

    def initialize(secret_key:, base_url: DEFAULT_BASE_URL, max_retries: DEFAULT_MAX_RETRIES,
                   timeout: DEFAULT_TIMEOUT, transport: nil, total_timeout: nil)
      raise ArgumentError, "A SeatLayer secret key is required." if secret_key.nil? || secret_key.empty?

      # Caught here rather than as a 401 three round-trips later. The pk_ case
      # gets its own message: it is the one people paste by mistake.
      if secret_key.start_with?("pk_")
        raise ArgumentError,
              "That is a publishable key. The server SDK needs a secret key (sk_live_… or sk_test_…)."
      end
      unless secret_key.start_with?("sk_")
        raise ArgumentError, "A SeatLayer secret key starts with sk_live_ or sk_test_."
      end

      @secret_key = secret_key
      @base_url = base_url.sub(%r{/+\z}, "")
      @limits = Retry::Limits.new(tries: max_retries, timeout: timeout, total_timeout: total_timeout)
      @transport = transport
      @connections = ConnectionPool.new(URI.parse(@base_url))
      @mode = if secret_key.start_with?("sk_test_") then "test"
              elsif secret_key.start_with?("sk_live_") then "live"
              else "unknown"
              end
    end

    def self.validate_idempotency_key!(key)
      return if IDEMPOTENCY_KEY_PATTERN.match?(key)

      raise ArgumentError,
            "Invalid Idempotency-Key #{key.inspect}: allowed characters are " \
            "A-Z a-z 0-9 . _ : - and the length must be 1-128."
    end

    # Percent-encode a path segment, including slashes.
    def self.encode(segment)
      URI.encode_www_form_component(segment.to_s).gsub("+", "%20")
    end

    # Reads are sent again when they fail. A mutation is sent again only as far as its
    # +retry_policy+ allows, see Retry.
    def request(method, path, query: nil, body: nil, raw_body: nil, content_type: nil,
                idempotency_key: nil, retry_policy: :none)
      result, = perform(method, path, query: query, body: body, raw_body: raw_body,
                                      content_type: content_type, idempotency_key: idempotency_key,
                                      retry_policy: retry_policy)
      result
    end

    def get(path, query = nil)
      request("GET", path, query: query)
    end

    # Internal path for CSV exports. Same auth, retries and error mapping as
    # #get, but a success body comes back as the raw String, never parsed.
    def get_text(path, query = nil)
      headers = default_headers.merge("Accept" => "text/csv")
      # A long download is not cut short: it is being answered.
      plan = Retry.new(:read, @limits, cut_first_read: false)
      result, = execute("GET", build_url(path, query), headers, nil, plan, text: true)
      result
    end

    def post(path, body = nil, idempotency_key: nil, retry_policy: :none)
      request("POST", path, body: body, idempotency_key: idempotency_key, retry_policy: retry_policy)
    end

    # Internal path for a mutation whose body names what it does, so the API does it once
    # however often it arrives. Returns the answer and whether the request was sent more
    # than once: the answer may then be about the earlier try.
    def post_safe_to_repeat(path, body, idempotency_key: nil)
      perform("POST", path, body: body, idempotency_key: idempotency_key, retry_policy: :safe)
    end

    # Internal path for non-POST mutations backed by exact response replay.
    def mutation_with_header_replay(method, path, body = nil, query: nil, idempotency_key: nil)
      request(method, path, query: query, body: body, idempotency_key: idempotency_key,
                            retry_policy: :header_replay)
    end

    def put(path, body)
      request("PUT", path, body: body)
    end

    def put_raw(path, raw_body, content_type: "application/octet-stream")
      request("PUT", path, raw_body: raw_body, content_type: content_type)
    end

    def patch(path, body)
      request("PATCH", path, body: body)
    end

    def delete(path, query = nil, body: nil)
      request("DELETE", path, query: query, body: body)
    end

    private

    def perform(method, path, retry_policy:, query: nil, body: nil, raw_body: nil,
                content_type: nil, idempotency_key: nil)
      headers = default_headers
      payload = build_payload(body, raw_body, content_type, headers)
      retry_policy = :read if %w[GET HEAD].include?(method)

      # Only operations with exact server-side response replay get an automatic key. A
      # caller key on any other mutation is forwarded, but does not make it repeatable.
      key = idempotency_key unless retry_policy == :read
      key ||= SecureRandom.uuid if retry_policy == :header_replay
      if key
        self.class.validate_idempotency_key!(key)
        headers["Idempotency-Key"] = key
      end

      execute(method, build_url(path, query), headers, payload, Retry.new(retry_policy, @limits))
    rescue APIError, ConnectionError => e
      e.idempotency_key = key if retry_policy == :header_replay
      raise
    end

    def build_url(path, query)
      url = @base_url + path
      return url unless query

      pairs = query.compact
      pairs.empty? ? url : "#{url}?#{URI.encode_www_form(pairs)}"
    end

    def default_headers
      {
        "Authorization" => "Bearer #{@secret_key}",
        "Accept" => "application/json",
        "User-Agent" => "seatlayer-ruby/#{VERSION}"
      }
    end

    def build_payload(body, raw_body, content_type, headers)
      raise ArgumentError, "body and raw_body are mutually exclusive" if !body.nil? && !raw_body.nil?

      unless raw_body.nil?
        headers["Content-Type"] = content_type || "application/octet-stream"
        return raw_body
      end
      return if body.nil?

      headers["Content-Type"] = "application/json"
      JSON.generate(body)
    end

    # Sends one call as often as its plan allows. Returns the answer and whether the
    # request was sent more than once.
    def execute(method, url, headers, payload, plan, text: false)
      loop do
        begin
          response = send_request(method, url, headers, payload,
                                  timeout: plan.start, reuse: plan.policy != :none)
        rescue ConnectionError => e
          wait = plan.after_connection_error(e)
          raise e if wait.nil?

          sleep(wait)
          next
        end
        status = response[:status]
        return [parse_success(status, response[:body], text), plan.repeated?] if status.between?(200, 299)

        error, retry_after = api_error(response)
        wait = plan.after_api_error(error, retry_after)
        raise error if wait.nil?

        sleep(wait)
      end
    end

    # The typed error of an answer, and the seconds it asks to wait, if it says.
    def api_error(response)
      body = decode_error_body(response[:body])
      retry_after = parse_retry_after(response[:headers], body)
      error = APIError.from_response(
        status: response[:status], body: body,
        request_id: response[:headers]["x-request-id"], retry_after: retry_after || 1.0
      )
      [error, retry_after]
    end

    # A proxy or WAF can answer with HTML; that must not become a parse crash
    # that hides the real status from the caller.
    def decode_error_body(body)
      parsed = JSON.parse(body.to_s)
      parsed.is_a?(Hash) ? parsed : {}
    rescue JSON::ParserError
      {}
    end

    def parse_success(status, body, text)
      return body.to_s if text
      return {} if status == 204 || body.nil? || body.empty?

      JSON.parse(body)
    rescue JSON::ParserError
      raise ConnectionError, "The API answered #{status} with a body that is not JSON."
    end

    def send_request(method, url, headers, payload, timeout:, reuse:)
      return @transport.call(method, url, headers, payload) if @transport

      http_request = Net::HTTP.const_get(method.capitalize).new(URI.parse(url))
      headers.each { |name, value| http_request[name] = value }
      http_request.body = payload if payload
      @connections.request(http_request, timeout: timeout, reuse: reuse)
    rescue StandardError => e
      raise ConnectionError, "Request to #{method} #{url} failed: #{e.message}"
    end

    # Seconds the server asked for, or nil when it did not say.
    def parse_retry_after(headers, body)
      header = headers["retry-after"]
      if header
        seconds = Float(header, exception: false)
        return seconds if seconds && seconds >= 0
      end
      # Fall back to the JSON field for routes that predate the headers.
      field = body["retryAfterSeconds"]
      field.to_f if field.is_a?(Numeric) && field >= 0
    end
  end
end
