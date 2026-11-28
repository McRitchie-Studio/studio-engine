# frozen_string_literal: true

require_relative "../../test_helper"
require_relative "../../../lib/studio/health_report"
require_relative "../../../lib/studio/mail_transport"
require_relative "../../../lib/studio/error_alerts"
require "socket"

# [unit] Studio::ErrorAlerts: the classification (front door or not), the
# fingerprint, the per-process hourly throttle with its count, the HMAC
# signature the hub verifies, the boot check, and the signed POST itself
# (against a loopback server: no live call leaves this machine).
class ErrorAlertsTest < Minitest::Test
  EA = Studio::ErrorAlerts
  TOKEN = "hub-pull-token-0123456789"
  NOW = Time.utc(2026, 11, 28, 18, 0, 0)
  FakeMailer = Struct.new(:delivery_method, :smtp_settings)

  def setup
    @saved = %i[error_alerts_enabled error_alerts_sink error_alerts_app_slug app_name].to_h { |k| [k, Studio.public_send(k)] }
    @saved_token = Studio.class_variable_get(:@@health_report_token)
    @saved_off = ENV.delete(EA::OFF_ENV)
    # RAILS_ENV=test is what makes the sink run inline (no thread to race).
    @saved_rails_env = ENV.fetch("RAILS_ENV", nil)
    ENV["RAILS_ENV"] = "test"
    Studio.health_report_token = TOKEN
    Studio.app_name = "Commercial Welding"
    Studio.error_alerts_app_slug = nil
    @sent = []
    Studio.error_alerts_sink = ->(payload) { @sent << payload }
    Studio.error_alerts_enabled = true
    EA.throttle.reset!
    Studio::MailTransport.last_result = nil
  end

  def teardown
    @saved.each { |k, v| Studio.public_send(:"#{k}=", v) }
    Studio.health_report_token = @saved_token
    @saved_off ? ENV[EA::OFF_ENV] = @saved_off : ENV.delete(EA::OFF_ENV)
    @saved_rails_env ? ENV["RAILS_ENV"] = @saved_rails_env : ENV.delete("RAILS_ENV")
    Studio::MailTransport.last_result = nil
    EA.throttle.reset!
  end

  # --- classification --------------------------------------------------------

  def test_a_refused_smtp_socket_in_the_email_job_is_a_magic_link_front_door_failure
    kind, category = EA.classify(error_class: "Errno::ECONNREFUSED", message: "Connection refused - connect(2) for \"localhost\" port 25",
                                 backtrace: ["/gems/net-smtp-0.5.0/lib/net/smtp.rb:663:in `connect'"],
                                 context: { "job" => "Studio::EmailDeliveryJob", "mailer_action" => "UserMailer#magic_link" })

    assert_equal %w[front_door magic_link_delivery], [kind, category]
  end

  def test_a_transport_failure_counts_even_for_a_non_sign_in_mail_because_it_kills_every_mail
    assert_equal "magic_link_delivery",
                 EA.classify(error_class: "Net::SMTPAuthenticationError", message: "535",
                             context: { "job" => "Studio::EmailDeliveryJob", "mailer_action" => "NewsletterMailer#weekly" }).last
  end

  def test_a_template_bug_in_a_newsletter_mail_is_an_ordinary_error
    assert_equal %w[error error],
                 EA.classify(error_class: "ActionView::Template::Error", message: "undefined method",
                             context: { "job" => "Studio::EmailDeliveryJob", "mailer_action" => "NewsletterMailer#weekly" })
  end

  def test_sign_in_failures_are_front_door_by_controller_path_class_or_frame
    assert_equal "sign_in", EA.classify(error_class: "RuntimeError", context: { "controller" => "SessionsController" }).last
    assert_equal "sign_in", EA.classify(error_class: "RuntimeError", context: { "path" => "/auth/google_oauth2/callback" }).last
    assert_equal "sign_in", EA.classify(error_class: "ActionController::InvalidAuthenticityToken").last
    assert_equal "sign_in", EA.classify(error_class: "KeyError",
                                        backtrace: ["app/controllers/concerns/studio/link_consumption.rb:40:in `consume'"]).last
  end

  def test_an_error_anywhere_else_is_an_ordinary_error
    assert_equal %w[error error],
                 EA.classify(error_class: "NoMethodError", message: "undefined method `x'",
                             backtrace: ["app/models/order.rb:12"], context: { "controller" => "OrdersController", "path" => "/orders" })
  end

  # --- fingerprint and scrub ---------------------------------------------------

  def test_the_fingerprint_ignores_ids_and_addresses_but_not_the_class
    a = EA.alert_fingerprint(app: "cw", category: "error", error_class: "KeyError", message: "user 12 ann@example.com")
    b = EA.alert_fingerprint(app: "cw", category: "error", error_class: "KeyError", message: "user 99 bob@example.com")
    c = EA.alert_fingerprint(app: "cw", category: "error", error_class: "IndexError", message: "user 12 ann@example.com")

    assert_equal a, b
    refute_equal a, c
  end

  def test_the_context_carries_the_route_never_a_live_link_token
    request = Struct.new(:path, :request_method, :route_uri_pattern).new("/l/PP-PDbEj5V3-aNh4", "POST", "/l/:token(.:format)")
    controller = Struct.new(:request, :action_name).new(request, "consume")
    context = EA.context_for(controller: controller)
    assert_equal "/l/:token", context["path"]
    assert_equal %w[front_door sign_in], EA.classify(error_class: "RuntimeError", context: context)
  end

  def test_scrub_drops_addresses_and_long_tokens
    assert_equal "no account for [email] token [redacted]",
                 EA.scrub("no account for ann@example.com token #{'a' * 40}")
  end

  # --- switches ------------------------------------------------------------------

  def test_auto_mode_sends_only_from_production_outside_qa_with_a_token
    Studio.error_alerts_enabled = nil

    assert EA.enabled?(rails_env: "production", env: {})
    refute EA.enabled?(rails_env: "development", env: {})
    refute EA.enabled?(rails_env: "production", env: { "STUDIO_ERROR_ALERTS" => "off" })
    Studio.health_report_token = nil
    Studio.error_alerts_sink = nil
    with_env("STUDIO_HEALTH_TOKEN" => nil) { refute EA.enabled?(rails_env: "production", env: {}) }
  end

  def test_the_app_slug_defaults_to_the_app_name_parameterized
    assert_equal "commercial-welding", EA.app_slug
    Studio.error_alerts_app_slug = "cw"

    assert_equal "cw", EA.app_slug
  end

  # --- throttle --------------------------------------------------------------------

  def test_the_throttle_admits_once_an_hour_and_carries_the_held_back_count
    t = EA::Throttle.new(window: 3600)

    assert_equal 1, t.admit("k", NOW)
    assert_nil t.admit("k", NOW + 60)
    assert_nil t.admit("k", NOW + 120)
    assert_equal 1, t.admit("other", NOW + 120), "each fingerprint has its own hour"
    assert_equal 3, t.admit("k", NOW + 3600), "the next send carries the two held back plus itself"
  end

  def test_the_throttle_stays_bounded
    t = EA::Throttle.new(window: 3600, max_keys: 3)
    5.times { |i| t.admit("k#{i}", NOW) }

    assert_operator t.instance_variable_get(:@seen).size, :<=, 3
  end

  # --- report ------------------------------------------------------------------------

  def test_report_exception_builds_the_contract_payload_and_dedupes
    error = Errno::ECONNREFUSED.new("connect(2) for localhost port 25")
    error.set_backtrace(["/gems/net-smtp-0.5.0/lib/net/smtp.rb:663"])
    context = { "job" => "Studio::EmailDeliveryJob", "mailer_action" => "UserMailer#magic_link" }

    EA.report_exception(error, context: context, now: NOW)
    EA.report_exception(error, context: context, now: NOW + 10)

    payload = @sent.sole
    assert_equal %i[schema app app_name engine_version environment kind category alert_fingerprint count occurred_at
                    error_class message backtrace context error_log_slug mail_transport], payload.keys
    assert_equal "commercial-welding", payload[:app]
    assert_equal "front_door", payload[:kind]
    assert_equal "magic_link_delivery", payload[:category]
    assert_equal 1, payload[:count]
    assert_equal "Errno::ECONNREFUSED", payload[:error_class]
    assert_equal NOW.iso8601, payload[:occurred_at]
  end

  def test_report_never_raises_and_sends_nothing_when_disabled
    Studio.error_alerts_enabled = false

    assert_nil EA.report_exception(RuntimeError.new("x"), context: {}, now: NOW)
    Studio.error_alerts_enabled = true
    Studio.error_alerts_sink = ->(_) { raise "sink down" }

    EA.report_exception(RuntimeError.new("y"), context: {}, now: NOW) # no raise
    assert_empty @sent
  end

  # --- boot check -----------------------------------------------------------------------

  def test_a_boot_with_mail_going_to_localhost_raises_mail_transport_missing
    Studio::MailTransport.configure!(env: {}, rails_env: "production", action_mailer: FakeMailer.new(:smtp, {}),
                                     resend_loader: -> {}, resend_configurer: ->(_) {})
    status = Studio::MailTransport.status(action_mailer: FakeMailer.new(:smtp, {}))

    refute status[:configured]
    payload = EA.boot_check!(status: status, now: NOW)

    assert_equal "mail_transport_missing", payload[:category]
    assert_equal "front_door", payload[:kind]
    assert_includes payload[:message], "no transactional transport configured"
  end

  def test_a_boot_with_resend_raises_nothing
    Studio::MailTransport.configure!(env: { "RESEND_API_KEY" => "rk_test" }, rails_env: "production",
                                     action_mailer: FakeMailer.new(:smtp, {}), resend_loader: -> {}, resend_configurer: ->(_) {})

    assert Studio::MailTransport.status(action_mailer: FakeMailer.new(:resend, {}))[:configured]
    assert_nil EA.boot_check!(status: Studio::MailTransport.status(action_mailer: FakeMailer.new(:resend, {})), now: NOW)
    assert_empty @sent
  end

  def test_mail_status_counts_a_real_smtp_host_and_refuses_test_and_file
    assert Studio::MailTransport.status(action_mailer: FakeMailer.new(:smtp, { address: "smtp.postmarkapp.com" }), result: nil)[:configured]
    refute Studio::MailTransport.status(action_mailer: FakeMailer.new(:test, {}), result: nil)[:configured]
    refute Studio::MailTransport.status(action_mailer: FakeMailer.new(:file, {}), result: nil)[:configured]
    assert_equal "unknown", Studio::MailTransport.status(action_mailer: FakeMailer.new(:smtp, {}), result: nil)[:transport]
  end

  # --- signing ----------------------------------------------------------------------------

  def test_the_signature_verifies_and_refuses_tamper_skew_and_a_wrong_token
    body = '{"app":"cw"}'
    ts = NOW.to_i.to_s
    sig = EA.signature(body, timestamp: ts, token: TOKEN)

    assert EA.verify(body: body, timestamp: ts, presented: sig, token: TOKEN, now: NOW + 30)
    refute EA.verify(body: '{"app":"xx"}', timestamp: ts, presented: sig, token: TOKEN, now: NOW)
    refute EA.verify(body: body, timestamp: ts, presented: sig, token: "other-token", now: NOW)
    refute EA.verify(body: body, timestamp: ts, presented: sig, token: TOKEN, now: NOW + EA::MAX_SKEW + 1)
    refute EA.verify(body: body, timestamp: "", presented: sig, token: TOKEN, now: NOW)
    refute EA.verify(body: body, timestamp: ts, presented: sig, token: "", now: NOW)
  end

  # --- delivery --------------------------------------------------------------------------------

  def test_deliver_posts_a_signed_body_the_hub_can_verify
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    captured = {}
    thread = Thread.new do
      client = server.accept
      head = +""
      head << client.gets until head.end_with?("\r\n\r\n")
      length = head[/content-length: (\d+)/i, 1].to_i
      captured[:head] = head
      captured[:body] = client.read(length)
      client.write("HTTP/1.1 202 Accepted\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
      client.close
    end

    code = EA.deliver({ app: "commercial-welding", kind: "error" }, hub_url: "http://127.0.0.1:#{port}", token: TOKEN, now: NOW)
    thread.join(5)

    assert_equal 202, code
    assert_match %r{\APOST /api/v1/error_alerts HTTP/1.1}, captured[:head]
    assert_match(/x-studio-app: commercial-welding/i, captured[:head])
    sig = captured[:head][/x-studio-signature: (\S+)/i, 1]
    ts = captured[:head][/x-studio-timestamp: (\d+)/i, 1]
    assert EA.verify(body: captured[:body], timestamp: ts, presented: sig, token: TOKEN, now: NOW)
    refute_includes captured[:head], TOKEN, "the token signs; it never travels"
  ensure
    server&.close
  end

  def test_deliver_refuses_a_live_host_while_the_guard_is_armed
    assert_raises(EA::LiveCallAttempted) { EA.deliver({ app: "x" }, hub_url: "https://mcritchie.studio", token: TOKEN) }
  end

  private

  def with_env(pairs)
    saved = pairs.keys.to_h { |k| [k, ENV.fetch(k, nil)] }
    pairs.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    yield
  ensure
    saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end
end
