# frozen_string_literal: true

require_relative "seatlayer/version"
require_relative "seatlayer/errors"
require_relative "seatlayer/http_client"
require_relative "seatlayer/resources"
require_relative "seatlayer/inventory"
require_relative "seatlayer/channels"
require_relative "seatlayer/performance_groups"
require_relative "seatlayer/seasons"
require_relative "seatlayer/holders"
require_relative "seatlayer/orders"
require_relative "seatlayer/event_series"
require_relative "seatlayer/event_prices"
require_relative "seatlayer/event_groups"
require_relative "seatlayer/customers"
require_relative "seatlayer/guests"
require_relative "seatlayer/webhook"

# Official Ruby server SDK for the SeatLayer reserved-seating API.
#
# Server-side only: this gem authenticates with your secret key. Never load it
# anywhere a ticket buyer can reach — browser surfaces get short-lived, scoped
# tokens that you mint with SeatLayer::Sessions.
#
#   client = SeatLayer::Client.new(ENV.fetch("SEATLAYER_SECRET_KEY"))
#   held = client.inventory.hold_best_available("summer-gala", qty: 4)
module SeatLayer
  # The SeatLayer client.
  class Client
    attr_reader :charts, :events, :inventory, :channels, :performance_groups, :sessions,
                :seasons, :webhooks, :workspaces, :templates, :holders, :orders, :event_series,
                :customers, :guests

    # +max_retries+ is the most times one call is sent, the first included; 1 turns repeats
    # off. +timeout+ is the limit of one try in seconds; the first try of a read gets at
    # most 5. +total_timeout+ is the limit of the whole call, with every try and wait: 60
    # seconds, or +timeout+ when that is longer. Only the wait a 429 asks for may go past
    # that default; a limit you set is never passed.
    def initialize(secret_key, base_url: HTTPClient::DEFAULT_BASE_URL,
                   max_retries: HTTPClient::DEFAULT_MAX_RETRIES,
                   timeout: HTTPClient::DEFAULT_TIMEOUT, transport: nil, total_timeout: nil)
      @http = HTTPClient.new(secret_key: secret_key, base_url: base_url,
                             max_retries: max_retries, timeout: timeout, transport: transport,
                             total_timeout: total_timeout)

      @charts = Charts.new(@http)
      @events = Events.new(@http)
      @inventory = Inventory.new(@http)
      @channels = Channels.new(@http)
      @performance_groups = PerformanceGroups.new(@http)
      @seasons = Seasons.new(@http)
      @holders = Holders.new(@http)
      @orders = Orders.new(@http)
      @event_series = EventSeries.new(@http)
      @customers = Customers.new(@http)
      @guests = Guests.new(@http)
      @sessions = Sessions.new(@http)
      @templates = Templates.new(@http)
      @webhooks = Webhooks.new(@http)
      @workspaces = Workspaces.new(@http)
    end

    # @return [String] "live" or "test", derived from the key prefix.
    def mode
      @http.mode
    end

    # Dependency-aware readiness probe. +deep+ true also checks the services behind it.
    def ready(deep: false)
      @http.get("/health/ready", deep ? { "deep" => 1 } : nil)
    end

    # Check the secret key and read the organization, mode and scopes it belongs to.
    def retrieve_me
      @http.get("/v1/me")
    end

    # Escape hatch for surface this SDK does not wrap yet. A read is sent again when it
    # fails. A change is sent once, because the SDK cannot know that an unknown operation
    # is safe to repeat.
    def request(method, path, query: nil, body: nil, raw_body: nil, content_type: nil,
                idempotency_key: nil)
      @http.request(method, path, query: query, body: body, raw_body: raw_body,
                                  content_type: content_type, idempotency_key: idempotency_key)
    end
  end
end
