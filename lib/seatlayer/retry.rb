# frozen_string_literal: true

module SeatLayer
  # When one call goes out again, and how long it waits first.
  #
  # Kept apart from the transport so the rules can be read in one place. Every
  # SeatLayer server SDK follows the same ones. The policy says what a repeat of
  # the call can do:
  #
  # [:read]          Nothing. A read changes nothing.
  # [:header_replay] Nothing. The API answers a known +Idempotency-Key+ with the first
  #                  answer.
  # [:safe]          Nothing. The request itself names what it did: a +booking_ref+, a
  #                  hold's own key, the hold to release.
  # [:none]          It could happen twice, so it is sent again only when the API
  #                  certainly did not act on it.
  #
  # @api private
  class Retry
    # The wait before the second try, in seconds. It doubles with every further try.
    FIRST_WAIT = 0.5
    LONGEST_BACKOFF = 8.0
    # A rate limit that names no wait.
    RATE_LIMIT_WAIT = 1.0

    # The longest Retry-After the client sleeps through on its own, in seconds. A
    # rate-limit window rolls over within a minute. A longer wait goes back to the
    # caller as the error, which carries the number, instead of blocking a request
    # handler for it.
    MAX_RATE_LIMIT_WAIT = 60.0
    MAX_UNAVAILABLE_WAIT = 10.0

    # The first try of a read gets this long, then a second one goes out with the full
    # time limit. A server that is just starting can keep one request waiting for many
    # seconds while it answers the next one at once.
    FIRST_READ_TIMEOUT = 5.0
    # A try with less time than this left is not worth starting.
    SHORTEST_TRY = 1.0

    # The limits of a client: the most times one call is sent, the time limit of one try
    # and of the whole call. +total_timeout+ is nil until the caller chooses one: only the
    # wait a 429 asks for may go past the default, and nothing goes past a chosen one.
    Limits = Struct.new(:tries, :timeout, :total_timeout, keyword_init: true) do
      def total
        total_timeout || [HTTPClient::DEFAULT_TOTAL_TIMEOUT, timeout].max
      end
    end

    attr_reader :policy

    def initialize(policy, limits, cut_first_read: true)
      @policy = policy
      @limits = limits
      @cut_first_read = cut_first_read && policy == :read
      @deadline = now + limits.total
      @sent = 0
      # Tries that got no usable answer. An answer that the first try is still running is
      # not one.
      @failures = 0
      @still_running = 0
    end

    # Count one more try and return its time limit, in seconds.
    def start
      @sent += 1
      most = @limits.timeout
      most = [most, FIRST_READ_TIMEOUT].min if @cut_first_read && @sent == 1 && !last_try?
      # More than nothing even when the time is up: the first try always goes out.
      (@deadline - now).clamp(0.001, most)
    end

    # The answer to a call that was sent more than once may be about an earlier try.
    def repeated?
      @sent > 1
    end

    # The wait before the next try after a failed connection, or nil to give up.
    def after_connection_error(error)
      again = !last_try? && (policy != :none || error.never_sent?)
      @failures += 1
      affordable(with_jitter(backoff(@failures))) if again
    end

    # The wait before the next try after an error answer, or nil to give up. Raises an
    # earlier error when that one says more than this one.
    def after_api_error(error, retry_after)
      return while_running(retry_after) if policy == :header_replay && error.code == "idempotency_in_progress"

      again = !last_try? && worthwhile?(error)
      @failures += 1
      @crashed = error if error.status == 500
      wait = answer_wait(error.status, @failures, retry_after) if again
      return if wait.nil?
      return affordable(wait) unless error.status == 429 && @limits.total_timeout.nil?

      @deadline += wait
      wait
    end

    private

    # An earlier try is still running, and its answer will be this call's answer. After a
    # 500 nothing is running any more: the 500 is the news.
    def while_running(retry_after)
      raise @crashed if @crashed

      @still_running += 1
      wait = answer_wait(409, [@still_running, 4].min, retry_after)
      affordable(wait) if wait
    end

    def last_try?
      @failures >= @limits.tries - 1
    end

    # 429 and 5xx are transient by definition. A 4xx is the API saying the request itself
    # is wrong, and sending it again only delays the error the caller needs to see.
    def worthwhile?(error)
      status = error.status
      # A refused call did nothing, whatever it was.
      return true if status == 429
      # After any other failure a call that could happen twice is not repeated.
      return false if policy == :none
      # The API knows when even the same key must not be sent again.
      return false if policy == :header_replay && error.body["retryable"] == false

      status == 408 || (status >= 500 && status < 600)
    end

    # nil when the API asked for more than the client waits.
    def answer_wait(status, failures, retry_after)
      own = backoff(failures)
      return with_jitter(status == 429 ? [RATE_LIMIT_WAIT, own].max : own) if retry_after.nil?

      longest = status == 429 ? MAX_RATE_LIMIT_WAIT : MAX_UNAVAILABLE_WAIT
      with_jitter([retry_after, own].max) if retry_after <= longest
    end

    def affordable(wait)
      wait if @deadline - now - wait >= SHORTEST_TRY
    end

    def backoff(failures)
      [LONGEST_BACKOFF, FIRST_WAIT * (2**(failures - 1))].min
    end

    # Up to a quarter longer, at most a second, so clients that failed at the same moment
    # do not come back at the same moment.
    def with_jitter(seconds)
      seconds + (rand * [seconds / 4, 1.0].min)
    end

    def now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
