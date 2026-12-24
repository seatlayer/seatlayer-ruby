# frozen_string_literal: true

require "json"
require "openssl"

module SeatLayer
  # Webhook signature verification.
  #
  # The most security-sensitive thing an integrator writes by hand, and the two
  # classic mistakes are both easy to make and silent:
  #
  # 1. verifying against a re-serialised body, which changes bytes and fails — or
  #    worse, gets "fixed" by skipping verification entirely;
  # 2. comparing signatures with ==, which leaks the expected value through timing.
  #
  # So the SDK does it, takes the RAW body, and compares in constant time.
  module Webhook
    # Anything after +v1+ is ignored, so a later signature version can be added to the header.
    TIMED_SIGNATURE = /\At=([0-9]{1,12}),v1=([0-9a-f]{64})(?:,|\z)/
    private_constant :TIMED_SIGNATURE

    module_function

    # Verify a delivery and return its decoded payload.
    #
    # +payload+ must be the raw request body. In Rails that is
    # <tt>request.raw_post</tt>; in Sinatra, <tt>request.body.read</tt>. Never a
    # parsed Hash re-encoded.
    #
    # NOTE ON REPLAY: this signature covers the body only, so a captured delivery stays
    # valid. +verify_timed+ refuses an old one. With either, record each event's
    # occurrenceId and ignore repeats: SeatLayer sends an event again when your endpoint
    # did not answer.
    #
    # @raise [SeatLayer::WebhookVerificationError] when the delivery is not ours
    def verify(payload, signature, secret)
      raise WebhookVerificationError, "A webhook signing secret is required." if secret.nil? || secret.empty?

      if signature.nil? || signature.empty?
        raise WebhookVerificationError, "Missing X-SeatLayer-Signature header."
      end

      scheme, _, provided = signature.partition("=")
      if scheme != "sha256" || provided.empty?
        raise WebhookVerificationError,
              "Unsupported signature format #{signature.inspect}; expected \"sha256=<hex>\"."
      end

      verified(payload, payload, provided, secret)
    end

    # Verify a delivery by its timed signature, and refuse one sent too long ago.
    #
    # +timed_signature+ is the <tt>X-SeatLayer-Timed-Signature</tt> header, which every
    # delivery carries. Call this instead of +verify+. A delivery more than
    # +tolerance_seconds+ from your server's clock is refused, so someone who captured one
    # cannot send it again later. A retry by SeatLayer is signed anew, so it passes.
    #
    # @raise [SeatLayer::WebhookVerificationError] when the delivery is not ours, or is old
    def verify_timed(payload, timed_signature, secret, tolerance_seconds: 300)
      raise WebhookVerificationError, "A webhook signing secret is required." if secret.nil? || secret.empty?

      if timed_signature.nil? || timed_signature.empty?
        raise WebhookVerificationError, "Missing X-SeatLayer-Timed-Signature header."
      end

      match = TIMED_SIGNATURE.match(timed_signature.b)
      if match.nil?
        raise WebhookVerificationError, "Unsupported signature format #{timed_signature.inspect}; " \
                                        "expected \"t=<unix seconds>,v1=<hex>\"."
      end

      event = verified(payload, "#{match[1]}.".b + payload.b, match[2], secret)
      if (Time.now.to_f - match[1].to_i).abs > tolerance_seconds
        raise WebhookVerificationError,
              "The delivery was sent more than #{tolerance_seconds} seconds from this server's clock."
      end
      event
    end

    # The parsed payload, once +provided+ is the HMAC of +signed+.
    def verified(payload, signed, provided, secret)
      expected = OpenSSL::HMAC.hexdigest("SHA256", secret, signed)
      # secure_compare is constant time and handles a length mismatch without
      # leaking which of the two failures occurred.
      unless OpenSSL.secure_compare(expected, provided)
        raise WebhookVerificationError, "Webhook signature did not match."
      end

      begin
        JSON.parse(payload)
      rescue JSON::ParserError => e
        raise WebhookVerificationError, "Signature verified but the body is not valid JSON: #{e.message}"
      end
    end
    private_class_method :verified
  end
end
