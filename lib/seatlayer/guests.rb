# frozen_string_literal: true

module SeatLayer
  # Guest lists: the people invited to an event, their links, parties, groups and
  # seats, and the tools they come from. Turn an event into a guest-list event with
  # +who_can_book+ on +Events#create+. Guest lists need an event on SeatLayer checkout
  # or a free one.
  class Guests < Resource
    # Add up to 1,000 guests to an event's guest list, or update them. The same email
    # or the same reference is the same guest, never a second one. Rows that changed
    # nothing come back in +problems+. Each of +guests+ takes +"name"+, +"email"+, and
    # optionally +"phone"+, +"group"+, +"seatsAllowed"+, +"language"+, +"reference"+,
    # +"party"+, +"partyChooser"+, +"seats"+, +"extra"+, +"partner"+, +"dates"+.
    # +send+ is +"email"+ or +"none"+. +send+ decides whether SeatLayer emails new
    # guests their link; left out, the event's own setting decides. Retried with one
    # Idempotency-Key.
    def add_event_guests(event_key, guests:, send: nil, idempotency_key: nil)
      @client.post(
        path(event_key, "/guests"),
        compact({ "guests" => guests, "send" => send }),
        idempotency_key: idempotency_key,
        retry_policy: :header_replay
      )
    end

    # List an event's guests, one page at a time. +status+ is +"invited"+, +"opened"+,
    # +"chosen"+, +"cancelled"+ or +"not_chosen"+. +back_in_source+ is +"pending"+.
    # +dates_chosen+ is +"all"+, +"some"+ or +"none"+.
    # rubocop:disable-next Metrics/ParameterLists, Naming/MethodParameterName
    def list_event_guests(event_key, status: nil, group: nil, source: nil, party: nil, q: nil,
                          changed: false, given_by_team: false, in_party: false,
                          back_in_source: nil, partner: nil, dates_chosen: nil, date: nil,
                          limit: nil, cursor: nil)
      @client.get(
        path(event_key, "/guests"),
        compact({ "status" => status, "group" => group, "source" => source, "party" => party,
                  "q" => q, "changed" => changed ? 1 : nil,
                  "givenByTeam" => given_by_team ? 1 : nil, "inParty" => in_party ? 1 : nil,
                  "backInSource" => back_in_source, "partner" => partner,
                  "datesChosen" => dates_chosen, "date" => date, "limit" => limit,
                  "cursor" => cursor })
      )
    end

    # Read one guest.
    def retrieve_event_guest(event_key, guest_id)
      @client.get(path(event_key, "/guests/#{encode(guest_id)}"))
    end

    # Change a guest's details. A new email address gives the guest a new link, and
    # the old one stops. Pass +nil+ to clear a value, or for +partner+ to take the
    # guest back. Single-attempt.
    # rubocop:disable-next Metrics/ParameterLists
    def update_event_guest(event_key, guest_id, name: nil, email: nil, phone: UNSET, group: UNSET,
                           seats_allowed: UNSET, language: UNSET, extra: nil, partner: UNSET,
                           dates: UNSET)
      body = compact({ "name" => name, "email" => email, "extra" => extra })
      body.merge!(supplied({ "phone" => phone, "group" => group, "seatsAllowed" => seats_allowed,
                             "language" => language, "partner" => partner, "dates" => dates }))
      @client.patch(path(event_key, "/guests/#{encode(guest_id)}"), body)
    end

    # Remove a guest: their seats are freed and their link stops. Single-attempt.
    def delete_event_guest(event_key, guest_id)
      @client.delete(path(event_key, "/guests/#{encode(guest_id)}"))
    end

    # Give a guest a new link; the old one stops working. Single-attempt.
    def rotate_event_guest_link(event_key, guest_id)
      @client.post(path(event_key, "/guests/#{encode(guest_id)}/link"))
    end

    # Import a guest file's rows, or check them first. With +dry_run+ the answer says
    # what the rows would do, and nothing changes. When the answer has +pending+, send
    # the same rows again with a new key. Each of +rows+ takes +"name"+, +"email"+,
    # and optionally +"phone"+, +"group"+, +"seatsAllowed"+, +"language"+,
    # +"reference"+, +"party"+, +"partyChooser"+, +"seats"+, +"extra"+, +"partner"+,
    # +"dates"+. +send+ is +"email"+ or +"none"+. +send+ decides whether SeatLayer
    # emails new guests their link; left out, the event's own setting decides. Retried
    # with one Idempotency-Key.
    def import_event_guests(event_key, rows:, remove_missing: nil, send: nil, dry_run: nil,
                            file_name: nil, idempotency_key: nil)
      @client.post(
        path(event_key, "/guests/import"),
        compact({ "rows" => rows, "removeMissing" => remove_missing, "send" => send,
                  "dryRun" => dry_run, "fileName" => file_name }),
        idempotency_key: idempotency_key,
        retry_policy: :header_replay
      )
    end

    # Count an event's guests by state, source and group.
    def retrieve_event_guest_summary(event_key)
      @client.get(path(event_key, "/guests/summary"))
    end

    # Download an event's guest list as CSV.
    def export_event_guests_csv(event_key)
      @client.get_text(path(event_key, "/guests.csv"))
    end

    # Read where each guest group may sit.
    def retrieve_event_guest_groups(event_key)
      @client.get(path(event_key, "/guest-groups"))
    end

    # Replace where each guest group may sit. A group left out has no rule afterwards.
    # Each of +groups+ takes +"group"+, +"seatTypes"+, +"seatsEach"+, and optionally
    # +"opensAt"+. Single-attempt.
    def replace_event_guest_groups(event_key, groups:)
      @client.put(path(event_key, "/guest-groups"), { "groups" => groups })
    end

    # Make a party of guests who choose together. Single-attempt.
    def create_event_guest_party(event_key, guest_ids:, chooser_id:)
      @client.post(
        path(event_key, "/parties"),
        { "guestIds" => guest_ids, "chooserId" => chooser_id }
      )
    end

    # Let another person in a party choose. Single-attempt.
    def update_event_guest_party(event_key, party_id, chooser_id:)
      @client.patch(path(event_key, "/parties/#{encode(party_id)}"), { "chooserId" => chooser_id })
    end

    # End a party; each person then chooses alone. Single-attempt.
    def delete_event_guest_party(event_key, party_id)
      @client.delete(path(event_key, "/parties/#{encode(party_id)}"))
    end

    # Take a guest out of a party. Single-attempt.
    def delete_event_guest_party_member(event_key, party_id, guest_id)
      @client.delete(path(event_key, "/parties/#{encode(party_id)}/members/#{encode(guest_id)}"))
    end

    # Email guests their links now. Name the guests by id or by filter. A send bigger
    # than the daily email allowance goes out over the next days. +filter+ takes
    # +"status"+, +"group"+, +"source"+, +"party"+, +"q"+, +"changed"+,
    # +"givenByTeam"+, +"inParty"+, +"backInSource"+, +"partner"+; +"changed"+,
    # +"givenByTeam"+ and +"inParty"+ are +1+. Retried with one Idempotency-Key.
    def send_event_guest_links(event_key, guest_ids: nil, filter: nil, idempotency_key: nil)
      @client.post(
        path(event_key, "/guests/send"),
        compact({ "guestIds" => guest_ids, "filter" => filter }),
        idempotency_key: idempotency_key,
        retry_policy: :header_replay
      )
    end

    # Remind guests who have not chosen. A guest gets at most one reminder a week.
    # +filter+ takes +"status"+, +"group"+, +"source"+, +"party"+, +"q"+, +"changed"+,
    # +"givenByTeam"+, +"inParty"+, +"backInSource"+, +"partner"+; +"changed"+,
    # +"givenByTeam"+ and +"inParty"+ are +1+. Retried with one Idempotency-Key.
    def remind_event_guests(event_key, guest_ids: nil, filter: nil, idempotency_key: nil)
      @client.post(
        path(event_key, "/guests/reminders"),
        compact({ "guestIds" => guest_ids, "filter" => filter }),
        idempotency_key: idempotency_key,
        retry_policy: :header_replay
      )
    end

    # Free a guest's seats, so they choose again. Single-attempt.
    def release_event_guest_seats(event_key, guest_id)
      @client.post(path(event_key, "/guests/#{encode(guest_id)}/release"))
    end

    # Move a guest to other seats in one step. Single-attempt.
    def replace_event_guest_seats(event_key, guest_id, seats:)
      @client.post(path(event_key, "/guests/#{encode(guest_id)}/move"), { "seats" => seats })
    end

    # Give one guest these seats. Seats the guest already has are kept.
    # Single-attempt.
    def give_event_guest_seats(event_key, guest_id, seats:)
      @client.post(path(event_key, "/guests/#{encode(guest_id)}/seats"), { "seats" => seats })
    end

    # Give the best free seats to guests who have none. One call works through 50
    # guests at most. While +next+ is not null, call again with it as +cursor+.
    # +filter+ takes +"status"+, +"group"+, +"source"+, +"party"+, +"q"+, +"changed"+,
    # +"givenByTeam"+, +"inParty"+, +"backInSource"+, +"partner"+; +"changed"+,
    # +"givenByTeam"+ and +"inParty"+ are +1+. Single-attempt.
    def give_event_guests_best_seats(event_key, guest_ids: nil, filter: nil, cursor: nil)
      @client.post(
        path(event_key, "/guests/seat"),
        compact({ "guestIds" => guest_ids, "filter" => filter, "cursor" => cursor })
      )
    end

    # Give guests to a partner, or take them back. A guest in a party brings the whole
    # party. With +dry_run+ nothing changes. Pass +nil+ for +partner+ to take the
    # guests back. Retried with one Idempotency-Key.
    def give_event_guests_to_partner(event_key, guest_ids:, partner:, dry_run: nil,
                                     idempotency_key: nil)
      body = compact({ "guestIds" => guest_ids, "dryRun" => dry_run })
      body.merge!("partner" => partner)
      @client.post(
        path(event_key, "/guests/partner"),
        body,
        idempotency_key: idempotency_key,
        retry_policy: :header_replay
      )
    end

    # List what happened to a guest, and who did it.
    def list_event_guest_history(event_key, guest_id)
      @client.get(path(event_key, "/guests/#{encode(guest_id)}/history"))
    end

    # List where an event's guests come from.
    def list_event_guest_sources(event_key)
      @client.get(path(event_key, "/guest-sources"))
    end

    # Make a hook address another tool sends guests to. The secret is returned once.
    # +kind+ is +"hook"+. +check+ is +"signature"+, +"token"+ or +"secret"+.
    # Single-attempt.
    def create_event_guest_source(event_key, kind:, check: nil)
      @client.post(path(event_key, "/guest-sources"), compact({ "kind" => kind, "check" => check }))
    end

    # Pause or resume a source, change how its calls are checked, or match its fields.
    # +mapping+ takes +"email"+, and optionally +"reference"+, +"name"+,
    # +"firstName"+, +"lastName"+, +"group"+, +"language"+, +"seatsAllowed"+,
    # +"extra"+, +"cancel"+. +state+ is +"active"+ or +"paused"+. +check+ is
    # +"signature"+, +"token"+ or +"secret"+. Single-attempt.
    def update_event_guest_source(event_key, source_id, state: nil, check: nil, mapping: nil)
      @client.patch(
        path(event_key, "/guest-sources/#{encode(source_id)}"),
        compact({ "state" => state, "check" => check, "mapping" => mapping })
      )
    end

    # Stop a source for good; its guests stay on the list. Single-attempt.
    def delete_event_guest_source(event_key, source_id)
      @client.delete(path(event_key, "/guest-sources/#{encode(source_id)}"))
    end

    # Read the first message a tool sent, to match its fields.
    def retrieve_event_guest_source_sample(event_key, source_id)
      @client.get(path(event_key, "/guest-sources/#{encode(source_id)}/sample"))
    end

    # Give a hook address a new address and secret. The secret is returned once.
    # Single-attempt.
    def rotate_event_guest_source_hook(event_key, source_id)
      @client.post(path(event_key, "/guest-sources/#{encode(source_id)}/rotate-hook"))
    end

    # List recent guest changes, as webhooks send them. +event+ is +"guest.added"+,
    # +"guest.seat_chosen"+, +"guest.seat_changed"+, +"guest.released"+ or
    # +"guest.removed"+.
    def list_guest_events(event: nil, event_key: nil, limit: nil)
      @client.get(
        "/v1/guest-events",
        compact({ "event" => event, "eventKey" => event_key, "limit" => limit })
      )
    end

    private

    def path(event_key, suffix)
      "/v1/events/#{encode(event_key)}#{suffix}"
    end
  end
end
