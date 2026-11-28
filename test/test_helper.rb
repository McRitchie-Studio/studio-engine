# frozen_string_literal: true

require "bundler/setup"
require "minitest/autorun"

# No unit test may reach a speech-to-text vendor: Studio::VoiceTranscription's
# real adapter raises LiveCallAttempted before opening a socket while this is
# armed (a dummy-app test is armed by RAILS_ENV=test alone).
ENV["VOICE_NO_LIVE_CALLS"] = "1"
# Nor the hub: Studio::ErrorAlerts.deliver raises LiveCallAttempted for any
# host but this machine while this is armed (and always under RAILS_ENV=test).
ENV["STUDIO_ERROR_ALERTS_NO_LIVE_CALLS"] = "1"

# Load ActiveSupport for mattr_accessor, symbolize_keys, etc.
require "active_support"
require "active_support/concern"
require "active_support/core_ext/module/attribute_accessors"
require "active_support/core_ext/hash/keys"
require "active_support/core_ext/numeric/time"
require "active_support/core_ext/object/blank"

# Load the Studio module and pure-Ruby lib classes.
# We skip requiring "studio/engine" since that needs a full Rails app.
require_relative "../lib/studio/version"
require_relative "../lib/studio/public_file_version"
require_relative "../lib/studio/color_scale"
require_relative "../lib/studio/log_rotation"
require_relative "../lib/studio/geo"
require_relative "../lib/studio/geo/lookup"
require_relative "../lib/studio/environment_banner"
require_relative "../lib/studio/sidebar_sections"
require_relative "../lib/studio/icons"
require_relative "../lib/studio/site_footer"
require_relative "../lib/studio/booking"
require_relative "../lib/studio/marketing_kit"
require_relative "../lib/studio/navbar_links"
require_relative "../lib/studio/navbar_signed_out_cta"
require_relative "../lib/studio/navbar_slots"
require_relative "../lib/studio/navbar_account_sidebar"
require_relative "../lib/studio/navbar_identity"
require_relative "../lib/studio/navbar_wordmark"
require_relative "../lib/studio/navbar_brand"
require_relative "../lib/studio/loader"
require_relative "../lib/studio/auth_labels"
require_relative "../lib/studio/profile_sections"
require_relative "../lib/studio/voice_match"
require_relative "../lib/studio/voice_capture"
require_relative "../lib/studio/voice_transcription"
require_relative "../lib/studio/profile_image"
require_relative "../lib/studio/oauth_identity"
require_relative "../lib/studio/google_sign_in"
require_relative "../lib/studio/name_parts"
require_relative "../lib/studio/mail_sender"
require_relative "../lib/studio/session_fingerprint"
require_relative "../lib/studio/session_state"
require_relative "../lib/studio/theme_resolver"
require_relative "../lib/studio/ui_primitives"
require_relative "../lib/studio/type_scale"
# Studio::JsLiteral is referenced by engine PARTIALS, and test/views/*.rb render
# those partials through this helper — so it has to resolve here, not just in the
# dummy app. It requires action_view, which is why lib/studio/s3.rb had to stop
# guarding on a bare `defined?(Rails)`: see the note in s3_qa_environment_test.rb.
require_relative "../lib/studio/js_literal"
# Studio::JsIdentifier is its SIBLING and has the same reason to be here: engine
# partials call it at the top of every store-taking modal, so a partial rendered
# through this helper cannot resolve without it.
require_relative "../lib/studio/js_identifier"
# Studio::PartialBlock is called by the slot-taking modal partials (_host,
# _scoped_host, blocks/_card_header, blocks/_success_card), so a partial rendered
# through this helper needs it for the same reason as its two siblings above.
require_relative "../lib/studio/partial_block"
require_relative "../lib/studio/modals"
require_relative "../lib/studio/email"
require_relative "../lib/studio/email_smoke"
require_relative "../lib/studio/redis"
require_relative "../lib/studio/cable"

# Model-page protocol PORO. Lives under app/models (Zeitwerk-autoloaded in host
# apps so initializers can register models) but is dependency-free, so the
# pure-Ruby unit suite requires it directly.
require_relative "../app/models/studio/model_page"

