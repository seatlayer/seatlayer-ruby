# frozen_string_literal: true

require "net/http"

module SeatLayer
  # Kept-open connections, shared by every thread that uses the client.
  #
  # Opening a TLS connection costs a server that reads a few things per page more
  # time than the reads themselves, so one stays open for the next request.
  class ConnectionPool
    # Firewalls and NATs drop idle connections silently, and a request on such a
    # connection would hang until its timeout. Net::HTTP reconnects after this long.
    MAX_IDLE_SECONDS = 60
    # Idle connections kept. Threads that need more open their own.
    MAX_IDLE_CONNECTIONS = 10

    def initialize(uri, timeout)
      @uri = uri
      @timeout = timeout
      @idle = []
      @lock = Mutex.new
      @pid = Process.pid
    end

    # Run one request and return its status, body and headers.
    #
    # The server can close an idle connection just as a request goes out on it, and
    # the client then cannot tell whether that request was carried out. Only a
    # request that is safe to send again (+reuse+) may take that chance; any other
    # gets a new connection.
    def request(http_request, reuse:)
      kept = reuse ? take : nil
      if kept
        begin
          return exchange(kept, http_request)
        rescue Timeout::Error
          raise
        rescue StandardError
          # The server had closed it while it was idle. Ask again on a new one.
          nil
        end
      end
      exchange(connect, http_request)
    end

    private

    def exchange(http, http_request)
      head = nil
      response = http.request(http_request) { |answer| head = answer }
      give(http)
      answer(response, response.body)
    rescue StandardError => e
      finish(http)
      # A cut error answer still has its status, which says more than the cut does.
      raise if !e.is_a?(EOFError) || head.nil? || head.is_a?(Net::HTTPSuccess)

      answer(head, "")
    end

    def answer(response, body)
      headers = {}
      response.each_header { |name, value| headers[name.downcase] = value }
      { status: response.code.to_i, body: body, headers: headers }
    end

    def connect
      http = Net::HTTP.new(@uri.hostname, @uri.port)
      http.use_ssl = @uri.scheme == "https"
      http.open_timeout = @timeout
      http.read_timeout = @timeout
      http.write_timeout = @timeout
      http.keep_alive_timeout = MAX_IDLE_SECONDS
      # Net::HTTP sends PUT and DELETE again on its own after a dropped connection.
      # Only this SDK's retry loop knows which mutations are safe to send twice.
      http.max_retries = 0
      # By default a body cut half-way passes as a whole one. Ruby 3.0 has no such
      # switch; there the JSON parser finds out.
      http.ignore_eof = false if http.respond_to?(:ignore_eof=)
      http.start
    end

    def take
      @lock.synchronize do
        forget_after_fork
        @idle.pop
      end
    end

    def give(http)
      kept = @lock.synchronize do
        forget_after_fork
        @idle.push(http) if @idle.size < MAX_IDLE_CONNECTIONS
      end
      finish(http) unless kept
    end

    # A forked worker must not write to its parent's connections.
    def forget_after_fork
      return if @pid == Process.pid

      @idle = []
      @pid = Process.pid
    end

    def finish(http)
      http.finish if http.started?
    rescue IOError
      nil
    end
  end
end
