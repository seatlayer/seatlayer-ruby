# frozen_string_literal: true

module SeatLayer
  # Group bookings, where one leader's group pays for its seats, and check-ins at the door.
  class Events < Resource
    # Read the event's group booking settings.
    def retrieve_event_group_bookings(event_key)
      @client.get("/v1/events/#{encode(event_key)}/group-bookings")
    end

    # Change the event's group booking settings. A setting left out stays as it is.
    # Pass +nil+ for +first_payment_percent+ when a group pays for every seat at once.
    # Single-attempt.
    def update_event_group_bookings(event_key, enabled: nil, min_seats: nil, max_seats: nil,
                                    first_payment_percent: UNSET, pay_by_days: nil,
                                    max_unpaid_seats: nil)
      body = compact({ "enabled" => enabled, "minSeats" => min_seats, "maxSeats" => max_seats,
                       "payByDays" => pay_by_days, "maxUnpaidSeats" => max_unpaid_seats })
      body.merge!(supplied({ "firstPaymentPercent" => first_payment_percent }))
      @client.put("/v1/events/#{encode(event_key)}/group-bookings", body)
    end

    # List the event's groups with what is paid and still to pay.
    def list_event_groups(event_key)
      @client.get("/v1/events/#{encode(event_key)}/group-bookings/groups")
    end

    # Email a group's leader a new link and end the old one. Single-attempt.
    def send_group_leader_link(event_key, group_id)
      @client.post(
        "/v1/events/#{encode(event_key)}/group-bookings/groups/#{encode(group_id)}/new-link"
      )
    end

    # List the tickets let in at the door, newest first.
    def list_event_check_ins(event_key, cursor: nil, limit: nil)
      @client.get(
        "/v1/events/#{encode(event_key)}/check-ins",
        compact({ "cursor" => cursor, "limit" => limit })
      )
    end
  end
end
