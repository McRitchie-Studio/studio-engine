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
  # A REFUSAL IS AN ANSWER THE CALLER CAN ACT ON. It never reaches the action:
  #
  #   {"error": "<sentence>", "code": "<code>", "fix": "<what to do next>"}
  #   WWW-Authenticate: Bearer error="invalid_token", error_description="<code>"
  #
  #   401  missing · expired · revoked · unknown   mint a new session and retry once
  #   403  wrong_scope · wrong_app                 not registered; do not retry
  #   503  hub_unreachable                         retry later
  module RequiresToolSession
    extend ActiveSupport::Concern

    STATUSES = {
      "missing" => 401, "expired" => 401, "revoked" => 401, "unknown" => 401,
      "wrong_scope" => 403, "wrong_app" => 403,
      "hub_unreachable" => 503
    }.freeze
    BEARER = /\ABearer +(\S+)\s*\z/i
    FIX_MINT = "mint a new session and retry once"
    FIX_LATER = "retry later; the hub did not answer"

    class_methods do
      def requires_tool_session(scope:, **options)
        scope = scope.to_s
        raise ArgumentError, "requires_tool_session needs a scope" if scope.strip.empty?

        before_action(**options) { require_tool_session!(scope) }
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

    private

    def require_tool_session!(scope)
      token = request.authorization.to_s[BEARER, 1]
      result = Studio::ToolSession.verify(token, scope: scope, endpoint: "#{request.request_method} #{request.path}")
      return @current_tool_session = result if result.active?

      refuse_tool_session(result, scope: scope)
    end

    def refuse_tool_session(result, scope:)
      code = STATUSES.key?(result.code) ? result.code : Studio::ToolSession::HUB_UNREACHABLE
      response.headers["WWW-Authenticate"] = %(Bearer error="invalid_token", error_description="#{code}")
      response.headers["Cache-Control"] = "no-store"
      render json: { error: result.message, code: code, fix: RequiresToolSession.fix_for(code, scope: scope) },
             status: STATUSES.fetch(code)
    end
  end
end
