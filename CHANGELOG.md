# Changelog

## 1.0.0 (unreleased)

- The first stable version. From here on, a 1.x update can add calls, options and answer fields,
  but it never removes or renames one.
- Coming from 0.13.0, your code needs no change. From an older version, read the notes of the
  versions in between.
- New: ten calls for the sales channels of a season, which keep the same seats on every date for
  members, a sponsor or your own shop. `seasons.create_season_channel` makes one,
  `seasons.update_season_channel_assignments` gives it seats, and
  `seasons.create_season_access_link` makes a private link that sells them. Others list, change,
  give seats back, and end a channel or a link.
- New: `seasons.create_season_buyer_access_session` takes `channel_ids`, the season channels a buyer
  may take seats from.

## 0.13.0 (2026-12-26)

- Stronger when the API is slow or away for a moment. A call is sent up to five times (was three),
  about 0.5, 1, 2 and 4 seconds apart (was much closer), so an outage of a few seconds no longer
  reaches your code.
- The first try of a read gets 5 seconds, then a second one goes out.
- `inventory.hold`, `inventory.hold_best_available`, `inventory.book`, `inventory.box_office_book`
  and `inventory.release` are sent again after a lost answer or a 5xx. A hold carries a key of its
  own and a booking its `booking_ref`, so nothing is held or booked twice.
- So are `seasons.book_season_hold`, `performance_groups.book_hold`,
  `seasons.commit_season_renewal_offer` and `seasons.cancel_season_booking`: your action id names
  each of them, so it is made once.
- Every other change is sent again when it never reached the API, and after a 429.
- A refund, or another change with an `Idempotency-Key`, whose first try is still running now waits
  for that answer instead of failing with `idempotency_in_progress`. An answer that says
  `retryable: false` is no longer sent again.
- New: `total_timeout`, the time limit of the whole call. Default 60 seconds.
- New: `idempotency_key` on `SeatLayer::APIError` and `SeatLayer::ConnectionError`, to finish a
  failed change later with the same key.
- New: `alreadyBooked` on a booking's answer names the seats an earlier call with the same
  `booking_ref` had booked.
- New: `seasons.list_season_standing_areas` and `seasons.replace_season_standing_areas` choose the
  standing areas a season sells, and how many places in each.
- New: `seasons.list_season_tables` and `seasons.replace_season_tables` choose the categories whose
  whole tables a season sells. A holder import row takes the guests of each table.
- New: `sessions.create_designer_session` takes `workspace` and `chart`: your own ids for the
  workspace and the chart. The first call with a new id makes them. `person` says who the session is
  for, by your own id.

## 0.12.0 (2026-12-25)

- New: `inventory.hold_best_available`, `inventory.book_best_available` and
  `inventory.block_best_available` take `accessibility:`: only seats with at least one of these
  accessibility needs. With `wheelchair`, the companion seat beside the space may be picked too.
- New: when too few other seats were free and the pick holds a wheelchair space or a companion seat
  nobody asked for, the answer has `"onlyWheelchairPlacesLeft" => true`.

## 0.11.0 (2026-12-24)

- New: guest lists. `guests` has 30 calls that put named guests on an event
  (`guests.add_event_guests`), send each one a personal link (`guests.send_event_guest_links`), give
  them seats (`guests.give_event_guests_best_seats`), take guests from another tool
  (`guests.create_event_guest_source`) and list what changed (`guests.list_guest_events`).
- New: event prices (`events.update_event_pricing`), a price for single seats
  (`events.update_seat_prices`), group discounts (`events.replace_event_group_discounts`), group
  bookings (`events.update_event_group_bookings`) and the tickets scanned at the door
  (`events.list_event_check_ins`).
- New: `events.copy`, `events.end` and `events.unarchive`; `performance_groups.update`;
  `inventory.block_best_available`; `inventory.list_booking_changes`, which lists each new booking
  and cancellation once; and resale (`inventory.put_up_for_resale`).
- New: `customers.create_customer_handoff` signs your own member in to their SeatLayer pages,
  `retrieve_me` reads what your key belongs to, and `charts.create_panorama_manifest_job` prepares
  360° photos.
- New: `webhooks.send_test`, `webhooks.rotate_secret` and `webhooks.replay_delivery`.
- New: `SeatLayer::Webhook.verify_timed` checks the `X-SeatLayer-Timed-Signature` header and refuses
  a delivery sent more than five minutes ago. `SeatLayer::Webhook.verify` works as before.
