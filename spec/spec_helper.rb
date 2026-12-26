# frozen_string_literal: true

require "seatlayer"
require "json"

RSpec.configure do |config|
  config.expect_with(:rspec) { |c| c.syntax = :expect }
  config.disable_monkey_patching!
  config.order = :random
  Kernel.srand config.seed
  # No example sits out the wait before a next try. See record_waits.
  config.before { allow_any_instance_of(SeatLayer::HTTPClient).to receive(:sleep) }
end

# Replays a queue of responses and records every request, so the retry loop and
# header handling are exercised without a network.
class StubTransport
  # `http_method`, not `method`: a Struct member named `method` overrides
  # Struct#method, which breaks anything reflecting on the object.
  Recorded = Struct.new(:http_method, :url, :headers, :body, keyword_init: true)

  attr_reader :calls

  def initialize(responses)
    @responses = responses.dup
    @calls = []
  end

  def to_proc
    method(:call).to_proc
  end

  def call(http_method, url, headers, body)
    @calls << Recorded.new(http_method: http_method, url: url, headers: headers, body: body)
    raise "more requests than queued responses" if @responses.empty?

    stub = @responses.shift
    {
      status: stub.fetch(:status),
      body: stub[:body] || "{}",
      headers: (stub[:headers] || {}).transform_keys(&:downcase)
    }
  end
end

def build_client(responses, **options)
  transport = StubTransport.new(responses)
  client = SeatLayer::Client.new("sk_test_abc", transport: transport.to_proc, **options)
  [client, transport]
end

# Runs every wait at once and records how long each one would have been, in seconds.
def record_waits(client)
  waits = []
  allow(client.instance_variable_get(:@http)).to receive(:sleep) { |seconds| waits << seconds }
  waits
end

# One recorded request as [verb and path with query, decoded JSON body or nil,
# whether an Idempotency-Key header was sent], for table-style assertions.
def request_summary(call)
  [
    "#{call.http_method} #{call.url.delete_prefix("https://api.seatlayer.io")}",
    call.body && JSON.parse(call.body),
    call.headers.key?("Idempotency-Key")
  ]
end
