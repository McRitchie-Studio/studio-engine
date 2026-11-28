# frozen_string_literal: true

require "active_support"
require "active_support/core_ext/module/attribute_accessors"
require "active_support/core_ext/object/blank"
require "active_support/core_ext/string/inflections"
require "active_support/security_utils"
require "digest"
require "json"
require "net/http"
require "openssl"
require "uri"
require_relative "version"

# Error alerts: every ErrorLog row an app writes becomes one signed alert to the
# McRitchie Studio hub, which posts it to Discord with a link to a page that
# explains it in words. The guide is docs/ERROR_ALERTS.md.
#
# THE FRONT DOOR. An alert is classified. A "front_door" alert is a failure at
# the way in: a magic-link email that could not be sent, a sign-in / SSO /
# session / token error, or a production boot with no mail transport. The hub
# pings the owner for those. Every other alert ("error") posts without a ping.
#
# INERT BY DEFAULT. Nothing is sent unless the app runs in production (not QA),
# names the hub token it already holds for the daily health report
# (Studio.health_report_token / STUDIO_HEALTH_TOKEN), and has not set
# STUDIO_ERROR_ALERTS=off. The same token signs the alert (HMAC-SHA256), so an
# app wired for the health report needs no new secret; the hub verifies with
# its HEALTH_TOKEN_<SLUG> twin.
#
# NEVER IN THE WAY. Reporting never raises and never blocks: the POST runs on
# its own thread with short timeouts, and any failure is a log line, never an
# ErrorLog row (a row would alert again). Each process sends a fingerprint at
# most once an hour and carries the count it held back on the next send; the
# hub dedupes across processes the same way.
#
# The config lives HERE (like Studio::HealthReport's) so the unit suite loads it
# with the rules it governs; `Studio.configure` sets it like any other setting.
module Studio
  # nil (auto) = on in production outside QA when a token is set; true / false force it.
  mattr_accessor :error_alerts_enabled, default: nil
  # Where alerts go: the hub's POST /api/v1/error_alerts.
  mattr_accessor :error_alerts_hub_url, default: "https://mcritchie.studio"
  # The app's registry slug at the hub (config/apps.yml). nil falls through to
  # ENV["STUDIO_APP_SLUG"], then to Studio.app_name parameterized
  # ("Commercial Welding" -> "commercial-welding").
  mattr_accessor :error_alerts_app_slug, default: nil
  # A callable taking the payload Hash, used INSTEAD of the HTTP POST. The hub
  # sets it to record its own alerts in-process (no HTTP to itself); tests set it
  # to capture. nil = POST to the hub.
  mattr_accessor :error_alerts_sink, default: nil

  module ErrorAlerts
    SCHEMA = 1
    PATH = "/api/v1/error_alerts"
    OFF_ENV = "STUDIO_ERROR_ALERTS"
    SLUG_ENV = "STUDIO_APP_SLUG"
    # Armed by the test helpers: a real POST raises before it opens a socket.
    NO_LIVE_CALLS_ENV = "STUDIO_ERROR_ALERTS_NO_LIVE_CALLS"
    SIGNATURE_HEADER = "X-Studio-Signature"
    TIMESTAMP_HEADER = "X-Studio-Timestamp"
    APP_HEADER = "X-Studio-App"
    # A signature older or newer than this is refused (replay and clock skew).
    MAX_SKEW = 300
    THROTTLE_WINDOW = 3600
    THROTTLE_MAX_KEYS = 500
    BACKTRACE_LINES = 15
    MESSAGE_LIMIT = 1000
    OPEN_TIMEOUT = 3
    READ_TIMEOUT = 5

    KINDS = %w[front_door error].freeze
    # category => kind. The hub owns the words for each (ErrorAlerts::Explainer).
    CATEGORIES = {
      "magic_link_delivery" => "front_door",
      "mail_transport_missing" => "front_door",
      "sign_in" => "front_door",
      "login_page_down" => "front_door",
      "error" => "error"
    }.freeze

    # Controllers that ARE the front door (the engine's own, and the names
    # every host uses for them).
    AUTH_CONTROLLERS = %w[
      SessionsController MagicLinksController RegistrationsController OmniauthCallbacksController
      SolanaSessionsController Studio::LinksController Studio::LocalReviewsController Studio::SessionStatesController
    ].freeze
    AUTH_PATH = %r{\A/(?:login|logout|signup|magic_link|sso_continue|sso_login|auth/|l/|links/|_studio/session)}
    # Error classes that mean "could not sign in" wherever they are raised.
    AUTH_ERROR = /\A(?:ActionController::InvalidAuthenticityToken|OmniAuth::|JWT::|Studio::LinkToken|Studio::OauthIdentity|Studio::GoogleSignIn)/
    # Backtrace frames from the engine's sign-in code.
    AUTH_FRAME = %r{(?:magic_link|link_consumption|link_token|session_drift|user_session|omniauth|google_sign_in|oauth_identity|sessions_controller|solana_sessions|registrations_controller)}
    # Mail transport failures: the socket, SMTP, or the Resend API.
    MAIL_ERROR = /\A(?:Net::SMTP|Net::OpenTimeout|Net::ReadTimeout|Errno::ECONNREFUSED|Errno::ECONNRESET|Errno::EHOSTUNREACH|SocketError|OpenSSL::SSL|Resend::)/
    MAIL_FRAME = %r{(?:/mail-[\d.]+/|net/smtp|/resend|action_mailer|email_delivery|mail_delivery_job)}
    MAIL_JOBS = %w[Studio::EmailDeliveryJob ActionMailer::MailDeliveryJob EmailDeliveryJob].freeze
    AUTH_MAILER_ACTION = /magic_link|login|sign_in|signin|verify|confirm|password/i

    EMAIL = /[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/
    # Long opaque runs (tokens, keys, signed ids) in a message.
    OPAQUE = /\b[A-Za-z0-9_\-]{32,}\b/

    LiveCallAttempted = Class.new(StandardError)
    LOOPBACK_HOSTS = %w[127.0.0.1 localhost ::1 [::1]].freeze

    module_function

    # ---- switches -----------------------------------------------------------

    def token = Studio.respond_to?(:health_report_token) ? Studio.health_report_token : ENV["STUDIO_HEALTH_TOKEN"].presence

    def enabled?(rails_env: current_rails_env, env: ENV)
      return false if %w[off false 0 no].include?(env[OFF_ENV].to_s.strip.downcase)
      return false if token.blank? && Studio.error_alerts_sink.nil?

      forced = Studio.error_alerts_enabled
      return forced unless forced.nil?

      rails_env.to_s == "production" && !qa?
    end

    def app_slug
      Studio.error_alerts_app_slug.presence || ENV[SLUG_ENV].presence || Studio.app_name.to_s.parameterize.presence || "app"
    end

    # ---- classification -----------------------------------------------------

    # [kind, category] for one failure. `context` is the Hash #context_for
    # builds: controller / path / job / mailer.
    def classify(error_class:, message: nil, backtrace: [], context: {})
      context = (context || {}).transform_keys(&:to_s)
      error_class = error_class.to_s
      frames = Array(backtrace).map(&:to_s)

      category =
        if mail_failure?(error_class, frames, context) then "magic_link_delivery"
        elsif sign_in_failure?(error_class, frames, context) then "sign_in"
        else "error"
        end
      [CATEGORIES.fetch(category), category]
    end

    def mail_failure?(error_class, frames, context)
      in_mail_job = MAIL_JOBS.include?(context["job"].to_s)
      mail_stack = frames.any? { |f| f.match?(MAIL_FRAME) }
      return false unless in_mail_job || mail_stack

      # A transport failure kills every email, the magic link included. Any
      # other failure in a mail job counts when the mail is a sign-in mail.
      error_class.match?(MAIL_ERROR) || context["mailer_action"].to_s.match?(AUTH_MAILER_ACTION) ||
        (in_mail_job && context["mailer_action"].blank?)
    end

    def sign_in_failure?(error_class, frames, context)
      AUTH_CONTROLLERS.include?(context["controller"].to_s) ||
        context["path"].to_s.match?(AUTH_PATH) ||
        error_class.match?(AUTH_ERROR) ||
        frames.first(5).any? { |f| f.match?(AUTH_FRAME) }
    end

    # Stable across occurrences: the app, the category, the class, and the
    # message with its variable parts (numbers, ids, emails, tokens) blanked.
    # Named alert_fingerprint because Studio::SessionFingerprint owns the bare word.
    def alert_fingerprint(app:, category:, error_class:, message:)
      normalized = scrub(message).gsub(/0x\h+/, "0x").gsub(/\d+/, "N").squeeze(" ").strip[0, 200]
      Digest::SHA256.hexdigest([app, category, error_class, normalized].join("|"))[0, 32]
    end

    # No addresses and no opaque tokens leave the app.
    def scrub(text) = text.to_s.gsub(EMAIL, "[email]").gsub(OPAQUE, "[redacted]")

    # ---- reporting ----------------------------------------------------------

    # Called by ErrorLog.capture! after it writes the row. Never raises.
    def report_exception(exception, error_log: nil, context: nil, now: Time.now)
      return nil unless enabled?

      context ||= context_for(execution_context)
      backtrace = Array(exception.backtrace).first(BACKTRACE_LINES)
      kind, category = classify(error_class: exception.class.name, message: exception.message, backtrace: backtrace,
                                context: context)
      report(category: category, kind: kind, error_class: exception.class.name, message: exception.message,
             backtrace: backtrace, context: context, error_log_slug: error_log.respond_to?(:slug) ? error_log.slug : nil,
             now: now)
    rescue StandardError => e
      warn_log("report_exception failed: #{e.class}")
      nil
    end

    # A condition rather than an exception: the production boot with no mail
    # transport, or the hub's own probe. Never raises.
    def report_condition(category:, message:, error_class: "Studio::ErrorAlerts::Condition", context: {}, now: Time.now)
      return nil unless enabled?

      report(category: category, kind: CATEGORIES.fetch(category, "error"), error_class: error_class,
             message: message, backtrace: [], context: context, now: now)
    rescue StandardError => e
      warn_log("report_condition failed: #{e.class}")
      nil
    end

    # The boot half of the front door (lib/studio/engine.rb after_initialize):
    # production mail that would go nowhere real raises mail_transport_missing.
    # Returns the payload sent, or nil. Never raises.
    def boot_check!(status: mail_transport_status, now: Time.now)
      return nil unless enabled?
      return nil if status.nil? || status[:configured]

      report_condition(
        category: "mail_transport_missing",
        error_class: "Studio::MailTransport",
        message: "#{Studio::MailTransport::NOT_CONFIGURED} (transport #{status[:transport]}, " \
                 "delivery_method #{status[:delivery_method].presence || 'none'})",
        context: { "phase" => "boot" }, now: now
      )
    rescue StandardError => e
      warn_log("boot_check! failed: #{e.class}")
      nil
    end

    # Throttle, build, dispatch. Returns the payload sent, or nil when held back.
    def report(category:, kind:, error_class:, message:, backtrace:, context:, now:, error_log_slug: nil)
      slug = app_slug
      fingerprint = alert_fingerprint(app: slug, category: category, error_class: error_class, message: message)
      count = throttle.admit(fingerprint, now)
      return nil if count.nil?

      payload = build_payload(slug: slug, category: category, kind: kind, error_class: error_class, message: message,
                              backtrace: backtrace, context: context, fingerprint: fingerprint, count: count,
                              now: now, error_log_slug: error_log_slug)
      dispatch(payload)
      payload
    end

    def build_payload(slug:, category:, kind:, error_class:, message:, backtrace:, context:, fingerprint:, count:, now:,
                      error_log_slug: nil)
      {
        schema: SCHEMA,
        app: slug,
        app_name: Studio.app_name.to_s,
        engine_version: Studio::VERSION,
        environment: current_rails_env.to_s,
        kind: kind,
        category: category,
        alert_fingerprint: fingerprint,
        count: count,
        occurred_at: now.utc.iso8601,
        error_class: error_class.to_s,
        message: scrub(message)[0, MESSAGE_LIMIT],
        backtrace: Array(backtrace).first(BACKTRACE_LINES).map { |line| scrub(line)[0, 300] },
        context: (context || {}).transform_keys(&:to_s).transform_values { |v| scrub(v)[0, 300] },
        error_log_slug: error_log_slug,
        mail_transport: mail_transport_status
      }
    end

    # Where it happened, from Rails' own execution context: the request
    # (path WITHOUT its query string, method, controller#action, request id) or
    # the job (class, id, and an email job's mailer#action).
    def context_for(exec)
      exec ||= {}
      out = {}
      if (controller = exec[:controller])
        out["controller"] = controller.class.name
        out["action"] = controller.action_name.to_s if controller.respond_to?(:action_name)
        if controller.respond_to?(:request) && (request = controller.request)
          # The ROUTE, never the live path: /l/:token carries a live magic link.
          pattern = request.route_uri_pattern if request.respond_to?(:route_uri_pattern)
          out["path"] = (pattern.presence || request.path).to_s.delete_suffix("(.:format)")
          out["method"] = request.request_method.to_s
          out["request_id"] = request.request_id.to_s if request.respond_to?(:request_id)
        end
      end
      if (job = exec[:job])
        out["job"] = job.class.name
        out["job_id"] = job.job_id.to_s if job.respond_to?(:job_id)
        mailer_action = mailer_action_for(job)
        out["mailer_action"] = mailer_action if mailer_action
      end
      out.compact.reject { |_, v| v.to_s.empty? }
    end

    def mailer_action_for(job)
      if job.class.name == "Studio::EmailDeliveryJob" && defined?(Studio::EmailDelivery)
        id = Array(job.arguments).first
        row = Studio::EmailDelivery.find_by(id: id) if id
        return "#{row.mailer}##{row.action}" if row
      elsif job.class.name == "ActionMailer::MailDeliveryJob"
        mailer, action = Array(job.arguments).first(2)
        return "#{mailer}##{action}" if mailer
      end
      nil
    rescue StandardError
      nil
    end

    def execution_context
      return {} unless defined?(ActiveSupport::ExecutionContext)

      ActiveSupport::ExecutionContext.to_h
    rescue StandardError
      {}
    end

    def mail_transport_status
      return nil unless defined?(Studio::MailTransport)

      Studio::MailTransport.status
    rescue StandardError
      nil
    end

    # ---- delivery -----------------------------------------------------------

    def dispatch(payload)
      sink = Studio.error_alerts_sink
      return run_safely { sink.call(payload) } if sink && synchronous?

      Thread.new do
        Thread.current.name = "studio-error-alert" if Thread.current.respond_to?(:name=)
        run_safely { sink ? sink.call(payload) : deliver(payload) }
      end
    end

    # The hub's sink runs inline in tests; a thread everywhere else.
    def synchronous? = current_rails_env.to_s == "test"

    def run_safely
      yield
    rescue Exception => e # rubocop:disable Lint/RescueException -- a reporter thread must never take the process down
      raise if e.is_a?(LiveCallAttempted)

      warn_log("delivery failed: #{e.class}")
      nil
    end

    # POST the payload, signed. Returns the HTTP status code.
    def deliver(payload, hub_url: Studio.error_alerts_hub_url, token: self.token, now: Time.now)
      body = JSON.generate(payload)
      timestamp = now.to_i.to_s
      uri = URI.join(hub_url.to_s.end_with?("/") ? hub_url.to_s : "#{hub_url}/", PATH.delete_prefix("/"))
      if live_calls_refused? && !LOOPBACK_HOSTS.include?(uri.host.to_s)
        raise LiveCallAttempted, "error alert POST to #{uri.host} while #{NO_LIVE_CALLS_ENV} is armed"
      end
      request = Net::HTTP::Post.new(uri)
      request["Content-Type"] = "application/json"
      request["Accept"] = "application/json"
      request["User-Agent"] = "studio-engine/#{Studio::VERSION} error-alerts"
      request[APP_HEADER] = payload[:app].to_s
      request[TIMESTAMP_HEADER] = timestamp
      request[SIGNATURE_HEADER] = signature(body, timestamp: timestamp, token: token)
      request.body = body

      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT
      http.read_timeout = READ_TIMEOUT
      http.write_timeout = OPEN_TIMEOUT if http.respond_to?(:write_timeout=)
      http.max_retries = 0
      code = http.request(request).code.to_i
      warn_log("hub answered HTTP #{code}") unless code.between?(200, 299)
      code
    end

    # Armed by the test helpers, and always in a Rails test environment.
    def live_calls_refused? = ENV[NO_LIVE_CALLS_ENV].present? || current_rails_env.to_s == "test"

    # ---- signing (the hub verifies with the same code) ----------------------

    # "v1=<hex>": HMAC-SHA256 over "<timestamp>.<body>" keyed by the token.
    def signature(body, timestamp:, token:)
      "v1=#{OpenSSL::HMAC.hexdigest('SHA256', token.to_s, "#{timestamp}.#{body}")}"
    end

    # True when `presented` signs `body` at `timestamp` with `token`, and the
    # timestamp is within MAX_SKEW of `now`. Constant-time; false on any blank.
    def verify(body:, timestamp:, presented:, token:, now: Time.now)
      return false if token.to_s.strip.empty? || presented.to_s.empty? || timestamp.to_s !~ /\A\d{1,12}\z/
      return false if (now.to_i - timestamp.to_i).abs > MAX_SKEW

      expected = signature(body, timestamp: timestamp, token: token.to_s.strip)
      ActiveSupport::SecurityUtils.secure_compare(Digest::SHA256.hexdigest(expected), Digest::SHA256.hexdigest(presented.to_s))
    end

    # ---- the per-process throttle -------------------------------------------

    # Once per fingerprint per THROTTLE_WINDOW. #admit answers the count to send
    # (1, or 1 plus what was held back since the last send), or nil to hold back.
    class Throttle
      def initialize(window: THROTTLE_WINDOW, max_keys: THROTTLE_MAX_KEYS)
        @window = window
        @max_keys = max_keys
        @seen = {}
        @lock = Mutex.new
      end

      def admit(key, now = Time.now)
        @lock.synchronize do
          entry = @seen[key]
          if entry && now.to_f - entry[:sent_at] < @window
            entry[:held] += 1
            return nil
          end

          held = entry ? entry[:held] : 0
          prune(now) if @seen.size >= @max_keys
          @seen[key] = { sent_at: now.to_f, held: 0 }
          held + 1
        end
      end

      def reset! = @lock.synchronize { @seen.clear }

      private

      def prune(now)
        @seen.delete_if { |_, entry| now.to_f - entry[:sent_at] >= @window }
        @seen.shift while @seen.size >= @max_keys
      end
    end

    def throttle = (@throttle ||= Throttle.new)

    # ---- helpers ------------------------------------------------------------

    def qa?
      Studio.respond_to?(:qa_environment?) ? Studio.qa_environment? : %w[1 true].include?(ENV["QA_ENV"].to_s.downcase)
    end

    def current_rails_env
      defined?(Rails) && Rails.respond_to?(:env) ? Rails.env : ENV.fetch("RAILS_ENV", "development")
    end

    def warn_log(message)
      logger = defined?(Rails) && Rails.respond_to?(:logger) ? Rails.logger : nil
      logger&.warn("[studio-error-alerts] #{message}")
    end
  end
end
