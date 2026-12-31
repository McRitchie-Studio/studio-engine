# frozen_string_literal: true

require "test_helper"
require "logger"
require "stringio"
require_relative "../../../lib/studio/tool_session"
require_relative "../../support/tool_session_fake_hub"

# [unit] Studio::ToolSession.verify fails closed FAST, against a hub that
# misbehaves on a real loopback socket (ToolSessionFakeHub): the one total
# deadline, measured on the wall clock, that a silent hub and a dripping hub
# both hit; and the per-process circuit breaker that stops calling a failing
# hub, lets one probe through after its open period, and closes on the first
# contract answer. Regression: at 0.151.0 a silent hub held a caller 3 s and a
# hub dripping one byte every 2 s held it past 25 s, on a host with 3 threads.
class StudioToolSessionBreakerTest < Minitest::Test
  Sessions = Studio::ToolSession
  TOKEN = "tsn_live_4f9c2a7be1d04c55a9a1"
  SCOPE = "cw:prospect_intake"
  DEADLINE = 0.4
  # What the brief allows past the deadline for the call to come back.
  SLACK = 0.5
  SETTINGS = %i[tool_session_hub_url tool_session_app_slug tool_session_memory_seconds
                tool_session_verify_deadline_seconds tool_session_breaker_failures
                tool_session_breaker_window_seconds tool_session_breaker_open_seconds].freeze

  def setup
    @hub = ToolSessionFakeHub.start
    @saved = SETTINGS.to_h { |name| [name, Studio.public_send(name)] }
    Studio.tool_session_hub_url = @hub.url
    Studio.tool_session_app_slug = "commercial-welding"
    Studio.tool_session_verify_deadline_seconds = DEADLINE
    @log = StringIO.new
    Sessions.logger = Logger.new(@log)
    Sessions.reset!
  end

  def teardown
    @hub.stop
    @saved.each { |name, value| Studio.public_send(:"#{name}=", value) }
    Sessions.logger = nil
    Sessions.reset!
  end

  # ── The defaults ─────────────────────────────────────────────

  def test_the_defaults_are_two_seconds_three_failures_and_ten_seconds_open
    assert_equal 2, @saved[:tool_session_verify_deadline_seconds]
    assert_equal 3, @saved[:tool_session_breaker_failures]
    assert_equal 30, @saved[:tool_session_breaker_window_seconds]
    assert_equal 10, @saved[:tool_session_breaker_open_seconds]
    assert_equal 0, @saved[:tool_session_memory_seconds], "the memory stays off by default"
  end

  # ── The total deadline, on the wall clock ────────────────────

  def test_a_silent_hub_is_unreachable_within_the_deadline
    @hub.silent!

    seconds, result = timed { verify }

    assert_equal "hub_unreachable", result.code
    assert_operator seconds, :>=, DEADLINE - 0.05, "it waited for the hub"
    assert_operator seconds, :<, DEADLINE + SLACK
    assert_equal 1, @hub.calls, "no retry"
  end

  # Every read succeeds, so no per-read timeout ever fires: the body would take
  # 4000 x 0.15 s to arrive. Only the total deadline ends it.
  def test_a_hub_that_drips_its_body_cannot_extend_the_deadline
    @hub.drip!(every: 0.15)

    seconds, result = timed { verify }

    assert_equal "hub_unreachable", result.code
    assert_operator seconds, :<, DEADLINE + SLACK
    assert_includes @log.string, "code=hub_unreachable reason=deadline"
  end

  def test_a_hub_that_drips_its_headers_cannot_extend_the_deadline
    @hub.drip!(every: 0.15, part: :headers)

    seconds, result = timed { verify }

    assert_equal "hub_unreachable", result.code
    assert_operator seconds, :<, DEADLINE + SLACK
    assert_includes @log.string, "code=hub_unreachable reason=deadline"
  end

  def test_the_default_deadline_bounds_a_dripping_hub_at_two_seconds
    Studio.tool_session_verify_deadline_seconds = @saved[:tool_session_verify_deadline_seconds]
    @hub.drip!(every: 1.5)

    seconds, result = timed { verify }

    assert_equal "hub_unreachable", result.code
    assert_operator seconds, :>=, 1.9
    assert_operator seconds, :<, 2 + SLACK, "a hub dripping a byte every 1.5 s held the caller past the 2 s deadline"
  end

  def test_a_hub_that_resets_the_connection_is_unreachable_at_once
    @hub.reset!

    seconds, result = timed { verify }

    assert_equal "hub_unreachable", result.code
    assert_operator seconds, :<, 0.3
  end

  def test_an_error_status_or_a_body_that_is_not_json_is_unreachable_at_once
    [[500, "boom"], [429, "slow down"], [502, "<html>bad gateway</html>"], [200, "<html>not json</html>"],
     [200, "{\"active\": tru"], [200, ""]].each do |status, body|
      Sessions.reset!
      @hub.answer(status, body)

      seconds, result = timed { verify }

      assert_equal "hub_unreachable", result.code, "#{status} #{body}"
      assert_operator seconds, :<, 0.3, "#{status} #{body}"
    end
  end

  def test_an_answer_larger_than_a_verify_answer_is_cut_off
    @hub.answer(200, JSON.generate(active_answer.merge("label" => "x" * (Sessions::MAX_BODY_BYTES + 1))))

    assert_equal "hub_unreachable", verify.code
    assert_includes @log.string, "reason=oversized answer"
  end

  def test_a_healthy_hub_answers_well_inside_the_deadline
    @hub.answer(200, active_answer)

    seconds, result = timed { verify }

    assert result.active?
    assert_operator seconds, :<, 0.3
  end

  # ── The breaker opens ────────────────────────────────────────

  def test_three_failed_calls_in_a_row_open_the_breaker_and_the_hub_is_not_called
    @hub.answer(500, "down")

    3.times { assert_equal "hub_unreachable", verify.code }
    assert_equal 3, @hub.calls
    assert Sessions.breaker_open?

    seconds, results = timed { Array.new(25) { verify } }

    assert_equal ["hub_unreachable"], results.map(&:code).uniq
    assert_equal 3, @hub.calls, "an open breaker never calls the hub"
    assert_operator seconds, :<, DEADLINE, "25 refusals cost less than one deadline"
    assert_equal 1, @log.string.scan("breaker=open").size
    assert_includes @log.string, "[studio-tool-session] breaker=open reason=3 failed calls in a row open_for=10s"
  end

  def test_a_silent_hub_costs_three_deadlines_and_then_nothing
    @hub.silent!

    seconds, = timed { 3.times { verify } }
    assert_operator seconds, :<, 3 * (DEADLINE + SLACK)
    assert Sessions.breaker_open?

    seconds, result = timed { verify }
    assert_equal "hub_unreachable", result.code
    assert_operator seconds, :<, DEADLINE / 2, "the fourth caller is refused at once, not after another deadline"
    assert_equal 3, @hub.calls
  end

  def test_two_failures_do_not_open_it_and_a_contract_answer_starts_the_count_again
    @hub.answer(500, "down")
    2.times { verify }
    refute Sessions.breaker_open?

    @hub.answer(200, "active" => false, "code" => "expired", "message" => "Expired.")
    assert_equal "expired", verify.code

    @hub.answer(500, "down")
    2.times { verify }
    refute Sessions.breaker_open?, "the failures were not consecutive"
    assert_equal 5, @hub.calls
  end

  def test_a_refusal_is_a_contract_answer_and_never_opens_the_breaker
    Sessions::HUB_CODES.each do |code|
      @hub.answer(200, "active" => false, "code" => code, "message" => "The hub says #{code}.")
      5.times { assert_equal code, verify.code }
    end

    refute Sessions.breaker_open?
    assert_equal 25, @hub.calls
    refute_includes @log.string, "breaker="
  end

  def test_failures_outside_the_window_do_not_add_up
    Studio.tool_session_breaker_window_seconds = 0.2
    @hub.answer(500, "down")

    2.times { verify }
    sleep 0.3
    2.times { verify }

    refute Sessions.breaker_open?
    assert_equal 4, @hub.calls

    verify
    assert Sessions.breaker_open?, "three inside one window open it"
  end

  def test_a_breaker_set_to_zero_failures_is_off
    Studio.tool_session_breaker_failures = 0
    @hub.answer(500, "down")

    6.times { assert_equal "hub_unreachable", verify.code }

    assert_equal 6, @hub.calls
    refute Sessions.breaker_open?
  end

  def test_a_breaker_setting_that_is_not_a_number_is_the_default
    Studio.tool_session_breaker_failures = "many"
    Studio.tool_session_breaker_open_seconds = nil
    Studio.tool_session_breaker_window_seconds = -4
    @hub.answer(500, "down")

    4.times { verify }

    assert_equal 3, @hub.calls
    assert_equal 10, Sessions.retry_after_seconds
  end

  # ── Half-open, then closed or open again ─────────────────────

  def test_after_the_open_period_one_probe_goes_through_and_a_good_answer_closes_it
    Studio.tool_session_breaker_open_seconds = 0.3
    open_the_breaker
    @hub.answer(200, active_answer)

    assert_equal "hub_unreachable", verify.code, "still open: the hub is not asked"
    assert_equal 3, @hub.calls

    sleep 0.35
    assert verify.active?, "the probe reached the hub, and the hub is back"
    assert_equal 4, @hub.calls
    refute Sessions.breaker_open?

    3.times { assert verify.active? }
    assert_equal 7, @hub.calls, "closed: every call asks the hub again"
    assert_includes @log.string, "[studio-tool-session] breaker=closed reason=the hub answered refused=1"
  end

  def test_a_probe_that_fails_opens_it_again_for_another_period
    Studio.tool_session_breaker_open_seconds = 0.3
    open_the_breaker

    sleep 0.35
    assert_equal "hub_unreachable", verify.code
    assert_equal 4, @hub.calls, "one probe"
    assert Sessions.breaker_open?
    assert_includes @log.string, "breaker=open reason=the probe failed"

    3.times { verify }
    assert_equal 4, @hub.calls, "open again: no call until the next period ends"

    sleep 0.35
    @hub.answer(200, active_answer)
    assert verify.active?
    refute Sessions.breaker_open?
  end

  def test_while_the_probe_is_out_every_other_caller_is_refused_at_once
    Studio.tool_session_breaker_open_seconds = 0.2
    open_the_breaker
    @hub.silent!
    sleep 0.25

    probe = Thread.new { verify }
    sleep 0.1
    seconds, results = timed { Array.new(10) { verify } }
    probe.join

    assert_equal ["hub_unreachable"], results.map(&:code).uniq
    assert_operator seconds, :<, DEADLINE / 2
    assert_equal 4, @hub.calls, "only the probe reached the hub"
  end

  def test_a_probe_that_never_reports_back_is_replaced
    Studio.tool_session_breaker_open_seconds = 0.1
    Studio.tool_session_verify_deadline_seconds = 0.2
    open_the_breaker
    @hub.silent!
    sleep 0.15

    lost = Thread.new { verify }
    sleep 0.05
    lost.kill
    lost.join
    # A killed thread still runs its ensure, so the probe reported. Put the
    # breaker in the state a probe that vanished without a word leaves it in.
    Sessions.send(:breaker).merge!(opened_at: Sessions.send(:monotonic) - 5, probe_at: Sessions.send(:monotonic) - 5)

    @hub.answer(200, active_answer)
    assert verify.active?, "a new probe went out"
    refute Sessions.breaker_open?
  end

  def test_reset_closes_the_breaker
    open_the_breaker
    @hub.answer(200, active_answer)

    Sessions.reset!

    assert verify.active?
    refute Sessions.breaker_open?
  end

  def test_a_remembered_answer_is_served_while_the_breaker_is_open
    Studio.tool_session_memory_seconds = 60
    @hub.answer(200, active_answer)
    assert verify.active?

    @hub.answer(500, "down")
    3.times { Sessions.verify("#{TOKEN}-other", scope: SCOPE) }
    assert Sessions.breaker_open?

    assert verify.active?, "the opt-in memory answers without the hub"
    assert_equal 4, @hub.calls
  end

  # ── Thread safety ────────────────────────────────────────────

  def test_twenty_concurrent_calls_against_a_failing_hub_open_it_once_and_none_raises
    @hub.answer(500, "down")

    results = concurrently(20) { verify }

    assert_equal 20, results.size
    assert_equal ["hub_unreachable"], results.map(&:code).uniq
    assert Sessions.breaker_open?
    assert_operator @hub.calls, :>=, 3
    assert_operator @hub.calls, :<=, 20
    assert_equal 1, @log.string.scan("breaker=open").size, "opened once, logged once"

    before = @hub.calls
    concurrently(20) { verify }
    assert_equal before, @hub.calls, "open: 20 more callers, no hub call"
  end

  def test_twenty_concurrent_calls_against_a_silent_hub_all_return_within_the_deadline
    @hub.silent!

    seconds, results = timed { concurrently(20) { verify } }

    assert_equal ["hub_unreachable"], results.map(&:code).uniq
    assert_operator seconds, :<, DEADLINE + SLACK, "20 callers wait one deadline together, not one each"
    assert Sessions.breaker_open?
  end

  def test_twenty_concurrent_calls_against_a_healthy_hub_are_all_active
    @hub.answer(200, active_answer)

    results = concurrently(20) { verify }

    assert_equal [true], results.map(&:active?).uniq
    assert_equal 20, @hub.calls, "no memory, no breaker: the hub is asked 20 times"
    refute_includes @log.string, "breaker="
  end

  def test_twenty_callers_at_the_end_of_the_open_period_send_exactly_one_probe
    Studio.tool_session_breaker_open_seconds = 0.2
    open_the_breaker
    @hub.silent!
    sleep 0.25

    results = concurrently(20) { verify }

    assert_equal ["hub_unreachable"], results.map(&:code).uniq
    assert_equal 4, @hub.calls, "three to open it, one probe"
  end

  # ── The log never names the token ────────────────────────────

  def test_no_breaker_or_deadline_line_carries_the_token
    Studio.tool_session_breaker_open_seconds = 0.2
    @hub.silent!
    3.times { verify }
    sleep 0.25
    @hub.answer(200, active_answer)
    verify

    log = @log.string
    assert_includes log, "breaker=open"
    assert_includes log, "breaker=closed"
    refute_includes log, TOKEN
    refute_includes log, TOKEN[-8..]
  end

  private

  def verify = Sessions.verify(TOKEN, scope: SCOPE, endpoint: "POST /_studio/prospects")

  def open_the_breaker
    @hub.answer(500, "down")
    3.times { verify }
    assert Sessions.breaker_open?
  end

  def active_answer
    { "active" => true, "session" => "hank-email-to-prospect-7c1d", "soul" => "hank", "tool" => "email-to-prospect",
      "scope" => SCOPE, "app" => "commercial-welding", "caller" => "hank@laptop",
      "expires_at" => (Time.now.utc + 3600).iso8601, "label" => "hank · email-to-prospect · cw:prospect_intake · 1h" }
  end

  def timed
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    value = yield
    [Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, value]
  end

  # `count` threads released together; every one's value, or the error it raised.
  def concurrently(count, &block)
    gate = Queue.new
    threads = Array.new(count) do
      Thread.new do
        gate.pop
        block.call
      end
    end
    count.times { gate << true }
    threads.map(&:value)
  end
end