- `SeatLayer::Webhooks::EVENT_NAMES` lists all 65 webhook events, and the manage permissions are
  complete. A name this version does not know is no longer refused here: the API decides.
- New options: `events.create` takes `sales_close_at`, `auto_end_at`, `who_can_book`, `booking_mode`
  and `buyer_checkout`; best available takes `near_labels` and `prefer_aisle`; `inventory.book`
  takes `block_ref`; `inventory.block` takes `reason`; `inventory.list_bookings` takes `channel`,
  `from` and `to`; `channels.update_channel` takes `price_overrides` and `sales_end_at`;
  `performance_groups.create` takes `inclusion_mode`, `selection_mode`, `audience` and
  `checkout_mode`; `orders.list_orders` takes `email` and `number`;
  `sessions.create_designer_session` takes `locale`. A booking fee can depend on the price or the
  ticket type (`events.replace_event_booking_fee`), and a discount code can be limited to ticket
  types, a number of tickets, or one use per buyer.
- New options on `seasons`, among them `workspace_id` and `single_tickets_at`.
- Fixed: a `PUT` or `DELETE` could go out twice. `Net::HTTP` repeats them on its own after a dropped
  connection; the client now turns that off, so a single-attempt mutation is sent once.
- Fixed: an answer cut half-way through its body passed as a whole one. It is now a
  `SeatLayer::ConnectionError`, and reads and exact-replay mutations retry it. A success that is
  not JSON is a `SeatLayer::ConnectionError` too.
- Faster: the client keeps its connection open between reads, so a second read does not pay for a
  new TLS handshake. A single-attempt mutation still gets a connection of its own, so a connection
  the server just closed can never leave a booking in doubt. Safe to share between threads and
  forked workers.
- `Retry-After` is honoured on a `503` as well as a `429`: up to 10 and 60 seconds. When the API
  asks for longer, the error comes back at once instead of blocking your request for that long.
- The `User-Agent` header carries the version (`seatlayer-ruby/0.11.0`).
- Docs: answer `401` (not `400`) to a webhook delivery that fails verification.

## 0.9.0 (2026-11-11)

- Season seats: `set_aside_season_block` (`POST /v1/seasons/:key/block`), `retrieve_season_block`
  and `release_season_block` (`POST /v1/seasons/:key/block/release`). Each write answers "job"
  and "block"; follow the job with `retrieve_season_bulk_job` (kinds `season_block_set_aside` and
  `season_block_release`, read by id, not listed). Both writes are retried safely with one
  Idempotency-Key, generated when none is given.
- `inventory_mode:` on season create and update (opt a season into season seats), read back on
  every season (`"inventoryMode"`).
- Webhook names `season.block.ready` and `season.block.released` (`Webhooks::EVENT_NAMES`, now 58).
- A season-seats season's date cancel (`create_season_amendment`) or past date
  (`mark_season_performance_past`) can answer `202` while the date leaves every season seat:
  `Seasons.date_leave_pending?` recognises it.
- New refusals come through `SeatLayer::APIError` and its subclasses with `code`:
  `season_block_not_enabled`, `block_exists`, `block_not_ready`, `season_not_draft_or_active`,
  `block_selection_empty`, `seat_not_in_block`, `season_block_set_aside`, `season_inventory_locked`,
  `date_leave_in_progress`.
  `inventory_mode:` can also answer `season_block_packages` (more than one package),
  `season_block_on_sale`, `season_block_exists` and `invalid_inventory_mode`. The set-aside can
  also answer `season_block_packages`, `season_block_one_package`, `plan_not_published`,
  `season_block_undoing`, `chart_unavailable` and `dates_missing`, and the release
  `release_mismatch`. On `503 season_busy` or `season_not_configured`, send the same request again.

- A date its season cancelled never opens again: `transition_event_sales` to `testable` or
  `live` and `reopen` answer `409 season_date_cancelled`, and `update_event_series` with
  `sales: "on"` leaves it closed as a failed item of the job (`season_date_cancelled`; not in
  `failedDates`).
- `create_season_amendment` refuses to move (`reschedule`), postpone or replace a cancelled date,
  and `mark_season_performance_past` refuses to mark one as taken place:
  `409 performance_cancelled`.
