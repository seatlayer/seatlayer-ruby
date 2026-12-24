# frozen_string_literal: true

module SeatLayer
  # Sign customers in to your ticket site from your own website, and out again.
  class Customers < Resource
    # Make a one-use link that signs a customer in to your ticket site. Send only an
    # email address your own site has confirmed. The link works once, for 60 seconds.
    # Single-attempt.
    def create_customer_handoff(email:, name: nil, member_id: nil, return_path: nil, host: nil)
      @client.post(
        "/v1/customer-handoffs",
        compact({ "email" => email, "name" => name, "memberId" => member_id,
                  "returnPath" => return_path, "host" => host })
      )
    end

    # Sign a customer out of your ticket site and end their unused links. Name the
    # customer by +member_id+ or by +email+. Single-attempt.
    def revoke_customer_handoffs(member_id: nil, email: nil)
      @client.post(
        "/v1/customer-handoffs/revoke",
        compact({ "memberId" => member_id, "email" => email })
      )
    end
  end
end
