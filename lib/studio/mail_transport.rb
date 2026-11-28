# frozen_string_literal: true

module Studio
  class MailTransport
    Result = Struct.new(:transport, :delivery_method, :message, keyword_init: true)

    # What the app's last configure! chose (its initializer runs it at boot), or
    # nil when the app never called it. Read by #status, which the hub's
    # front-door probe sees through GET /_studio/health_report and the boot
    # alert reads in production (Studio::ErrorAlerts).
    NOT_CONFIGURED = "no transactional transport configured"
    LOOPBACK_SMTP_HOSTS = ["", "localhost", "127.0.0.1", "::1"].freeze

    class << self
      attr_accessor :last_result

      # { configured:, transport:, delivery_method: } for the running app.
      # `configured` is false when the mail would go nowhere real: configure!
      # chose no transport AND ActionMailer still points at the Rails default
      # SMTP on localhost (every magic link then dies on ECONNREFUSED :25), or
      # the method cannot deliver at all (:test, :file). An app that set its own
      # deliverable method (Postmark, a real SMTP host) counts as configured.
      def status(action_mailer: defined?(ActionMailer) ? ActionMailer::Base : nil, result: last_result)
        method = action_mailer&.delivery_method
        transport = result&.transport
        configured =
          if transport == :resend then true
          elsif method.nil? then false
          else deliverable_method?(method, action_mailer)
          end
        { configured: configured, transport: (transport || :unknown).to_s, delivery_method: method.to_s }
      end

      def configure!(env: ENV,
                     rails_env: defined?(Rails) && Rails.respond_to?(:env) ? Rails.env : "development",
                     action_mailer: defined?(ActionMailer) ? ActionMailer::Base : nil,
                     logger: defined?(Rails) && Rails.respond_to?(:logger) ? Rails.logger : nil,
                     mailer_from: defined?(Studio) && Studio.respond_to?(:mailer_from) ? Studio.mailer_from : nil,
                     resend_loader: method(:load_resend!),
                     resend_configurer: method(:configure_resend!))
        raise ArgumentError, "action_mailer is required" unless action_mailer

        if rails_env.to_s == "test"
          return self.last_result = Result.new(transport: :test, delivery_method: action_mailer.delivery_method,
                                               message: "test environment skipped")
        end

        selected = env["MAIL_TRANSPORT"].to_s.downcase

        # SES was retired with AWS on 2026-10-10 (no IAM users, no SES
        # identities), so MAIL_TRANSPORT=ses no longer selects anything. It
        # warns and falls through to Resend exactly like an unset value, so a
        # stale config var never stops mail.
        if selected == "ses"
          log(logger, :warn, "[mail] MAIL_TRANSPORT=ses is no longer supported (SES retired) - using Resend when RESEND_API_KEY is set")
        elsif present?(selected) && selected != "resend"
          log(logger, :warn, "[mail] unknown MAIL_TRANSPORT=#{selected.inspect} - keeping fallback transport")
        end

        if present?(env["RESEND_API_KEY"])
          resend_loader.call
          resend_configurer.call(env["RESEND_API_KEY"])
          action_mailer.delivery_method = :resend
          log(logger, :info, "[mail] transport=Resend from=#{mailer_from}")
          return self.last_result = Result.new(transport: :resend, delivery_method: action_mailer.delivery_method,
                                               message: "Resend active")
        end

        self.last_result = Result.new(transport: :default, delivery_method: action_mailer.delivery_method,
                                      message: NOT_CONFIGURED)
      end

      def load_resend!
        require "resend"
      end

      def configure_resend!(api_key)
        Resend.api_key = api_key
      end

      private

      def deliverable_method?(method, action_mailer)
        case method.to_sym
        when :test, :file then false
        when :smtp
          settings = action_mailer.respond_to?(:smtp_settings) ? action_mailer.smtp_settings.to_h : {}
          address = (settings[:address] || settings["address"] || "localhost").to_s.strip.downcase
          !LOOPBACK_SMTP_HOSTS.include?(address)
        else true
        end
      end

      def present?(value)
        !value.to_s.strip.empty?
      end

      def log(logger, level, message)
        return unless logger

        logger.public_send(level, message)
      end
    end
  end
end
