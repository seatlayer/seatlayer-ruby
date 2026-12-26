# frozen_string_literal: true

require_relative "socket_server"

# When a call goes out again while the API is slow or away, and when it must not.
RSpec.describe SeatLayer::Retry do
  away = { status: 503, body: '{"error":"unavailable"}' }
  running = { status: 409, body: '{"error":"idempotency_in_progress"}', headers: { "Retry-After" => "1" } }
  done = { status: 200, body: '{"ok":true}' }
  held = { status: 201, body: '{"holdId":"h_1"}' }
  lost = EOFError
  refused = Errno::ECONNREFUSED

  # A client whose tries get these answers, or fail with these errors.
  def client_with(*answers, **options)
    sent = []
    transport = lambda do |_method, _url, headers, body|
      sent << { key: headers["Idempotency-Key"], body: body && JSON.parse(body) }
      answer = answers.shift || raise("more requests than scripted answers")
      raise answer if answer.is_a?(Class)

      { status: answer[:status], body: answer[:body] || "{}",
        headers: (answer[:headers] || {}).transform_keys(&:downcase) }
    end
    [SeatLayer::Client.new("sk_test_abc", transport: transport, **options), sent]
  end

  describe "an API that is away for a moment" do
    it "is asked five times, over about seven seconds" do
      client, sent = client_with(away, refused, lost, away, done)
      waits = record_waits(client)
      client.events.list

      expect(sent.size).to eq(5)
      expect(waits).to match([a_value_between(0.5, 0.625), a_value_between(1.0, 1.25),
                              a_value_between(2.0, 2.5), a_value_between(4.0, 5.0)])
    end

    it "gives the last failure back after the fifth try" do
      client, sent = client_with(away, away, away, away, { status: 502 })

      expect { client.events.list }.to raise_error(SeatLayer::APIError) { |e| expect(e.status).to eq(502) }
      expect(sent.size).to eq(5)
    end

    it "is not asked again without time for another try" do
      client, sent = client_with(away, total_timeout: 1.2)

      expect { client.events.list }.to raise_error(SeatLayer::APIError)
      expect(sent.size).to eq(1)
    end

    it "may wait for a rate limit past the default total, never past a chosen one" do
      limited = { status: 429, headers: { "Retry-After" => "60" } }
      client, = client_with(limited, done)
      waits = record_waits(client)
      client.events.list
      expect(waits).to match([a_value >= 60])

      client, sent = client_with(limited, total_timeout: 60)
      expect { client.events.list }.to raise_error(SeatLayer::RateLimitError)
      expect(sent.size).to eq(1)
    end
  end

  describe "time limits" do
    def limits_of(client, *failures)
      limits = []
      allow(client.instance_variable_get(:@http).instance_variable_get(:@connections))
        .to receive(:request) do |_request, timeout:, **|
          limits << timeout.round
          failure = failures.shift
          raise failure if failure

          { status: 200, body: "{}", headers: {} }
        end
      yield client
      limits
    end

    it "are short for the first try of a read only" do
      client = SeatLayer::Client.new("sk_test_abc")

      expect(limits_of(client, Net::ReadTimeout) { |sdk| sdk.events.list }).to eq([5, 30])
      expect(limits_of(client) { |sdk| sdk.events.close("ev_1") }).to eq([30])
      expect(limits_of(client) { |sdk| sdk.orders.export_event_orders_csv("ev_1") }).to eq([30])
      only = SeatLayer::Client.new("sk_test_abc", max_retries: 1)
      expect(limits_of(only) { |sdk| sdk.events.list }).to eq([30])
    end

    it "end an answer that arrives drop by drop" do
      server = TCPServer.new("127.0.0.1", 0)
      drip = Thread.new do
        socket = server.accept
        socket.write("HTTP/1.1 200 OK\r\nContent-Length: 1000\r\n\r\n")
        loop { socket.write(" ") && Kernel.sleep(0.05) }
      rescue SystemCallError
        nil
      end
      client = SeatLayer::Client.new("sk_test_abc", base_url: "http://127.0.0.1:#{server.addr[1]}",
                                                    timeout: 0.3, max_retries: 1)

      expect { client.events.list }.to raise_error(SeatLayer::ConnectionError)
    ensure
      drip.kill
      server.close
    end
  end

  describe "a change that could happen twice" do
    [lost, away, { status: 500 }, { status: 408 }].each do |failure|
      it "is sent once after #{failure}" do
        client, sent = client_with(failure)

        expect { client.inventory.block("ev_1", labels: ["A-1"]) }.to raise_error(SeatLayer::Error)
        expect(sent.size).to eq(1)
      end
    end

    it "is sent again when the API did nothing" do
      client, sent = client_with(refused, { status: 429, headers: { "Retry-After" => "1" } }, done)
      client.inventory.block("ev_1", labels: ["A-1"])

      expect(sent.size).to eq(3)
    end

    it "is told from a dropped one on a real socket" do
      server = SocketServer.new { nil }
      client = SeatLayer::Client.new("sk_test_abc", base_url: server.url, max_retries: 2)
      waits = record_waits(client)
      expect { client.inventory.block("ev_1", labels: ["A-1"]) }.to raise_error(SeatLayer::ConnectionError)
      expect(waits).to be_empty

      server.close
      expect { client.inventory.block("ev_1", labels: ["A-1"]) }.to raise_error(SeatLayer::ConnectionError)
      expect(waits.size).to eq(1)
    end
  end

  describe "a refund" do
    it "is sent again with one key, and waits for the try that is still running" do
      client, sent = client_with(lost, running, running, running, running, running, done)
      waits = record_waits(client)

      expect(client.orders.refund_event_order("ev_1", "ord_1")).to eq({ "ok" => true })
      expect(sent.size).to eq(7)
      expect(sent.map { |one| one[:key] }.uniq).to match([a_kind_of(String)])
      expect(waits.drop(1)).to all(be >= 1)
    end

    it "gives the server error back, not the key it left open" do
      client, sent = client_with({ status: 500, body: '{"error":"internal"}' }, running)

      expect { client.orders.refund_event_order("ev_1", "ord_1") }
        .to raise_error(SeatLayer::APIError) { |error| expect(error.code).to eq("internal") }
      expect(sent.size).to eq(2)
    end

    it "is not sent again when the API says so" do
      client, sent = client_with({ status: 502, body: '{"error":"refund_unknown","retryable":false}' })

      expect { client.orders.refund_event_order("ev_1", "ord_1") }.to raise_error(SeatLayer::APIError)
      expect(sent.size).to eq(1)
    end

    [away, lost].each do |failure|
      it "names its key on the error after #{failure}" do
        client, sent = client_with(failure, max_retries: 1)

        expect { client.orders.refund_event_order("ev_1", "ord_1") }
          .to raise_error(SeatLayer::Error) { |error|
            expect(error.idempotency_key).to be_a(String).and eq(sent[0][:key])
          }
      end
    end
  end

  describe "a hold" do
    it "is sent again with a key of its own" do
      client, sent = client_with(lost, held, held, away, held)
      expect(client.inventory.hold("ev_1", labels: ["A-1"])).to eq({ "holdId" => "h_1" })
      client.inventory.hold("ev_1", labels: ["A-1"], idempotency_key: "order-1")
      client.inventory.hold_best_available("ev_1", qty: 2)

      keys = sent.map { |one| one[:body]["idempotencyKey"] }
      expect(keys).to eq([keys[0], keys[0], keys[2], keys[3], keys[3]])
      expect(keys.uniq.size).to eq(3)
      expect(sent.map { |one| one[:key] }).to eq([nil, nil, "order-1", nil, nil])
    end

    it "is sent once when it replaces another one" do
      client, sent = client_with(lost)

      expect { client.inventory.hold("ev_1", labels: ["A-1"], replace_hold_id: "h_0") }
        .to raise_error(SeatLayer::ConnectionError)
      expect(sent).to eq([{ key: nil, body: { "labels" => ["A-1"], "replaceHoldId" => "h_0" } }])
    end

    it "is released again when the answer got lost" do
      client, sent = client_with(lost, done)
      client.inventory.release("ev_1", labels: ["A-1"], hold_id: "h_1")

      expect(sent[1]).to eq(sent[0])
    end
  end

  it "names the objects of a booking that a lost try made" do
    repeated = { status: 200, body: '{"booked":[],"alreadyBooked":["A-1"]}' }
    client, = client_with(lost, repeated, repeated)

    expect(client.inventory.box_office_book("ev_1", labels: ["A-1"], booking_ref: "order-1")["booked"])
      .to eq(["A-1"])
    # Without a lost try the answer is passed on as it is.
    expect(client.inventory.book("ev_1", labels: ["A-1"], booking_ref: "order-1")["booked"]).to eq([])
  end

  {
    "season booking" => lambda { |client|
      client.seasons.book_season_hold("sea_1", "sop_1", book_action_id: "book-1", booking_ref: "order-1")
    },
    "season cancel" => lambda { |client|
      client.seasons.cancel_season_booking(
        "sea_1", "book-1", cancel_action_id: "cancel-1", booking_ref: "order-1",
                           plan_activation_id: "pa_1", right_disposition: "release"
      )
    },
    "renewal" => lambda { |client|
      client.seasons.commit_season_renewal_offer(
        "sea_1", "sro_1", commit_action_id: "commit-1", order_ref: "order-1",
                          booking_ref: "order-1", plan_activation_id: "pa_1"
      )
    },
    "run booking" => lambda { |client|
      client.performance_groups.book_hold("pg_1", "pgh_1", book_action_id: "book-1", booking_ref: "order-1")
    }
  }.each do |name, call|
    it "sends a #{name} again under its action id" do
      client, sent = client_with(lost, { status: 503, body: '{"error":"temporarily_unavailable"}' }, done)
      call.call(client)

      expect(sent.length).to eq(3)
      expect(sent.uniq.length).to eq(1)
    end
  end
end
