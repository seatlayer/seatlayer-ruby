# frozen_string_literal: true

# Options added to existing calls in 0.11.0: each is sent as its contract describes.
RSpec.describe "Options added to existing calls" do
  cases = {
    create_event: [
      lambda { |sdk|
        sdk.events.create(
          chart_id: "c_1",
          sales_close_at: "2027-03-01T18:00:00+01:00",
          auto_end_at: 1_798_848_000_000,
          who_can_book: "guests",
          booking_mode: "free",
          buyer_checkout: "seatlayer",
          idempotency_key: "event-1"
        )
      },
      "POST /v1/events",
      {
        "chartId" => "c_1",
        "salesCloseAt" => "2027-03-01T18:00:00+01:00",
        "autoEndAt" => 1_798_848_000_000,
        "whoCanBook" => "guests",
        "bookingMode" => "free",
        "buyerCheckout" => "seatlayer"
      },
      "event-1"
    ],
    replace_event_booking_fee: [
      lambda { |sdk|
        sdk.events.replace_event_booking_fee(
          "ev_1",
          booking_fee_minor: 100,
          booking_fee_rule: {
            "percentBp" => 500,
            "lowestMinor" => 150,
            "types" => [{ "categoryKey" => "stalls", "tierId" => "child", "fixedMinor" => 0,
                          "percentBp" => 0 }]
          }
        )
      },
      "PUT /v1/events/ev_1/booking-fee",
      {
        "bookingFeeMinor" => 100,
        "bookingFeeRule" => {
          "percentBp" => 500,
          "lowestMinor" => 150,
          "types" => [{ "categoryKey" => "stalls", "tierId" => "child", "fixedMinor" => 0, "percentBp" => 0 }]
        }
      },
      nil
    ],
    create_event_discount_code: [
      lambda { |sdk|
        sdk.events.create_event_discount_code(
          "ev_1",
          code: "EARLY",
          kind: "percent",
          percent: 10,
          ticket_types: [{ "categoryKey" => "stalls", "tierId" => "adult" }],
          min_tickets: 4,
          once_per_customer: true
        )
      },
      "POST /v1/events/ev_1/discount-codes",
      {
        "code" => "EARLY",
        "kind" => "percent",
        "percent" => 10,
        "ticketTypes" => [{ "categoryKey" => "stalls", "tierId" => "adult" }],
        "minTickets" => 4,
        "oncePerCustomer" => true
      },
      nil
    ],
    update_event_discount_code: [
      lambda { |sdk|
        sdk.events.update_event_discount_code(
          "ev_1",
          "code_1",
          ticket_types: nil,
          min_tickets: nil,
          once_per_customer: false
        )
      },
      "PATCH /v1/events/ev_1/discount-codes/code_1",
      { "ticketTypes" => nil, "minTickets" => nil, "oncePerCustomer" => false },
      nil
    ],
    hold_best_available: [
      lambda { |sdk|
        sdk.inventory.hold_best_available(
          "ev_1",
          qty: 2,
          near_labels: ["A-1"],
          prefer_aisle: true,
          accessibility: ["wheelchair"],
          idempotency_key: "hold-1"
        )
      },
      "POST /v1/events/ev_1/best-available",
      { "qty" => 2, "nearLabels" => ["A-1"], "preferAisle" => true, "accessibility" => ["wheelchair"] },
      "hold-1"
    ],
    book_best_available: [
      lambda { |sdk|
        sdk.inventory.book_best_available(
          "ev_1",
          qty: 2,
          booking_ref: "order-1",
          near_labels: ["A-1"],
          prefer_aisle: true,
          accessibility: ["wheelchair"],
          idempotency_key: "book-1"
        )
      },
      "POST /v1/events/ev_1/best-available-book",
      { "qty" => 2, "bookingRef" => "order-1", "nearLabels" => ["A-1"], "preferAisle" => true,
        "accessibility" => ["wheelchair"] },
      "book-1"
    ],
    book: [
      lambda { |sdk|
        sdk.inventory.book(
          "ev_1",
          labels: %w[A-1 A-2],
          booking_ref: "order-1",
          block_ref: "offer-1",
          idempotency_key: "book-2"
        )
      },
      "POST /v1/events/ev_1/book",
      { "labels" => %w[A-1 A-2], "bookingRef" => "order-1", "blockRef" => "offer-1" },
      "book-2"
    ],
    block: [
      ->(sdk) { sdk.inventory.block("ev_1", labels: ["A-1"], reason: "House seats") },
      "POST /v1/events/ev_1/block",
      { "labels" => ["A-1"], "reason" => "House seats" },
      nil
    ],
    list_bookings: [
      lambda { |sdk|
        sdk.inventory.list_bookings(
          "ev_1",
          channel: "public",
          from: 1_798_848_000_000,
          to: 1_798_848_000_001
        )
      },
      "GET /v1/events/ev_1/bookings?channel=public&from=1798848000000&to=1798848000001",
      nil,
      nil
    ],
    update_channel: [
      lambda { |sdk|
        sdk.channels.update_channel(
          "ev_1",
          "ch_1",
          price_overrides: [{ "categoryKey" => "stalls", "tierId" => nil, "price" => 25 }],
          expected_pricing_version: 3,
          sales_end_at: nil
        )
      },
      "PATCH /v1/events/ev_1/channels/ch_1",
      {
        "priceOverrides" => [{ "categoryKey" => "stalls", "tierId" => nil, "price" => 25 }],
        "expectedPricingVersion" => 3,
        "salesEndAt" => nil
      },
      nil
    ],
    create_designer_session: [
      lambda { |sdk|
        sdk.sessions.create_designer_session(
          workspace_id: "ws_1",
          chart_id: "c_1",
          allowed_origin: "https://app.example",
          locale: "de"
        )
      },
      "POST /v1/designer/sessions",
      {
        "workspaceId" => "ws_1",
        "chartId" => "c_1",
        "allowedOrigin" => "https://app.example",
        "locale" => "de"
      },
      nil
    ],
    send_test: [
      ->(sdk) { sdk.webhooks.send_test("wh/1") },
      "POST /v1/webhooks/wh%2F1/verify",
      nil,
      nil
    ],
    create_performance_group: [
      lambda { |sdk|
        sdk.performance_groups.create(
          name: "Run",
          event_keys: %w[ev_1 ev_2],
          inclusion_mode: "flexible_dates",
          selection_mode: "per_performance",
          audience: "public",
          checkout_mode: "seatlayer",
          idempotency_key: "run-1"
        )
      },
      "POST /v1/performance-groups",
      {
        "name" => "Run",
        "eventKeys" => %w[ev_1 ev_2],
        "inclusionMode" => "flexible_dates",
        "selectionMode" => "per_performance",
        "audience" => "public",
        "checkoutMode" => "seatlayer"
      },
      "run-1"
    ],
    validate_season: [
      ->(sdk) { sdk.seasons.validate_season(event_keys: %w[ev_1 ev_2], workspace_id: "ws_1") },
      "POST /v1/seasons/validate",
      { "eventKeys" => %w[ev_1 ev_2], "workspaceId" => "ws_1" },
      nil
    ],
    create_season: [
      lambda { |sdk|
        sdk.seasons.create_season(
          name: "2027",
          event_keys: %w[ev_1 ev_2],
          workspace_id: "ws_1",
          idempotency_key: "season-1"
        )
      },
      "POST /v1/seasons",
      { "name" => "2027", "eventKeys" => %w[ev_1 ev_2], "workspaceId" => "ws_1" },
      "season-1"
    ],
    update_season: [
      lambda { |sdk|
        sdk.seasons.update_season(
          "se_1",
          expected_revision: 2,
          single_tickets_at: "2027-03-01T18:00:00+01:00",
          idempotency_key: "season-2"
        )
      },
      "PATCH /v1/seasons/se_1",
      { "expectedRevision" => 2, "singleTicketsAt" => "2027-03-01T18:00:00+01:00" },
      "season-2"
    ],
    create_season_buyer_access_session: [
      lambda { |sdk|
        sdk.seasons.create_season_buyer_access_session(
          "se_1",
          allowed_origin: "https://app.example",
          include_public: true,
          plan_activation_id: "pa_1",
          purpose: "rehearsal",
          buyer_email: "sarah@example.com",
          buyer_name: nil,
          channel_ids: ["chn_1"]
        )
      },
      "POST /v1/seasons/se_1/buyer-access-sessions",
      {
        "allowedOrigin" => "https://app.example",
        "includePublic" => true,
        "planActivationId" => "pa_1",
        "purpose" => "rehearsal",
        "buyerEmail" => "sarah@example.com",
        "buyerName" => nil,
        "channelIds" => ["chn_1"]
      },
      nil
    ],
    create_season_amendment: [
      lambda { |sdk|
        sdk.seasons.create_season_amendment(
          "se_1",
          event_key: "ev_1",
          kind: "reschedule",
          starts_at: 1_798_848_000_000,
          plan_activation_id: "pa_1",
          notify_customers: true,
          idempotency_key: "amend-1"
        )
      },
      "POST /v1/seasons/se_1/amendments",
      {
        "eventKey" => "ev_1",
        "kind" => "reschedule",
        "startsAt" => 1_798_848_000_000,
        "planActivationId" => "pa_1",
        "notifyCustomers" => true
      },
      "amend-1"
    ],
    create_season_holder_import_from_season: [
      lambda { |sdk|
        sdk.seasons.create_season_holder_import_from_season(
          "se_1",
          source_season_id: "se_0",
          successor_plan_activation_id: "pa_1",
          package_map: { "pa_0" => "pa_1" },
          idempotency_key: "import-1"
        )
      },
      "POST /v1/seasons/se_1/imports/from-season",
      {
        "sourceSeasonId" => "se_0",
        "successorPlanActivationId" => "pa_1",
        "packageMap" => { "pa_0" => "pa_1" }
      },
      "import-1"
    ],
    create_season_performances: [
      lambda { |sdk|
        sdk.seasons.create_season_performances(
          "se_1",
          title_pattern: "Match {n}",
          timezone: "Europe/London",
          repeat: "dates",
          dates: [1_798_848_000_000],
          attach_to_plan_keys: ["plan_1"],
          notify_customers: true,
          idempotency_key: "dates-1"
        )
      },
      "POST /v1/seasons/se_1/performances",
      {
        "titlePattern" => "Match {n}",
        "timezone" => "Europe/London",
        "repeat" => "dates",
        "dates" => [1_798_848_000_000],
        "attachToPlanKeys" => ["plan_1"],
        "notifyCustomers" => true
      },
      "dates-1"
    ],
    attach_season_plan_performance: [
      lambda { |sdk|
        sdk.seasons.attach_season_plan_performance(
          "se_1",
          "plan_1",
          event_key: "ev_1",
          notify_customers: true,
          idempotency_key: "attach-1"
        )
      },
      "POST /v1/seasons/se_1/plans/plan_1/performances",
      { "eventKey" => "ev_1", "notifyCustomers" => true },
      "attach-1"
    ],
    delete_season_plan_performance: [
      lambda { |sdk|
        sdk.seasons.delete_season_plan_performance(
          "se_1",
          "plan_1",
          "ev_1",
          notify_customers: true,
          idempotency_key: "detach-1"
        )
      },
      "DELETE /v1/seasons/se_1/plans/plan_1/performances/ev_1?notifyCustomers=true",
      nil,
      "detach-1"
    ],
    list_season_occurrences: [
      ->(sdk) { sdk.seasons.list_season_occurrences("se_1", plan_activation_id: "pa_1") },
      "GET /v1/seasons/se_1/occurrences?planActivationId=pa_1",
      nil,
      nil
    ],
    list_season_outbox: [
      ->(sdk) { sdk.seasons.list_season_outbox("se_1", state: "undelivered", cursor: "c1") },
      "GET /v1/seasons/se_1/outbox?state=undelivered&cursor=c1",
      nil,
      nil
    ],
    list_orders: [
      ->(sdk) { sdk.orders.list_orders(email: "sarah@example.com", number: "78541876") },
      "GET /v1/orders?email=sarah%40example.com&number=78541876",
      nil,
      nil
    ],
    update_event_series: [
      lambda { |sdk|
        sdk.event_series.update_event_series(
          "ev_1",
          sales_open_at: "2027-03-01T18:00:00+01:00",
          website: "on",
          idempotency_key: "series-1"
        )
      },
      "PATCH /v1/event-series/ev_1",
      { "salesOpenAt" => "2027-03-01T18:00:00+01:00", "website" => "on" },
      "series-1"
    ],
    ready: [
      ->(sdk) { sdk.ready(deep: true) },
      "GET /health/ready?deep=1",
      nil,
      nil
    ]
  }

  cases.each do |name, (call, request, body, key)|
    it "sends the options the contract describes for #{name}" do
      client, transport = build_client([{ status: 200 }])
      call.call(client)

      expect(transport.calls.size).to eq(1)
      sent = transport.calls.first
      # A hold carries a key made for that call.
      body = body.merge("idempotencyKey" => a_kind_of(String)) if name == :hold_best_available
      expect(request_summary(sent).take(2)).to match([request, body])
      expect(sent.headers["Idempotency-Key"]).to eq(key) unless key.nil?
    end
  end

  it "sends nothing for an option left out" do
    client, transport = build_client(Array.new(5) { { status: 200 } })
    client.events.create(chart_id: "c_1")
    client.events.replace_event_booking_fee("ev_1", booking_fee_minor: nil)
    client.channels.update_channel("ev_1", "ch_1", name: "Members")
    client.seasons.delete_season_plan_performance("se_1", "plan_1", "ev_1")
    client.ready

    expect(transport.calls.map { |call| request_summary(call).take(2) }).to eq(
      [
        ["POST /v1/events", { "chartId" => "c_1" }],
        ["PUT /v1/events/ev_1/booking-fee", { "bookingFeeMinor" => nil }],
        ["PATCH /v1/events/ev_1/channels/ch_1", { "name" => "Members" }],
        ["DELETE /v1/seasons/se_1/plans/plan_1/performances/ev_1", nil],
        ["GET /health/ready", nil]
      ]
    )
  end
end
