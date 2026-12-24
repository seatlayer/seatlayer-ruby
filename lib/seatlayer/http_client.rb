# frozen_string_literal: true

require "json"
require "net/http"
require "securerandom"
require "uri"
require_relative "connection_pool"

module SeatLayer
  # The transport: auth, idempotency, retry, and error mapping.
  #
  # Built on net/http from the standard library rather than Faraday or HTTParty.
  # A server SDK that drags in an HTTP stack becomes a supply-chain surface for
  # every customer who installs it, and can conflict with whatever the host
  # application already uses.
  class HTTPClient
    DEFAULT_BASE_URL = "https://api.seatlayer.io"
    DEFAULT_MAX_RETRIES = 3
    DEFAULT_TIMEOUT = 30.0

    # The longest Retry-After the client sleeps through on its own, in seconds. A
    # rate-limit window rolls over within a minute. A longer wait goes back to the
    # caller as the error, which carries the number, instead of blocking a request
    # handler for it.
    MAX_RATE_LIMIT_WAIT = 60.0
    MAX_UNAVAILABLE_WAIT = 10.0

    # The API's own charset for Idempotency-Key.
    IDEMPOTENCY_KEY_PATTERN = /\A[A-Za-z0-9._:-]{1,128}\z/

    # @return [String] "live", "test", or "unknown", derived from the key prefix.
    attr_reader :mode
    attr_reader :base_url

    def initialize(secret_key:, base_url: DEFAULT_BASE_URL, max_retries: DEFAULT_MAX_RETRIES,
                   timeout: DEFAULT_TIMEOUT, transport: nil)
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
      @max_retries = max_retries
      @timeout = timeout
      @transport = transport
      @connections = ConnectionPool.new(URI.parse(@base_url), timeout)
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

    def request(method, path, query: nil, body: nil, raw_body: nil, content_type: nil,
                idempotency_key: nil, retry_policy: :none)
      url = build_url(path, query)
      headers = default_headers
      payload = build_payload(body, raw_body, content_type, headers)

      # Only operations with exact server-side response replay get an automatic
      # key. A caller key on any other mutation is forwarded, but cannot opt that
      # operation into automatic retries.
      unless %w[GET HEAD].include?(method)
        key = idempotency_key
        key ||= SecureRandom.uuid if retry_policy == :header_replay
        if key
          self.class.validate_idempotency_key!(key)
          headers["Idempotency-Key"] = key
        end
      end

      retry_allowed = %w[GET HEAD].include?(method) || retry_policy == :header_replay
      execute(method, url, headers, payload, retry_allowed: retry_allowed)
    end

    def get(path, query = nil)
      request("GET", path, query: query)
    end

    # Internal path for CSV exports. Same auth, retries and error mapping as
    # #get, but a success body comes back as the raw String, never parsed.
    def get_text(path, query = nil)
      headers = default_headers.merge("Accept" => "text/csv")
      execute("GET", build_url(path, query), headers, nil, retry_allowed: true, text: true)
    end

    def post(path, body = nil, idempotency_key: nil, retry_policy: :none)
      request("POST", path, body: body, idempotency_key: idempotency_key, retry_policy: retry_policy)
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

    # The retry loop, extracted from #request so each piece stays readable: the
    # public method builds the call, this one decides how many times to make it.
    def execute(method, url, headers, payload, retry_allowed:, text: false)
      last_error = nil

      @max_retries.times do |attempt|
        begin
          response = send_request(method, url, headers, payload, reuse: retry_allowed)
          status = response[:status]
          return parse_success(status, response[:body], text) if status >= 200 && status < 300
        rescue ConnectionError => e
          raise e unless retry_allowed && attempt < @max_retries - 1

          last_error = e
          sleep(jitter(attempt))
          next
        end

        error_body = decode_error_body(response[:body])
        retry_after = parse_retry_after(response[:headers], error_body)

        if retry_allowed && retryable?(status) && attempt < @max_retries - 1
          delay = retry_delay(status, attempt, retry_after)
          if delay
            sleep(delay)
            next
          end
        end

        raise APIError.from_response(
          status: status, body: error_body,
          request_id: response[:headers]["x-request-id"], retry_after: retry_after || 1.0
        )
      end

      raise last_error || ConnectionError.new("Request failed with no attempts made.")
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

    def send_request(method, url, headers, payload, reuse:)
      return @transport.call(method, url, headers, payload) if @transport

      http_request = Net::HTTP.const_get(method.capitalize).new(URI.parse(url))
      headers.each { |name, value| http_request[name] = value }
      http_request.body = payload if payload
      @connections.request(http_request, reuse: reuse)
    rescue StandardError => e
      raise ConnectionError, "Request to #{method} #{url} failed: #{e.message}"
    end

    # Retry only what is safe to retry. 429 and 5xx are transient by definition;
    # a 4xx is the API saying the request itself is wrong, and retrying only
    # burns rate-limit budget and delays the error the caller needs to see.
    def retryable?(status)
      status == 429 || status == 408 || (status >= 500 && status < 600)
    end

    # Exponential with full jitter, so a fleet of workers limited at the same
    # moment does not retry in lockstep and re-limit itself.
    def jitter(attempt)
      rand * [8.0, 0.25 * (2**attempt)].min
    end

    # How long to wait before the next attempt, or nil when the server asked for
    # more than the client waits: an earlier attempt could not succeed.
    def retry_delay(status, attempt, retry_after)
      return status == 429 ? 1.0 : jitter(attempt) if retry_after.nil?

      longest = status == 429 ? MAX_RATE_LIMIT_WAIT : MAX_UNAVAILABLE_WAIT
      retry_after if retry_after <= longest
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
