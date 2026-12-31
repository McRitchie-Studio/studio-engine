# frozen_string_literal: true

require "bundler/setup"

ENV["RAILS_ENV"] ||= "test"
require_relative "../dummy/config/environment"

require "minitest/autorun"
require "json"
require "active_support/test_case"
require "action_dispatch"
require "action_dispatch/testing/integration"
require_relative "../support/agent_chat_stub_hub"
require_relative "../support/tool_session_fake_hub"

ActionDispatch::IntegrationTest.app = Rails.application
Mime::Type.register "text/vnd.turbo-stream.html", :turbo_stream unless Mime[:turbo_stream]

# The guarded endpoint as an app writes it, once on each base class: the concern
# must work in an API controller and in a full one.
class ToolSessionLabApiController < ActionController::API
  include Studio::RequiresToolSession
  requires_tool_session scope: "cw:prospect_intake", only: [:create]

  def create
    render json: { soul: current_tool_session.soul, session: current_tool_session.session, label: current_tool_session.label }
  end

  def open
    render json: { session: current_tool_session&.session }
  end
end

class ToolSessionLabBaseController < ActionController::Base
  include Studio::RequiresToolSession
  skip_forgery_protection
  requires_tool_session scope: "cw:prospect_intake"

  def create
    render json: { soul: current_tool_session.soul, session: current_tool_session.session, label: current_tool_session.label }
  end
end

# A host's own controller, as docs/TOOL_SESSIONS.md tells a full-stack app to
# write it: Studio::ErrorHandling demands a sign-in and Rails checks the
# authenticity token, so the guarded action skips both. The token is the
# credential; a session cookie plays no part.
class ToolSessionLabHostController < ActionController::Base
  include Studio::ErrorHandling
  include Studio::RequiresToolSession
  self.allow_forgery_protection = true
  protect_from_forgery with: :exception

  skip_before_action :require_authentication, only: [:create]
  skip_forgery_protection only: [:create]
  requires_tool_session scope: "cw:prospect_intake", only: [:create]

  def create
    render json: { soul: current_tool_session.soul, session: current_tool_session.session, label: current_tool_session.label }
  end

  # Guarded, but WITHOUT the two skips: what a host that forgets them answers.
  def unskipped
    head :ok
  end
  requires_tool_session scope: "cw:prospect_intake", only: [:unskipped]

  private

  # Nobody is signed in: a tool presents a token, never a session cookie.
  def current_user = nil
end

# The same host, written with the one-line macro: no skip is spelled out, and
# only `create` is a door. `index` keeps the host's own sign-in guard.
class ToolSessionLabDoorController < ActionController::Base
  include Studio::ErrorHandling
  include Studio::RequiresToolSession
  self.allow_forgery_protection = true
  protect_from_forgery with: :exception

  tool_session_door scope: "cw:prospect_intake", only: [:create]

  def create
    render json: { soul: current_tool_session.soul, stamp: tool_session_stamp }
  end

  def index
    render json: { stamp: tool_session_stamp }
  end

  # Not a door and not signed in: the forgery check still stands here.
  def update
    head :ok
  end
  skip_before_action :require_authentication, only: [:update]

  private

  def current_user = nil
end

# The macro in an API controller, where there is no sign-in guard and no forgery
# check to skip: the same line, as Commercial Welding writes it (no `only:`).
class ToolSessionLabApiDoorController < ActionController::API
  include Studio::RequiresToolSession
  tool_session_door scope: "cw:prospect_intake"

  def create
    render json: { soul: current_tool_session.soul, stamp: tool_session_stamp }
  end
end

Rails.application.routes.append do
  post "tool_session_lab/door", to: "tool_session_lab_door#create"
  get "tool_session_lab/door", to: "tool_session_lab_door#index"
  patch "tool_session_lab/door", to: "tool_session_lab_door#update"
  post "tool_session_lab/api_door", to: "tool_session_lab_api_door#create"
  post "tool_session_lab/host", to: "tool_session_lab_host#create"
  post "tool_session_lab/host/unskipped", to: "tool_session_lab_host#unskipped"
  post "tool_session_lab/api", to: "tool_session_lab_api#create"
  get "tool_session_lab/api/open", to: "tool_session_lab_api#open"
  post "tool_session_lab/base", to: "tool_session_lab_base#create"
