# frozen_string_literal: true

module SeatLayer
  # Holds, booking, blocking and availability.
  #
  # Two complete flows, both first-class:
  #
  #   browser holds → retrieve_hold for authoritative pricing → charge → book(hold_id:)
  #   backend books labels directly — box office, phone sales, comps
  #
  # Never price from what the browser tells you. +retrieve_hold+ is the
  # authoritative answer, which is why it is a separate call.
  class Inventory < Resource
    # Explicit keywords keep allocation authority visible at every sale call.
    # rubocop:disable Metrics/ParameterLists

    # Hold objects by label for a short time.
    #
    # Safe when an answer gets lost: the SDK sends the same hold again and gets the one it
    # already made. A call with +replace_hold_id+ is sent once.
    def hold(event_key, labels: nil, selections: nil, ttl_ms: nil,
             replace_hold_id: nil, channel_ids: nil, ignore_channel_restrictions: nil,
             reason: nil, idempotency_key: nil)
      body = compact({ "labels" => labels, "selections" => selections,
                       "ttlMs" => ttl_ms, "replaceHoldId" => replace_hold_id,
                       "channelIds" => channel_ids,
                       "ignoreChannelRestrictions" => ignore_channel_restrictions,
                       "reason" => reason })
      path = path(event_key, "/hold")
      return @client.post(path, body, idempotency_key: idempotency_key) if replace_hold_id

      send_hold(path, body, idempotency_key)
    end

    # Ask us to pick the best free objects and hold them.
    #
    # The picker is the one the buyer widget uses, so a phone order and a web
    # order get the same answer for the same inventory. A +qty+ above the server
    # cap is clamped, not rejected. +near_labels+ picks seats close to these ones, and
    # +prefer_aisle+ starts from the aisle. +accessibility+ picks only seats with at
    # least one of these needs, such as <tt>["wheelchair"]</tt>. Safe when an answer gets
    # lost, like #hold.
    def hold_best_available(event_key, qty:, category_key: nil, zone_id: nil,
                            ttl_ms: nil, channel_ids: nil, ignore_channel_restrictions: nil,
                            reason: nil, idempotency_key: nil, near_labels: nil, prefer_aisle: nil,
                            accessibility: nil)
      body = compact({ "qty" => qty, "categoryKey" => category_key,
                       "zoneId" => zone_id, "ttlMs" => ttl_ms,
                       "channelIds" => channel_ids,
                       "ignoreChannelRestrictions" => ignore_channel_restrictions,
                       "reason" => reason, "nearLabels" => near_labels,
                       "preferAisle" => prefer_aisle, "accessibility" => accessibility })
      send_hold(path(event_key, "/best-available"), body, idempotency_key)
    end

    # Pick and book in one call — the box-office shape.
    #
    # Prefer this over hold-then-book when payment is already taken: a failure
    # between two calls would strand inventory until the TTL expired. +near_labels+ picks
    # seats close to these ones, and +prefer_aisle+ starts from the aisle. +accessibility+
    # picks only seats with at least one of these needs, such as <tt>["wheelchair"]</tt>.
    def book_best_available(event_key, qty:, booking_ref:, category_key: nil,
                            zone_id: nil, channel_ids: nil, ignore_channel_restrictions: nil,
                            reason: nil, idempotency_key: nil, near_labels: nil, prefer_aisle: nil,
                            accessibility: nil)
      body = compact({ "qty" => qty, "bookingRef" => normalise_booking_ref(booking_ref),
                       "categoryKey" => category_key, "zoneId" => zone_id,
                       "channelIds" => channel_ids,
                       "ignoreChannelRestrictions" => ignore_channel_restrictions,
                       "reason" => reason, "nearLabels" => near_labels,
                       "preferAisle" => prefer_aisle, "accessibility" => accessibility })
      @client.post(path(event_key, "/best-available-book"), body, idempotency_key: idempotency_key)
    end
    # rubocop:enable Metrics/ParameterLists

    # Push an active hold's expiry out by a fresh window before it lapses.
    #
    # Use this rather than release-and-re-hold when an order takes longer than
    # the checkout window — invoiced sales, a phone order on hold. Releasing
    # first hands the seats to whoever is racing for them in between. A hold that
    # is gone, expired, or at its renewal cap answers 409 +cannot_extend+.
    def extend_hold(event_key, hold_id, ttl_ms: nil, channel_ids: nil,
                    ignore_channel_restrictions: nil, reason: nil)
      body = compact({ "holdId" => hold_id, "ttlMs" => ttl_ms,
                       "channelIds" => channel_ids,
                       "ignoreChannelRestrictions" => ignore_channel_restrictions,
                       "reason" => reason })
      @client.post(path(event_key, "/extend"), body)
    end

    # Authoritative items and prices. Charge from this, not the browser.
    def retrieve_hold(event_key, hold_id)
      @client.get(path(event_key, "/holds/#{encode(hold_id)}"))
    end

    # Free a hold early. Sent again when an answer gets lost: +released+ is then empty if
    # the first try had already freed the labels.
    def release(event_key, labels:, hold_id:)
      result, = @client.post_safe_to_repeat(path(event_key, "/release"),
                                            { "labels" => labels, "holdId" => hold_id })
      result
    end

    # Book held seats, or seats by label. +block_ref+ books seats you set aside with
    # +block_best_available+: send it with +labels+ and without +hold_id+. A booking whose
    # answer gets lost is sent again: one +booking_ref+ books each seat once.
    # rubocop:disable-next Metrics/ParameterLists
    def book(event_key, hold_id: nil, labels: nil, booking_ref: nil, channel_ids: nil,
             ignore_channel_restrictions: nil, reason: nil, idempotency_key: nil, block_ref: nil)
      body = compact({ "holdId" => hold_id, "labels" => labels,
                       "bookingRef" => normalise_booking_ref(booking_ref),
                       "channelIds" => channel_ids,
                       "ignoreChannelRestrictions" => ignore_channel_restrictions,
                       "reason" => reason, "blockRef" => block_ref })
      send_booking(path(event_key, "/book"), body, idempotency_key)
    end

    def box_office_book(event_key, labels:, booking_ref:, idempotency_key: nil)
      send_booking(path(event_key, "/box-book"),
                   { "labels" => labels, "bookingRef" => normalise_booking_ref(booking_ref) },
                   idempotency_key)
    end

    # Reverse a booking. Requires a key with cancel authority.
    def unbook(event_key, labels:, booking_ref:)
      @client.post(path(event_key, "/unbook"),
                   { "labels" => labels, "bookingRef" => normalise_booking_ref(booking_ref) })
    end

    # Hold inventory back from sale (house seats, production holds). +reason+ is kept in
    # the event's log, up to 280 characters.
    def block(event_key, labels:, release_at: nil, reason: nil)
      @client.post(path(event_key, "/block"),
                   compact({ "labels" => labels, "releaseAt" => release_at, "reason" => reason }))
    end

    def unblock(event_key, labels:)
      @client.post(path(event_key, "/unblock"), { "labels" => labels })
    end

    def unblock_all(event_key)
      @client.post(path(event_key, "/unblock-all"))
    end

    # Pick the best free objects and block them until a set time. Times are epoch
    # milliseconds. Send the same +block_ref+ with the labels to book these seats
    # later. +accessibility+ picks only seats with at least one of these needs.
    # Single-attempt.
    # rubocop:disable-next Metrics/ParameterLists
    def block_best_available(event_key, qty:, release_at:, block_ref:, category_key: nil,
                             zone_id: nil, near_labels: nil, prefer_aisle: nil, channel_ids: nil,
                             ignore_channel_restrictions: nil, reason: nil, accessibility: nil)
      @client.post(
        path(event_key, "/best-available-block"),
        compact({ "qty" => qty, "releaseAt" => release_at, "blockRef" => block_ref,
                  "categoryKey" => category_key, "zoneId" => zone_id, "nearLabels" => near_labels,
                  "preferAisle" => prefer_aisle, "channelIds" => channel_ids,
                  "ignoreChannelRestrictions" => ignore_channel_restrictions, "reason" => reason,
                  "accessibility" => accessibility })
      )
    end

    def retrieve_availability(event_key)
      @client.get(path(event_key, "/availability"))
    end

    def update_availability(event_key, fields)
      @client.post(path(event_key, "/availability"), fields)
    end

    # One page of inventory booking lifecycles, newest first. +channel+ is a sales
    # channel's id, or "public" for seats sold with no channel. +from+ and +to+ bound the
    # booking time, in epoch milliseconds.
    def list_bookings(event_key, query: nil, state: nil, limit: nil, cursor: nil, channel: nil,
                      from: nil, to: nil)
      @client.get(path(event_key, "/bookings"),
                  compact({ "q" => query, "state" => state, "limit" => limit, "cursor" => cursor,
                            "channel" => channel, "from" => from, "to" => to }))
    end

    def retrieve_booking(event_key, booking_ref)
      @client.get(path(event_key, "/bookings/#{encode(normalise_booking_ref(booking_ref))}"))
    end

    # Put booked objects up for resale. Single-attempt.
    def put_up_for_resale(event_key, objects:, listing_id: nil)
      @client.put(
        path(event_key, "/actions/put-up-for-resale"),
        compact({ "objects" => objects, "listingId" => listing_id })
      )
    end

    # Take objects off the resale market. Single-attempt.
    def remove_from_resale(event_key, objects:)
      @client.put(path(event_key, "/actions/remove-from-resale"), { "objects" => objects })
    end

    # List the objects on the resale market now.
    def list_resale_listings(event_key)
      @client.get(path(event_key, "/resale-listings"))
    end

    # Count the resale market, and the seats resold since a time. Times are epoch
    # milliseconds.
    def retrieve_resale_summary(event_key, since: nil)
      @client.get(path(event_key, "/resale-summary"), { "since" => since })
    end

    # List booking and cancellation activity after a checkpoint, oldest first. Keep
    # the +checkpoint+ of one answer and send it as +after+ the next time to read only
    # what is new.
    def list_booking_changes(event_key, after: nil, limit: nil)
      @client.get(
        path(event_key, "/booking-changes"),
        compact({ "after" => after, "limit" => limit })
      )
    end

    private

    # A hold carries a key of its own in the body, made for this call: the API answers a
    # second try with the hold the first one made. The caller's key stays the header it
    # always was, which the API reads for standing places only.
    def send_hold(path, body, idempotency_key)
      body = body.merge("idempotencyKey" => SecureRandom.uuid)
      result, = @client.post_safe_to_repeat(path, body, idempotency_key: idempotency_key)
      result
    end

    # A booking is made once per +booking_ref+, however often it arrives. When a try before
    # this answer already made it, "booked" still names its objects.
    def send_booking(path, body, idempotency_key)
      result, repeated = @client.post_safe_to_repeat(path, body, idempotency_key: idempotency_key)
      return result unless repeated && result["alreadyBooked"]

      result.merge("booked" => result["booked"].to_a + result["alreadyBooked"])
    end

    def path(event_key, suffix)
      "/v1/events/#{encode(event_key)}#{suffix}"
    end

    def normalise_booking_ref(booking_ref)
      value = booking_ref&.strip
      return value unless value.nil? || value.empty?

      raise ArgumentError, "booking_ref is required and must be a non-empty stable reference"
    end
  end

  # Short-lived, origin-bound browser tokens.
  #
  # The governing rule: the SDK mints tokens, widgets consume them. Your secret
  # key never reaches a browser.
  class Sessions < Resource
    # The capabilities a manage session can have, in the order the API lists them.
    CAPABILITIES = [
      "event:view", "event:block", "event:categories:manage", "event:tables:manage",
      "event:cancel", "event:reports", "event:channels:view", "event:channels:manage",
      "event:orders:read", "event:refund", "event:tickets:send", "event:door:view",
      "event:door:checkin", "event:boxoffice"
    ].freeze

    # Mint a manage-session token for the control room.
    #
    # The raw API defaults an omitted list to view-only (+event:view+). This SDK
    # still requires an explicit set so browser authority is visible at each call. The
    # API decides which names exist, so one newer than this gem works too.
    def create_manage_session(event_key, allowed_origin:, capabilities:, expires_in_seconds: nil,
                              workspace_id: nil)
      if capabilities.nil? || capabilities.empty?
        raise ArgumentError,
              'capabilities is required: pass the smallest set the page needs, e.g. ["event:view"].'
      end

      body = compact({ "allowedOrigin" => allowed_origin, "capabilities" => capabilities,
                       "expiresInSeconds" => expires_in_seconds,
                       "workspaceId" => workspace_id })
      @client.post("/v1/events/#{encode(event_key)}/manage-sessions", body)
    end

    def revoke_manage_session(event_key, session_id)
      @client.delete("/v1/events/#{encode(event_key)}/manage-sessions/#{encode(session_id)}")
    end

    # Mint a designer token so an organiser can edit a chart inside your own UI.
    # Name the workspace and the chart by SeatLayer's ids, or by your own with
    # +workspace: { "externalRef" => ..., "name" => ... }+ and +chart:+: the first call
    # with a new id makes them. +locale+ sets the Designer's language, for example "de".
    # +person: { "externalRef" => ... }+ says who the session is for, by your own id, never
    # a name or an email address. Copilot shows only with it.
    # Explicit keywords keep each security and feature-policy boundary visible.
    # rubocop:disable-next Metrics/ParameterLists
    def create_designer_session(allowed_origin:, workspace_id: nil, chart_id: nil,
                                workspace: nil, chart: nil, person: nil, authority: nil,
                                can_publish: nil, mode: nil, safe_mode_options: nil,
                                features: nil, expires_in_seconds: nil, locale: nil)
      body = compact({ "workspaceId" => workspace_id, "workspace" => workspace,
                       "chartId" => chart_id, "chart" => chart, "person" => person,
                       "allowedOrigin" => allowed_origin, "authority" => authority,
                       "canPublish" => can_publish, "mode" => mode,
                       "safeModeOptions" => safe_mode_options, "features" => features,
                       "expiresInSeconds" => expires_in_seconds, "locale" => locale })
      @client.post("/v1/designer/sessions", body)
    end

    def revoke_designer_session(session_id)
      @client.delete("/v1/designer/sessions/#{encode(session_id)}")
    end
  end

  # Manage webhook subscriptions. To VERIFY a delivery, see SeatLayer::Webhook.
  class Webhooks < Resource
    # The event names the API sends, in the order it lists them.
    EVENT_NAMES = [
      "seat.booked", "seat.released", "seat.blocked", "hold.expired", "hold.created",
      "hold.extended", "event.created", "event.soldout", "object.resale.listed",
      "object.resale.unlisted", "object.resale.sold", "customer.created", "customer.email_changed",
      "customer.email_news_removed", "order.paid", "order.refunded", "order.cancelled",
      "season.ticket.transfer_sent", "season.ticket.transferred",
      "season.ticket.transfer_cancelled", "season.ticket.issued", "season.ticket.voided",
      "season.structure.activated", "season.structure.closed", "season.structure.archived",
      "season.plan.published", "season.plan.superseded", "season.sales.opened",
      "season.sales.paused", "season.sales.ended", "season.hold.committed", "season.hold.released",
      "season.hold.expired", "season.booking.confirmed", "season.booking.cancelled",
      "season.booking.emergency_requested", "season.occurrence.returned",
      "season.occurrence.reclaimed", "season.renewal.offered", "season.renewal.intent_received",
      "season.renewal.renewed", "season.renewal.declined", "season.renewal.lapsed",
      "season.renewal.released", "season.operation.partial_terminal", "season.amendment.applied",
      "season.performance.added", "season.performance.removed", "season.performance.past",
      "season.performance.postponed", "season.performance.cancelled",
      "season.performance.rescheduled", "season.bulk_action.completed", "season.block.ready",
      "season.block.released", "season.order.paid", "season.order.refunded", "series.created",
      "series.dates_added", "guest.added", "guest.seat_chosen", "guest.seat_changed",
      "guest.released", "guest.removed", "ticket.checked_in"
    ].freeze

    def list
      @client.get("/v1/webhooks")
    end

    # Subscribe a URL to events; the answer has the signing secret, once. The API decides
    # which event names exist, so a name newer than this gem works too.
    def create(url:, events:)
      require_events!(events)
      @client.post("/v1/webhooks", { "url" => url, "events" => events })
    end

    def update(webhook_id, url: nil, events: nil, disabled: nil)
      require_events!(events) unless events.nil?
      fields = compact({ "url" => url, "events" => events, "disabled" => disabled })
      @client.patch("/v1/webhooks/#{encode(webhook_id)}", fields)
    end

    def delete(webhook_id)
      @client.delete("/v1/webhooks/#{encode(webhook_id)}")
    end

    # Send a test delivery and read what your address answered. A webhook that waits for
    # its first test, or that SeatLayer paused after too many failures, turns on when the
    # test works. Single-attempt.
    #
    # This is +verifyWebhook+ in the API reference. It is not +verify+ here, because
    # SeatLayer::Webhook.verify checks a delivery's signature.
    def send_test(webhook_id)
      @client.post("/v1/webhooks/#{encode(webhook_id)}/verify")
    end

    # Replace a webhook's signing secret. The new secret is returned once; the webhook
    # and its history stay as they are. Single-attempt.
    def rotate_secret(webhook_id)
      @client.post("/v1/webhooks/#{encode(webhook_id)}/rotate-secret")
    end

    def list_deliveries(webhook_id, limit: nil, status: nil, before: nil)
      raise ArgumentError, "status must be ok or failed" unless status.nil? || %w[ok failed].include?(status)

      query = compact({ "limit" => limit, "status" => status, "before" => before })
      @client.get("/v1/webhooks/#{encode(webhook_id)}/deliveries", query)
    end

    # Send one stored delivery again, to its own webhook only. Single-attempt.
    def replay_delivery(webhook_id, delivery_id)
      @client.post("/v1/webhooks/#{encode(webhook_id)}/deliveries/#{encode(delivery_id)}/retry")
    end

    private

    def require_events!(events)
      return unless Array(events).empty?

      raise ArgumentError, "events must name at least one SeatLayer webhook event"
    end
  end

  # Workspaces isolate one tenant's charts and events from another's.
  class Workspaces < Resource
    def list
      @client.get("/v1/workspaces")
    end

    def create(name:, external_ref: UNSET, default_region: nil, idempotency_key: nil)
      unless default_region.nil? || EVENT_HOSTING_REGIONS.include?(default_region)
        raise ArgumentError, "default_region must be a supported SeatLayer Event region"
      end

      body = { "name" => name }
      body.merge!(supplied({ "externalRef" => external_ref }))
      body["defaultRegion"] = default_region unless default_region.nil?
      @client.post(
        "/v1/workspaces", body, idempotency_key: idempotency_key, retry_policy: :header_replay
      )
    end

    def retrieve(workspace_id)
      @client.get("/v1/workspaces/#{encode(workspace_id)}")
    end

    # Rename, re-reference, or disable a workspace.
    #
    # The organisation's default workspace cannot be disabled — the API answers
    # 409 +default_workspace_required+. Promote another one first.
    def update(workspace_id, fields)
      region = fields[:default_region] || fields["defaultRegion"]
      unless region.nil? || EVENT_HOSTING_REGIONS.include?(region)
        raise ArgumentError, "default_region must be a supported SeatLayer Event region"
      end

      fields = fields.dup
      fields["defaultRegion"] = fields.delete(:default_region) if fields.key?(:default_region)
      @client.patch("/v1/workspaces/#{encode(workspace_id)}", fields)
    end
  end
end
