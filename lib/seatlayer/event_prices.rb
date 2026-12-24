# frozen_string_literal: true

module SeatLayer
  # Event prices: ticket types, single seats, and group discounts.
  class Events < Resource
    # Read the event's ticket-type prices and their revision.
    def retrieve_event_pricing(event_key)
      @client.get("/v1/events/#{encode(event_key)}/pricing")
    end

    # Replace the event's ticket-type prices. Send every category once. The expected
    # revision stops two writers overwriting each other. Each of +categories+ takes
    # +"key"+, and optionally +"price"+, +"tiers"+. Single-attempt.
    def update_event_pricing(event_key, expected_revision:, categories:)
      @client.put(
        "/v1/events/#{encode(event_key)}/pricing",
        { "expectedRevision" => expected_revision, "categories" => categories }
      )
    end

    # List the seats that have their own price.
    def list_seat_prices(event_key)
      @client.get("/v1/events/#{encode(event_key)}/seat-prices")
    end

    # Set or clear the price of single seats. Send only the seats that change. Clears
    # apply before sets. Each of +set+ takes +"labels"+, and optionally +"price"+,
    # +"tiers"+. Single-attempt.
    def update_seat_prices(event_key, expected_revision:, set: nil, clear: nil)
      @client.patch(
        "/v1/events/#{encode(event_key)}/seat-prices",
        compact({ "expectedRevision" => expected_revision, "set" => set, "clear" => clear })
      )
    end

    # Clear every seat's own price. Single-attempt.
    def delete_seat_prices(event_key, expected_revision:)
      @client.delete(
        "/v1/events/#{encode(event_key)}/seat-prices",
        body: { "expectedRevision" => expected_revision }
      )
    end

    # List the event's group discounts.
    def list_event_group_discounts(event_key)
      @client.get("/v1/events/#{encode(event_key)}/group-discounts")
    end

    # Replace the event's group discounts. A discount left out is gone; orders that
    # used it stay as they are. Each of +group_discounts+ takes +"minTickets"+,
    # +"kind"+, and optionally +"id"+, +"percent"+, +"amountMinor"+, +"ticketTypes"+,
    # +"startsAt"+, +"endsAt"+. Single-attempt.
    def replace_event_group_discounts(event_key, group_discounts:)
      @client.put(
        "/v1/events/#{encode(event_key)}/group-discounts",
        { "groupDiscounts" => group_discounts }
      )
    end
  end
end