end
Rails.application.reload_routes!

# [integration] Studio::RequiresToolSession end to end through the dummy host,
# against a stub hub on a real socket: a bearer token the hub calls active
# reaches the action as current_tool_session, and every refusal is the
# just-in-time answer (status, WWW-Authenticate, {error, code, fix}) with the
# action never run.
class RequiresToolSessionTest < ActionDispatch::IntegrationTest
  TOKEN = "tsn_live_4f9c2a7be1d04c55a9a1"
  SCOPE = "cw:prospect_intake"
  PATHS = { "ActionController::API" => "/tool_session_lab/api", "ActionController::Base" => "/tool_session_lab/base",
            "a host with Studio::ErrorHandling" => "/tool_session_lab/host" }.freeze
  MINT = "mint a new session and retry once"
  NOT_REGISTERED = "this tool is not registered for cw:prospect_intake; do not retry"
  LATER = "retry later; the hub did not answer"

  setup do
    @hub = AgentChatStubHub.start
    @saved = { url: Studio.tool_session_hub_url, slug: Studio.tool_session_app_slug,
               deadline: Studio.tool_session_verify_deadline_seconds, open: Studio.tool_session_breaker_open_seconds }
    Studio.tool_session_hub_url = @hub.url
    Studio.tool_session_app_slug = "commercial-welding"
    Studio::ToolSession.reset!
  end

  teardown do
    @hub.stop
    Studio.tool_session_hub_url = @saved[:url]
    Studio.tool_session_app_slug = @saved[:slug]
    Studio.tool_session_verify_deadline_seconds = @saved[:deadline]
    Studio.tool_session_breaker_open_seconds = @saved[:open]
    Studio::ToolSession.reset!
  end

  test "an active session reaches the action as current_tool_session" do
    @hub.respond { [200, active_answer] }

    PATHS.each do |base, path|
      Studio::ToolSession.reset!
      post path, headers: bearer(TOKEN)

      assert_response :ok, base
      assert_equal({ "soul" => "hank", "session" => "hank-email-to-prospect-7c1d",
                     "label" => "hank · email-to-prospect · cw:prospect_intake · 1h" }, response.parsed_body, base)
      assert_nil response.headers["WWW-Authenticate"], base
      assert_equal({ "token" => TOKEN, "scope" => SCOPE, "app" => "commercial-welding", "endpoint" => "POST #{path}" },
                   @hub.requests.last.json, base)
    end
  end

  test "the endpoint the hub records carries no query string" do
    @hub.respond { [200, active_answer] }

    post "/tool_session_lab/api?email=sam%40example.com", headers: bearer(TOKEN)

    assert_equal "POST /tool_session_lab/api", @hub.requests.last.json["endpoint"]
  end

  test "no bearer token is 401 missing and the hub is never asked" do
    PATHS.each do |base, path|
      [{}, { "Authorization" => "" }, { "Authorization" => "Basic dXNlcjpwYXNz" }, { "Authorization" => "Bearer" },
       { "Authorization" => "Bearer one two" }].each do |headers|
        post path, headers: headers

        assert_refused 401, "missing", MINT, "#{base} #{headers.inspect}"
        assert_equal "No tool session token was presented.", response.parsed_body["error"]
      end
    end
    assert_empty @hub.requests
  end

  test "a token in the query string or the body is not a credential" do
    post "/tool_session_lab/api?token=#{TOKEN}&access_token=#{TOKEN}", params: { token: TOKEN }

    assert_refused 401, "missing", MINT
    assert_empty @hub.requests
  end

  test "expired, revoked and unknown are 401: mint a new session and retry once" do
    each_refusal(%w[expired revoked unknown]) do |code, note|
      assert_refused 401, code, MINT, note
      assert_equal "The hub says #{code}.", response.parsed_body["error"], note
    end
  end

  test "wrong_scope and wrong_app are 403: not registered, do not retry" do
    each_refusal(%w[wrong_scope wrong_app]) do |code, note|
      assert_refused 403, code, NOT_REGISTERED, note
    end
  end

  test "a hub that fails is 503 hub_unreachable: retry later" do
    PATHS.each do |base, path|
      [[500, "boom"], [200, "<html>not json</html>"], [200, JSON.generate("active" => "yes")]].each do |answer|
        Studio::ToolSession.reset!
        @hub.respond { answer }
        post path, headers: bearer(TOKEN)

        assert_refused 503, "hub_unreachable", LATER, "#{base} #{answer.inspect}"
      end
    end

    Studio::ToolSession.reset!
    @hub.stop
    post "/tool_session_lab/api", headers: bearer(TOKEN)
    assert_refused 503, "hub_unreachable", LATER, "hub down"
  end

  # ── The headers, as RFC 6750 words them ──────────────────────

  test "a 401 carries Bearer error=invalid_token and the code" do
    each_refusal(%w[expired revoked unknown]) do |code, note|
      assert_response 401, note
      assert_equal %(Bearer error="invalid_token", error_description="#{code}"), response.headers["WWW-Authenticate"], note
      assert_nil response.headers["Retry-After"], note
    end

    post "/tool_session_lab/api"
    assert_equal %(Bearer error="invalid_token", error_description="missing"), response.headers["WWW-Authenticate"]
  end

  test "a 403 carries Bearer error=insufficient_scope, the code and the scope the door needs" do
    each_refusal(%w[wrong_scope wrong_app]) do |code, note|
      assert_response 403, note
      assert_equal %(Bearer error="insufficient_scope", error_description="#{code}", scope="cw:prospect_intake"),
                   response.headers["WWW-Authenticate"], note
      refute_includes response.headers["WWW-Authenticate"], "invalid_token", note
    end
  end

  test "a 503 carries Retry-After and no challenge, because the token may be good" do
    @hub.respond { [500, "boom"] }

    post "/tool_session_lab/api", headers: bearer(TOKEN)

    assert_response 503
    assert_nil response.headers["WWW-Authenticate"]
    assert_equal "10", response.headers["Retry-After"]
    assert_equal({ "error" => "The hub did not answer, so the tool session could not be verified.",
                   "code" => "hub_unreachable", "fix" => LATER }, response.parsed_body)
  end

  test "a scope that is not a scope token is left out of the challenge" do
    assert_equal %(Bearer error="insufficient_scope", error_description="wrong_scope"),
                 Studio::RequiresToolSession.challenge_for("wrong_scope", scope: %(cw:a" b))
    assert_nil Studio::RequiresToolSession.challenge_for("hub_unreachable", scope: SCOPE)
    assert_nil Studio::RequiresToolSession.challenge_for("no such code", scope: SCOPE)
  end

  # ── A bearer the hub could not have minted ───────────────────

  test "a bearer that is not printable ASCII is 401 unknown and the hub is never asked" do
    ["caf\u00e9", "tsn\u0000live", "\xFF\xFEabc".b, "tsn\xC3".b, "tsn\x7Flive", "t\u{1F600}"].each do |token|
      PATHS.each do |base, path|
        post path, headers: { "Authorization" => "Bearer #{token}".b }

        assert_refused 401, "unknown", MINT, "#{base} #{token.inspect}"
        assert_equal "The hub did not mint this tool session.", response.parsed_body["error"]
      end
    end
    assert_empty @hub.requests
  end

  test "a bearer over 512 bytes is 401 unknown and the hub is never asked" do
    post "/tool_session_lab/api", headers: bearer("x" * 513)
    assert_refused 401, "unknown", MINT
    assert_empty @hub.requests

    @hub.respond { [200, active_answer] }
    post "/tool_session_lab/api", headers: bearer("x" * 512)
    assert_response :ok
  end

  # ── An active answer held to its app and its expiry ──────────

  test "an active answer that is past its expiry is 401 expired" do
    @hub.respond { [200, active_answer.merge("expires_at" => (Time.now.utc - 5).iso8601)] }

    post "/tool_session_lab/api", headers: bearer(TOKEN)

    assert_refused 401, "expired", MINT
  end

  test "an active answer with no expiry or for another app never reaches the action" do
    [active_answer.except("expires_at"), active_answer.merge("app" => "turf-monster"), active_answer.except("app")].each do |answer|
      Studio::ToolSession.reset!
      @hub.respond { [200, answer] }

      post "/tool_session_lab/api", headers: bearer(TOKEN)

      assert_refused 503, "hub_unreachable", LATER, answer.inspect
    end
  end

  # ── The hub is slow: the door fails closed fast ──────────────

  test "a silent hub is 503 within the deadline, and after three the door answers at once" do
    silent = ToolSessionFakeHub.start
    silent.silent!
    Studio.tool_session_hub_url = silent.url
    Studio.tool_session_verify_deadline_seconds = 0.3

    3.times do
      seconds = timed { post "/tool_session_lab/api", headers: bearer(TOKEN) }
      assert_refused 503, "hub_unreachable", LATER
      assert_operator seconds, :<, 0.3 + 0.5
    end

    seconds = timed { 20.times { post "/tool_session_lab/api", headers: bearer(TOKEN) } }
    assert_refused 503, "hub_unreachable", LATER
    assert_operator seconds, :<, 0.3, "20 requests cost less than one deadline: the breaker is open"
    assert_equal 3, silent.calls
  ensure
    silent&.stop
  end

  # ── tool_session_door: the guard and the two skips in one line ─

  test "tool_session_door lets a token through a host's sign-in guard and forgery check" do
    @hub.respond { [200, active_answer] }

    post "/tool_session_lab/door", headers: bearer(TOKEN)

    assert_response :ok
    assert_equal({ "soul" => "hank", "stamp" => "hank · email-to-prospect · hank@laptop (session hank-email-to-prospect-7c1d)" },
                 response.parsed_body)
    assert_equal "no-store", response.headers["Cache-Control"]
    assert_equal "POST /tool_session_lab/door", @hub.requests.last.json["endpoint"]
  end

  test "tool_session_door refuses with the engine's answer, not the host's" do
    post "/tool_session_lab/door", headers: { "Accept" => "application/json" }
    assert_refused 401, "missing", MINT

    @hub.respond { [200, { "active" => false, "code" => "wrong_scope", "message" => "Not this scope." }] }
    post "/tool_session_lab/door", headers: bearer(TOKEN)
    assert_response 403
    assert_equal "wrong_scope", response.parsed_body["code"]
    assert_includes response.headers["WWW-Authenticate"], %(error="insufficient_scope")
  end

  test "tool_session_door skips the host's guards for exactly the guarded actions" do
    @hub.respond { [200, active_answer] }

    get "/tool_session_lab/door", headers: bearer(TOKEN).merge("Accept" => "application/json")

    assert_response :unauthorized
    assert_equal({ "error" => "unauthenticated" }, response.parsed_body)
    assert_empty @hub.requests, "index is not a door: the host's sign-in guard answered"

    assert_raises(ActionController::InvalidAuthenticityToken) { patch "/tool_session_lab/door", headers: bearer(TOKEN) }
    assert_empty @hub.requests, "update is not a door: the host's forgery check still stands"
  end

  test "tool_session_door works in an API controller, with no only:" do
    @hub.respond { [200, active_answer] }
    post "/tool_session_lab/api_door", headers: bearer(TOKEN)
    assert_response :ok
    assert_equal "hank", response.parsed_body["soul"]
    assert_equal "no-store", response.headers["Cache-Control"]

    post "/tool_session_lab/api_door"
    assert_refused 401, "missing", MINT
  end

  test "tool_session_door logs who got in and never the token" do
    @hub.respond { [200, active_answer] }
    log = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(log)

    post "/tool_session_lab/api_door", headers: bearer(TOKEN)

    assert_includes log.string, %([tool-session] soul="hank" tool="email-to-prospect" caller="hank@laptop" ) +
                                %(session="hank-email-to-prospect-7c1d" scope=cw:prospect_intake endpoint=POST /tool_session_lab/api_door)
    refute_includes log.string, TOKEN
  ensure
    Rails.logger = original
  end

  test "tool_session_door refuses a blank scope at class load" do
    assert_raises(ArgumentError) do
      Class.new(ActionController::API) do
        include Studio::RequiresToolSession
        tool_session_door scope: ""
      end
    end
  end

  test "a refusal is fixed by a fresh token on the very next request" do
    @hub.respond { [200, { "active" => false, "code" => "expired", "message" => "Expired." }] }
    post "/tool_session_lab/api", headers: bearer(TOKEN)
    assert_refused 401, "expired", MINT

    @hub.respond { [200, active_answer] }
    post "/tool_session_lab/api", headers: bearer("tsn_live_fresh")
    assert_response :ok
  end

  test "a host action without the two skips answers as the host, before the guard" do
    @hub.respond { [200, active_answer] }

    post "/tool_session_lab/host/unskipped", headers: bearer(TOKEN).merge("Accept" => "application/json")

    assert_response :unauthorized
    assert_equal({ "error" => "unauthenticated" }, response.parsed_body)
    assert_nil response.headers["WWW-Authenticate"]
    assert_nil response.parsed_body.to_h["fix"], "the caller got the host's refusal, not the just-in-time answer"
    assert_empty @hub.requests
  end

  test "an action outside only: is not guarded and has no session" do
    get "/tool_session_lab/api/open"

    assert_response :ok
    assert_equal({ "session" => nil }, response.parsed_body)
    assert_empty @hub.requests
  end

  test "the scheme is case-insensitive and the token is the one word after it" do
    @hub.respond { [200, active_answer] }

    post "/tool_session_lab/api", headers: { "Authorization" => "bearer   #{TOKEN} " }

    assert_response :ok
    assert_equal TOKEN, @hub.requests.last.json["token"]
  end

  test "the macro refuses a blank scope at class load" do
    assert_raises(ArgumentError) do
      Class.new(ActionController::API) do
        include Studio::RequiresToolSession
        requires_tool_session scope: " "
      end
    end
  end

  private

  def bearer(token) = { "Authorization" => "Bearer #{token}" }

  def active_answer
    { "active" => true, "session" => "hank-email-to-prospect-7c1d", "soul" => "hank", "tool" => "email-to-prospect",
      "scope" => SCOPE, "app" => "commercial-welding", "caller" => "hank@laptop",
      "expires_at" => (Time.now.utc + 3600).iso8601,
      "label" => "hank · email-to-prospect · cw:prospect_intake · 1h" }
  end

  def each_refusal(codes)
    PATHS.each do |base, path|
      codes.each do |code|
        @hub.respond { [200, { "active" => false, "code" => code, "message" => "The hub says #{code}." }] }
        post path, headers: bearer(TOKEN)
        yield code, "#{base} #{code}"
      end
    end
  end

  def expected_challenge(status, code)
    case status
    when 401 then %(Bearer error="invalid_token", error_description="#{code}")
    when 403 then %(Bearer error="insufficient_scope", error_description="#{code}", scope="#{SCOPE}")
    end
  end

  def timed
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  end

  def assert_refused(status, code, fix, note = nil)
    assert_response status, note
    challenge = expected_challenge(status, code)
    challenge ? assert_equal(challenge, response.headers["WWW-Authenticate"], note) : assert_nil(response.headers["WWW-Authenticate"], note)
    assert_equal "no-store", response.headers["Cache-Control"], note
    assert_match %r{\Aapplication/json}, response.media_type, note
    body = response.parsed_body
    assert_equal %w[code error fix], body.keys.sort, note
    assert_equal code, body["code"], note
    assert_equal fix, body["fix"], note
    assert body["error"].present?, note
    refute_includes response.body, TOKEN, note
  end
end
