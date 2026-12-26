# frozen_string_literal: true

module SeatLayer
  # Fixed Renewable Season organizer operations for trusted backends.
  #
  # Browser selection belongs in the distinct SeasonPicker. Give it only the
  # show-once scoped token returned by +create_season_buyer_access_session+.
  #
  # One thin method per public Season operation (104 of them), so the class is
  # long by design rather than doing too much.
  # rubocop:disable-next Metrics/ClassLength
  class Seasons < Resource
    # The job voiding a cancelled date's tickets: "sbj_void_" and the cancel's
    # "amendmentId". Cancelling a date starts it (a repeated cancel joins it);
    # follow it with +retrieve_season_bulk_job+. Each Season ticket it voids is
    # told by "season.ticket.voided" with reason "date_cancelled".
    def self.date_cancel_void_job_id(amendment_id)
      "sbj_void_#{amendment_id}"
    end

    # The most rows one +create_season_holder_import+ call takes for a package of
    # +dates+ dates. Each row is fenced on every date: 100 up to 20 dates, then
    # floor(2300 / (dates + 3)), 43 at 50. A call with more answers 422
    # invalid_rows with "maxRows".
    def self.holder_import_rows_per_call(dates)
      (2300 / ([dates, 1].max + 3)).floor.clamp(1, 100)
    end

    # True for the 202 a season-seats season's date cancel (+create_season_amendment+)
    # or past date (+mark_season_performance_past+) answers while the date is still
    # leaving every season seat: "state" "finishing", "code" "block_date_leave_pending",
    # with "eventKey", "shardsLeft" and "shardCount". It finishes by itself: send the
    # same request again after Retry-After to read how it ended.
    def self.date_leave_pending?(answer)
      answer.is_a?(Hash) && answer["state"] == "finishing" && answer["code"] == "block_date_leave_pending"
    end

    def list_seasons(workspace_id: nil, structure_state: nil, limit: nil, cursor: nil)
      @client.get("/v1/seasons", compact({ "workspaceId" => workspace_id,
                                           "structureState" => structure_state,
                                           "limit" => limit, "cursor" => cursor }))
    end

    # Read-only compatibility preflight. Without +workspace_id+ it checks in the dates'
    # own workspace.
    def validate_season(event_keys: nil, source_performance_group_keys: nil, workspace_id: nil)
      @client.post("/v1/seasons/validate",
                   selection(event_keys, source_performance_group_keys)
                     .merge(compact({ "workspaceId" => workspace_id })))
    end

    # Create a draft Season. +single_tickets+ true makes each date also sell its own
    # single tickets once the Season is on sale; the default is Season only.
    # +inventory_mode+ "block" turns season seats on for this Season; the default is
    # "per_hold", and anything else is refused with 422 invalid_inventory_mode. Every
    # Season answer carries "inventoryMode": how the season's seats are decided, "block"
    # once season seats are turned on for it (inventoryMode "block" on create or update)
    # or it sells from its block, else "per_hold". Without +workspace_id+ the Season is
    # made in its dates' own workspace.
    def create_season(name:, event_keys: nil, source_performance_group_keys: nil,
                      edition: UNSET, idempotency_key: nil, single_tickets: nil, inventory_mode: nil,
                      workspace_id: nil)
      body = selection(event_keys, source_performance_group_keys).merge("name" => name)
      body.merge!(supplied({ "edition" => edition }))
      body.merge!(compact({ "singleTickets" => single_tickets, "inventoryMode" => inventory_mode,
                            "workspaceId" => workspace_id }))
      @client.post("/v1/seasons", body, idempotency_key: idempotency_key,
                                        retry_policy: :header_replay)
    end

    def retrieve_season(season_key)
      @client.get(path(season_key))
    end

    # Rename a draft, or set how the Season sells. +checkout_mode+ ("seatlayer" or
    # "server") cannot go back to undecided and is fixed once a live booking exists.
    # The cutoffs are hours (0 to 720) before a date starts; pass +nil+ to send an
    # explicit JSON null, which means the club default (Settings › Ticket site), or
    # until the date starts when the club has none. +audience+ "public" lists
    # the Season on your SeatLayer website ("embed_only" does not); an ended Season
    # cannot become public (409 sales_ended). +single_tickets+ turned on while the Season
    # is on sale opens each upcoming date's own sales through its readiness checks; turned
    # off, they stop. The answer's "singleTicketDates" says which dates opened or stopped,
    # and carries "jobRefused" when its season_singles job could not start: the change
    # still stands, and sending +single_tickets+ true again opens any date still not open.
    # A retry with the same +expected_revision+ and +idempotency_key+ is not applied twice.
    # +single_tickets_at+ turns them on by itself at an ISO 8601 time with an offset; +nil+
    # cancels it.
    # +inventory_mode+ "block" turns season seats on for this Season; "per_hold" turns them
    # off again, refused with 409 season_block_exists once seats are set aside. It does not
    # change the Season's "revision". Refused with 409 season_block_packages (more than one
    # package), 409 season_block_on_sale (sales already opened without season seats),
    # 409 season_not_draft_or_active, or 422 invalid_inventory_mode.
    def update_season( # rubocop:disable Metrics/ParameterLists
      season_key, expected_revision:, name: nil, edition: UNSET, checkout_mode: nil,
      transfer_cutoff_hours: UNSET, return_cutoff_hours: UNSET, audience: nil, idempotency_key: nil,
      single_tickets: nil, inventory_mode: nil, single_tickets_at: UNSET
    )
      body = compact({ "expectedRevision" => expected_revision, "name" => name,
                       "checkoutMode" => checkout_mode, "audience" => audience,
                       "singleTickets" => single_tickets, "inventoryMode" => inventory_mode })
      body.merge!(supplied({ "edition" => edition, "transferCutoffHours" => transfer_cutoff_hours,
                             "returnCutoffHours" => return_cutoff_hours,
                             "singleTicketsAt" => single_tickets_at }))
      @client.mutation_with_header_replay(
        "PATCH", path(season_key), body, idempotency_key: idempotency_key
      )
    end

    def delete_season(season_key, idempotency_key: nil)
      @client.mutation_with_header_replay(
        "DELETE", path(season_key), idempotency_key: idempotency_key
      )
    end

    def activate_season(season_key, expected_revision:)
      lifecycle(season_key, "activate", expected_revision)
    end

    def close_season(season_key, expected_revision:)
      lifecycle(season_key, "close", expected_revision)
    end

    def archive_season(season_key, expected_revision:)
      lifecycle(season_key, "archive", expected_revision)
    end

    def retrieve_season_lifecycle(season_key, operation_id)
      @client.get(path(season_key, "/lifecycle/#{encode(operation_id)}"))
    end

    def create_season_plan(season_key, name:, event_keys: nil,
                           source_performance_group_keys: nil, idempotency_key: nil)
      body = selection(event_keys, source_performance_group_keys).merge("name" => name)
      @client.post(path(season_key, "/plans"), body, idempotency_key: idempotency_key,
                                                     retry_policy: :header_replay)
    end

    def retrieve_season_plan(season_key, plan_key)
      @client.get(path(season_key, "/plans/#{encode(plan_key)}"))
    end

    def publish_season_plan(season_key, plan_key, expected_revision:)
      @client.post(path(season_key, "/plans/#{encode(plan_key)}/publish"),
                   { "expectedRevision" => expected_revision })
    end

    def supersede_season_plan(season_key, plan_key, expected_revision:)
      @client.post(path(season_key, "/plans/#{encode(plan_key)}/supersede"),
                   { "expectedRevision" => expected_revision })
    end

    # Open sales. The answer's "warnings" say what is advised but not required, such
    # as "checkout_test_missing" until a checkout test or rehearsal has passed.
    # Refused with 409 plan_not_published or checkout_mode_not_chosen until a package
    # is published and a checkout mode is chosen, and with 409 block_not_ready when
    # season seats are turned on (inventory_mode "block") but the seats are not set aside yet.
    def open_season_sales(season_key, expected_revision:)
      sales(season_key, "open", expected_revision)
    end

    def pause_season_sales(season_key, expected_revision:)
      sales(season_key, "pause", expected_revision)
    end

    def resume_season_sales(season_key, expected_revision:)
      sales(season_key, "resume", expected_revision)
    end

    def end_season_sales(season_key, expected_revision:)
      sales(season_key, "end", expected_revision)
    end

    def duplicate_season_to_live(season_key, event_keys:, name: nil, idempotency_key: nil)
      @client.post(path(season_key, "/duplicate-to-live"),
                   compact({ "eventKeys" => event_keys, "name" => name }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Reveal one show-once browser bearer. This call is deliberately single-attempt.
    # +plan_activation_id+ picks the package when more than one is published, and
    # +purpose+ "rehearsal" tries the sale before it opens. +buyer_email+ and +buyer_name+
    # prefill SeatLayer checkout. +channel_ids+ names the Season channels this buyer may take
    # seats from, up to 20, each with +accessIntent+ "server". +include_public+ may be false
    # only beside it.
    # rubocop:disable-next Metrics/ParameterLists
    def create_season_buyer_access_session(season_key, allowed_origin:, include_public:,
                                           expires_in_seconds: nil, max_quantity: UNSET,
                                           buyer_ref: UNSET, plan_activation_id: nil, purpose: nil,
                                           buyer_email: UNSET, buyer_name: UNSET, channel_ids: nil)
      body = compact({ "allowedOrigin" => allowed_origin, "includePublic" => include_public,
                       "channelIds" => channel_ids,
                       "expiresInSeconds" => expires_in_seconds,
                       "planActivationId" => plan_activation_id, "purpose" => purpose })
      body.merge!(supplied({ "maxQuantity" => max_quantity, "buyerRef" => buyer_ref,
                             "buyerEmail" => buyer_email, "buyerName" => buyer_name }))
      @client.post(path(season_key, "/buyer-access-sessions"), body)
    end

    def list_season_buyer_access_sessions(season_key, limit: nil)
      @client.get(path(season_key, "/buyer-access-sessions"), compact({ "limit" => limit }))
    end

    def revoke_season_buyer_access_session(season_key, session_id)
      @client.delete(path(season_key, "/buyer-access-sessions/#{encode(session_id)}"))
    end

    def retrieve_season_hold(season_key, operation_id)
      @client.get(path(season_key, "/holds/#{encode(operation_id)}"))
    end

    # Book a held season seat after your payment. +book_action_id+ names the
    # booking, so the SDK sends it again after a lost answer: it is made once.
    def book_season_hold(season_key, operation_id, book_action_id:, booking_ref:)
      result, = @client.post_safe_to_repeat(path(season_key, "/holds/#{encode(operation_id)}/book"),
                                            { "bookActionId" => book_action_id, "bookingRef" => booking_ref })
      result
    end

    def retrieve_season_booking(season_key, action_id)
      @client.get(path(season_key, "/bookings/#{encode(action_id)}"))
    end

    # Cancel a season booking. +cancel_action_id+ names the cancel, so the SDK
    # sends it again after a lost answer.
    def cancel_season_booking(season_key, action_id, cancel_action_id:, booking_ref:,
                              plan_activation_id:, right_disposition:)
      result, = @client.post_safe_to_repeat(
        path(season_key, "/bookings/#{encode(action_id)}/cancel"),
        { "cancelActionId" => cancel_action_id, "bookingRef" => booking_ref,
          "planActivationId" => plan_activation_id, "rightDisposition" => right_disposition }
      )
      result
    end

    def validate_season_buyer_rehearsal(season_key)
      @client.post(path(season_key, "/buyer-rehearsals/validate"))
    end

    # Import incumbent holders. Each row hash takes "rowId", "holderRef",
    # "priorPlanActivationId", "priorContractRef" and "labels", plus optional
    # "existingBookingRef", "holderEmail" and "holderName". A call takes at most
    # +Seasons.holder_import_rows_per_call(dates)+ rows (100 up to 20 dates, 43 at 50);
    # more answers 422 invalid_rows with "maxRows" on the error's +body+.
    def create_season_holder_import(season_key, successor_plan_activation_id:, rows:,
                                    dry_run: UNSET, idempotency_key: nil)
      body = { "successorPlanActivationId" => successor_plan_activation_id, "rows" => rows }
      body.merge!(supplied({ "dryRun" => dry_run }))
      @client.post(path(season_key, "/imports"), body, idempotency_key: idempotency_key,
                                                       retry_policy: :header_replay)
    end

    def retrieve_season_holder_import(season_key, import_id)
      @client.get(path(season_key, "/imports/#{encode(import_id)}"))
    end

    # Answers 201 {"offers"} for 100 contracts or fewer. Above 100 it answers 202
    # {"job", "batchId"}: a renewal_run job makes the offers. Follow it with
    # +retrieve_season_bulk_job+, then page the offers with +list_season_renewal_offers+.
    # Retried with one Idempotency-Key, which answers the same job.
    def create_season_renewal_offers(season_key, deadline_at:,
                                     successor_plan_activation_id: nil, contract_ids: nil,
                                     idempotency_key: nil)
      body = compact({ "successorPlanActivationId" => successor_plan_activation_id,
                       "deadlineAt" => deadline_at, "contractIds" => contract_ids })
      @client.post(path(season_key, "/renewal-offers"), body,
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # One page of renewal offers, newest first. Pass +cursor+ from the previous
    # page's +nextCursor+ (nil on the last page); +limit+ is 1 to 100 (default 100).
    def list_season_renewal_offers(season_key, cursor: nil, limit: nil)
      @client.get(path(season_key, "/renewal-offers"), compact({ "cursor" => cursor, "limit" => limit }))
    end

    def retrieve_season_renewal_offer(season_key, offer_id)
      @client.get(path(season_key, "/renewal-offers/#{encode(offer_id)}"))
    end

    def extend_season_renewal_offer(season_key, offer_id, deadline_at:)
      @client.post(path(season_key, "/renewal-offers/#{encode(offer_id)}/extend"),
                   { "deadlineAt" => deadline_at })
    end

    def inspect_season_renewal_offer(season_key, offer_id)
      @client.get(path(season_key, "/renewal-offers/#{encode(offer_id)}/inspect"))
    end

    # Renew after your own payment. +commit_action_id+ names the renewal, so the
    # SDK sends it again after a lost answer: it is made once.
    def commit_season_renewal_offer(season_key, offer_id, commit_action_id:, order_ref:,
                                    booking_ref:, plan_activation_id:)
      result, = @client.post_safe_to_repeat(path(season_key, "/renewal-offers/#{encode(offer_id)}/commit"),
                                            { "commitActionId" => commit_action_id, "orderRef" => order_ref,
                                              "bookingRef" => booking_ref,
                                              "planActivationId" => plan_activation_id })
      result
    end

    # Decline a renewal offer and release its seats at once. +reason+ (1 to 200
    # characters) is kept on the offer as +declineReason+; a repeated decline
    # keeps the first reason.
    def decline_season_renewal_offer(season_key, offer_id, reason: nil)
      @client.post(path(season_key, "/renewal-offers/#{encode(offer_id)}/decline"),
                   compact({ "reason" => reason }))
    end

    def release_season_renewal_offer(season_key, offer_id)
      @client.post(path(season_key, "/renewal-offers/#{encode(offer_id)}/release"), {})
    end

    # List a package's dates; name +plan_activation_id+ when several are published.
    def list_season_occurrences(season_key, plan_activation_id: nil)
      @client.get(path(season_key, "/occurrences"),
                  compact({ "planActivationId" => plan_activation_id }))
    end

    # Amend one date. +kind+ is "reschedule", "replace", "cancel_exception",
    # "postpone" (no new time yet) or "cancel" (the date will not happen). With
    # "cancel" only, +refund+ ("none" or "per_date") refunds each SeatLayer order's
    # share of the date as a job, and +reason+ is kept on it. A whole-order refund
    # is the order refund. A "cancel" also voids every live ticket for the date as a
    # date_cancel_void job, +Seasons.date_cancel_void_job_id(amendment_id)+ (the answer
    # does not name it); follow it with +retrieve_season_bulk_job+. A cancelled date
    # can't be moved ("reschedule"), postponed or replaced: 409 performance_cancelled.
    # On a season-seats season, a "cancel" first takes the date off every season seat:
    # while that finishes the answer is a 202 (check with +Seasons.date_leave_pending?+);
    # send the same request again to read the amendment. +notify_customers+ true emails
    # everyone with a ticket for the date about a "cancel", a "postpone" or a new time; it
    # is off by default, except for the new time of a date whose "postpone" was emailed.
    # rubocop:disable-next Metrics/ParameterLists
    def create_season_amendment(season_key, event_key:, kind:, starts_at: nil, name: nil,
                                refund: nil, reason: nil, idempotency_key: nil,
                                plan_activation_id: nil, event_keys: nil, notify_customers: nil)
      @client.post(path(season_key, "/amendments"),
                   compact({ "eventKey" => event_key, "kind" => kind,
                             "startsAt" => starts_at, "name" => name,
                             "refund" => refund, "reason" => reason,
                             "planActivationId" => plan_activation_id, "eventKeys" => event_keys,
                             "notifyCustomers" => notify_customers }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    def list_season_amendments(season_key)
      @client.get(path(season_key, "/amendments"))
    end

    def retrieve_season_amendment(season_key, amendment_id)
      @client.get(path(season_key, "/amendments/#{encode(amendment_id)}"))
    end

    def retrieve_season_report(season_key)
      @client.get(path(season_key, "/reports"))
    end

    def list_season_operations(season_key)
      @client.get(path(season_key, "/operations"))
    end

    def retrieve_season_support_lookup(season_key, booking_ref: nil, holder_ref: nil)
      @client.get(path(season_key, "/support-lookups"),
                  compact({ "bookingRef" => booking_ref, "holderRef" => holder_ref }))
    end

    # List the newest 100 Season events. +state+ "undelivered" lists every one not
    # delivered yet, 50 a page; read the next page with the answer's "nextCursor".
    def list_season_outbox(season_key, state: nil, cursor: nil)
      @client.get(path(season_key, "/outbox"), compact({ "state" => state, "cursor" => cursor }))
    end

    def replay_season_outbox(season_key, occurrence_id)
      @client.post(path(season_key, "/outbox/#{encode(occurrence_id)}/replay"), {})
    end

    def list_season_audit(season_key)
      @client.get(path(season_key, "/audit"))
    end

    def export_season_support_snapshot(season_key)
      @client.get(path(season_key, "/export"))
    end

    # Dry-run or commit renewal rights derived from a previous Season's holders.
    # A commit of more than 100 holders answers 202 {"job"}: a holder_import job
    # brings them across, and its +summary+ has the same counts once it completes.
    # Retried with one Idempotency-Key, which answers the same job. +package_map+ says
    # which new package each old one renews into, by plan activation id, when the Season
    # sells more than one.
    def create_season_holder_import_from_season(season_key, source_season_id:,
                                                successor_plan_activation_id:, dry_run: UNSET,
                                                idempotency_key: nil, package_map: nil)
      body = compact({ "sourceSeasonId" => source_season_id,
                       "successorPlanActivationId" => successor_plan_activation_id,
                       "packageMap" => package_map })
      body.merge!(supplied({ "dryRun" => dry_run }))
      @client.post(path(season_key, "/imports/from-season"), body,
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # List the Season's performances and package membership, in every lifecycle state.
    def list_season_performances(season_key)
      @client.get(path(season_key, "/performances"))
    end

    # Create performances inside a draft Season from a repeat rule. Pass +nil+
    # for +venue+ or +duration_minutes+ to send an explicit JSON null. With
    # +attach_to_plan_keys+ on a published Season, +notify_customers+ true emails each
    # holder who gets a ticket for the new dates.
    # rubocop:disable-next Metrics/ParameterLists
    def create_season_performances(season_key, title_pattern:, timezone:, repeat:,
                                   first_starts_at: nil, count: nil, dates: nil, venue: UNSET,
                                   duration_minutes: UNSET, region: nil,
                                   attach_to_plan_keys: nil, idempotency_key: nil,
                                   notify_customers: nil)
      body = compact({ "titlePattern" => title_pattern, "firstStartsAt" => first_starts_at,
                       "timezone" => timezone, "repeat" => repeat, "count" => count,
                       "dates" => dates, "region" => region,
                       "attachToPlanKeys" => attach_to_plan_keys,
                       "notifyCustomers" => notify_customers })
      body.merge!(supplied({ "venue" => venue, "durationMinutes" => duration_minutes }))
      @client.post(path(season_key, "/performances"), body,
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Attach existing events to a draft Season as performances.
    def attach_season_performances(season_key, event_keys:, attach_to_plan_keys: nil,
                                   idempotency_key: nil)
      body = compact({ "eventKeys" => event_keys, "attachToPlanKeys" => attach_to_plan_keys })
      @client.post(path(season_key, "/performances/attach"), body,
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Remove one performance from a draft Season.
    def delete_season_performance(season_key, event_key, idempotency_key: nil)
      @client.mutation_with_header_replay(
        "DELETE", path(season_key, "/performances/#{encode(event_key)}"),
        idempotency_key: idempotency_key
      )
    end

    # Rename a draft package or change the performances it covers.
    def update_season_plan(season_key, plan_key, name: nil, event_keys: nil, idempotency_key: nil)
      @client.mutation_with_header_replay(
        "PATCH", path(season_key, "/plans/#{encode(plan_key)}"),
        compact({ "name" => name, "eventKeys" => event_keys }), idempotency_key: idempotency_key
      )
    end

    # Delete a draft package. The API answers 204, so this returns an empty Hash.
    def delete_season_plan(season_key, plan_key, idempotency_key: nil)
      @client.mutation_with_header_replay(
        "DELETE", path(season_key, "/plans/#{encode(plan_key)}"), idempotency_key: idempotency_key
      )
    end

    # Publish a draft Season. Sends no body.
    def publish_season(season_key, idempotency_key: nil)
      @client.post(path(season_key, "/publish"), nil,
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Run a test checkout against the Season.
    def create_season_checkout_test(season_key, plan_key: nil, quantity: nil, idempotency_key: nil)
      @client.post(path(season_key, "/checkout-tests"),
                   compact({ "planKey" => plan_key, "quantity" => quantity }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # List the Season's test checkouts.
    def list_season_checkout_tests(season_key)
      @client.get(path(season_key, "/checkout-tests"))
    end

    # Replace every price of one package. Each price hash takes "categoryKey" and
    # "unitPrice" (minor units), plus an optional "priceTypeKey": "adult" (the
    # default), "child", "concession", "senior" or "student".
    def replace_season_package_prices(season_key, plan_key, prices:, currency: nil,
                                      idempotency_key: nil)
      @client.mutation_with_header_replay(
        "PUT", path(season_key, "/plans/#{encode(plan_key)}/prices"),
        compact({ "prices" => prices, "currency" => currency }), idempotency_key: idempotency_key
      )
    end

    # List the floor plan's standing areas and which of them the Season sells.
    def list_season_standing_areas(season_key)
      @client.get(path(season_key, "/standing-areas"))
    end

    # Choose the standing areas a Season sells. Each area hash takes "areaId" and an
    # optional "maxPlaces", the most places the Season may sell there. An area left out
    # stops selling for the Season; places already sold stay sold.
    def replace_season_standing_areas(season_key, areas:, idempotency_key: nil)
      @client.mutation_with_header_replay("PUT", path(season_key, "/standing-areas"),
                                          { "areas" => areas }, idempotency_key: idempotency_key)
    end

    # List the floor plan's whole tables by category and which of them the Season sells.
    def list_season_tables(season_key)
      @client.get(path(season_key, "/tables"))
    end

    # Choose the categories whose whole tables a Season sells. An empty list keeps every
    # whole table for single tickets.
    def replace_season_tables(season_key, category_keys:, idempotency_key: nil)
      @client.mutation_with_header_replay("PUT", path(season_key, "/tables"),
                                          { "categoryKeys" => category_keys },
                                          idempotency_key: idempotency_key)
    end

    # List the Season's sales channels, with what each keeps, sold and earned.
    def list_season_channels(season_key)
      @client.get(path(season_key, "/channels"))
    end

    # Create a Season sales channel: the same seats kept on every date. +access_intent+ says
    # who sells its seats ("hosted_link", "internal", "server" or "none"), and at +release_at+
    # (epoch milliseconds) its free seats go back to Public sale by themselves.
    def create_season_channel(season_key, name:, access_intent: nil, release_at: nil, idempotency_key: nil)
      @client.mutation_with_header_replay("POST", path(season_key, "/channels"),
                                          compact({ "name" => name, "accessIntent" => access_intent,
                                                    "releaseAt" => release_at }),
                                          idempotency_key: idempotency_key)
    end

    # Change a Season channel. +release_at: nil+ keeps its seats until you give them back.
    def update_season_channel(season_key, channel_id, name: nil, access_intent: nil, release_at: UNSET)
      body = compact({ "name" => name, "accessIntent" => access_intent })
      body.merge!(supplied({ "releaseAt" => release_at }))
      @client.patch(path(season_key, "/channels/#{encode(channel_id)}"), body)
    end

    # List the seat labels of each channel. Seats on Public sale are not in it.
    def list_season_channel_seats(season_key)
      @client.get(path(season_key, "/channels/seats"))
    end

    # Give seats to a channel on every date, up to 5,000 a call, or back to Public sale with
    # +channel_id: nil+. +refused+ in the answer names each seat that stayed where it was.
    def update_season_channel_assignments(season_key, channel_id:, labels:)
      @client.post(path(season_key, "/channels/assignments"),
                   { "channelId" => channel_id, "labels" => labels })
    end

    # Give a channel's free seats back to Public sale on every date now. The channel stays.
    def give_back_season_channel_seats(season_key, channel_id)
      @client.post(path(season_key, "/channels/#{encode(channel_id)}/give-back"))
    end

    # End a channel: its private links stop at once and its free seats go back to Public sale.
    def archive_season_channel(season_key, channel_id)
      @client.post(path(season_key, "/channels/#{encode(channel_id)}/archive"))
    end

    # Create a private link that sells the channel's seats. The +url+ appears once: store it at
    # once. This call is sent once.
    # rubocop:disable-next Metrics/ParameterLists
    def create_season_access_link(season_key, channel_id, label: nil, include_public: nil,
                                  expires_at: nil, max_redemptions: nil, max_quantity: nil,
                                  session_ttl_seconds: nil, reason: nil)
      @client.post(path(season_key, "/channels/#{encode(channel_id)}/access-links"),
                   compact({ "label" => label, "includePublic" => include_public,
                             "expiresAt" => expires_at, "maxRedemptions" => max_redemptions,
                             "maxQuantity" => max_quantity,
                             "sessionTtlSeconds" => session_ttl_seconds, "reason" => reason }))
    end

    # List a channel's private links. Never the address itself.
    def list_season_access_links(season_key, channel_id)
      @client.get(path(season_key, "/channels/#{encode(channel_id)}/access-links"))
    end

    # Turn a private link off. +end_active_sessions+ also ends the visits of buyers who opened
    # it before.
    def revoke_season_access_link(season_key, channel_id, link_id, end_active_sessions: false)
      @client.delete(path(season_key, "/channels/#{encode(channel_id)}/access-links/#{encode(link_id)}"),
                     compact({ "endActiveSessions" => end_active_sessions ? "1" : nil }))
    end

    # List the prices of every package in the Season, each with its
    # "priceTypeKey" and "priceTypeLabel".
    def list_season_prices(season_key)
      @client.get(path(season_key, "/prices"))
    end

    # Add one performance to a package. +notify_customers+ true emails each holder who
    # gets a ticket for the date.
    def attach_season_plan_performance(season_key, plan_key, event_key:, idempotency_key: nil,
                                       notify_customers: nil)
      @client.post(path(season_key, "/plans/#{encode(plan_key)}/performances"),
                   compact({ "eventKey" => event_key, "notifyCustomers" => notify_customers }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Remove one performance from a package. +notify_customers+ true emails each holder
    # whose ticket for the date stops working.
    def delete_season_plan_performance(season_key, plan_key, event_key, idempotency_key: nil,
                                       notify_customers: nil)
      @client.mutation_with_header_replay(
        "DELETE", path(season_key, "/plans/#{encode(plan_key)}/performances/#{encode(event_key)}"),
        query: { "notifyCustomers" => notify_customers }, idempotency_key: idempotency_key
      )
    end

    # Mark a performance past so it stops blocking new Season sales. A cancelled date
    # answers 409 performance_cancelled. On a season-seats season the date first leaves
    # every season seat: while that finishes the answer is a 202 (check with
    # +Seasons.date_leave_pending?+).
    def mark_season_performance_past(season_key, event_key, force: nil, idempotency_key: nil)
      @client.post(path(season_key, "/performances/#{encode(event_key)}/past"),
                   compact({ "force" => force }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Return one Season occurrence allocation to ordinary Event inventory.
    # Single-attempt: keep +action_id+ stable and retry it yourself if needed.
    def return_season_occurrence_inventory(season_key, event_key, action_id:, booking_ref:,
                                           plan_activation_id:, labels:, source:)
      @client.post(path(season_key, "/occurrences/#{encode(event_key)}/returns"),
                   { "actionId" => action_id, "bookingRef" => booking_ref,
                     "planActivationId" => plan_activation_id, "labels" => labels,
                     "source" => source })
    end

    # Reclaim returned inventory for a Season occurrence. Single-attempt, like
    # +return_season_occurrence_inventory+.
    def reclaim_season_occurrence_inventory(season_key, event_key, action_id:, return_action_id:,
                                            booking_ref:, plan_activation_id:, labels:, source:)
      @client.post(path(season_key, "/occurrences/#{encode(event_key)}/reclaims"),
                   { "actionId" => action_id, "returnActionId" => return_action_id,
                     "bookingRef" => booking_ref, "planActivationId" => plan_activation_id,
                     "labels" => labels, "source" => source })
    end

    # One page of Season holders. +search+ is sent as the API's +q+ parameter.
    def list_season_holders(season_key, search: nil, status: nil, cursor: nil, limit: nil)
      @client.get(path(season_key, "/holders"),
                  compact({ "q" => search, "status" => status, "cursor" => cursor,
                            "limit" => limit }))
    end

    # Refund a Season order, in full or by +amount_minor+.
    def refund_season_order(season_key, order_id, amount_minor: nil, idempotency_key: nil)
      @client.post(path(season_key, "/orders/#{encode(order_id)}/refund"),
                   compact({ "amountMinor" => amount_minor }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Cancel a Season order.
    def cancel_season_order(season_key, order_id, reason:, note: nil, refund_confirmed: nil,
                            used_tickets_acknowledged: nil, notify_buyer: nil, idempotency_key: nil)
      body = compact({ "reason" => reason, "note" => note, "refundConfirmed" => refund_confirmed,
                       "usedTicketsAcknowledged" => used_tickets_acknowledged,
                       "notifyBuyer" => notify_buyer })
      @client.post(path(season_key, "/orders/#{encode(order_id)}/cancel"), body,
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Cancel one date of a Season order.
    def cancel_season_order_date(season_key, order_id, event_key, action_id: nil,
                                 idempotency_key: nil)
      @client.post(path(season_key, "/orders/#{encode(order_id)}/dates/#{encode(event_key)}/cancel"),
                   compact({ "actionId" => action_id }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Send a Season order's tickets again. Single-attempt.
    def resend_season_order_tickets(season_key, order_id, email: nil)
      @client.post(path(season_key, "/orders/#{encode(order_id)}/resend"),
                   compact({ "email" => email }))
    end

    # Read the state of hosted renewals for one page of offers, newest first. Pass
    # +cursor+ from the previous page's +nextCursor+ (nil on the last page); +limit+
    # is 1 to 500 (default 500).
    def retrieve_season_hosted_renewals(season_key, cursor: nil, limit: nil)
      @client.get(path(season_key, "/renewal-hosted"), compact({ "cursor" => cursor, "limit" => limit }))
    end

    # Replace a renewal offer's link. The new link is shown once, so this is
    # deliberately single-attempt.
    def rotate_season_renewal_offer_link(season_key, offer_id)
      @client.post(path(season_key, "/renewal-offers/#{encode(offer_id)}/link"))
    end

    # Set the contact on a renewal offer. Pass +nil+ to send an explicit JSON null.
    def update_season_renewal_offer_contact(season_key, offer_id, email: UNSET, name: UNSET)
      @client.post(path(season_key, "/renewal-offers/#{encode(offer_id)}/contact"),
                   supplied({ "email" => email, "name" => name }))
    end

    # Send renewal notices, to every open offer or only to +offer_ids+ (at most
    # 20,000; more is refused with 422 too_many_offer_ids).
    # +batch_id+, instead of +offer_ids+: every open offer one renewal offer batch made.
    def create_season_renewal_notices(season_key, offer_ids: nil, batch_id: nil)
      @client.post(path(season_key, "/renewal-notices"),
                   compact({ "offerIds" => offer_ids, "batchId" => batch_id }))
    end

    # Send one renewal offer again. Single-attempt.
    def resend_season_renewal_offer(season_key, offer_id)
      @client.post(path(season_key, "/renewal-offers/#{encode(offer_id)}/resend"))
    end

    # What renewing an offer costs, priced as the SeatLayer checkout will charge
    # it. +problem+ is nil when SeatLayer checkout can take the renewal now.
    def retrieve_season_renewal_quote(season_key, offer_id)
      @client.get(path(season_key, "/renewal-offers/#{encode(offer_id)}/quote"))
    end

    # Record that the holder means to renew, for a renewal taken by phone or at
    # the box office, so your own checkout can commit the offer. Single-attempt;
    # a repeat answers the same offer.
    def create_season_renewal_intent(season_key, offer_id)
      @client.post(path(season_key, "/renewal-offers/#{encode(offer_id)}/intent"))
    end

    # Start a SeatLayer checkout that renews an offer, with no hosted page. Send
    # the buyer to +payment.url+. Retried with one Idempotency-Key, which answers
    # the same order.
    def create_season_renewal_checkout(season_key, offer_id, return_url:, buyer_email: nil,
                                       buyer_name: nil, provider: nil, idempotency_key: nil)
      @client.post(path(season_key, "/renewal-offers/#{encode(offer_id)}/checkout"),
                   compact({ "returnUrl" => return_url, "buyerEmail" => buyer_email,
                             "buyerName" => buyer_name, "provider" => provider }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Read the Season's sales report.
    def retrieve_season_sales_report(season_key)
      @client.get(path(season_key, "/reports/sales"))
    end

    # Read the Season's seats report.
    def retrieve_season_seats_report(season_key)
      @client.get(path(season_key, "/reports/seats"))
    end

    # Download the Season's holders as CSV. Returns the raw CSV text.
    def export_season_holders_csv(season_key, search: nil, status: nil)
      @client.get_text(path(season_key, "/reports/holders.csv"),
                       compact({ "q" => search, "status" => status }))
    end

    # Download every Season order SeatLayer took as CSV. Returns the raw CSV text.
    def export_season_orders_csv(season_key)
      @client.get_text(path(season_key, "/reports/orders.csv"))
    end

    # Read the Season's seat counts.
    def retrieve_season_seat_counts(season_key)
      @client.get(path(season_key, "/seat-counts"))
    end

    # Refund every SeatLayer order holding a cancelled date, as a job. +amount+ is
    # "per_date" (the date's share of each order); "full" is refused (422
    # date_refund_per_date_only), so refund a whole order with the order refund.
    # Retried with one Idempotency-Key, which replays the same job.
    def refund_season_performance(season_key, event_key, amount:, reason: nil, idempotency_key: nil)
      @client.post(path(season_key, "/performances/#{encode(event_key)}/refunds"),
                   compact({ "amount" => amount, "reason" => reason }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # Release the seats of every lapsed renewal offer, as a job; an offer extended
    # before its turn is skipped and keeps its seat. Follow it with
    # +retrieve_season_bulk_job+. Retried with one Idempotency-Key, which replays the same job.
    def release_season_lapsed_offers(season_key, idempotency_key: nil)
      @client.post(path(season_key, "/renewal-offers/release-lapsed"), nil,
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # List the Season's bulk jobs, newest first (100 at most).
    def list_season_bulk_jobs(season_key)
      @client.get(path(season_key, "/jobs"))
    end

    # Read one bulk job with its counts and up to 500 failed items.
    def retrieve_season_bulk_job(season_key, job_id)
      @client.get(path(season_key, "/jobs/#{encode(job_id)}"))
    end

    # Set the Season's seats aside on every date: every seat its packages price, minus
    # +keep_for_single_tickets+ ({ "sectionIds", "categoryKeys", "labels" }). Answers 202
    # with "job" (a season_block_set_aside job to follow with +retrieve_season_bulk_job+)
    # and "block". On an active Season block mode turns on by itself once every date has
    # the seats (season.block.ready); on a draft, Publish turns it on. Season seats must be
    # on for the Season (409 season_block_not_enabled otherwise). Retried with one
    # Idempotency-Key, which replays the same answer.
    def set_aside_season_block(season_key, expected_revision:, keep_for_single_tickets: nil,
                               idempotency_key: nil)
      @client.post(path(season_key, "/block"),
                   compact({ "expectedRevision" => expected_revision,
                             "keepForSingleTickets" => keep_for_single_tickets }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    # The Season's seats set aside on every date: "block" with its "mode" ("block" once
    # on, else "per_hold"), "state", "counts" and each date's "state".
    def retrieve_season_block(season_key)
      @client.get(path(season_key, "/block"))
    end

    # Release season seats to single sale: every unsold seat (+scope+ { "all" => true }),
    # or the sections, categories or seats named. +event_keys+ limits it to those dates
    # (left out: every date still to come); +at+ (an ISO time) releases then instead of
    # now. Answers 202 with "job" (a season_block_release job to follow with
    # +retrieve_season_bulk_job+) and "block". season.block.released is sent once it has
    # run on every date. Retried with one Idempotency-Key, which replays the same release.
    def release_season_block(season_key, expected_revision:, scope:, event_keys: nil, at: nil,
                             reason: nil, idempotency_key: nil)
      @client.post(path(season_key, "/block/release"),
                   compact({ "expectedRevision" => expected_revision, "scope" => scope,
                             "eventKeys" => event_keys, "at" => at, "reason" => reason }),
                   idempotency_key: idempotency_key, retry_policy: :header_replay)
    end

    private

    def path(season_key, suffix = "")
      "/v1/seasons/#{encode(season_key)}#{suffix}"
    end

    def selection(event_keys, source_performance_group_keys)
      compact({ "eventKeys" => event_keys,
                "sourcePerformanceGroupKeys" => source_performance_group_keys })
    end

    def lifecycle(season_key, action, expected_revision)
      @client.post(path(season_key, "/#{action}"), { "expectedRevision" => expected_revision })
    end

    def sales(season_key, action, expected_revision)
      @client.post(path(season_key, "/sales/#{action}"),
                   { "expectedRevision" => expected_revision })
    end
  end
end
