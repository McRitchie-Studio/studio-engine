module Studio
  class EmailDelivery < ApplicationRecord
    self.table_name = "studio_email_deliveries"

    belongs_to :user, optional: true

    scope :unsent, -> { where(sent: false) }
    scope :recent, -> { order(created_at: :desc) }

    def self.available?
      connection.data_source_exists?(table_name)
    rescue ActiveRecord::ActiveRecordError, NoMethodError
      false
    end

    def self.deliver(mailer, action, *args, to:, user: nil, **kwargs)
      record = create!(
        mailer: mailer.to_s,
        action: action.to_s,
        email_key: "#{mailer}##{action}",
        to: to.to_s,
        user: user,
        args: ActiveJob::Arguments.serialize(args),
        kwargs: ActiveJob::Arguments.serialize([kwargs]).first
      )
      Studio::EmailDeliveryJob.perform_later(record.id) unless Studio.local_email_capture?
      record
    end

    def deliver_now!
      return if sent?
      return update!(error: "local email capture enabled; not sent") if Studio.local_email_capture?

      pos = ActiveJob::Arguments.deserialize(args)
      kw = ActiveJob::Arguments.deserialize([kwargs]).first.symbolize_keys
      message = mailer.constantize.public_send(action, *pos, **kw).deliver_now
      update!({ sent: true, sent_at: Time.current, error: nil }.merge(provider_message_id_from(message)))
    rescue StandardError => e
      update(error: e.message.to_s.first(500))
      raise
    end

    # True once the host has run AddProviderMessageIdToStudioEmailDeliveries.
    # A host that has not still delivers; its rows just keep no provider id.
    def self.provider_message_id?
      column_names.include?("provider_message_id")
    rescue ActiveRecord::ActiveRecordError
      false
    end

    def self.resend_unsent!
      unsent.find_each { |delivery| Studio::EmailDeliveryJob.perform_later(delivery.id) }
    end

    private

    # Resend's mailer sets message_id to Resend's own id, the data.email_id its
    # webhooks send. Only that id is the provider's: under SMTP or :test the
    # Mail gem generates one locally, which no provider event names, so those
    # rows keep NULL. A mailer that returns no message keeps NULL too.
    #
    # The column guard matters: a write to a missing column would raise AFTER
    # the mail left, leave sent false, and resend_unsent! would send it again.
    def provider_message_id_from(message)
      return {} unless self.class.provider_message_id?

      { provider_message_id: (message.message_id.presence if resend_message?(message)) }
    end

    def resend_message?(message)
      defined?(Resend::Mailer) &&
        message.respond_to?(:delivery_method) && message.delivery_method.is_a?(Resend::Mailer) &&
        message.respond_to?(:message_id)
    end
  end
end