# Define Studio module attributes without requiring the engine.
# This mirrors lib/studio.rb but avoids the Rails engine dependency.
module Studio
  mattr_accessor :app_name,            default: "Studio"
  mattr_accessor :session_key,         default: :user_id
  mattr_accessor :welcome_message,     default: ->(user) { "Welcome, #{user.display_name}!" }
  mattr_accessor :registration_params, default: [:name, :email, :password, :password_confirmation]
  mattr_accessor :configure_new_user,  default: ->(user) {}
  mattr_accessor :configure_sso_user,  default: ->(user) {}
  mattr_accessor :sso_logo,            default: nil
  mattr_accessor :wallet_address_method, default: nil
  mattr_accessor :theme_logos,         default: []
  mattr_accessor :sticky_table_headers, default: false
  mattr_accessor :page_header_self_styled, default: false
  mattr_accessor :smooth_load,          default: false
  # Mirrors lib/studio.rb (whose writer validates; the mirror does not).
  mattr_accessor :page_transition_direction, default: nil
  mattr_accessor :page_transition_style, default: :slide
  mattr_accessor :loader_overlay, default: true
  mattr_accessor :nav_spinner_min_ms,   default: 2500
  mattr_accessor :sidebar_sections,     default: []
  mattr_accessor :sidebar_geo_signpost, default: true
  # Mirrors lib/studio.rb (whose writer validates; the mirror does not).
  mattr_accessor :sidebar_style,        default: :default
  mattr_accessor :surface_style,        default: :default
  mattr_accessor :navbar_links,         default: []
  # Mirrors lib/studio.rb (whose writers validate; the mirror does not).
  mattr_accessor :navbar_user_name,     default: nil
  mattr_accessor :sign_in_label,        default: Studio::NavbarIdentity::DEFAULT_SIGN_IN_LABEL
  mattr_accessor :navbar_wordmark,      default: nil
  mattr_accessor :navbar_signed_out_cta, default: nil
  mattr_accessor :navbar_items,         default: []
  mattr_accessor :navbar_avatar_badge,  default: nil
  mattr_accessor :navbar_header_bars,   default: []
  mattr_accessor :navbar_menu_trigger,  default: nil
  mattr_accessor :navbar_account_sidebar, default: nil
  mattr_accessor :navbar_phone_name,    default: false
  mattr_accessor :navbar_name_in_rows,  default: false
  mattr_accessor :navbar_brand,         default: nil
  mattr_accessor :loader,               default: Studio::Loader.normalize(nil)
  mattr_accessor :navbar_root_hook,     default: false
  mattr_accessor :navbar_z_tier,        default: false
  # nil, NOT [] — nil means "the engine's standard profile page". The unit suite
  # asserts that distinction (test/lib/studio/profile_sections_test.rb), so this
  # mirror has to carry the real default rather than a convenient one.
  mattr_accessor :profile_sections,     default: nil
  mattr_accessor :draw_profile_routes,  default: true
  # Mirrors the session-drift accessors in lib/studio.rb. The pure-Ruby
  # SessionContext and Studio::SessionFingerprint suites read them.
  mattr_accessor :draw_session_routes,        default: false
  mattr_accessor :session_fingerprint_secret, default: nil
  # Mirrors the knowledge-layer accessors in lib/studio.rb.
  mattr_accessor :draw_knowledge_routes, default: false
  mattr_accessor :knowledge_agents,      default: []
  # Mirrors the agent-chat accessors in lib/studio.rb (Studio::AgentChat reads them).
  mattr_accessor :agent_chat_souls,   default: []
  mattr_accessor :agent_chat_hub_url, default: "https://mcritchie.studio"
  mattr_accessor :agent_chat_token,   default: nil
  mattr_accessor :agent_chat_verified_email, default: nil
  # Mirrors the geo accessors in lib/studio.rb. Studio::GeoHelper and
  # Studio::Geo::Lookup read them, so the unit suite needs them defined; tests
  # that depend on a specific value set it explicitly and restore it.
  mattr_accessor :geo_home_country, default: "US"
  mattr_accessor :geo_default_banned_countries, default: []
  mattr_accessor :geo_default_banned_subdivisions, default: []
  mattr_accessor :geo_fail_closed, default: true
  mattr_accessor :geo_ttl, default: 24.hours
  mattr_accessor :geo_retry_ttl, default: 5.minutes
  mattr_accessor :geo_development_region, default: nil
  mattr_accessor :geo_simulated_region, default: nil
  # Mirrors lib/studio.rb. The admin dropdown asks Studio.geo_blocking_enabled?,
  # so the mirror carries the accessor AND the predicate — nil means "read
  # ENABLE_GEO_BLOCKING", which is what the real one does.
  mattr_accessor :geo_blocking_enabled, default: nil

  def self.geo_blocking_enabled?
    return !!geo_blocking_enabled unless geo_blocking_enabled.nil?

    %w[1 true yes on].include?(ENV["ENABLE_GEO_BLOCKING"].to_s.strip.downcase)
  end

  mattr_accessor :geo_ip_provider, default: :ipinfo_io
  mattr_accessor :geo_ip_api_key, default: nil
  mattr_accessor :geo_lookup_timeout, default: 3
  mattr_accessor :geo_cache_ttl, default: 24.hours
  # Mirrors lib/studio.rb, which deliberately EXCLUDES :wallet — the base template
  # is web2 and web3 is an opt-in bolt-on. Studio::OauthIdentity gates the orphan
  # guard on this, so the unit suite needs it defined; the tests that depend on a
  # specific value (a wallet app included) set it explicitly and restore it in
  # teardown.
  mattr_accessor :auth_methods,         default: %i[magic_link google]
  mattr_accessor :voice_profile,        default: false
  mattr_accessor :voice_embedder,       default: "wespeaker"
  # Mirrors the transcription accessors in lib/studio.rb (Studio::VoiceTranscription).
  mattr_accessor :voice_transcription,   default: false
  mattr_accessor :voice_transcriber,     default: nil
  mattr_accessor :voice_openai_api_key,  default: nil
  mattr_accessor :voice_transcribe_model, default: "gpt-4o-transcribe"
  mattr_accessor :voice_transcribe_fallback_model, default: "whisper-1"
  mattr_accessor :voice_transcribe_language, default: "en"
  mattr_accessor :voice_transcribe_deadline, default: 25
  mattr_accessor :voice_takes_rate_limit, default: { to: 20, within: 600 }

  # READ from lib/studio.rb rather than restated. This mirror block is
  # hand-maintained, and a restated number here would be a second definition of
  # the very constant that exists to stop first-name caps from drifting — the
  # view suite asserts the form's maxlength against this value, so a stale mirror
  # would go green while the real page rendered a different limit.
  FIRST_NAME_MAX_LENGTH =
    begin
      source = File.read(File.expand_path("../lib/studio.rb", __dir__))
      captured = source[/^\s*FIRST_NAME_MAX_LENGTH\s*=\s*(\d+)/, 1]
      raise "FIRST_NAME_MAX_LENGTH not found in lib/studio.rb — the mirror is stale" if captured.nil?

      captured.to_i
    end

  mattr_accessor :theme_primary,  default: "#8E82FE"
  mattr_accessor :theme_dark,     default: "#1A1535"
  mattr_accessor :theme_light,    default: "#f8fafc"
  mattr_accessor :theme_success,  default: "#367E3A"
  mattr_accessor :theme_warning,  default: "#FF7C47"
  mattr_accessor :theme_danger,   default: "#EF4444"
  mattr_accessor :theme_accent,   default: "#F72585"
  # Mirrors lib/studio.rb: the type scale bases and weights (Studio::TypeScale).
  mattr_accessor :type_base,           default: 16
  mattr_accessor :type_dense_base,     default: 14
  mattr_accessor :type_display_weight, default: 800
  mattr_accessor :type_text_weight,    default: 400
  mattr_accessor :mailer_from, default: nil
  # Mirrors lib/studio.rb: unset, the sender is "<app_name> <team@...>".
  mattr_writer :resend_mailer_from, default: nil

  def self.resend_mailer_from
    value = @@resend_mailer_from
    value.nil? || value.to_s.strip.empty? ? default_mailer_from : value
  end

  def self.default_mailer_from
    Studio::MailSender.default_for(app_name)
  end
  mattr_accessor :local_email_capture, default: nil

  # S3 / object storage. s3_key_prefix is the optional key namespace inside the
  # bucket, so a satellite app can share an existing bucket (see lib/studio/s3.rb).
  mattr_accessor :s3_bucket_prefix, default: nil
  mattr_accessor :s3_region,        default: "us-east-2"
  mattr_accessor :s3_key_prefix,    default: nil
  # S3-compatible endpoint (Cloudflare R2); mirrors lib/studio.rb. nil = AWS.
  mattr_accessor :s3_endpoint,          default: nil
  mattr_accessor :s3_access_key_id,     default: nil
  mattr_accessor :s3_secret_access_key, default: nil
  mattr_accessor :s3_public_url,        default: nil
  mattr_accessor :s3_production_public_url, default: nil

  def self.configure
    yield self
  end

  def self.sidebar_sections_for(view)
    SidebarSections.resolve(sidebar_sections, view)
  end

  def self.navbar_links_for(view)
    NavbarLinks.resolve(navbar_links, view)
  end

  def self.navbar_signed_out_cta_for(view)
    NavbarSignedOutCta.resolve(navbar_signed_out_cta, view)
  end

  def self.navbar_items_for(view)
    NavbarSlots.resolve_items(navbar_items, view)
  end

  def self.navbar_avatar_badge_for(view)
    NavbarSlots.resolve_badge(navbar_avatar_badge, view)
  end

  def self.navbar_user_name_for(user, view = nil)
    NavbarIdentity.user_name(user, view, config: navbar_user_name)
  end

  # Mirrors lib/studio.rb — Studio::ProfileSections and Studio::OauthIdentity both
  # gate on these, so the pure-Ruby suite needs them defined.
  PASSWORD_USER_INSTANCE_METHODS = %i[authenticate].freeze

  def self.auth_method?(method)
    auth_methods.include?(method.to_sym)
  end

  def self.password_login_available?
    auth_method?(:password) && user_supports_password?
  end

  def self.user_supports_password?
    return false unless defined?(::User) && ::User.respond_to?(:instance_methods)

    PASSWORD_USER_INSTANCE_METHODS.all? { |m| ::User.instance_methods.include?(m) }
  rescue StandardError
    false
  end

  def self.default_profile_sections
    ProfileSections.defaults
  end

  def self.profile_sections_for(view, page: nil)
    ProfileSections.resolve(profile_sections, view, page: page)
  end

  def self.mailer_from_for_transport(env: ENV, ses_from: nil, resend_from: nil)
    env_value(env, "RESEND_MAILER_FROM") || resend_from || resend_mailer_from
  end

  def self.marketing_from_for_transport(env: ENV, ses_from: nil, resend_from: nil)
    env_value(env, "RESEND_MARKETING_FROM") ||
      env_value(env, "RESEND_MAILER_FROM") ||
      resend_from ||
      resend_mailer_from
  end

  def self.env_value(env, key)
    value = env[key]
    value if value && !value.to_s.strip.empty?
  end

  def self.local_email_capture?
    return !!local_email_capture unless local_email_capture.nil?

    env_truthy?(ENV["LOCAL_EMAIL_CAPTURE"]) || env_truthy?(ENV["AGENT_WORKTREE"])
  end

  def self.user_wallet_address(user)
    return nil unless user

    [wallet_address_method, :wallet_address, :solana_address].compact.each do |method|
      next unless user.respond_to?(method)

      value = user.public_send(method)
      return value if value && !(value.respond_to?(:empty?) && value.empty?)
    end

    nil
  end

  def self.theme_config
    {
      primary: theme_primary,
      dark:    theme_dark,
      light:   theme_light,
      success: theme_success,
      warning: theme_warning,
      danger:  theme_danger,
      accent:  theme_accent
    }.compact
  end

  def self.env_truthy?(value)
    %w[1 true yes on].include?(value.to_s.strip.downcase)
  end
end
