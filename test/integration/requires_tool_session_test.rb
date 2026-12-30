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

Rails.application.routes.append do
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
    @saved = { url: Studio.tool_session_hub_url, slug: Studio.tool_session_app_slug }
    Studio.tool_session_hub_url = @hub.url
    Studio.tool_session_app_slug = "commercial-welding"
    Studio::ToolSession.reset!
  end

  teardown do
    @hub.stop
    Studio.tool_session_hub_url = @saved[:url]
    Studio.tool_session_app_slug = @saved[:slug]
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
        @hub.respond { answer }
        post path, headers: bearer(TOKEN)

        assert_refused 503, "hub_unreachable", LATER, "#{base} #{answer.inspect}"
      end
    end

    @hub.stop
    post "/tool_session_lab/api", headers: bearer(TOKEN)
    assert_refused 503, "hub_unreachable", LATER, "hub down"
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
      "scope" => SCOPE, "caller" => "hank@laptop", "expires_at" => (Time.now.utc + 3600).iso8601,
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

  def assert_refused(status, code, fix, note = nil)
    assert_response status, note
    assert_equal %(Bearer error="invalid_token", error_description="#{code}"), response.headers["WWW-Authenticate"], note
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
