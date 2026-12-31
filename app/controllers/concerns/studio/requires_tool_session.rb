# frozen_string_literal: true

module Studio
  # Guard an endpoint with a tooling session (docs/TOOL_SESSIONS.md): the caller
  # presents `Authorization: Bearer <token>`, and the hub says, at that moment,
  # whether the token is an active session for the scope.
  #
  #   class Studio::ProspectsController < ActionController::API
  #     include Studio::RequiresToolSession
  #     requires_tool_session scope: "cw:prospect_intake", only: [:create]
  #
  #     def create
  #       current_tool_session.soul   # => "hank"
  #     end
  #   end
  #
  # Works in ActionController::API and ActionController::Base alike. The options
  # after `scope:` are before_action's (`only:`, `except:`, `if:`, `unless:`).
  #
  # ONE LINE FOR A WHOLE DOOR. `tool_session_door` is the guard plus what a door
  # needs around it. For exactly the guarded actions it skips the host's sign-in
  # guard (`require_authentication`) and its forgery check, so a full-stack
  # controller answers the caller with the token's verdict, not a login redirect;
  # it marks the answer `Cache-Control: no-store`; and it logs one line naming
  # who got in. In an ActionController::API controller the two skips do nothing.
  #
  #   class ProspectIntakesController < ApplicationController
  #     include Studio::RequiresToolSession
  #     tool_session_door scope: "cw:prospect_intake", only: [:create]
  #   end
  #
  # A REFUSAL IS AN ANSWER THE CALLER CAN ACT ON. It never reaches the action:
  #
  #   {"error": "<sentence>", "code": "<code>", "fix": "<what to do next>"}
  #
  #   401  missing · expired · revoked · unknown   mint a new session and retry once
  #        WWW-Authenticate: Bearer error="invalid_token", error_description="<code>"
  #   403  wrong_scope · wrong_app                 not registered; do not retry
  #        WWW-Authenticate: Bearer error="insufficient_scope", error_description="<code>", scope="<scope>"
  #   503  hub_unreachable                         retry later
  #        Retry-After: <seconds>; no WWW-Authenticate, because the token may be good
  #
  # The header wording is RFC 6750 section 3.1.
  module RequiresToolSession
    extend ActiveSupport::Concern

    STATUSES = {
      "missing" => 401, "expired" => 401, "revoked" => 401, "unknown" => 401,
      "wrong_scope" => 403, "wrong_app" => 403,
      "hub_unreachable" => 503
    }.freeze
    # RFC 6750's error for each status that carries a challenge.
    BEARER_ERRORS = { 401 => "invalid_token", 403 => "insufficient_scope" }.freeze
    # RFC 6749's scope-token characters; a scope outside them is left out of the header.
    SCOPE_TOKEN = /\A[\x21\x23-\x5B\x5D-\x7E]+\z/
    BEARER = /\ABearer +(\S+)\s*\z/i
    FIX_MINT = "mint a new session and retry once"
    FIX_LATER = "retry later; the hub did not answer"

    class_methods do
      def requires_tool_session(scope:, **options)
        scope = scope.to_s
        raise ArgumentError, "requires_tool_session needs a scope" if scope.strip.empty?

        before_action(**options) { require_tool_session!(scope) }
      end

      # The guard plus the two skips, for exactly the actions the options name.
      # Call it AFTER any `before_action :require_authentication` this class
      # declares itself; one inherited from the host's ApplicationController is
      # already there to skip.
      def tool_session_door(scope:, **options)
        skip_before_action(:require_authentication, **options, raise: false)
        skip_forgery_protection(**options) if respond_to?(:skip_forgery_protection)
        requires_tool_session(scope: scope, **options)
        before_action(:note_tool_session, **options)
      end
    end

    # The verified Studio::ToolSession::Result (soul, tool, scope, caller,
    # session, expires_at, label), or nil outside a guarded action.
    def current_tool_session = @current_tool_session

    # What the caller should do about `code`, for the scope it asked for.
    def self.fix_for(code, scope:)
      case STATUSES.fetch(code, 503)
      when 401 then FIX_MINT
      when 403 then "this tool is not registered for #{scope}; do not retry"
      else FIX_LATER
      end
    end

    # The WWW-Authenticate value for `code`, or nil when the status carries none.
    def self.challenge_for(code, scope:)
      error = BEARER_ERRORS[STATUSES.fetch(code, 503)] or return nil
      challenge = %(Bearer error="#{error}", error_description="#{code}")
      error == "insufficient_scope" && scope.to_s.match?(SCOPE_TOKEN) ? %(#{challenge}, scope="#{scope}") : challenge
    end

    private

    # "hank · email-to-prospect · alex at the desk (session s-1)": who made the
    # call, for a note on the record the action writes. nil outside a guarded action.
    def tool_session_stamp
      session = current_tool_session or return nil
      "#{session.soul} · #{session.tool} · #{session.caller} (session #{session.session})"
    end

    # The header is read as bytes: a bearer that is not valid text is still one
    # word after the scheme, and the verifier refuses it as `unknown`.
    def require_tool_session!(scope)
      token = request.authorization.to_s.b[BEARER, 1]
      result = Studio::ToolSession.verify(token, scope: scope, endpoint: "#{request.request_method} #{request.path}")
      return @current_tool_session = result if result.active?

      refuse_tool_session(result, scope: scope)
    end

    def refuse_tool_session(result, scope:)
      code = STATUSES.key?(result.code) ? result.code : Studio::ToolSession::HUB_UNREACHABLE
      status = STATUSES.fetch(code)
      challenge = RequiresToolSession.challenge_for(code, scope: scope)
      response.headers["WWW-Authenticate"] = challenge if challenge
      response.headers["Retry-After"] = Studio::ToolSession.retry_after_seconds.to_s if status == 503
      response.headers["Cache-Control"] = "no-store"
      render json: { error: result.message, code: code, fix: RequiresToolSession.fix_for(code, scope: scope) },
             status: status
    end

    # One line per call that got in. `inspect` keeps a caller's text on its one
    # line; the token is never here.
    def note_tool_session
      session = current_tool_session or return
      response.headers["Cache-Control"] = "no-store"
      Rails.logger.info("[tool-session] soul=#{session.soul.inspect} tool=#{session.tool.inspect} " \
                        "caller=#{session.caller.inspect} session=#{session.session.inspect} scope=#{session.scope} " \
                        "endpoint=#{request.request_method} #{request.path}")
    end
  end
end