- `update_event_series` sends only the prices that change: each date keeps its own price for
  every category (or tier) left out, so weekend and weekday prices keep their difference.
- A season's `transferCutoffHours` / `returnCutoffHours` of `nil` means the club default
  (Settings › Ticket site), or until the date starts when the club has none.
- `create_holder_transfer` and `create_holder_return` are not stopped by the club's customer
  switches in Settings › Ticket site; cut-offs still apply.
- Cancelling a date (`create_season_amendment` with `kind: "cancel"`) voids its tickets as a
  `date_cancel_void` job, named by `SeatLayer::Seasons.date_cancel_void_job_id(amendment_id)`
  (`sbj_void_…`); follow it with `retrieve_season_bulk_job`. `season.ticket.voided` says
  `date_cancelled` for each Season ticket it voids.
- A Season package holds 2 to 50 dates. `SeatLayer::Seasons.holder_import_rows_per_call(dates)`
  gives the most rows one `create_season_holder_import` call takes (100 up to 20 dates, 43 at
  50); a call with more raises `ValidationError` `invalid_rows` with `"maxRows"` in its `body`.
- `update_season`'s `singleTicketDates` may carry `jobRefused`, why a `season_singles` job could
  not start; the change stands, and sending `single_tickets: true` again opens any date still
  not open. An `update_season` retried with its first `idempotency_key:` and
  `expected_revision:` is not applied twice.
- An `event_series.create_event_series` given up for its key raises `ConflictError`
  `create_abandoned` with a message to send it again with a new idempotency key.
- Added the 39 remaining Fixed Renewable Season operations to `client.seasons` (87 in all):
  performances, package edits and prices, publishing, checkout tests, occurrence returns and
  reclaims, holders, Season order refunds and cancellations, hosted renewals, renewal quotes,
  intents and checkouts, the sales,
  seats and seat-count reports, and bulk refunds and lapsed-offer releases with their jobs.
- Added three resources: `client.holders` (holders, customers, holder tickets and ticket
  transfers), `client.orders` (account and event orders, refunds, cancellations and ticket
  resends) and `client.event_series` (plan, read, extend and update an event series).
- Added `holders.create_holder_return`: give back a holder's seat on one date, one per ticket.
- Added the event sales settings to `client.events`: buyer checkout, payment gateway, sales
  readiness, preflight and transition, booking fee, and discount codes.
- `export_season_holders_csv`, `export_season_orders_csv` and `orders.export_event_orders_csv`
  return the raw CSV text. `delete_season_plan` and `events.delete_event_discount_code` return
  an empty Hash (the API answers 204).
- 27 of the new operations use exact header replay (41 in the SDK now) and retry with one
  `Idempotency-Key`; every other new mutation is single-attempt.
- `Webhooks::EVENT_NAMES` adds `series.created`, `series.dates_added`, `order.paid`,
  `order.refunded`, `order.cancelled`, `customer.created`, `customer.email_changed`,
  `season.ticket.transfer_sent`, `season.ticket.transferred` and
  `season.ticket.transfer_cancelled`.
- Added `seasons.refund_season_performance` (refund every order of a cancelled date as a job,
  with header replay), `seasons.list_season_bulk_jobs`, and `seasons.retrieve_season_bulk_job`.
- `create_season_amendment` takes `refund:` and `reason:`, for the new `postpone` and `cancel`
  kinds.
- `update_season` takes `checkout_mode:`, `transfer_cutoff_hours:`, and `return_cutoff_hours:`
  (`nil` sends an explicit null).
- `replace_season_package_prices` documents `"priceTypeKey"` on each price, and
  `create_season_holder_import` documents `"holderEmail"` and `"holderName"` on each row.
- `Webhooks::EVENT_NAMES` lists all 56 public event names, adding `object.resale.*`,
  `season.occurrence.*`, `season.performance.*` (including `postponed`, `cancelled`, and
  `rescheduled`), `season.bulk_action.completed`, `season.order.*`, `season.ticket.issued`,
  `season.ticket.voided`, and the Season lifecycle, hold, booking, renewal, operation and
  amendment events.
