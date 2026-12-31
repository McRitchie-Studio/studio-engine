# frozen_string_literal: true

require "test_helper"
require "logger"
require "stringio"
require_relative "../../../lib/studio/tool_session"
require_relative "../../support/agent_chat_stub_hub"

# [unit] Studio::ToolSession.verify, the one shared verifier for tooling
# sessions, against a stub hub on a real local socket: what it sends, each
# answer the contract names, no memory by default (the hub is asked on every
# call), the opt-in memory of a positive answer and never of a negative one,
# failing closed on every other answer, a bearer the hub could not have minted
# refused with no hub call, an active answer held to its app and its expiry, and
# the token staying out of the log. The deadline and the breaker have their own
# file, tool_session_breaker_test.rb.
class StudioToolSessionTest < Minitest::Test
  Sessions = Studio::ToolSession
  TOKEN = "tsn_live_4f9c2a7be1d04c55a9a1"
  SCOPE = "cw:prospect_intake"
  ENDPOINT = "POST /_studio/prospects"
  NOW = Time.utc(2026, 12, 30, 18, 0, 0)

  def setup
    @hub = AgentChatStubHub.start
    @saved = { url: Studio.tool_session_hub_url, slug: Studio.tool_session_app_slug,
               memory: Studio.tool_session_memory_seconds, env: ENV.fetch("STUDIO_APP_SLUG", nil),
               deadline: Studio.tool_session_verify_deadline_seconds }
    Studio.tool_session_hub_url = @hub.url
    Studio.tool_session_app_slug = "commercial-welding"
    ENV.delete("STUDIO_APP_SLUG")
    @log = StringIO.new
    Sessions.logger = Logger.new(@log)
    Sessions.reset!
  end

  def teardown
    @hub.stop
    Studio.tool_session_hub_url = @saved[:url]
    Studio.tool_session_app_slug = @saved[:slug]
    Studio.tool_session_memory_seconds = @saved[:memory]
    Studio.tool_session_verify_deadline_seconds = @saved[:deadline]
    @saved[:env] ? ENV["STUDIO_APP_SLUG"] = @saved[:env] : ENV.delete("STUDIO_APP_SLUG")
    Sessions.logger = nil
    Sessions.reset!
  end

  # ── The call ─────────────────────────────────────────────────

  def test_it_posts_the_contract_body_with_no_other_credential
    @hub.respond { [200, active_answer] }

    verify

    request = @hub.requests.last
    assert_equal "POST", request.method
    assert_equal "/api/v1/tool_sessions/verify", request.path
    assert_equal "application/json", request.headers["content-type"]
    assert_nil request.headers["authorization"], "the token is the credential, in the body"
    assert_equal({ "token" => TOKEN, "scope" => SCOPE, "app" => "commercial-welding", "endpoint" => ENDPOINT }, request.json)
  end

  def test_the_app_slug_falls_through_to_the_environment
    Studio.tool_session_app_slug = nil
    ENV["STUDIO_APP_SLUG"] = "turf-monster"
    @hub.respond { [200, active_answer] }

    verify

    assert_equal "turf-monster", @hub.requests.last.json["app"]
  end

  # ── The two answers ──────────────────────────────────────────

  def test_an_active_answer_is_an_active_result_with_the_session_named
    @hub.respond { [200, active_answer] }

    result = verify

    assert result.active?
    assert_nil result.code
    assert_equal "hank-email-to-prospect-7c1d", result.session
    assert_equal "hank", result.soul
    assert_equal "email-to-prospect", result.tool
    assert_equal SCOPE, result.scope
    assert_equal "hank@laptop", result.caller
    assert_equal NOW + 3600, result.expires_at
    assert_equal "hank · email-to-prospect · cw:prospect_intake · 1h", result.label
    refute_includes result.to_h.values.map(&:to_s), TOKEN
    refute_includes result.inspect, TOKEN, "an ErrorLog row stores inspect"
    assert result.frozen?
  end

  def test_each_refusal_the_hub_names_is_an_inactive_result_with_that_code
    Sessions::HUB_CODES.each do |code|
      @hub.respond { [200, { "active" => false, "code" => code, "message" => "The hub says #{code}." }] }

      result = verify

      refute result.active?, code
      assert_equal code, result.code
      assert_equal "The hub says #{code}.", result.message
      assert_nil result.session
    end
  end

  def test_a_refusal_with_no_sentence_gets_the_engines_own
    @hub.respond { [200, { "active" => false, "code" => "expired" }] }

    assert_equal "The tool session has expired.", verify.message
  end

  def test_no_token_is_missing_and_the_hub_is_never_asked
    [nil, "", "   "].each do |blank|
      result = Sessions.verify(blank, scope: SCOPE, endpoint: ENDPOINT)

      refute result.active?
      assert_equal "missing", result.code
    end
    assert_empty @hub.requests
  end

  def test_a_token_too_long_to_be_one_is_unknown_and_never_sent
    result = Sessions.verify("x" * (Sessions::MAX_TOKEN_BYTES + 1), scope: SCOPE)

    assert_equal "unknown", result.code
    assert_empty @hub.requests
  end

  def test_a_bearer_the_hub_could_not_have_minted_is_unknown_and_never_sent
    assert_equal 512, Sessions::MAX_TOKEN_BYTES
    @hub.respond { [200, active_answer] }
    bad = ["x" * 513, "tsn live", "tsn\tlive", "tsn\u00e9live", "tsn\u0000live", "tsn\x7Flive", "tsn\nlive",
           "\xFF\xFE".b, "tsn\xC3".dup.force_encoding("UTF-8"), "t\u{1F600}"]

    bad.each do |token|
      result = Sessions.verify(token, scope: SCOPE, endpoint: ENDPOINT, now: NOW)

      refute result.active?, token.inspect
      assert_equal "unknown", result.code, token.inspect
    end
    assert_empty @hub.requests, "the hub is never asked about a malformed bearer"
    refute Sessions.breaker_open?, "a malformed bearer is the caller's fault, never the hub's"
    assert_includes @log.string, "code=unknown reason=malformed token"
  end

  def test_a_bearer_at_the_size_limit_is_sent
    @hub.respond { [200, active_answer] }
    token = "x" * 512

    assert Sessions.verify(token, scope: SCOPE, endpoint: ENDPOINT, now: NOW).active?
    assert_equal token, @hub.requests.last.json["token"]
  end

  def test_the_endpoint_is_sent_cut_short_and_as_valid_text
    @hub.respond { [200, active_answer] }

    Sessions.verify(TOKEN, scope: SCOPE, endpoint: "POST /#{'a' * 500}\xFF", now: NOW)

    sent = @hub.requests.last.json["endpoint"]
    assert_equal 200, sent.bytesize
    assert sent.start_with?("POST /aaa")
  end

  # ── An active answer is held to its app and its expiry ───────

  def test_an_active_answer_past_its_expiry_is_expired
    [(NOW - 1).iso8601, NOW.iso8601, "2020-01-01T00:00:00Z"].each do |expiry|
      @hub.respond { [200, active_answer("expires_at" => expiry)] }

      result = verify

      refute result.active?, expiry
      assert_equal "expired", result.code, expiry
      assert_nil result.session
    end
    refute Sessions.breaker_open?, "the hub answered: three expired answers do not open the breaker"
  end

  def test_an_active_answer_with_no_readable_expiry_is_not_active
    [nil, "", "soon", 1_800_000_000, ["2030-01-01T00:00:00Z"]].each do |expiry|
      @hub.respond { [200, active_answer("expires_at" => expiry)] }
      assert_unreachable(expiry.inspect)
    end
    @hub.respond { [200, active_answer.except("expires_at")] }
    assert_unreachable("no expires_at key")
    assert_includes @log.string, "reason=active answer names no expiry"
  end

  def test_an_active_answer_must_name_this_app
    [nil, "", "turf-monster", "Commercial-Welding", " commercial-welding", ["commercial-welding"], true].each do |app|
      @hub.respond { [200, active_answer("app" => app)] }
      assert_unreachable(app.inspect)
    end
    @hub.respond { [200, active_answer.except("app")] }
    assert_unreachable("no app key")
    assert_includes @log.string, "reason=active answer is for another app"
  end

  # ── The memory ───────────────────────────────────────────────

  def test_by_default_nothing_is_remembered_and_the_hub_is_asked_on_every_call
    assert_equal 0, Studio.tool_session_memory_seconds
    @hub.respond { [200, active_answer] }

    3.times { |n| assert verify(now: NOW + n).active? }

    assert_equal 3, @hub.requests.size, "the hub logs every call"
    assert_empty Sessions.send(:memory)
  end

  def test_by_default_a_revoked_session_is_refused_on_the_very_next_call
    @hub.respond { [200, active_answer] }
    assert verify(now: NOW).active?

    @hub.respond { [200, { "active" => false, "code" => "revoked", "message" => "Revoked." }] }
    assert_equal "revoked", verify(now: NOW).code
  end

  def test_a_memory_setting_that_is_not_a_positive_number_is_no_memory
    [nil, 0, -5, "60", Float::NAN, Float::INFINITY, true].each do |setting|
      Studio.tool_session_memory_seconds = setting
      before = @hub.requests.size
      @hub.respond { [200, active_answer] }

      2.times { verify(now: NOW) }

      assert_equal before + 2, @hub.requests.size, setting.inspect
    end
  end

  def test_an_app_that_opts_in_remembers_a_positive_answer_for_that_long
    Studio.tool_session_memory_seconds = 60
    @hub.respond { [200, active_answer] }

    first = verify(now: NOW)
    again = verify(now: NOW + 59)

    assert again.active?
    assert_equal first.session, again.session
    assert_equal 1, @hub.requests.size, "the second call was answered from memory"

    verify(now: NOW + 60)
    assert_equal 2, @hub.requests.size, "at sixty seconds the hub is asked again"
  end

  def test_the_memory_never_outlives_the_sessions_own_expiry
    Studio.tool_session_memory_seconds = 60
    @hub.respond { [200, active_answer("expires_at" => (NOW + 10).iso8601)] }

    verify(now: NOW)
    verify(now: NOW + 9)
    assert_equal 1, @hub.requests.size

    @hub.respond { [200, { "active" => false, "code" => "expired", "message" => "Expired." }] }
    result = verify(now: NOW + 10)

    assert_equal 2, @hub.requests.size, "at expires_at the hub is asked again"
    assert_equal "expired", result.code
  end

  def test_an_answer_that_is_not_active_for_its_expiry_is_not_remembered
    Studio.tool_session_memory_seconds = 60
    [nil, "soon", 1_800_000_000, (NOW - 1).iso8601].each do |expiry|
      Sessions.reset!
      before = @hub.requests.size
      @hub.respond { [200, active_answer("expires_at" => expiry)] }

      refute verify(now: NOW).active?
      verify(now: NOW + 1)

      assert_equal before + 2, @hub.requests.size, expiry.inspect
      assert_empty Sessions.send(:memory)
    end
  end

  def test_the_memory_is_per_scope
    Studio.tool_session_memory_seconds = 60
    @hub.respond { |request| [200, active_answer("scope" => request.json["scope"])] }

    verify(now: NOW)
    Sessions.verify(TOKEN, scope: "cw:other", endpoint: ENDPOINT, now: NOW)

    assert_equal [SCOPE, "cw:other"], @hub.requests.map { |request| request.json["scope"] }
  end

  def test_the_memory_is_keyed_by_a_digest_and_never_holds_the_token
    Studio.tool_session_memory_seconds = 60
    @hub.respond { [200, active_answer] }
    verify(now: NOW)

    memory = Sessions.send(:memory)
    assert_equal 1, memory.size
    assert_match(/\A\h{64}\z/, memory.keys.first)
    refute_includes Marshal.dump(memory), TOKEN
  end

  def test_the_memory_is_bounded
    Studio.tool_session_memory_seconds = 60
    @hub.respond { [200, active_answer] }
    with_const(:MEMORY_MAX_KEYS, 3) do
      5.times { |n| Sessions.verify("#{TOKEN}-#{n}", scope: SCOPE, now: NOW) }
    end

    assert_equal 3, Sessions.send(:memory).size
  end

  def test_a_negative_answer_is_never_remembered
    Studio.tool_session_memory_seconds = 60
    @hub.respond { [200, { "active" => false, "code" => "unknown", "message" => "Not minted here." }] }
    assert_equal "unknown", verify(now: NOW).code

    @hub.respond { [200, active_answer] }
    assert verify(now: NOW + 1).active?, "a freshly minted token works at once"
    assert_equal 2, @hub.requests.size
  end

  def test_an_unreachable_hub_is_never_remembered
    Studio.tool_session_memory_seconds = 60
    @hub.respond { [500, "down"] }
    assert_equal "hub_unreachable", verify(now: NOW).code

    @hub.respond { [200, active_answer] }
    assert verify(now: NOW + 1).active?
  end

  # ── Fail closed ──────────────────────────────────────────────

  def test_a_hub_slower_than_the_deadline_is_unreachable_and_asked_once
    @hub.respond { sleep 1.2; [200, active_answer] }
    Studio.tool_session_verify_deadline_seconds = 0.3
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = verify
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 0.8
    refute result.active?
    assert_equal "hub_unreachable", result.code
    sleep 1.1
    assert_equal 1, @hub.requests.size, "no silent retry"
  end

  def test_a_hub_that_is_not_there_is_unreachable
    @hub.stop
    assert_unreachable
  end

  def test_a_body_that_is_not_json_is_unreachable
    @hub.respond { [200, "<html>Application error</html>"] }
    assert_unreachable
  end

  def test_any_status_but_200_is_unreachable_even_with_an_active_body
    [201, 204, 302, 401, 404, 500, 503].each do |status|
      @hub.respond { [status, active_answer] }
      assert_unreachable(status.to_s)
    end
  end

  def test_an_answer_the_contract_does_not_name_is_unreachable
    [
      [], "active", nil, {},
      { "active" => "true", "session" => "s" },
      { "active" => 1, "session" => "s" },
      { "active" => true },
      { "active" => true, "session" => "" },
      { "active" => true, "session" => "s", "scope" => "cw:other" },
      { "active" => true, "session" => "s" },
      { "active" => true, "session" => "s", "scope" => ["cw:other"] },
      { "active" => true, "session" => "s", "scope" => " #{SCOPE} " },
      { "active" => false },
      { "active" => false, "code" => "rate_limited" },
      { "active" => false, "code" => "hub_unreachable" }
    ].each do |answer|
      @hub.respond { [200, JSON.generate(answer)] }
      assert_unreachable(answer.inspect)
    end
  end

  def test_a_hub_url_that_is_not_https_is_refused_unless_it_is_this_machine
    ["http://hub.example.com", "ftp://mcritchie.studio", "not a url", ""].each do |url|
      Studio.tool_session_hub_url = url
      assert_unreachable(url)
    end
    assert_empty @hub.requests
  end

  def test_a_live_hub_is_never_called_while_the_test_guard_is_armed
    Studio.tool_session_hub_url = "https://mcritchie.studio"
    ENV["STUDIO_TOOL_SESSION_NO_LIVE_CALLS"] = "1"

    replacing(Net::HTTP, :new, ->(*) { raise "opened a connection to the live hub" }) do
      assert_unreachable
      refute_includes @log.string, "RuntimeError"
      assert_includes @log.string, "live call refused"
    end
  ensure
    ENV.delete("STUDIO_TOOL_SESSION_NO_LIVE_CALLS")
  end

  def test_verify_never_raises
    replacing(Sessions, :ask_hub, ->(**) { raise "boom" }) { assert_unreachable }
  end

  def test_every_connection_is_bounded
    http = Sessions.send(:http_for, URI("https://mcritchie.studio/api/v1/tool_sessions/verify"))

    assert http.use_ssl?
    assert_equal OpenSSL::SSL::VERIFY_PEER, http.verify_mode
    assert_equal 2, Studio.tool_session_verify_deadline_seconds, "the default deadline"
    assert_equal 2, http.open_timeout
    assert_equal 2, http.read_timeout
    assert_equal 2, http.write_timeout
    assert_equal 2, http.ssl_timeout
    assert_equal 0, http.max_retries
  end

  def test_a_deadline_setting_that_is_not_a_positive_number_is_the_default
    [nil, 0, -1, "5", Float::NAN, Float::INFINITY, true].each do |setting|
      Studio.tool_session_verify_deadline_seconds = setting
      assert_equal 2, Sessions.deadline_seconds, setting.inspect
    end
    Studio.tool_session_verify_deadline_seconds = 0.5
    assert_equal 0.5, Sessions.deadline_seconds
  end

  # ── The log ──────────────────────────────────────────────────

  def test_the_log_names_the_session_and_the_code_and_never_the_token
    @hub.respond { [200, active_answer] }
    verify
    @hub.respond { [200, { "active" => false, "code" => "revoked", "message" => "Revoked.", "session" => "hank-old-1" }] }
    Sessions.reset!
    verify
    @hub.respond { [200, "<html>#{TOKEN}</html>"] }
    verify
    @hub.stop
    verify

    log = @log.string
    assert_includes log, "[studio-tool-session] session=hank-email-to-prospect-7c1d code=active"
    assert_includes log, "session=hank-old-1 code=revoked"
    assert_includes log, "session=- code=hub_unreachable"
    refute_includes log, TOKEN
    refute_includes log, TOKEN[-8..]
  end

  private

  def verify(now: NOW)
    Sessions.verify(TOKEN, scope: SCOPE, endpoint: ENDPOINT, now: now)
  end

  def active_answer(overrides = {})
    { "active" => true, "session" => "hank-email-to-prospect-7c1d", "soul" => "hank", "tool" => "email-to-prospect",
      "scope" => SCOPE, "app" => "commercial-welding", "caller" => "hank@laptop",
      "expires_at" => (NOW + 3600).iso8601,
      "label" => "hank · email-to-prospect · cw:prospect_intake · 1h" }.merge(overrides)
  end

  # Each one starts with the breaker closed: this file is about one call's answer.
  def assert_unreachable(note = nil)
    Sessions.reset!
    result = verify
    refute result.active?, note
    assert_equal "hub_unreachable", result.code, note
  end

  # Swap a singleton method for the block, then put the original back.
  def replacing(target, name, body)
    original = target.method(name)
    hidden = target.singleton_class.private_method_defined?(name)
    target.define_singleton_method(name, &body)
    yield
  ensure
    target.define_singleton_method(name, original)
    target.singleton_class.send(:private, name) if hidden
  end

  def with_const(name, value)
    original = Sessions.const_get(name)
    Sessions.send(:remove_const, name)
    Sessions.const_set(name, value)
    yield
  ensure
    Sessions.send(:remove_const, name)
    Sessions.const_set(name, original)
  end
end
