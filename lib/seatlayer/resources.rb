# frozen_string_literal: true

module SeatLayer
  EVENT_HOSTING_REGIONS = %w[
    western-europe eastern-europe north-america-east north-america-west
    south-america asia-pacific northeast-asia southeast-asia oceania africa middle-east
  ].freeze

  # Shared plumbing for the resource namespaces.
  class Resource
    UNSET = Object.new.freeze

    def initialize(client)
      @client = client
    end

    private

    # Build a request body, dropping nils so optional arguments stay optional
    # rather than being sent as explicit JSON null.
    def compact(hash)
      hash.compact
    end

    # Drop only the private sentinel, preserving nil as explicit JSON null.
    def supplied(hash)
      hash.reject { |_key, value| value.equal?(UNSET) }
    end

    def encode(segment)
      HTTPClient.encode(segment)
    end
  end

  # Seat-map definitions that events are created from.
  #
  # Even when organisers draw their own venues in the embedded Designer you need
  # this: +create_designer_session+ requires a chart id that already exists, so
  # the usual platform flow is copy a template here, then hand over a session.
  class Charts < Resource
    # One page of charts. Pass +cursor+ from the previous page's "nextCursor".
    def list(workspace_id: nil, external_ref: nil, archived: false, limit: nil, cursor: nil)
      query = compact({ "workspaceId" => workspace_id, "externalRef" => external_ref,
                        "limit" => limit, "cursor" => cursor })
      query["archived"] = "1" if archived
      @client.get("/v1/charts", query)
    end

    # Every chart, paging transparently.
    #
    # Returns an Enumerator when no block is given, so it stays lazy — the point
    # of paginating was to not hold an unbounded result set in memory, and
    # returning an Array would hand that problem straight back.
    #
    #   client.charts.list_all { |chart| ... }
    #   client.charts.list_all.lazy.first(5)
    def list_all(**options, &block)
      return enum_for(:list_all, **options) unless block_given?

      cursor = nil
      loop do
        page = list(**options, cursor: cursor)
        Array(page["charts"]).each(&block)
        cursor = page["nextCursor"]
        # An absent cursor terminates, so a caller looping cannot spin forever.
        break if cursor.nil? || cursor.empty?
      end
    end

    def create(name:, doc: nil, external_ref: nil, workspace_id: nil, idempotency_key: nil)
      body = compact({ "name" => name, "doc" => doc,
                       "externalRef" => external_ref, "workspaceId" => workspace_id })
      @client.post(
        "/v1/charts", body, idempotency_key: idempotency_key, retry_policy: :header_replay
      )
    end

    def retrieve(chart_id)
      @client.get("/v1/charts/#{encode(chart_id)}")
    end

    # Replace a chart document or update metadata only.
    #
    # +expected_updated_at+ is required for optimistic concurrency and is not
    # optional here either: without it two concurrent writers silently overwrite
    # each other, and a seat map is exactly the document where that loses work.
    # Read it from +retrieve+ immediately before writing.
    #
    # The Designer is the authoring surface. Use this for bulk programmatic edits
    # and migrations, not for drawing.
    def update(chart_id, doc: UNSET, expected_updated_at: UNSET, name: nil, issues: nil,
               external_ref: UNSET)
      doc_supplied = !doc.equal?(UNSET)
      expected_supplied = !expected_updated_at.equal?(UNSET)
      unless doc_supplied == expected_supplied
        raise ArgumentError, "doc and expected_updated_at must be supplied together"
      end

      body = compact({ "name" => name, "issues" => issues })
      if doc_supplied
        body["doc"] = doc
        body["expectedUpdatedAt"] = expected_updated_at
      end
      body.merge!(supplied({ "externalRef" => external_ref }))
      @client.put("/v1/charts/#{encode(chart_id)}", body)
    end

    def delete(chart_id)
      @client.delete("/v1/charts/#{encode(chart_id)}")
    end

    # Copy a chart — the usual way to provision a venue from a template.
    def copy(chart_id, idempotency_key: nil, name: nil, external_ref: UNSET,
             workspace_id: nil)
      body = compact({ "name" => name, "workspaceId" => workspace_id })
      body.merge!(supplied({ "externalRef" => external_ref }))
      @client.post(
        "/v1/charts/#{encode(chart_id)}/duplicate", body.empty? ? nil : body,
        idempotency_key: idempotency_key, retry_policy: :header_replay
      )
    end

    def archive(chart_id)
      @client.post("/v1/charts/#{encode(chart_id)}/archive")
    end

    def unarchive(chart_id)
      @client.post("/v1/charts/#{encode(chart_id)}/unarchive")
    end

    # Publish the draft. Events can only be created from a published chart.
    def publish(chart_id)
      @client.post("/v1/charts/#{encode(chart_id)}/publish")
    end

    # Start a job that adds seat-view panoramas to a chart draft from a CSV or JSON
    # manifest. Sending the same manifest again for the same draft answers the job
    # that is already there. +format+ is +"csv"+ or +"json"+. Single-attempt.
    def create_panorama_manifest_job(chart_id, text:, format:, expected_updated_at:)
      @client.post(
        "/v1/charts/#{encode(chart_id)}/panorama-manifests",
        { "text" => text, "format" => format, "expectedUpdatedAt" => expected_updated_at }
      )
    end

    # Read a panorama manifest job's state and rows.
    def retrieve_panorama_manifest_job(chart_id, job_id)
      @client.get("/v1/charts/#{encode(chart_id)}/panorama-manifests/#{encode(job_id)}")
    end
  end

  # Published SeatLayer catalogue templates.
  #
  # Instantiation creates an independent draft chart. Publish that returned
  # chart before creating an event from it.
  class Templates < Resource
    # Instantiate a public template into a new draft chart.
    #
    # +fields+ intentionally defaults to an empty Hash: the API requires a JSON
    # object even when there are no overrides, and JSON.generate({}) is `{}`.
    def instantiate_template(template_id, fields: {}, idempotency_key: nil)
      @client.post(
        "/v1/templates/#{encode(template_id)}/instantiate", fields,
        idempotency_key: idempotency_key, retry_policy: :header_replay
      )
    end
  end

  # Event lifecycle, metadata and reports.
  class Events < Resource
    # One page of events.
    #
    # Live availability counts cost one round-trip per event server-side. They
    # are on by default because most callers of a single page want them; pass
    # <tt>counts: false</tt> when paging a whole catalogue. +series_key+ lists only
    # the dates of one event series.
    def list(workspace_id: nil, external_ref: nil, limit: nil, cursor: nil, counts: true,
             series_key: nil)
      query = compact({ "workspaceId" => workspace_id, "externalRef" => external_ref,
                        "limit" => limit, "cursor" => cursor })
      query["counts"] = "0" unless counts
      query["seriesKey"] = series_key unless series_key.nil?
      @client.get("/v1/events", query)
    end

    # Every event, paging transparently. Counts default off here — you are
    # walking the whole list, so per-event availability is rarely what you want
    # and always what it costs.
    def list_all(counts: false, **options, &block)
      return enum_for(:list_all, counts: counts, **options) unless block_given?

      cursor = nil
      loop do
        page = list(**options, counts: counts, cursor: cursor)
        Array(page["events"]).each(&block)
        cursor = page["nextCursor"]
        break if cursor.nil? || cursor.empty?
      end
    end

    # Create an event from a chart. +buyer_checkout+ "seatlayer" lets SeatLayer checkout
    # take the payment, and +booking_mode+ "free" makes bookings nobody pays for; either
    # makes an event that starts in setup, with sales closed. Without them your server
    # books the seats, and the event is live at once. +who_can_book+ is for guest lists:
    # "guests" or "both" (guests first) need one of those two, or the API answers 422
    # who_can_book_needs_seatlayer_checkout. +sales_close_at+ and +auto_end_at+ are epoch
    # milliseconds or an ISO 8601 time with an offset.
    # rubocop:disable-next Metrics/ParameterLists
    def create(chart_id:, name: nil, slug: nil, starts_at: UNSET, venue: UNSET,
               external_ref: UNSET, currency: UNSET, idempotency_key: nil,
               description: UNSET, ends_at: UNSET, timezone: UNSET, locale: UNSET,
               poster_asset_id: UNSET, mode: nil, region: nil, sales_close_at: UNSET,
               auto_end_at: UNSET, who_can_book: nil, booking_mode: nil, buyer_checkout: nil)
      unless region.nil? || EVENT_HOSTING_REGIONS.include?(region)
        raise ArgumentError, "region must be a supported SeatLayer Event region"
      end

      body = compact({ "chartId" => chart_id, "name" => name, "slug" => slug,
                       "mode" => mode, "region" => region, "whoCanBook" => who_can_book,
                       "bookingMode" => booking_mode, "buyerCheckout" => buyer_checkout })
      body.merge!(supplied({ "startsAt" => starts_at, "venue" => venue,
                             "externalRef" => external_ref, "currency" => currency,
                             "description" => description, "endsAt" => ends_at,
                             "timezone" => timezone, "locale" => locale,
                             "posterAssetId" => poster_asset_id,
                             "salesCloseAt" => sales_close_at, "autoEndAt" => auto_end_at }))
      @client.post(
        "/v1/events", body, idempotency_key: idempotency_key, retry_policy: :header_replay
      )
    end

    def retrieve(event_key)
      @client.get("/v1/events/#{encode(event_key)}")
    end

    # Read the Event's exact immutable configuration selection and audit trail.
    def retrieve_configuration_binding(event_key)
      @client.get("/v1/events/#{encode(event_key)}/event-configuration")
    end

    # Attach an exact published configuration version, or pass +nil+ to detach.
    # The expected revision prevents one administrator from silently overwriting
    # another, and the mutation remains deliberately single-attempt.
    def update_configuration_binding(event_key, expected_revision:, configuration:)
      @client.put(
        "/v1/events/#{encode(event_key)}/event-configuration",
        { "expectedRevision" => expected_revision, "configuration" => configuration }
      )
    end

    # Change an event. +fields+ is a Hash with the API's own names; only these change,
    # for example <tt>{ "salesOpenAt" => "2027-01-15T10:00:00+01:00" }</tt>.
    #
    # The names are name, description, startsAt, endsAt, doorsAt, timezone, venue,
    # currency, locale and externalRef; the sale times salesOpenAt, salesCloseAt and
    # autoEndAt; sectionStates; the limits maxTicketsPerOrder, maxTicketsPerBuyer and
    # membersOnly; and for guest lists whoCanBook, seatChoice, guestLinks, parties,
    # teamSeats, guestDates and guestInstructions. +nil+ clears a field that can be empty.
    # expectedEventRevision refuses the change with 409 event_revision_conflict when
    # someone else changed the event first. notifyBuyers true emails ticket holders about
    # a new time or venue.
    def update(event_key, fields)
      @client.patch("/v1/events/#{encode(event_key)}", fields)
    end

    def delete(event_key)
      @client.delete("/v1/events/#{encode(event_key)}")
    end

    # Upload raw PNG, JPEG, or WebP bytes (maximum 5 MiB).
    def update_poster(event_key, image, content_type: "application/octet-stream")
      @client.put_raw("/v1/events/#{encode(event_key)}/poster", image, content_type: content_type)
    end

    def delete_poster(event_key)
      @client.delete("/v1/events/#{encode(event_key)}/poster")
    end

    # Move a live event onto the latest published version of its chart.
    def update_chart(event_key, acknowledge_dropped_assignments: nil, reason: nil)
      body = compact({ "acknowledgeDroppedAssignments" => acknowledge_dropped_assignments,
                       "reason" => reason })
      @client.post("/v1/events/#{encode(event_key)}/update-chart", body)
    end

    # Stop buyer sales. Existing holds keep their TTL.
    def close(event_key)
      @client.post("/v1/events/#{encode(event_key)}/close")
    end

    # Open a paused event's sales again. A date its season cancelled never opens
    # again: 409 season_date_cancelled.
    def reopen(event_key)
      @client.post("/v1/events/#{encode(event_key)}/reopen")
    end

    def archive(event_key)
      @client.post("/v1/events/#{encode(event_key)}/archive")
    end

    # Restore an archived event. Buyer sales stay paused until you open them again.
    # Single-attempt.
    def unarchive(event_key)
      @client.post("/v1/events/#{encode(event_key)}/unarchive")
    end

    # End an event: no more sales anywhere, the box office included. Single-attempt.
    def end(event_key)
      @client.post("/v1/events/#{encode(event_key)}/end")
    end

    # Copy an event and its settings, and optionally its blocked seats and channels.
    # Times are epoch milliseconds. Pass +nil+ for +starts_at+ to leave the copy
    # without a start. Retried with one Idempotency-Key.
    def copy(event_key, name: nil, slug: nil, starts_at: UNSET, copy_blocks: nil,
             copy_channels: nil, idempotency_key: nil)
      body = compact({ "name" => name, "slug" => slug, "copyBlocks" => copy_blocks,
                       "copyChannels" => copy_channels })
      body.merge!(supplied({ "startsAt" => starts_at }))
      @client.post(
        "/v1/events/#{encode(event_key)}/duplicate",
        (body unless body.empty?),
        idempotency_key: idempotency_key,
        retry_policy: :header_replay
      )
    end

    def retrieve_hold_ttl(event_key)
      @client.get("/v1/events/#{encode(event_key)}/hold-ttl")
    end

    def update_hold_ttl(event_key, hold_ttl_ms)
      # +nil+ restores the event default and must remain an explicit JSON null.
      @client.post("/v1/events/#{encode(event_key)}/hold-ttl", { "holdTtlMs" => hold_ttl_ms })
    end

    def list_ticket_releases(event_key)
      @client.get("/v1/events/#{encode(event_key)}/releases")
    end

    # Replace every ticket release for an event. This stays single-attempt: the
    # route does not promise exact idempotent-response replay.
    def update_ticket_releases(event_key, releases:)
      @client.put("/v1/events/#{encode(event_key)}/releases", { "releases" => releases })
    end

    # Close one release while preserving its audit provenance.
    def close_ticket_release(event_key, release_id)
      @client.post("/v1/events/#{encode(event_key)}/releases/#{encode(release_id)}/close")
    end

    def retrieve_report(event_key)
      @client.get("/v1/events/#{encode(event_key)}/report")
    end

    def retrieve_log(event_key, limit: nil, before: nil)
      @client.get("/v1/events/#{encode(event_key)}/log",
                  compact({ "limit" => limit, "before" => before }))
    end

    # Read who takes payment for the event, and what blocks a change.
    def retrieve_event_buyer_checkout(event_key)
      @client.get("/v1/events/#{encode(event_key)}/buyer-checkout")
    end

    # Choose who takes payment: "seatlayer" or "integrator". Single-attempt;
    # +expected_revision+ stops two writers overwriting each other.
    def replace_event_buyer_checkout(event_key, buyer_checkout:, expected_revision:)
      @client.put("/v1/events/#{encode(event_key)}/buyer-checkout",
                  { "buyerCheckout" => buyer_checkout, "expectedRevision" => expected_revision })
    end

    # Read the payment gateway the event uses, optionally for one +currency+.
    def retrieve_event_payment_gateway(event_key, currency: nil)
      @client.get("/v1/events/#{encode(event_key)}/payment-gateway",
                  compact({ "currency" => currency }))
    end

    # Assign a payment gateway connection to the event. Pass +nil+ to send an
    # explicit JSON null. Single-attempt: never retried automatically.
    def replace_event_payment_gateway(event_key, connection_id: UNSET, provider: UNSET)
      @client.put("/v1/events/#{encode(event_key)}/payment-gateway",
                  supplied({ "connectionId" => connection_id, "provider" => provider }))
    end

    # Read what the event still needs before it can sell.
    def retrieve_event_sales_readiness(event_key)
      @client.get("/v1/events/#{encode(event_key)}/sales/readiness")
    end

    # Check one order against the event's sales setup. Single-attempt.
    def preflight_event_sales(event_key, order_id:)
      @client.post("/v1/events/#{encode(event_key)}/sales/preflight", { "orderId" => order_id })
    end

    # Move the event's sales to another state (setup, testable, live, paused or ended).
    # A date its season cancelled never opens again: moving it to testable or live
    # answers 409 season_date_cancelled.
    def transition_event_sales(event_key, to:, expected_revision:, reason: nil)
      @client.post("/v1/events/#{encode(event_key)}/sales/transition",
                   compact({ "to" => to, "expectedRevision" => expected_revision,
                             "reason" => reason }))
    end

    # Read the event's booking fee.
    def retrieve_event_booking_fee(event_key)
      @client.get("/v1/events/#{encode(event_key)}/booking-fee")
    end

    # Set the booking fee in minor units; +nil+ clears it and stays an explicit
    # JSON null. +booking_fee_rule+ makes the fee depend on the price or the ticket type:
    # <tt>{ "percentBp" => 500, "lowestMinor" => 150, "highestMinor" => 600, "types" => [...] }</tt>,
    # every part optional (500 is 5%). +booking_fee_minor+ is then the fixed part. Left
    # out, a saved rule stays while the number does not change; +nil+ goes back to a fixed
    # amount. Single-attempt: never retried automatically.
    def replace_event_booking_fee(event_key, booking_fee_minor:, booking_fee_rule: UNSET)
      @client.put("/v1/events/#{encode(event_key)}/booking-fee",
                  { "bookingFeeMinor" => booking_fee_minor }
                    .merge(supplied({ "bookingFeeRule" => booking_fee_rule })))
    end

    # List the event's discount codes.
    def list_event_discount_codes(event_key)
      @client.get("/v1/events/#{encode(event_key)}/discount-codes")
    end

    # Create a discount code. +kind+ is "percent" or "amount". +ticket_types+ limits the
    # code to some ticket types, each <tt>{ "categoryKey" => ..., "tierId" => ... }</tt>;
    # +min_tickets+ asks for a number of tickets in the order, and +once_per_customer+
    # lets each buyer use it once. Pass +nil+ for +starts_at+, +ends_at+, +max_uses+,
    # +ticket_types+ or +min_tickets+ to send an explicit JSON null.
    # Single-attempt: never retried automatically.
    # rubocop:disable-next Metrics/ParameterLists
    def create_event_discount_code(event_key, code:, kind:, percent: nil, amount_minor: nil,
                                   starts_at: UNSET, ends_at: UNSET, max_uses: UNSET, active: nil,
                                   ticket_types: UNSET, min_tickets: UNSET, once_per_customer: nil)
      body = compact({ "code" => code, "kind" => kind, "percent" => percent,
                       "amountMinor" => amount_minor, "active" => active,
                       "oncePerCustomer" => once_per_customer })
      body.merge!(supplied({ "startsAt" => starts_at, "endsAt" => ends_at, "maxUses" => max_uses,
                             "ticketTypes" => ticket_types, "minTickets" => min_tickets }))
      @client.post("/v1/events/#{encode(event_key)}/discount-codes", body)
    end

    # Change a discount code. Only the fields you pass are sent; pass +nil+ for
    # +starts_at+, +ends_at+, +max_uses+, +ticket_types+ or +min_tickets+ to send an
    # explicit JSON null. Single-attempt: never retried automatically.
    # rubocop:disable-next Metrics/ParameterLists
    def update_event_discount_code(event_key, code_id, code: nil, kind: nil, percent: nil,
                                   amount_minor: nil, starts_at: UNSET, ends_at: UNSET,
                                   max_uses: UNSET, active: nil, state: nil, ticket_types: UNSET,
                                   min_tickets: UNSET, once_per_customer: nil)
      body = compact({ "code" => code, "kind" => kind, "percent" => percent,
                       "amountMinor" => amount_minor, "active" => active, "state" => state,
                       "oncePerCustomer" => once_per_customer })
      body.merge!(supplied({ "startsAt" => starts_at, "endsAt" => ends_at, "maxUses" => max_uses,
                             "ticketTypes" => ticket_types, "minTickets" => min_tickets }))
      @client.patch("/v1/events/#{encode(event_key)}/discount-codes/#{encode(code_id)}", body)
    end

    # End a discount code now, keeping its history.
    def end_event_discount_code(event_key, code_id)
      @client.post("/v1/events/#{encode(event_key)}/discount-codes/#{encode(code_id)}/end")
    end

    # Delete a discount code. The API answers 204, so this returns an empty Hash.
    def delete_event_discount_code(event_key, code_id)
      @client.delete("/v1/events/#{encode(event_key)}/discount-codes/#{encode(code_id)}")
    end
  end
end