- `events.list` and `events.list_all` take `series_key:` to list one event series' dates.
- Added `seasons.retrieve_season_renewal_quote`: what renewing an offer costs, and whether SeatLayer checkout can take it now.
- Added `seasons.create_season_renewal_intent`: record a holder's intent for a renewal taken by phone or at the box office, so your own checkout can commit.
- Added `seasons.create_season_renewal_checkout`: a SeatLayer checkout that renews an offer with no hosted page, with header replay.
- Added `holders.create_holder_renewal_checkout`: the same checkout for one of a holder's offers, with header replay.
- Added `holders.decline_holder_renewal_offer`: decline one of a holder's offers, with an optional `reason:`.
- `seasons.decline_season_renewal_offer` takes an optional `reason:`, kept on the offer as `declineReason`.
- `update_season` takes `audience:` (`"embed_only"` or `"public"`).
- `open_season_sales` answers `warnings` (`checkout_test_missing` until a checkout test or rehearsal has passed) and can refuse with `409 plan_not_published` or `409 checkout_mode_not_chosen`.
- A cancelled date refunds per date only: an amendment's `refund:` is `"none"` or `"per_date"`, and `refund_season_performance` takes `amount: "per_date"` (`full` answers `422 date_refund_per_date_only`; refund a whole order with the order refund).
- `add_event_series_dates` takes `retry_failed: true` to make the failed dates again (`409 series_busy`, `422 nothing_to_retry`).
- `list_orders` takes `holder_ref:`; orders carry `holderRef` and `customerId`, and the buyer's email can be nil (a box office sale with no email).
- Season holds, give-backs and date cancels can refuse with `performance_cancelled`, `refund_not_started` (503), `missing_manage_capability` (403) or `invalid_refund`; a holder's status can be `reserved`; hosted renewal readiness carries `missingPrices`.
- `create_event_series` takes `from_event_key:`: an event you already set up becomes the first date under its own key, and every other date is a copy of it. `name:` and `chart_key:` are then left out. It refuses with `404 event_not_found`, or `422 event_has_no_date`, `event_in_season`, `event_in_performance_group`, `event_in_series` or `invalid_request`.
- Every date of an event series carries the series' plain name (`Hamlet`, not `Hamlet · 3 Nov`); tell dates apart by `startsAt`. `update_event_series` renames each date that carries the series name, and a series name cannot hold `{n}`, `{date}` or `{time}`.
- Added `seasons.release_season_lapsed_offers`: release the seats of every lapsed renewal offer as a job (`202 {"job"}`), with header replay. An offer extended before its turn is skipped and keeps its seat. It can refuse with `503 job_busy` or `season_not_configured`; send it again.
- `retrieve_season_hosted_renewals` and `list_season_renewal_offers` take `cursor:` and `limit:` (1 to 500 and 1 to 100) and answer one page, newest first, with `nextCursor` (nil on the last page); a bad cursor or limit is refused with `400 invalid_cursor` or `invalid_limit`.
- `create_season_renewal_offers` answers `201 {"offers"}` for 100 contracts or fewer, and `202 {"job", "batchId"}` above that: a `renewal_run` job makes the offers. Follow it with `retrieve_season_bulk_job`, then page the offers with `list_season_renewal_offers`.
- `create_season_holder_import_from_season` answers `202 {"job"}` when a commit brings across more than 100 holders: a `holder_import` job, whose `summary` has the same counts once it completes. It and `create_season_renewal_offers` can refuse with `409 job_mismatch` or `503 season_not_configured`, and the bring-across also with `503 job_busy`.
- `create_season_renewal_notices` takes up to 20,000 `offer_ids:`; more is refused with `422 too_many_offer_ids`.
- `create_season_renewal_notices` takes `batch_id:` instead of `offer_ids:`: email every open offer one `create_season_renewal_offers` batch made, such as the batch a `renewal_run` job made.
- Single tickets on a season: `create_season` and `update_season` take `single_tickets:` (default `false`, Season only; anything else is refused with `422 invalid_single_tickets`). Every season read carries `singleTickets`, and a season on sale may carry `singleTicketsNotOpen`. `update_season`, `open_season_sales` and `resume_season_sales` answer `singleTicketDates` (`direction`, `opened`, `closed`, `notOpened`, `jobId`) when they open or stop the dates' own sales; a `season_singles` job does it for more than 12 upcoming dates.

## 0.8.0 (2026-09-10)

- Added Event hosting regions: `region:` on event create, `default_region:` on workspace create and update, and `EVENT_HOSTING_REGIONS` to check a value before it is sent. Events created without a region run in Western Europe.

## 0.7.0 — 2026-08-30

