# frozen_string_literal: true

require "digest"
require "json"
require "net/http"
require "openssl"
require "time"
require "uri"
require "zlib"
require "active_support"
require "active_support/core_ext/module/attribute_accessors"
require "active_support/core_ext/object/blank"
require "active_support/core_ext/string/inflections"

# The one shared verifier for tooling sessions (docs/TOOL_SESSIONS.md).
#
# No app holds a static tool secret. A soul holds one root key that can only
# mint sessions; the McRitchie Studio hub mints a short-lived scoped session
# token ("<soul> · <tool> · <scope> · <ttl>"), and an app that receives one asks
# the hub, at that moment, whether it is good:
#
#   result = Studio::ToolSession.verify(token, scope: "cw:prospect_intake",
#                                       endpoint: "POST /_studio/prospects")
#   result.active?   # => true / false
#   result.code      # => nil when active, else why not (CODES)
#
# THE CONTRACT. POST <hub>/api/v1/tool_sessions/verify with the JSON body
# {token, scope, app, endpoint} and no other authentication: the token is the
# credential. The hub answers HTTP 200 with
#
#   {"active": true, "session", "soul", "tool", "scope", "caller", "expires_at", "label"}
#   {"active": false, "code": expired|revoked|unknown|wrong_scope|wrong_app, "message"}
#
# and records each call as one use of the session.
#
# FAIL CLOSED. Anything but one of those two answers (the hub unreachable, a
# timeout, a non-200, a body that is not JSON, a shape the contract does not
# name) is inactive with the code `hub_unreachable`. No error is ever active,
# and #verify never raises.
#
# NO MEMORY BY DEFAULT. Every call asks the hub, so the hub logs every call and
# a revoked session is refused at once. An app that sets
# Studio.tool_session_memory_seconds to a positive number remembers a positive
# answer in this process for that long, never past the session's own
# `expires_at`, keyed by a digest of the token and the scope, never by the
# token. A negative answer is never remembered, so a freshly minted token works
# at once. What such an app gives up: a revoked session can keep working there
# for up to that many seconds, and the hub's log counts one use per token and
# scope per process for each remembered window, not one per call.
#
# THE TOKEN IS NEVER LOGGED and never held by a Result. The log line names the
# session's slug and the code.
#
# The config lives HERE (like Studio::ErrorAlerts') so the unit suite loads it
# with the rules it governs; `Studio.configure` sets it like any other setting.
module Studio
  # The hub that minted the session: POST <url>/api/v1/tool_sessions/verify.
  mattr_accessor :tool_session_hub_url, default: "https://mcritchie.studio"
  # This app's registry slug at the hub (config/apps.yml), sent as `app`. nil
  # falls through to ENV["STUDIO_APP_SLUG"], then to Studio.app_name
  # parameterized ("Commercial Welding" -> "commercial-welding"): the same
  # order Studio::ErrorAlerts.app_slug reads.
  mattr_accessor :tool_session_app_slug, default: nil
  # Seconds a positive answer is remembered in process. 0 (the default) asks the
  # hub on every call. Anything that is not a positive number is 0.
  mattr_accessor :tool_session_memory_seconds, default: 0

  module ToolSession
    PATH = "/api/v1/tool_sessions/verify"
    SLUG_ENV = "STUDIO_APP_SLUG"
    # Seconds to open the connection and finish TLS, then per read or write. The
    # caller's request waits on this, so they are short.
    OPEN_TIMEOUT = 2
    READ_TIMEOUT = 3
    # Remembered answers held at once; past it the oldest goes first.
    MEMORY_MAX_KEYS = 1_000
    # A hub answer larger than this is not a verify answer.
    MAX_BODY_BYTES = 65_536
    # A token longer than this is not one the hub minted; it is never sent.
    MAX_TOKEN_BYTES = 4_096

    # Why a session is not active. The hub's own five, then the two the engine adds.
    HUB_CODES = %w[expired revoked unknown wrong_scope wrong_app].freeze
    MISSING = "missing"
    HUB_UNREACHABLE = "hub_unreachable"
    CODES = (HUB_CODES + [MISSING, HUB_UNREACHABLE]).freeze

    MESSAGES = {
      "expired" => "The tool session has expired.",
      "revoked" => "The tool session was revoked.",
      "unknown" => "The hub did not mint this tool session.",
      "wrong_scope" => "The tool session does not carry this scope.",
      "wrong_app" => "The tool session is not for this app.",
      MISSING => "No tool session token was presented.",
      HUB_UNREACHABLE => "The hub did not answer, so the tool session could not be verified."
    }.freeze

    LOOPBACK_HOSTS = %w[localhost 127.0.0.1 ::1 [::1]].freeze
    NETWORK_ERRORS = [
      Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, Timeout::Error,
      SocketError, SystemCallError, IOError, EOFError, OpenSSL::SSL::SSLError,
      Net::HTTPBadResponse, Net::ProtocolError, Zlib::Error
    ].freeze
    # Armed by a test helper: a real POST is refused before it opens a socket.
    # A Rails test environment refuses the same way without it.
    NO_LIVE_CALLS_ENV = "STUDIO_TOOL_SESSION_NO_LIVE_CALLS"

    # What #verify answers. It never holds the token.
    class Result
      FIELDS = %i[code message session soul tool scope caller expires_at label].freeze
      attr_reader(*FIELDS)

      def initialize(active:, **fields)
        @active = active == true
        FIELDS.each { |name| instance_variable_set(:"@#{name}", fields[name]) }
        freeze
      end

      def active? = @active

      def to_h = FIELDS.to_h { |name| [name, public_send(name)] }.merge(active: active?)
    end

    class << self
      # Set in tests to capture the log; nil reads Rails.logger.
      attr_writer :logger

      # Is `token` an active session for `scope` in this app? Always answers a
      # Result and never raises. `endpoint` ("POST /_studio/prospects") is what
      # the hub records the use against.
      def verify(token, scope:, endpoint: nil, now: Time.now)
        token = token.to_s.strip
        scope = scope.to_s
        return refusal(MISSING) if token.empty?
        return refusal("unknown") if token.bytesize > MAX_TOKEN_BYTES

        seconds = memory_seconds
        return ask_hub(token: token, scope: scope, endpoint: endpoint) unless seconds.positive?

        key = memory_key(token, scope)
        remembered = recall(key, now)
        return remembered if remembered

        result = ask_hub(token: token, scope: scope, endpoint: endpoint)
        remember(key, result, now, seconds) if result.active?
        result
      rescue StandardError => e
        unreachable(e.class.name)
      end

      # Forget every remembered answer (tests; a console after a revoke).
      def reset!
        memory_lock.synchronize { memory.clear }
        nil
      end

      # Studio.tool_session_memory_seconds as a number; 0 unless it is positive.
      def memory_seconds
        value = Studio.tool_session_memory_seconds
        value.is_a?(Numeric) && value.respond_to?(:finite?) && value.finite? && value.positive? ? value : 0
      end

      def app_slug
        Studio.tool_session_app_slug.presence || ENV[SLUG_ENV].presence ||
          (Studio.respond_to?(:app_name) ? Studio.app_name.to_s.parameterize.presence : nil) || "app"
      end

      def refusal(code, message: nil)
        code = HUB_UNREACHABLE unless CODES.include?(code)
        Result.new(active: false, code: code, message: message.presence || MESSAGES.fetch(code))
      end

      private

      # ---- the hub ----------------------------------------------------------

      def ask_hub(token:, scope:, endpoint:)
        uri = verify_uri
        return unreachable("bad tool_session_hub_url") unless uri
        return unreachable("live call refused in test") if live_calls_refused? && !LOOPBACK_HOSTS.include?(uri.host.to_s)

        request = Net::HTTP::Post.new(uri)
        request["Content-Type"] = "application/json"
        request["Accept"] = "application/json"
        request["User-Agent"] = "studio-engine/#{Studio::VERSION} tool-session"
        request.body = JSON.generate(token: token, scope: scope, app: app_slug, endpoint: endpoint.to_s)

        response = http_for(uri).start { |http| http.request(request) }
        interpret(response, scope: scope)
      rescue *NETWORK_ERRORS => e
        unreachable(e.class.name)
      end

      # The token is a credential, so it travels only over TLS; plain http is
      # for a developer pointing at a hub on this machine.
      def verify_uri
        base = URI.parse(Studio.tool_session_hub_url.to_s)
        return nil unless base.is_a?(URI::HTTP) && base.host.present?
        return nil if base.scheme != "https" && !LOOPBACK_HOSTS.include?(base.host)

        URI.join(base.to_s.end_with?("/") ? base.to_s : "#{base}/", PATH.delete_prefix("/"))
      rescue URI::InvalidURIError
        nil
      end

      def http_for(uri)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.verify_mode = OpenSSL::SSL::VERIFY_PEER if http.use_ssl?
        http.open_timeout = OPEN_TIMEOUT
        http.read_timeout = READ_TIMEOUT
        http.write_timeout = READ_TIMEOUT
        http.ssl_timeout = OPEN_TIMEOUT if http.use_ssl?
        http.max_retries = 0
        http
      end

      def interpret(response, scope:)
        status = response.code.to_i
        return unreachable("HTTP #{status}") unless status == 200

        body = response.body.to_s
        return unreachable("oversized answer") if body.bytesize > MAX_BODY_BYTES

        payload = JSON.parse(body)
        return unreachable("answer is not an object") unless payload.is_a?(Hash)

        case payload["active"]
        when true then active(payload, scope: scope)
        when false then inactive(payload)
        else unreachable("answer has no active flag")
        end
      rescue JSON::ParserError
        unreachable("answer is not JSON")
      end

      def active(payload, scope:)
        session = text(payload["session"])
        return unreachable("active answer names no session") unless session
        # The hub answers the scope it checked. An answer that names another
        # scope, or none, or one that is not a string, is not an answer to this
        # question.
        return unreachable("active answer is for another scope") unless payload["scope"] == scope

        log(:info, session: session, code: "active", scope: scope)
        Result.new(active: true, session: session, soul: text(payload["soul"]), tool: text(payload["tool"]),
                   scope: scope, caller: text(payload["caller"]), expires_at: time(payload["expires_at"]),
                   label: text(payload["label"]))
      end

      def inactive(payload)
        code = payload["code"].to_s
        return unreachable("unknown refusal code") unless HUB_CODES.include?(code)

        log(:info, session: text(payload["session"]), code: code)
        refusal(code, message: text(payload["message"]))
      end

      def unreachable(reason)
        log(:warn, session: nil, code: HUB_UNREACHABLE, reason: reason)
        refusal(HUB_UNREACHABLE)
      end

      def text(value) = value.is_a?(String) ? value.strip[0, 500].presence : nil

      def time(value)
        value.is_a?(String) ? Time.iso8601(value) : nil
      rescue ArgumentError
        nil
      end

      def live_calls_refused?
        ENV[NO_LIVE_CALLS_ENV].present? || (defined?(Rails) && Rails.respond_to?(:env) && Rails.env.test?)
      end

      # ---- the memory -------------------------------------------------------

      def memory = (@memory ||= {})
      def memory_lock = (@memory_lock ||= Mutex.new)

      def memory_key(token, scope) = Digest::SHA256.hexdigest("#{scope.bytesize}:#{scope}:#{token}")

      def recall(key, now)
        memory_lock.synchronize do
          entry = memory[key]
          next nil unless entry
          next entry[:result] if now.to_f < entry[:until]

          memory.delete(key)
          nil
        end
      end

      # Remembered only when the hub said when the session ends, and only until
      # the sooner of that and `seconds` from now.
      def remember(key, result, now, seconds)
        return unless result.expires_at

        keep_until = [now.to_f + seconds, result.expires_at.to_f].min
        return unless keep_until > now.to_f

        memory_lock.synchronize do
          memory.delete_if { |_, entry| entry[:until] <= now.to_f }
          memory.shift while memory.size >= MEMORY_MAX_KEYS
          memory[key] = { result: result, until: keep_until }
        end
      end

      # ---- the log (never the token) ----------------------------------------

      def log(level, session:, code:, **rest)
        target = @logger || (defined?(Rails) && Rails.respond_to?(:logger) ? Rails.logger : nil)
        return unless target

        fields = { session: session || "-", code: code }.merge(rest)
        target.public_send(level, "[studio-tool-session] #{fields.map { |name, value| "#{name}=#{value}" }.join(' ')}")
      rescue StandardError
        nil
      end
    end
  end
end
