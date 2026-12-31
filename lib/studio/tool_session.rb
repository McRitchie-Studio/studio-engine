# frozen_string_literal: true

require "digest"
require "json"
require "net/http"
require "openssl"
require "time"
require "timeout"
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
#   {"active": true, "session", "soul", "tool", "scope", "app", "caller", "expires_at", "label"}
#   {"active": false, "code": expired|revoked|unknown|wrong_scope|wrong_app, "message"}
#
# and records each call as one use of the session.
#
# FAIL CLOSED. Anything but one of those two answers (the hub unreachable, a
# timeout, a non-200, a body that is not JSON, a shape the contract does not
# name) is inactive with the code `hub_unreachable`. No error is ever active,
# and #verify never raises. An active answer must also name THIS app and an
# `expires_at` still ahead: one that is past is `expired`, and one with no
# readable expiry or another app is `hub_unreachable`.
#
# FAIL FAST. The caller's request waits on the hub, on one of a few web
# threads, so the whole call (connect, TLS, write, every read) has ONE
# deadline, Studio.tool_session_verify_deadline_seconds. A hub that drips a
# byte at a time cannot stretch it. Behind the deadline sits a circuit
# breaker, per process: after Studio.tool_session_breaker_failures failed
# calls in a row inside Studio.tool_session_breaker_window_seconds, the hub is
# not called at all for Studio.tool_session_breaker_open_seconds and every
# verify answers `hub_unreachable` at once. Then ONE call goes through as a
# probe: a contract answer closes the breaker, a failure opens it again. Any
# contract answer, a refusal included, is a success: a bad token never opens
# the breaker.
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
  # Seconds the WHOLE verify call may take: connect, TLS, write and every read
  # together. Anything that is not a positive number is the default.
  mattr_accessor :tool_session_verify_deadline_seconds, default: 2
  # The circuit breaker. Failed hub calls in a row, inside the window, that open
  # it (0 turns the breaker off); the window; and how long it stays open before
  # one probe goes through.
  mattr_accessor :tool_session_breaker_failures, default: 3
  mattr_accessor :tool_session_breaker_window_seconds, default: 30
  mattr_accessor :tool_session_breaker_open_seconds, default: 10

  module ToolSession
    PATH = "/api/v1/tool_sessions/verify"
    SLUG_ENV = "STUDIO_APP_SLUG"
    # The defaults behind the settings above, for a setting that is not a number.
    DEFAULT_DEADLINE = 2
    DEFAULT_BREAKER_FAILURES = 3
    DEFAULT_BREAKER_WINDOW = 30
    DEFAULT_BREAKER_OPEN = 10
    # Remembered answers held at once; past it the oldest goes first.
    MEMORY_MAX_KEYS = 1_000
    # A hub answer larger than this is not a verify answer.
    MAX_BODY_BYTES = 65_536
    # A token longer than this, or one that is not printable ASCII with no space,
    # is not one the hub minted; it is never sent.
    MAX_TOKEN_BYTES = 512
    TOKEN_SHAPE = /\A[\x21-\x7E]+\z/n
    # The endpoint is the caller's own path: it is sent cut to this many bytes.
    MAX_ENDPOINT_BYTES = 200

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
    # Made at load, never lazily: two threads on a first call must share one lock.
    MEMORY_LOCK = Mutex.new
    BREAKER_LOCK = Mutex.new
    # The whole call ran past its deadline, or the answer outgrew MAX_BODY_BYTES.
    class DeadlineExceeded < StandardError; end
    class OversizedAnswer < StandardError; end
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
        token = token.to_s.b.strip
        scope = scope.to_s
        return refusal(MISSING) if token.empty?
        return malformed unless token.bytesize <= MAX_TOKEN_BYTES && token.match?(TOKEN_SHAPE)

        token = token.force_encoding(Encoding::UTF_8)
        seconds = memory_seconds
        return ask_hub(token: token, scope: scope, endpoint: endpoint, now: now) unless seconds.positive?

        key = memory_key(token, scope)
        remembered = recall(key, now)
        return remembered if remembered

        result = ask_hub(token: token, scope: scope, endpoint: endpoint, now: now)
        remember(key, result, now, seconds) if result.active?
        result
      rescue StandardError => e
        unreachable(e.class.name)
      end

      # Forget every remembered answer and close the breaker (tests; a console
      # after a revoke).
      def reset!
        memory_lock.synchronize { memory.clear }
        breaker_lock.synchronize { @breaker = nil }
        nil
      end

      # The total deadline for one verify call, in seconds.
      def deadline_seconds = positive_setting(Studio.tool_session_verify_deadline_seconds, DEFAULT_DEADLINE)

      # Seconds a caller refused with hub_unreachable should wait: the breaker's
      # open period, as a whole number of at least one.
      def retry_after_seconds = [breaker_open_seconds.ceil, 1].max

      # Is the breaker open right now (the hub is not being called)?
      def breaker_open? = breaker_lock.synchronize { !breaker[:opened_at].nil? }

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

      def ask_hub(token:, scope:, endpoint:, now:)
        uri = verify_uri
        return unreachable("bad tool_session_hub_url") unless uri
        return unreachable("live call refused in test") if live_calls_refused? && !LOOPBACK_HOSTS.include?(uri.host.to_s)

        request = Net::HTTP::Post.new(uri)
        request["Content-Type"] = "application/json"
        request["Accept"] = "application/json"
        request["User-Agent"] = "studio-engine/#{Studio::VERSION} tool-session"
        request.body = JSON.generate(token: token, scope: scope, app: app_slug, endpoint: endpoint_text(endpoint))

        admitted = breaker_admit
        return refusal(HUB_UNREACHABLE) unless admitted

        result = nil
        begin
          result = interpret(*call_hub(uri, request), scope: scope, now: now)
        rescue DeadlineExceeded, OversizedAnswer, *NETWORK_ERRORS => e
          result = unreachable(reason_for(e))
        ensure
          # Any contract answer means the hub is up. No answer at all (an error
          # nobody named above) is a failure too.
          breaker_record(ok: !result.nil? && result.code != HUB_UNREACHABLE, probe: admitted == :probe)
        end
        result
      end

      # One POST under ONE deadline: [status, body]. The per-operation timeouts
      # are the whole budget, so none fires early; the body is read in pieces
      # with the clock checked between them; and Timeout is the backstop for
      # what neither sees (a name lookup, a header that arrives a byte at a
      # time). Nothing in here holds a lock.
      def call_hub(uri, request)
        budget = deadline_seconds
        ends_at = monotonic + budget
        Timeout.timeout(budget) do
          http_for(uri, budget).start do |http|
            http.request(request) do |response|
              status = response.code.to_i
              body = +""
              response.read_body do |piece|
                body << piece
                raise OversizedAnswer if body.bytesize > MAX_BODY_BYTES
                raise DeadlineExceeded if monotonic > ends_at
              end
              return [status, body]
            end
          end
        end
      end

      def reason_for(error)
        case error
        when DeadlineExceeded then "deadline"
        when OversizedAnswer then "oversized answer"
        else error.instance_of?(Timeout::Error) ? "deadline" : error.class.name
        end
      end

      def endpoint_text(endpoint) = endpoint.to_s.scrub("?").byteslice(0, MAX_ENDPOINT_BYTES).scrub("")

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

      def http_for(uri, budget = deadline_seconds)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.verify_mode = OpenSSL::SSL::VERIFY_PEER if http.use_ssl?
        http.open_timeout = budget
        http.read_timeout = budget
        http.write_timeout = budget
        http.ssl_timeout = budget if http.use_ssl?
        http.max_retries = 0
        http
      end

      def interpret(status, body, scope:, now:)
        return unreachable("HTTP #{status}") unless status == 200

        payload = JSON.parse(body)
        return unreachable("answer is not an object") unless payload.is_a?(Hash)

        case payload["active"]
        when true then active(payload, scope: scope, now: now)
        when false then inactive(payload)
        else unreachable("answer has no active flag")
        end
      rescue JSON::ParserError
        unreachable("answer is not JSON")
      end

      def active(payload, scope:, now:)
        session = text(payload["session"])
        return unreachable("active answer names no session") unless session
        # The hub answers the scope it checked. An answer that names another
        # scope, or none, or one that is not a string, is not an answer to this
        # question. The same holds for the app it was asked about.
        return unreachable("active answer is for another scope") unless payload["scope"] == scope
        return unreachable("active answer is for another app") unless payload["app"] == app_slug

        # A session is active only until a time the hub names. No readable time is
        # not an answer; a time already past is a session that is over.
        expires_at = time(payload["expires_at"])
        return unreachable("active answer names no expiry") unless expires_at

        unless expires_at.to_f > now.to_f
          log(:info, session: session, code: "expired", reason: "active answer is past its expiry")
          return refusal("expired")
        end

        log(:info, session: session, code: "active", scope: scope)
        Result.new(active: true, session: session, soul: text(payload["soul"]), tool: text(payload["tool"]),
                   scope: scope, caller: text(payload["caller"]), expires_at: expires_at,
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

      # A bearer the hub could not have minted: refused here, the hub not asked.
      def malformed
        log(:info, session: nil, code: "unknown", reason: "malformed token")
        refusal("unknown")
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

      # ---- the breaker ------------------------------------------------------
      #
      # Per process, behind one Mutex that is held only to read and write a few
      # fields: never across the hub call, and never while logging.

      def breaker = (@breaker ||= { failures: [], opened_at: nil, probe_at: nil, refused: 0 })
      def breaker_lock = BREAKER_LOCK
      def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      def breaker_failures
        value = Studio.tool_session_breaker_failures
        value.is_a?(Integer) && value >= 0 ? value : DEFAULT_BREAKER_FAILURES
      end

      def breaker_window_seconds = positive_setting(Studio.tool_session_breaker_window_seconds, DEFAULT_BREAKER_WINDOW)
      def breaker_open_seconds = positive_setting(Studio.tool_session_breaker_open_seconds, DEFAULT_BREAKER_OPEN)

      def positive_setting(value, default)
        value.is_a?(Integer) || (value.is_a?(Float) && value.finite?) ? (value.positive? ? value : default) : default
      end

      # May this call reach the hub? true while closed; :probe for the one call
      # let through once the open period is over; false while open. A probe that
      # never reports back (its thread was killed) is replaced after the
      # deadline, so the breaker cannot stay open for good.
      def breaker_admit
        return true unless breaker_failures.positive?

        now = monotonic
        breaker_lock.synchronize do
          state = breaker
          next true unless state[:opened_at]

          probe_lost = state[:probe_at] && now - state[:probe_at] > deadline_seconds + 1
          if now - state[:opened_at] >= breaker_open_seconds && (state[:probe_at].nil? || probe_lost)
            state[:probe_at] = now
            next :probe
          end

          state[:refused] += 1
          false
        end
      end

      def breaker_record(ok:, probe:)
        limit = breaker_failures
        return unless limit.positive?

        now = monotonic
        event = breaker_lock.synchronize do
          state = breaker
          if ok
            was_open = state[:opened_at]
            refused = state[:refused]
            @breaker = nil
            next was_open ? [:info, { breaker: "closed", reason: "the hub answered", refused: refused }] : nil
          end

          if state[:opened_at]
            # Only the probe's failure re-opens. A call that began before the
            # breaker opened changes nothing when it fails late.
            next nil unless probe

            state[:opened_at] = now
            state[:probe_at] = nil
            next [:warn, { breaker: "open", reason: "the probe failed", open_for: "#{breaker_open_seconds}s" }]
          end

          window = breaker_window_seconds
          state[:failures].reject! { |at| now - at > window }
          state[:failures] << now
          next nil if state[:failures].size < limit

          state[:opened_at] = now
          state[:probe_at] = nil
          [:warn, { breaker: "open", reason: "#{state[:failures].size} failed calls in a row",
                    open_for: "#{breaker_open_seconds}s" }]
        end
        log_line(event[0], event[1]) if event
      end

      # ---- the memory -------------------------------------------------------

      def memory = (@memory ||= {})
      def memory_lock = MEMORY_LOCK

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
        log_line(level, { session: session || "-", code: code }.merge(rest))
      end

      def log_line(level, fields)
        target = @logger || (defined?(Rails) && Rails.respond_to?(:logger) ? Rails.logger : nil)
        return unless target

        target.public_send(level, "[studio-tool-session] #{fields.map { |name, value| "#{name}=#{value}" }.join(' ')}")
      rescue StandardError
        nil
      end
    end
  end
end