- Added coverage for all 48 Fixed Renewable Season server
  operations under `client.seasons`, with exact path encoding and
  operation-specific retry/idempotency behavior.
- Season allocations are identity-only and the API response declares host
  pricing authority. Buyer rehearsal validation sends no evidence body because
  SeatLayer discovers the retained hold, booking, cancellation, and delivered
  webhook chain automatically.

## 0.6.1

- Documentation only. Refreshes the README, adds frequently asked
  questions, and aligns package metadata. No API or behaviour changes.

## 0.6.0 — 2026-08-23

- Added exact immutable Event configuration binding reads and compare-and-set
  attach/detach through `events.retrieve_configuration_binding` and
  `events.update_configuration_binding`. Updates remain deliberately single-attempt.

## 0.5.0 — 2026-08-21

- Added `performance_groups`, the trusted server resource for fixed two-to-eight
  performance runs. It creates and activates groups, mints one-time browser
  access, retrieves authoritative group holds, and confirms bookings with
  stable action and order references. Browser-only group routes remain outside
  this secret-key SDK.

- Added `templates.instantiate_template` and the ticket-release lifecycle on
  `events` (`list_ticket_releases`, `update_ticket_releases`, and
  `close_ticket_release`). Template instantiation sends `{}` when no overrides
  are supplied, URI-escapes identifiers, and uses exact-response replay;
  ticket-release writes remain single-attempt.

- **Security/reliability:** Mutations now default to a single attempt. Automatic header-replay
  retries are limited to chart create/copy, template instantiation, event create, and workspace create, preventing
  transient failures from duplicating holds or best-available results and from issuing extra
  show-once credentials.
- Aligned event, inventory, webhook, manage-session, and Designer requests with the generated
  public contract: event metadata, chart-update acknowledgement, trusted hold extension,
  scheduled block release, hold-TTL reset, webhook envelopes and delivery filters, and Designer
  safe-mode/feature-policy fields are now represented directly.
- Removed unsupported `state` and `cursor` keywords from buyer-access-session listing; the route
  supports only `limit`.
- Added deterministic transport-contract coverage for stable error-code fallback, HTTP status,
  decoded body and `X-Request-ID` exposure, typed 429 `Retry-After` precedence, non-JSON gateway
  failures, and single-attempt unsafe mutations.
- Reached all 71 public operation wrappers with raw event-poster upload/removal and the complete
  hosted access-link lifecycle. One-time capability reveals remain single-attempt.
- Added chart copy/metadata overrides, event-log pagination filters, and explicit-null support for
  buyer-session and workspace fields.

## 0.2.0 — 2026-08-12

- Added the `channels` resource for allocation management, access previews,
  channel reporting, and origin-bound buyer access sessions.
- Added inventory booking lifecycle reads and channel-aware hold/book options.
- Require a non-empty stable booking reference for booking, unbooking, and
  booking-detail reads.
- Expanded registry, documentation, and agent-discovery links in the README.

## 0.1.0 — 2026-08-04

First public release: RubyGems `seatlayer`.

Initial contents of the SeatLayer Ruby server SDK.

- `SeatLayer::Client` with secret-key auth, per-attempt timeouts, and an escape hatch.
- Resources: `charts`, `events`, `inventory`, `sessions`, `webhooks`, `workspaces`.
- Automatic `Idempotency-Key` on every mutation, reused across retries so a retried
  booking cannot become two bookings.
- Retries on 429/408/5xx with exponential backoff and full jitter; honours `Retry-After`.
  4xx is never retried.
- Typed errors: `AuthError` (with `mode_mismatch?`), `ConflictError` (with `conflicts`
  and `sold_out?`), `RateLimitError`, `ValidationError`, `NotFoundError`,
  `ConnectionError` — all under `SeatLayer::Error`.
- `SeatLayer::Webhook.verify` — raw-body HMAC-SHA256 via `OpenSSL.secure_compare`.
- `create_manage_session` requires explicit capabilities; the API's default grants
  `event:cancel`, which unbooks paid seats and authorises gateway refunds.
- Constructor rejects a `pk_` key by name rather than failing as a 401 later.
- `list_all` returns a lazy `Enumerator` when no block is given, so
  `.lazy.first(n)` does not walk every page.
- No runtime dependencies — `net/http`, `json` and `openssl` from the standard library.

Requires Ruby 3.0 or newer.
