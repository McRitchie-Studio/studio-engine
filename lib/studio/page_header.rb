# frozen_string_literal: true

module Studio
  # studio/_page_header's Ruby: whether a row is self-styled (self_styled?).
  module PageHeader
    class << self
      # Whether this view's rows bring their own CSS and script (config.page_header_self_styled,
      # docs/PAGE_HEADER.md, "In a plain-CSS app"): true, false, or a callable that receives
      # the view. Anything truthy is true.
      def self_styled?(view, setting = Studio.page_header_self_styled)
        setting = setting.call(view) if setting.respond_to?(:call)
        setting ? true : false
      end

      # INERT. actions_html is gone (task engine-deprecation-ledger), so nothing calls
      # these. Consumer tests still stub them, and Minitest cannot stub a missing method.
      # They go at the config/deprecations.yml expiry.
      def warning_enabled?(**) = false

      def deprecate_actions_html(**) = false
    end
  end
end
