module Studio
  class EmailDeliveryJob < (defined?(::ApplicationJob) ? ::ApplicationJob : ActiveJob::Base)
    queue_as :mailers

    # A failed send is an ErrorLog row before it re-raises. An app with no
    # worker runs this on the :async adapter, which only logs the raise; without
    # the row a dead mail transport (every magic link failing) left no trace
    # anyone reads. The row also raises the hub's front-door alert
    # (Studio::ErrorAlerts, category magic_link_delivery).
    def perform(id)
      Studio::EmailDelivery.find_by(id: id)&.deliver_now!
    rescue StandardError => e
      begin
        ErrorLog.capture!(e) if defined?(::ErrorLog) && ::ErrorLog.respond_to?(:capture!)
      rescue StandardError => log_error
        Rails.logger.warn("[Studio::EmailDeliveryJob] could not log the failed send: #{log_error.class}")
      end
      raise
    end
  end
end
