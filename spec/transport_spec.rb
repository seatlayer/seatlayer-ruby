# frozen_string_literal: true

require_relative "socket_server"

RSpec.describe SeatLayer::HTTPClient do
  ok = "HTTP/1.1 200 OK\r\nContent-Length: 13\r\n\r\n{\"events\":[]}"
  cut = "HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n{\"events\":"

  let(:servers) { [] }

  after { servers.each(&:close) }

  def serve(&answer)
    server = SocketServer.new(&answer)
    servers << server
    [SeatLayer::Client.new("sk_test_abc", base_url: server.url), server]
  end

  describe "a dropped connection" do
    it "sends a mutation once, whatever its method" do
      client, server = serve { nil }

      expect { client.events.delete("gala") }.to raise_error(SeatLayer::ConnectionError)
      expect { client.request("PUT", "/v1/x", body: {}) }.to raise_error(SeatLayer::ConnectionError)
      expect { client.events.close("gala") }.to raise_error(SeatLayer::ConnectionError)
      expect(server.requests.map(&:last))
        .to eq(["DELETE /v1/events/gala", "PUT /v1/x", "POST /v1/events/gala/close"])
    end

    it "retries a read whose answer was cut half-way" do
      client, server = serve { |count| count == 1 ? cut : ok }
      record_waits(client)

      expect(client.events.list).to eq({ "events" => [] })
      expect(server.requests.size).to eq(2)
    end

    it "raises ConnectionError for a mutation whose answer was cut half-way" do
      client, server = serve { cut }

      expect { client.events.close("gala") }.to raise_error(SeatLayer::ConnectionError)
      expect(server.requests.size).to eq(1)
    end

    it "keeps the status of an error answer that was cut half-way" do
      client, = serve { "HTTP/1.1 409 Conflict\r\nContent-Length: 100\r\n\r\n{\"error\":" }

      expect { client.events.close("gala") }.to raise_error(SeatLayer::ConflictError)
    end

    it "raises ConnectionError for a success that is not JSON" do
      client, = build_client([{ status: 200, body: "<html>" }])

      expect { client.events.close("gala") }.to raise_error(SeatLayer::ConnectionError, /not JSON/)
    end
  end

  describe "kept-open connections" do
    it "shares one between reads" do
      client, server = serve { ok }
      3.times { client.events.list }

      expect(server.requests.map(&:first)).to eq([1, 1, 1])
    end

    it "asks again on a new one when the server closed the one it kept" do
      client, server = serve { |count| ok unless count == 2 }
      waits = record_waits(client)
      client.events.list

      expect(client.events.list).to eq({ "events" => [] })
      expect(server.requests.map(&:first)).to eq([1, 1, 2])
      expect(waits).to be_empty
    end

    it "never sends a mutation on a used one" do
      client, server = serve { ok }
      client.events.list
      client.events.close("gala")
      client.events.delete("gala")

      expect(server.requests.map(&:first)).to eq([1, 2, 3])
    end

    it "does not share one in use between threads" do
      waiting = Queue.new
      go = Queue.new
      client, server = serve do
        waiting << true
        go.pop
        ok
      end
      threads = Array.new(3) { Thread.new { client.events.list } }
      3.times { waiting.pop }
      3.times { go << true }

      expect(threads.map(&:value)).to all(eq({ "events" => [] }))
      expect(server.requests.map(&:first)).to contain_exactly(1, 2, 3)
    end
  end

  describe "Retry-After" do
    it "waits what a 503 asks for" do
      client, transport = build_client([{ status: 503, headers: { "Retry-After" => "5" } },
                                        { status: 200 }])
      waits = record_waits(client)
      client.events.list

      expect(waits).to match([a_value_between(5.0, 6.0)])
      expect(transport.calls.size).to eq(2)
    end

    it "gives a long 503 wait back at once" do
      client, transport = build_client([{ status: 503, headers: { "Retry-After" => "600" } }])

      expect { client.events.list }.to raise_error(SeatLayer::APIError)
      expect(transport.calls.size).to eq(1)
    end

    it "waits up to a minute for a rate limit, and gives a longer one back at once" do
      client, = build_client([{ status: 429, headers: { "Retry-After" => "60" } }, { status: 200 }])
      waits = record_waits(client)
      client.events.list
      expect(waits).to match([a_value_between(60.0, 61.0)])

      client, transport = build_client([{ status: 429, headers: { "Retry-After" => "3600" } }])
      expect { client.events.list }.to raise_error(SeatLayer::RateLimitError) { |error|
        expect(error.retry_after).to eq(3600.0)
      }
      expect(transport.calls.size).to eq(1)
    end
  end

  it "sends the gem version in the User-Agent" do
    client, transport = build_client([{ status: 200 }])
    client.ready

    expect(transport.calls[0].headers["User-Agent"]).to eq("seatlayer-ruby/#{SeatLayer::VERSION}")
  end
end
