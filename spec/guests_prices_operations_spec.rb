# frozen_string_literal: true

# The calls added in 0.11.0: each sends exactly the request its contract describes.
RSpec.describe "Operations on guests, prices, resale and groups" do
  cases = {
    retrieve_me: [
      lambda(&:retrieve_me),
      "GET /v1/me",
      nil,
      nil
    ],
    create_panorama_manifest_job: [
      lambda { |sdk|
        sdk.charts.create_panorama_manifest_job(
          "c/1",
          text: "scope,key\n",
          format: "csv",
          expected_updated_at: 1_798_848_000_000
        )
      },
      "POST /v1/charts/c%2F1/panorama-manifests",
      { "text" => "scope,key\n", "format" => "csv", "expectedUpdatedAt" => 1_798_848_000_000 },
      nil
    ],
    retrieve_panorama_manifest_job: [
      ->(sdk) { sdk.charts.retrieve_panorama_manifest_job("c/1", "job/1") },
      "GET /v1/charts/c%2F1/panorama-manifests/job%2F1",
      nil,
      nil
    ],
    copy_event: [
      lambda { |sdk|
        sdk.events.copy(
          "ev a/1",
          name: "New name",
          slug: "gala-2",
          starts_at: nil,
          copy_blocks: false,
          copy_channels: true,
          idempotency_key: "copy-event-1"
        )
      },
      "POST /v1/events/ev%20a%2F1/duplicate",
      {
        "name" => "New name",
        "slug" => "gala-2",
        "startsAt" => nil,
        "copyBlocks" => false,
        "copyChannels" => true
      },
      "copy-event-1"
    ],
    end_event: [
      ->(sdk) { sdk.events.end("ev a/1") },
      "POST /v1/events/ev%20a%2F1/end",
      nil,
      nil
    ],
    unarchive_event: [
      ->(sdk) { sdk.events.unarchive("ev a/1") },
      "POST /v1/events/ev%20a%2F1/unarchive",
      nil,
      nil
    ],
    retrieve_event_pricing: [
      ->(sdk) { sdk.events.retrieve_event_pricing("ev a/1") },
      "GET /v1/events/ev%20a%2F1/pricing",
      nil,
      nil
    ],
    update_event_pricing: [
      lambda { |sdk|
        sdk.events.update_event_pricing(
          "ev a/1",
          expected_revision: 7,
          categories: [
            { "key" => "std", "price" => 30 },
            { "key" => "vip", "price" => nil },
            {
              "key" => "circle",
              "tiers" => [{ "id" => "adult", "price" => 40 }, { "id" => "child", "price" => 20.5 }]
            }
          ]
        )
      },
      "PUT /v1/events/ev%20a%2F1/pricing",
      {
        "expectedRevision" => 7,
        "categories" => [
          { "key" => "std", "price" => 30 },
          { "key" => "vip", "price" => nil },
          {
            "key" => "circle",
            "tiers" => [{ "id" => "adult", "price" => 40 }, { "id" => "child", "price" => 20.5 }]
          }
        ]
      },
      nil
    ],
    list_seat_prices: [
      ->(sdk) { sdk.events.list_seat_prices("ev a/1") },
      "GET /v1/events/ev%20a%2F1/seat-prices",
      nil,
      nil
    ],
    update_seat_prices: [
      lambda { |sdk|
        sdk.events.update_seat_prices(
          "ev a/1",
          expected_revision: 7,
          set: [
            { "labels" => %w[A-1 A-2], "price" => 0 },
            { "labels" => ["B-1"], "tiers" => { "adult" => 150 } }
          ],
          clear: ["C-1"]
        )
      },
      "PATCH /v1/events/ev%20a%2F1/seat-prices",
      {
        "expectedRevision" => 7,
        "set" => [
          { "labels" => %w[A-1 A-2], "price" => 0 },
          { "labels" => ["B-1"], "tiers" => { "adult" => 150 } }
        ],
        "clear" => ["C-1"]
      },
      nil
    ],
    delete_seat_prices: [
      ->(sdk) { sdk.events.delete_seat_prices("ev a/1", expected_revision: 7) },
      "DELETE /v1/events/ev%20a%2F1/seat-prices",
      { "expectedRevision" => 7 },
      nil
    ],
    list_event_group_discounts: [
      ->(sdk) { sdk.events.list_event_group_discounts("ev a/1") },
      "GET /v1/events/ev%20a%2F1/group-discounts",
      nil,
      nil
    ],
    replace_event_group_discounts: [
      lambda { |sdk|
        sdk.events.replace_event_group_discounts(
          "ev a/1",
          group_discounts: [
            { "minTickets" => 4, "kind" => "percent", "percent" => 10 },
            {
              "id" => "gd_1",
              "minTickets" => 10,
              "kind" => "amount",
              "amountMinor" => 1000,
              "ticketTypes" => [
                { "categoryKey" => "stalls", "tierId" => nil },
                { "categoryKey" => "circle", "tierId" => "adult" }
              ],
              "startsAt" => 1_798_848_000_000,
              "endsAt" => nil
            }
          ]
        )
      },
      "PUT /v1/events/ev%20a%2F1/group-discounts",
      {
        "groupDiscounts" => [
          { "minTickets" => 4, "kind" => "percent", "percent" => 10 },
          {
            "id" => "gd_1",
            "minTickets" => 10,
            "kind" => "amount",
            "amountMinor" => 1000,
            "ticketTypes" => [
              { "categoryKey" => "stalls", "tierId" => nil },
              { "categoryKey" => "circle", "tierId" => "adult" }
            ],
            "startsAt" => 1_798_848_000_000,
            "endsAt" => nil
          }
        ]
      },
      nil
    ],
    retrieve_event_group_bookings: [
      ->(sdk) { sdk.events.retrieve_event_group_bookings("ev a/1") },
      "GET /v1/events/ev%20a%2F1/group-bookings",
      nil,
      nil
    ],
    update_event_group_bookings: [
      lambda { |sdk|
        sdk.events.update_event_group_bookings(
          "ev a/1",
          enabled: true,
          min_seats: 10,
          max_seats: 30,
          first_payment_percent: nil,
          pay_by_days: 14,
          max_unpaid_seats: 0
        )
      },
      "PUT /v1/events/ev%20a%2F1/group-bookings",
      {
        "enabled" => true,
        "minSeats" => 10,
        "maxSeats" => 30,
        "firstPaymentPercent" => nil,
        "payByDays" => 14,
        "maxUnpaidSeats" => 0
      },
      nil
    ],
    list_event_groups: [
      ->(sdk) { sdk.events.list_event_groups("ev a/1") },
      "GET /v1/events/ev%20a%2F1/group-bookings/groups",
      nil,
      nil
    ],
    send_group_leader_link: [
      ->(sdk) { sdk.events.send_group_leader_link("ev a/1", "grp/1") },
      "POST /v1/events/ev%20a%2F1/group-bookings/groups/grp%2F1/new-link",
      nil,
      nil
    ],
    list_event_check_ins: [
      ->(sdk) { sdk.events.list_event_check_ins("ev a/1", cursor: "c/1", limit: 10) },
      "GET /v1/events/ev%20a%2F1/check-ins?cursor=c%2F1&limit=10",
      nil,
      nil
    ],
    block_best_available: [
      lambda { |sdk|
        sdk.inventory.block_best_available(
          "ev a/1",
          qty: 3,
          release_at: 1_798_848_000_000,
          block_ref: "offer-1",
          category_key: "stalls",
          zone_id: "zone-1",
          near_labels: ["A-1"],
          prefer_aisle: true,
          accessibility: ["step-free"],
          channel_ids: ["ch_1"],
          ignore_channel_restrictions: true,
          reason: "Reseat"
        )
      },
      "POST /v1/events/ev%20a%2F1/best-available-block",
      {
        "qty" => 3,
        "releaseAt" => 1_798_848_000_000,
        "blockRef" => "offer-1",
        "categoryKey" => "stalls",
        "zoneId" => "zone-1",
        "nearLabels" => ["A-1"],
        "preferAisle" => true,
        "accessibility" => ["step-free"],
        "channelIds" => ["ch_1"],
        "ignoreChannelRestrictions" => true,
        "reason" => "Reseat"
      },
      nil
    ],
    put_up_for_resale: [
      lambda { |sdk|
        sdk.inventory.put_up_for_resale(
          "ev a/1",
          objects: %w[A-1 A-2],
          listing_id: "listing-1"
        )
      },
      "PUT /v1/events/ev%20a%2F1/actions/put-up-for-resale",
      { "objects" => %w[A-1 A-2], "listingId" => "listing-1" },
      nil
    ],
    remove_from_resale: [
      ->(sdk) { sdk.inventory.remove_from_resale("ev a/1", objects: %w[A-1 A-2]) },
      "PUT /v1/events/ev%20a%2F1/actions/remove-from-resale",
      { "objects" => %w[A-1 A-2] },
      nil
    ],
    list_resale_listings: [
      ->(sdk) { sdk.inventory.list_resale_listings("ev a/1") },
      "GET /v1/events/ev%20a%2F1/resale-listings",
      nil,
      nil
    ],
    retrieve_resale_summary: [
      ->(sdk) { sdk.inventory.retrieve_resale_summary("ev a/1", since: 1_798_848_000_000) },
      "GET /v1/events/ev%20a%2F1/resale-summary?since=1798848000000",
      nil,
      nil
    ],
    list_inventory_booking_changes: [
      ->(sdk) { sdk.inventory.list_booking_changes("ev a/1", after: 41, limit: 10) },
      "GET /v1/events/ev%20a%2F1/booking-changes?after=41&limit=10",
      nil,
      nil
    ],
    rotate_webhook_secret: [
      ->(sdk) { sdk.webhooks.rotate_secret("wh/1") },
      "POST /v1/webhooks/wh%2F1/rotate-secret",
      nil,
      nil
    ],
    replay_webhook_delivery: [
      ->(sdk) { sdk.webhooks.replay_delivery("wh/1", "del/1") },
      "POST /v1/webhooks/wh%2F1/deliveries/del%2F1/retry",
      nil,
      nil
    ],
    update_performance_group: [
      lambda { |sdk|
        sdk.performance_groups.update(
          "pg/1",
          expected_revision: 7,
          name: "New name",
          external_ref: nil,
          selection_mode: "same_seat",
          audience: "public",
          sales_state: "open",
          checkout_mode: "integrator"
        )
      },
      "PATCH /v1/performance-groups/pg%2F1",
      {
        "expectedRevision" => 7,
        "name" => "New name",
        "externalRef" => nil,
        "selectionMode" => "same_seat",
        "audience" => "public",
        "salesState" => "open",
        "checkoutMode" => "integrator"
      },
      nil
    ],
    create_customer_handoff: [
      lambda { |sdk|
        sdk.customers.create_customer_handoff(
          email: "priya@example.com",
          name: "New name",
          member_id: "8821",
          return_path: "/spring-gala",
          host: "tickets.example.com"
        )
      },
      "POST /v1/customer-handoffs",
      {
        "email" => "priya@example.com",
        "name" => "New name",
        "memberId" => "8821",
        "returnPath" => "/spring-gala",
        "host" => "tickets.example.com"
      },
      nil
    ],
    revoke_customer_handoffs: [
      ->(sdk) { sdk.customers.revoke_customer_handoffs(member_id: "8821", email: "priya@example.com") },
      "POST /v1/customer-handoffs/revoke",
      { "memberId" => "8821", "email" => "priya@example.com" },
      nil
    ],
    add_event_guests: [
      lambda { |sdk|
        sdk.guests.add_event_guests(
          "ev a/1",
          guests: [
            {
              "name" => "Sarah Mitchell",
              "email" => "sarah@example.com",
              "phone" => "+44 20 7946 0000",
              "group" => "Diamond",
              "seatsAllowed" => 2,
              "language" => "ko",
              "reference" => "CRM-1",
              "party" => "table 4",
              "partyChooser" => true,
              "seats" => ["H-14-25"],
              "extra" => { "Country" => "Korea" },
              "partner" => "porg_1",
              "dates" => ["2027-02-01"]
            },
            { "name" => "Alex Kim", "email" => "alex@example.com", "phone" => nil, "dates" => nil }
          ],
          send: "none",
          idempotency_key: "add-event-guests-1"
        )
      },
      "POST /v1/events/ev%20a%2F1/guests",
      {
        "guests" => [
          {
            "name" => "Sarah Mitchell",
            "email" => "sarah@example.com",
            "phone" => "+44 20 7946 0000",
            "group" => "Diamond",
            "seatsAllowed" => 2,
            "language" => "ko",
            "reference" => "CRM-1",
            "party" => "table 4",
            "partyChooser" => true,
            "seats" => ["H-14-25"],
            "extra" => { "Country" => "Korea" },
            "partner" => "porg_1",
            "dates" => ["2027-02-01"]
          },
          { "name" => "Alex Kim", "email" => "alex@example.com", "phone" => nil, "dates" => nil }
        ],
        "send" => "none"
      },
      "add-event-guests-1"
    ],
    list_event_guests: [
      lambda { |sdk|
        sdk.guests.list_event_guests(
          "ev a/1",
          status: "not_chosen",
          group: "Diamond",
          source: "api",
          party: "pty_1",
          q: "sar ah",
          changed: true,
          given_by_team: true,
          in_party: true,
          back_in_source: "pending",
          partner: "none",
          dates_chosen: "some",
          date: "2027-02-01",
          limit: 10,
          cursor: "c/1"
        )
      },
      "GET /v1/events/ev%20a%2F1/guests?status=not_chosen&group=Diamond&source=api&" \
      "party=pty_1&q=sar+ah&changed=1&givenByTeam=1&inParty=1&backInSource=pending&" \
      "partner=none&datesChosen=some&date=2027-02-01&limit=10&cursor=c%2F1",
      nil,
      nil
    ],
    retrieve_event_guest: [
      ->(sdk) { sdk.guests.retrieve_event_guest("ev a/1", "gst/1") },
      "GET /v1/events/ev%20a%2F1/guests/gst%2F1",
      nil,
      nil
    ],
    update_event_guest: [
      lambda { |sdk|
        sdk.guests.update_event_guest(
          "ev a/1",
          "gst/1",
          name: "New name",
          email: "priya@example.com",
          phone: nil,
          group: "Diamond",
          seats_allowed: 2,
          language: nil,
          extra: { "Country" => nil, "Diet" => "vegan" },
          partner: nil,
          dates: ["ev_1"]
        )
      },
      "PATCH /v1/events/ev%20a%2F1/guests/gst%2F1",
      {
        "name" => "New name",
        "email" => "priya@example.com",
        "phone" => nil,
        "group" => "Diamond",
        "seatsAllowed" => 2,
        "language" => nil,
        "extra" => { "Country" => nil, "Diet" => "vegan" },
        "partner" => nil,
        "dates" => ["ev_1"]
      },
      nil
    ],
    delete_event_guest: [
      ->(sdk) { sdk.guests.delete_event_guest("ev a/1", "gst/1") },
      "DELETE /v1/events/ev%20a%2F1/guests/gst%2F1",
      nil,
      nil
    ],
    rotate_event_guest_link: [
      ->(sdk) { sdk.guests.rotate_event_guest_link("ev a/1", "gst/1") },
      "POST /v1/events/ev%20a%2F1/guests/gst%2F1/link",
      nil,
      nil
    ],
    import_event_guests: [
      lambda { |sdk|
        sdk.guests.import_event_guests(
          "ev a/1",
          rows: [
            {
              "name" => "Sarah Mitchell",
              "email" => "sarah@example.com",
              "phone" => "+44 20 7946 0000",
              "group" => "Diamond",
              "seatsAllowed" => 2,
              "language" => "ko",
              "reference" => "CRM-1",
              "party" => "table 4",
              "partyChooser" => true,
              "seats" => ["H-14-25"],
              "extra" => { "Country" => "Korea" },
              "partner" => "porg_1",
              "dates" => ["2027-02-01"]
            },
            { "name" => "Alex Kim", "email" => "alex@example.com", "phone" => nil, "dates" => nil }
          ],
          remove_missing: true,
          send: "none",
          dry_run: true,
          file_name: "guests.xlsx",
          idempotency_key: "import-event-guests-1"
        )
      },
      "POST /v1/events/ev%20a%2F1/guests/import",
      {
        "rows" => [
          {
            "name" => "Sarah Mitchell",
            "email" => "sarah@example.com",
            "phone" => "+44 20 7946 0000",
            "group" => "Diamond",
            "seatsAllowed" => 2,
            "language" => "ko",
            "reference" => "CRM-1",
            "party" => "table 4",
            "partyChooser" => true,
            "seats" => ["H-14-25"],
            "extra" => { "Country" => "Korea" },
            "partner" => "porg_1",
            "dates" => ["2027-02-01"]
          },
          { "name" => "Alex Kim", "email" => "alex@example.com", "phone" => nil, "dates" => nil }
        ],
        "removeMissing" => true,
        "send" => "none",
        "dryRun" => true,
        "fileName" => "guests.xlsx"
      },
      "import-event-guests-1"
    ],
    retrieve_event_guest_summary: [
      ->(sdk) { sdk.guests.retrieve_event_guest_summary("ev a/1") },
      "GET /v1/events/ev%20a%2F1/guests/summary",
      nil,
      nil
    ],
    export_event_guests_csv: [
      ->(sdk) { sdk.guests.export_event_guests_csv("ev a/1") },
      "GET /v1/events/ev%20a%2F1/guests.csv",
      nil,
      nil
    ],
    retrieve_event_guest_groups: [
      ->(sdk) { sdk.guests.retrieve_event_guest_groups("ev a/1") },
      "GET /v1/events/ev%20a%2F1/guest-groups",
      nil,
      nil
    ],
    replace_event_guest_groups: [
      lambda { |sdk|
        sdk.guests.replace_event_guest_groups(
          "ev a/1",
          groups: [
            {
              "group" => "Diamond",
              "seatTypes" => ["vip"],
              "seatsEach" => 2,
              "opensAt" => 1_798_848_000_000
            },
            { "group" => nil, "seatTypes" => nil, "seatsEach" => 1 }
          ]
        )
      },
      "PUT /v1/events/ev%20a%2F1/guest-groups",
      {
        "groups" => [
          {
            "group" => "Diamond",
            "seatTypes" => ["vip"],
            "seatsEach" => 2,
            "opensAt" => 1_798_848_000_000
          },
          { "group" => nil, "seatTypes" => nil, "seatsEach" => 1 }
        ]
      },
      nil
    ],
    create_event_guest_party: [
      lambda { |sdk|
        sdk.guests.create_event_guest_party(
          "ev a/1",
          guest_ids: %w[gst_1 gst_2],
          chooser_id: "gst_1"
        )
      },
      "POST /v1/events/ev%20a%2F1/parties",
      { "guestIds" => %w[gst_1 gst_2], "chooserId" => "gst_1" },
      nil
    ],
    update_event_guest_party: [
      ->(sdk) { sdk.guests.update_event_guest_party("ev a/1", "pty/1", chooser_id: "gst_1") },
      "PATCH /v1/events/ev%20a%2F1/parties/pty%2F1",
      { "chooserId" => "gst_1" },
      nil
    ],
    delete_event_guest_party: [
      ->(sdk) { sdk.guests.delete_event_guest_party("ev a/1", "pty/1") },
      "DELETE /v1/events/ev%20a%2F1/parties/pty%2F1",
      nil,
      nil
    ],
    delete_event_guest_party_member: [
      ->(sdk) { sdk.guests.delete_event_guest_party_member("ev a/1", "pty/1", "gst/1") },
      "DELETE /v1/events/ev%20a%2F1/parties/pty%2F1/members/gst%2F1",
      nil,
      nil
    ],
    send_event_guest_links: [
      lambda { |sdk|
        sdk.guests.send_event_guest_links(
          "ev a/1",
          filter: { "status" => "not_chosen", "group" => "Diamond", "changed" => 1 },
          idempotency_key: "send-event-guest-links-1"
        )
      },
      "POST /v1/events/ev%20a%2F1/guests/send",
      { "filter" => { "status" => "not_chosen", "group" => "Diamond", "changed" => 1 } },
      "send-event-guest-links-1"
    ],
    remind_event_guests: [
      lambda { |sdk|
        sdk.guests.remind_event_guests(
          "ev a/1",
          filter: { "status" => "not_chosen", "group" => "Diamond", "changed" => 1 },
          idempotency_key: "remind-event-guests-1"
        )
      },
      "POST /v1/events/ev%20a%2F1/guests/reminders",
      { "filter" => { "status" => "not_chosen", "group" => "Diamond", "changed" => 1 } },
      "remind-event-guests-1"
    ],
    release_event_guest_seats: [
      ->(sdk) { sdk.guests.release_event_guest_seats("ev a/1", "gst/1") },
      "POST /v1/events/ev%20a%2F1/guests/gst%2F1/release",
      nil,
      nil
    ],
    replace_event_guest_seats: [
      ->(sdk) { sdk.guests.replace_event_guest_seats("ev a/1", "gst/1", seats: %w[H-14-25 H-14-26]) },
      "POST /v1/events/ev%20a%2F1/guests/gst%2F1/move",
      { "seats" => %w[H-14-25 H-14-26] },
      nil
    ],
    give_event_guest_seats: [
      ->(sdk) { sdk.guests.give_event_guest_seats("ev a/1", "gst/1", seats: %w[H-14-25 H-14-26]) },
      "POST /v1/events/ev%20a%2F1/guests/gst%2F1/seats",
      { "seats" => %w[H-14-25 H-14-26] },
      nil
    ],
    give_event_guests_best_seats: [
      lambda { |sdk|
        sdk.guests.give_event_guests_best_seats(
          "ev a/1",
          filter: { "status" => "not_chosen", "group" => "Diamond", "changed" => 1 },
          cursor: "c/1"
        )
      },
      "POST /v1/events/ev%20a%2F1/guests/seat",
      {
        "filter" => { "status" => "not_chosen", "group" => "Diamond", "changed" => 1 },
        "cursor" => "c/1"
      },
      nil
    ],
    give_event_guests_to_partner: [
      lambda { |sdk|
        sdk.guests.give_event_guests_to_partner(
          "ev a/1",
          guest_ids: %w[gst_1 gst_2],
          partner: nil,
          dry_run: true,
          idempotency_key: "give-event-guests-to-partner-1"
        )
      },
      "POST /v1/events/ev%20a%2F1/guests/partner",
      { "guestIds" => %w[gst_1 gst_2], "partner" => nil, "dryRun" => true },
      "give-event-guests-to-partner-1"
    ],
    list_event_guest_history: [
      ->(sdk) { sdk.guests.list_event_guest_history("ev a/1", "gst/1") },
      "GET /v1/events/ev%20a%2F1/guests/gst%2F1/history",
      nil,
      nil
    ],
    list_event_guest_sources: [
      ->(sdk) { sdk.guests.list_event_guest_sources("ev a/1") },
      "GET /v1/events/ev%20a%2F1/guest-sources",
      nil,
      nil
    ],
    create_event_guest_source: [
      ->(sdk) { sdk.guests.create_event_guest_source("ev a/1", kind: "hook", check: "signature") },
      "POST /v1/events/ev%20a%2F1/guest-sources",
      { "kind" => "hook", "check" => "signature" },
      nil
    ],
    update_event_guest_source: [
      lambda { |sdk|
        sdk.guests.update_event_guest_source(
          "ev a/1",
          "src/1",
          state: "paused",
          check: "signature",
          mapping: {
            "email" => "answers.email",
            "firstName" => "answers.first",
            "lastName" => "answers.last",
            "extra" => { "Country" => "answers.country" },
            "cancel" => { "path" => "status", "value" => "cancelled" }
          }
        )
      },
      "PATCH /v1/events/ev%20a%2F1/guest-sources/src%2F1",
      {
        "state" => "paused",
        "check" => "signature",
        "mapping" => {
          "email" => "answers.email",
          "firstName" => "answers.first",
          "lastName" => "answers.last",
          "extra" => { "Country" => "answers.country" },
          "cancel" => { "path" => "status", "value" => "cancelled" }
        }
      },
      nil
    ],
    delete_event_guest_source: [
      ->(sdk) { sdk.guests.delete_event_guest_source("ev a/1", "src/1") },
      "DELETE /v1/events/ev%20a%2F1/guest-sources/src%2F1",
      nil,
      nil
    ],
    retrieve_event_guest_source_sample: [
      ->(sdk) { sdk.guests.retrieve_event_guest_source_sample("ev a/1", "src/1") },
      "GET /v1/events/ev%20a%2F1/guest-sources/src%2F1/sample",
      nil,
      nil
    ],
    rotate_event_guest_source_hook: [
      ->(sdk) { sdk.guests.rotate_event_guest_source_hook("ev a/1", "src/1") },
      "POST /v1/events/ev%20a%2F1/guest-sources/src%2F1/rotate-hook",
      nil,
      nil
    ],
    list_guest_events: [
      ->(sdk) { sdk.guests.list_guest_events(event: "guest.added", event_key: "ev_1", limit: 10) },
      "GET /v1/guest-events?event=guest.added&eventKey=ev_1&limit=10",
      nil,
      nil
    ]
  }

  cases.each do |name, (call, request, body, key)|
    it "sends the request the contract describes for #{name}" do
      client, transport = build_client([{ status: 200 }])
      call.call(client)

      expect(transport.calls.size).to eq(1)
      sent = transport.calls.first
      expect(request_summary(sent)).to eq([request, body, !key.nil?])
      expect(sent.headers["Idempotency-Key"]).to eq(key)
    end
  end

  it "leaves out what is not given and sends nil as null" do
    client, transport = build_client(Array.new(3) { { status: 200 } })
    client.guests.update_event_guest("ev_1", "gst_1", name: "Sarah")
    client.guests.update_event_guest("ev_1", "gst_1", group: nil, seats_allowed: nil)
    client.events.copy("ev_1")

    expect(transport.calls.map { |call| request_summary(call) }).to eq(
      [
        ["PATCH /v1/events/ev_1/guests/gst_1", { "name" => "Sarah" }, false],
        ["PATCH /v1/events/ev_1/guests/gst_1", { "group" => nil, "seatsAllowed" => nil }, false],
        ["POST /v1/events/ev_1/duplicate", nil, true]
      ]
    )
  end

  it "returns the CSV as text and an empty hash for a 204" do
    csv = "name,email\nSarah,sarah@example.com\n"
    client, = build_client([{ status: 200, body: csv }, { status: 204, body: "" }])

    expect(client.guests.export_event_guests_csv("ev_1")).to eq(csv)
    expect(client.guests.delete_event_guest("ev_1", "gst_1")).to eq({})
  end

  it "retries a guest batch with one Idempotency-Key" do
    client, transport = build_client([{ status: 503, headers: { "Retry-After" => "0" } }, { status: 201 }])
    client.guests.add_event_guests("ev_1", guests: [{ "name" => "Sarah", "email" => "sarah@example.com" }])

    keys = transport.calls.map { |call| call.headers["Idempotency-Key"] }
    expect(keys.size).to eq(2)
    expect(keys.uniq.size).to eq(1)
  end

  {
    "a new guest source" => ->(sdk) { sdk.guests.create_event_guest_source("ev_1", kind: "hook") },
    "a new webhook secret" => ->(sdk) { sdk.webhooks.rotate_secret("wh_1") },
    "a customer handoff" => ->(sdk) { sdk.customers.create_customer_handoff(email: "priya@example.com") },
    "a price change" => lambda { |sdk|
      sdk.events.update_seat_prices("ev_1", expected_revision: 1, clear: ["A-1"])
    }
  }.each do |name, call|
    it "never sends #{name} twice" do
      client, transport = build_client([{ status: 503 }, { status: 200 }])

      expect { call.call(client) }.to raise_error(SeatLayer::Error)
      expect(transport.calls.size).to eq(1)
    end
  end
end
