# What this file and lib/studio/* call at REQUIRE time, required here rather
# than left to the host. `15.minutes` and `24.hours` below are evaluated the
# moment `require "studio"` runs, which is Bundler.require in the host's
# config/application.rb, BEFORE Rails' :load_active_support initializer pulls in
# any core extension. A host on `rails/all` happens to have them already (the
# ActiveRecord and ActiveJob railties load them); a host with no ActiveRecord
# does not, and its boot died on `Integer#minutes` until it required
# active_support/core_ext/integer/time itself. A gem requires what it uses.
# test/integration/footer_only_consumer_test.rb boots that host.
require "active_support"
require "active_support/core_ext/module/attribute_accessors"
require "active_support/core_ext/numeric/time"
require "active_support/core_ext/integer/time"
require "studio/version"
require "studio/roles"
require "studio/local_path"
require "studio/public_file_version"
require "studio/component_gallery"
require "studio/log_rotation"
require "studio/ip_locations"
require "studio/geo"
require "studio/geo/lookup"
require "studio/link_preview"
require "studio/engine"
require "studio/tailwind_entry"
require "studio/node_tooling"
require "studio/color_scale"
require "studio/environment_banner"
require "studio/theme_resolver"
require "studio/ui_primitives"
require "studio/type_scale"
require "studio/js_literal"
require "studio/js_identifier"
require "studio/hold_button"
require "studio/partial_block"
require "studio/modals"
require "studio/sidebar_sections"
require "studio/icons"
require "studio/site_footer"
require "studio/marketing_kit"
require "studio/booking"
require "studio/navbar_links"
require "studio/navbar_signed_out_cta"
require "studio/navbar_slots"
require "studio/navbar_account_sidebar"
require "studio/navbar_identity"
require "studio/navbar_wordmark"
require "studio/navbar_brand"
require "studio/loader"
require "studio/tricks"
require "studio/auth_labels"
require "studio/profile_sections"
require "studio/profile_image"
require "studio/voice_match"
require "studio/voice_capture"
require "studio/voice_transcription"
require "studio/oauth_identity"
require "studio/google_sign_in"
require "studio/newsletter"
require "studio/health_report"
require "studio/error_alerts"
require "studio/tool_session"
require "studio/agent_chat"
require "studio/username_generator"
require "studio/public_user"
require "studio/name_parts"
require "studio/mail_sender"
require "studio/s3"
require "studio/storage"
require "studio/image_cache"
require "studio/host_schema"
require "studio/link_token"
require "studio/link_resolution"
require "studio/session_fingerprint"
require "studio/session_state"
require "studio/email"
require "studio/email_image_generator"
require "studio/email_smoke"
require "studio/mail_transport"
require "studio/redis"
require "studio/cable"
require "studio/connections"
require "studio/connections/stand_in"
require "studio/integrations"
require "studio/integrations/quickbooks"
require "studio/integrations/egnyte"
require "studio/integrations/microsoft_365"
require "studio/survey"
require "studio/survey/breakdown"
require "studio/survey/export"
require "studio/crumbs"
require "studio/page_header"
require "studio/exceptions_app"

module Studio
  mattr_accessor :app_name,            default: "Studio"
  mattr_accessor :session_key,         default: :user_id
  mattr_accessor :welcome_message,     default: ->(user) { "Welcome, #{user.display_name}!" }
  mattr_accessor :registration_params, default: [:name, :email, :password, :password_confirmation]
  mattr_accessor :configure_new_user,  default: ->(user) {}
  mattr_accessor :configure_sso_user,  default: ->(user) {}

  # Called after a newsletter subscribe or unsubscribe on /profile, so a host can
  # react without the engine knowing anything about what it does.
  #
  # THE REASON THIS EXISTS, stated concretely: turf-monster pays a 25-seed welcome
  # bonus on-chain, gated on `first_newsletter_join?` — literally
  # `joined_email_list_at.nil?`. The engine's subscribe action sets that column
  # and told nobody, so a subscribe from /profile granted no seeds AND made the
  # once-ever bonus unclaimable forever. Turf had to hold the row off its profile
  # page entirely. This is what lets it come back.
  #
  #   Studio.after_newsletter_change = lambda do |user, subscribed:, first_join:|
  #     GrantWelcomeSeeds.call(user) if subscribed && first_join
  #   end
  #
  # `first_join:` is computed BEFORE the write, because the write is what sets the
  # column — asking afterwards always answers false.
  #
  # A raising callback CANNOT undo the subscription: the subscription is the
  # durable fact and the reaction is not. Turf's grant goes over RPC to a chain
  # that is sometimes unreachable, and a failed bonus must not cost someone their
  # place on the mailing list.
  mattr_accessor :after_newsletter_change, default: ->(_user, subscribed:, first_join:) {}
  mattr_accessor :sso_logo,            default: nil
  mattr_accessor :wallet_address_method, default: nil

  # The statement a wallet signs, and the line the human reads inside Phantom.
  # Deliberately DERIVED rather than configured: "Sign in to Turf Monster" was
  # turf-monster's literal before the mobile deep link was promoted, and
  # app_name reproduces it byte for byte, so nothing that was already signed
  # changed. Safe to vary because the server does NOT verify this text — see
  # Solana::SessionAuth#verify_solana_signature!, which checks the nonce, the
  # host, and the OPSEC-005 User-ID binding, and nothing else about the message.
  # UNVERIFIED IS NOT UNCONSTRAINED. Solana::AuthVerifier reads the nonce with a
  # FIRST-MATCH /Nonce: (\w+)/ and the statement is interpolated ABOVE the real
  # nonce line, so a statement containing "Nonce: something" would be read as the
  # nonce and fail every verify. Not an attack surface (this is app config, never
  # user input) but a real constraint on what may be put here.
  # Both the deep-link partial and the callback view read THIS, so they cannot
  # drift; the callback rebuilds the signed message to post for verification, so
  # a drift between them would fail every mobile sign-in.
  mattr_accessor :wallet_sign_in_statement_builder,
                 default: -> { "Sign in to #{Studio.app_name}" }

  def self.wallet_sign_in_statement
    wallet_sign_in_statement_builder.call
  end

  # The Phantom callback's on-page debug sink. DEFAULTS TO OFF, and the default
  # is the point: that sink printed the dapp x25519 SECRET KEY to the page and
  # the console on every mobile sign-in. A capability that leaks a signing key
  # must be opted INTO, never defaulted on and switched off per environment.
  #
  # Rails.env.production? is the wrong predicate here and that is why this is a
  # lambda rather than an env check: a Heroku QA dyno runs RAILS_ENV=production,
  # so an env test would take QA's debugging away. turf-monster restores exactly
  # what it had with:
  #
  #     config.wallet_debug_sink = -> { !AppFlags.live_production? }
  #
  # The callback treats an absent sink as "debug off" and stays null-safe, so
  # turning this off can never break sign-in.
  mattr_accessor :wallet_debug_sink, default: -> { false }

  def self.wallet_debug_sink? = wallet_debug_sink.call
  mattr_accessor :theme_logos,         default: []
  mattr_accessor :sticky_table_headers, default: false

  # ---- The self-styled page header ------------------------------------------
  # For an app that does not build the engine's Tailwind layer (a plain-CSS app,
  # such as rantly): studio/_page_header then brings its own scoped CSS and the
  # small script for its stuck bar and its Links menu, once per page, as the site
  # footer does (docs/PAGE_HEADER.md, "In a plain-CSS app"). true, false (the
  # default: the row renders exactly as it always has, for a Tailwind app), or a
  # callable that receives the view.
  # Studio::PageHeader.self_styled? reads it.
  mattr_accessor :page_header_self_styled, default: false

  # ---- Smooth-load convention ---------------------------------------------
  # Opt-in per app: renders the view-transition + no-preview metas so Turbo 8
  # page swaps materialize behind the current page and present with a view
  # transition (layouts/studio/_smooth_load). OFF by default — an app with
  # known multi-second pages should fix those before opting in, because
  # no-preview holds the old page until the fresh response arrives.
  mattr_accessor :smooth_load,          default: false

  # ---- App-to-app page transitions -----------------------------------------
  # One of :left, :right, :top, :bottom, or nil (the default: nothing changes).
  # The way this app's pages move on every page change (docs/PAGE_TRANSITIONS.md).
  # It is THE one switch: a set direction also turns smooth-load on, whatever
  # Studio.smooth_load says, because the view transition is what it styles.
  PAGE_TRANSITION_DIRECTIONS = %i[left right top bottom].freeze
  mattr_reader :page_transition_direction, default: nil

  def self.page_transition_direction=(value)
    direction = value.presence&.to_sym
    unless direction.nil? || PAGE_TRANSITION_DIRECTIONS.include?(direction)
      raise ArgumentError, "Studio.page_transition_direction must be one of " \
                           "#{PAGE_TRANSITION_DIRECTIONS.join(', ')} or nil (got #{value.inspect})"
    end
    @@page_transition_direction = direction
  end

  # One of :slide or :unfold. The ONE style this app's pages play, on every page change and
  # every full load. Alex McRitchie's ruling, 2026-11-04: one app, one way, nothing random. The
  # default is :slide, the plainer of the two, so a host that sets only a direction gets one
  # steady move and never a draw. It does nothing without a direction, and nil means the default.
  PAGE_TRANSITION_STYLES = %i[slide unfold].freeze
  mattr_reader :page_transition_style, default: :slide

  def self.page_transition_style=(value)
    style = value.presence&.to_sym || :slide
    unless PAGE_TRANSITION_STYLES.include?(style)
      raise ArgumentError, "Studio.page_transition_style must be one of " \
                           "#{PAGE_TRANSITION_STYLES.join(', ')} (got #{value.inspect})"
    end
    @@page_transition_style = style
  end

  # Minimum ms the nav spinner stays visible once shown (_head.html.erb).
  # Apps wrapping multi-second operations in the spinner (e.g. Solana RPC)
  # keep the high default to avoid flicker; smooth-load apps typically drop
  # this to ~300 so fast loads never linger on a spinner.
  mattr_accessor :nav_spinner_min_ms,   default: 2500

  # ---- Authentication ------------------------------------------------------
  # Which sign-in methods this app offers. The shared login/signup views render
  # a button/field per enabled method (gate with Studio.auth_method?). Order is
  # display order. Both McRitchie Studio + Turf Monster are passwordless; legacy
  # email+password is opt-in via :password, which also draws POST /login (see
  # Studio.routes) and re-arms the User#authenticate contract check (see
  # validate_user_contract!).
  #
  # :wallet is deliberately NOT in the default. This engine plus McRitchie Studio
  # is the BASE template for every app, web2 and web3 alike; solana-studio plus
  # Turf Monster is the web3 bolt-on. Most apps are web2, so standing up Solana
  # infrastructure to build a newsletter app is the wrong default.
  #
  # Membership here is also what DRAWS the Solana sign-in routes (see the wallet
  # block in Studio.routes), so a default carrying :wallet published three public,
  # unauthenticated /auth/solana/* endpoints on apps that ship no wallet at all —
  # and #verify lands in User.from_solana_wallet, which validate_user_contract!
  # does not require a host to implement. README.md and docs/NEW_APP_SETUP.md have
  # always shown `%i[magic_link google]` as the new-app line; the code now agrees
  # with the docs it ships. A wallet app opts in to BOTH knobs:
  #
  #   config.auth_methods = %i[magic_link google wallet]
  #   config.features     = %i[web3]
  mattr_accessor :auth_methods, default: %i[magic_link google]

  # ---- Google sign-in, ready out of the box (Studio::GoogleSignIn) ----------
  # :google in auth_methods draws the button; the engine registers the strategy
  # and a default User.from_omniauth. What is left is the OAuth client, and
  # google_ready? says whether the app has one: GOOGLE_CLIENT_ID and
  # GOOGLE_CLIENT_SECRET both set. While it is false the button opens a modal
  # whose "Request Google setup" mails google_setup_request_to, once per app
  # per day, with the redirect URI to register. docs/GOOGLE_AUTH_SETUP.md.
  def self.google_ready?(env: ENV)
    GoogleSignIn.ready?(env: env)
  end

  mattr_accessor :google_setup_request_to, default: "team@mcritchie.studio"

  # The host Google's callback lives on, e.g. "voicebox.mcritchie.studio". It
  # names the redirect URI the setup-request email asks ops to register, and in
  # production it pins OmniAuth's callback host. nil, the default, falls back to
  # ENV["APP_HOST"], then the first plain hostname in config.hosts
  # (Studio::GoogleSignIn.canonical_host). Never read from the request.
  mattr_accessor :google_canonical_host, default: nil

  # ---- Capability features --------------------------------------------------
  # Coarse app-level capability switches an app opts into. Distinct from
  # auth_methods (which sign-in methods the login views render) — these gate
  # whole product surfaces (e.g. :web3 on-chain features, :leveling XP/levels).
  # Default [] means every capability is OFF; an app turns on what it ships in
  # config/initializers/studio.rb:
  #
  #   Studio.configure { |config| config.features = %i[leveling web3] }
  #
  # Gate a surface with Studio.feature?(:leveling). The admin/style page uses this
  # to render capability-gated specimens "disabled but present" on apps with the
  # feature off (e.g. McRitchie Studio, which ships neither).
  mattr_accessor :features, default: []

  # ---- Sidebar navigation ----
  # Out-of-the-box navigation: the engine navbar mounts a link-sidebar trigger
  # and slide-out panel when the host declares sections here. The default []
  # renders NOTHING, so existing consumers see no change on upgrade until they
  # opt in. Accepts a static Array of section hashes or a callable (receives
  # the view context) for dynamic sections — route helpers, logged_in? walls.
  # Sections flagged admin: true render only for admin? viewers. Shape and
  # resolution rules: lib/studio/sidebar_sections.rb.
  #
  #   Studio.configure do |config|
  #     config.sidebar_sections = ->(view) {
  #       [ { title: "Site", links: [
  #             { label: "Home", href: view.root_path, emoji: "🏠" } ] } ]
  #     }
  #   end
  mattr_accessor :sidebar_sections, default: []

  # Whether the link sidebar draws its own Geo row for an admin. Default true. False
  # takes the row out of this panel only: components/_geo_signpost stays, so a host
  # that moves Geo elsewhere renders the partial on that page.
  mattr_accessor :sidebar_geo_signpost, default: true

  # How the link sidebar's panel looks. :default is the full-height drawer every app has
  # today. :glass floats an inset, translucent panel over the page, with line icons
  # (a link's icon:), a marked current page and no separate blurred edge. It is opt-in,
  # so an app moves only when it asks. engine.css, THE GLASS SIDEBAR, holds the look.
  # :glass is the standard for a NEW app (docs/NEW_APP_SETUP.md); the default stays put.
  mattr_reader :sidebar_style, default: :default

  def self.sidebar_style=(value)
    @@sidebar_style = SidebarSections.style!(value)
  end

  # ---- Surfaces ----
  # How cards look. :glass makes them translucent over a soft ambient page, once the host
  # layout says so on its root: <html data-surface-style="<%= Studio.surface_style %>">.
  # :default is what every app has today. engine.css, THE GLASS SURFACES, holds the look.
  # :glass is the standard for a NEW app (docs/NEW_APP_SETUP.md); the default stays put.
  SURFACE_STYLES = %i[default glass].freeze
  mattr_reader :surface_style, default: :default

  def self.surface_style=(value)
    style = value.respond_to?(:to_sym) ? value.to_sym : value
    unless SURFACE_STYLES.include?(style)
      raise ArgumentError, "Studio.surface_style must be one of #{SURFACE_STYLES.join(', ')}, got #{value.inspect}"
    end

    @@surface_style = style
  end

  # ---- Navbar links ----
  # Links for the engine navbar's desktop bar and phone row. The default []
  # renders nothing, so the navbar stays byte-identical until an app opts in.
  # An Array, or a callable receiving the view, of
  # { label:, href:, active: (bool, Regexp or ->(path)), badge: (optional) }.
  # Rules: lib/studio/navbar_links.rb.
  #
  #   config.navbar_links = ->(view) {
  #     [ { label: "Contests", href: view.contests_path, active: %r{\A/contests} },
  #       { label: "Rank", href: "/rank", badge: ("#12" if view.logged_in?) } ] }
  mattr_reader :navbar_links, default: []

  def self.navbar_links=(links)
    NavbarLinks.validate!(links)
    @@navbar_links = links
  end

  # ---- Navbar identity ----
  # The name the signed-in user nav prints, and the signed-out button's label.
  # The name defaults to the user's first name. The engine has no
  # I18n catalogue, so the label is plain config rather than a locale key.
  # The label also words the engine's auth pages (lib/studio/auth_labels.rb).
  # Rules: lib/studio/navbar_identity.rb.
  #
  #   config.navbar_user_name = :player_name                          # a method on the user
  #   config.navbar_user_name = ->(user, view) { user.player_name }   # or a callable
  #   config.sign_in_label    = "Sign in"
  #
  # nil means the first name (first_name, else the first word of name), else
  # user.display_name. A method or callable that raises, or answers
  # blank, falls back to display_name; a raise is reported once, never a 500.
  mattr_reader :navbar_user_name, default: nil

  def self.navbar_user_name=(config)
    NavbarIdentity.validate_name!(config)
    NavbarIdentity.reset_reported!
    @@navbar_user_name = config
  end

  mattr_reader :sign_in_label, default: NavbarIdentity::DEFAULT_SIGN_IN_LABEL

  # ---- Navbar scroll timeline ----
  # true opts layouts/_navbar's header into the scroll-driven collapse
  # (engine.css, THE SCROLL-DRIVEN COLLAPSE): from 768px, in a browser with
  # scroll timelines, the header keeps one height, its top band scrolls away,
  # and the shrink runs as compositor transforms with no script per frame.
  # Phones and other browsers keep the --nav-p collapse. false, the default,
  # renders the header byte-identical to before.
  #
  #   config.navbar_scroll_timeline = true
  mattr_accessor :navbar_scroll_timeline, default: false

  # ---- Navbar wordmark ----
  # A brand lockup image (icon plus words as one artwork) drawn in place of the
  # "Navbar Logo" and the app_name text. nil, the default, renders the navbar
  # byte-identical to before. light is the file for a light page, dark the file
  # for a dark page; both render and engine.css shows the one matching the
  # root's `dark` class. Rules: lib/studio/navbar_wordmark.rb.
  #
  #   config.navbar_wordmark = { light: "/brand/navbar-light.svg",
  #                              dark:  "/brand/navbar-dark.svg" }
  mattr_reader :navbar_wordmark, default: nil

  def self.navbar_wordmark=(config)
    @@navbar_wordmark = NavbarWordmark.normalize(config)
  end

  # ---- Branded loader ----
  # The loader every page load, long wait and pending button draws: the app's
  # own icon in its own theme colours, no per-app code. A style name, or a Hash
  # with the icon (default: the navbar brand logo, else theme_logos' "Navbar
  # Logo") and, for a signature style, the art file of marked layers. The
  # default is :breathe. Rules: lib/studio/loader.rb; docs/LOADER.md.
  #
  #   config.loader = :orbit
  #   config.loader = { style: :sparkle, icon: "/brand/icon-dark.svg",
  #                     art: "/brand/loader-sparkle.svg" }
  mattr_reader :loader, default: Loader.normalize(nil)

  # The page-load overlay reaches every page through layouts/studio/_head, at the one
  # standard pace in Studio::Loader. false opts this app out. docs/LOADER.md.
  mattr_accessor :loader_overlay, default: true

  def self.loader=(config)
    @@loader = Loader.normalize(config)
  end

  # The icon the loader draws: the configured one, else Loader.default_icon.
  def self.loader_icon
    loader[:icon] || Loader.default_icon
  end

  def self.sign_in_label=(label)
    NavbarIdentity.validate_label!(label)
    @@sign_in_label = label
  end

  # ---- Navbar signed-out CTA ----
  # What the signed-out navbar's primary button does. nil, the default, keeps
  # the sign-in button (sign_in_label -> login_path) byte-identical to before.
  # Set, the button carries this label and path and a quiet sign-in text link
  # (sign_in_label -> login_path) sits beside it on desktop and in the phone row
  # under it. A Hash, or a callable receiving the view (nil keeps the default).
  # Separate from sign_in_label, which also words the engine's auth pages.
  # Rules: lib/studio/navbar_signed_out_cta.rb.
  #
  #   config.navbar_signed_out_cta = { label: "Build App", path: "/build" }
  #   config.navbar_signed_out_cta = ->(view) { { label: "Play", path: view.contests_path } }
  mattr_reader :navbar_signed_out_cta, default: nil

  def self.navbar_signed_out_cta=(config)
    NavbarSignedOutCta.validate!(config)
    NavbarSignedOutCta.reset_reported!
    @@navbar_signed_out_cta = config
  end

  # ---- Navbar items ----
  # Partials the engine navbar renders after Studio.navbar_links, in the desktop
  # bar AND the phone row (so each renders twice per page: give its markup no
  # id). The default [] renders nothing, byte-identical to before. An Array, or
  # a callable receiving the view, of partial specs: a partial path, or
  # { partial:, locals: }. Rules: lib/studio/navbar_slots.rb.
  #
  #   config.navbar_items = ["components/geo_badge", "shared/wallet_signal"]
  #   config.navbar_items = ->(view) { view.logged_in? ? ["shared/wallet_signal"] : [] }
  mattr_reader :navbar_items, default: []

  def self.navbar_items=(config)
    NavbarSlots.validate_items!(config)
    NavbarSlots.reset_reported!
    @@navbar_items = config
  end

  # ---- Navbar avatar badge ----
  # One partial the signed-in user nav renders over the avatar's upper-left
  # corner, above it and out of flow, so the row gives it no width. It sits
  # beside the account control, never inside it, so the control stays one tab
  # stop and the badge may carry its own button. nil, the default, renders
  # byte-identical to before. A partial spec, or a callable receiving the view
  # (nil for no badge that render). Rules: lib/studio/navbar_slots.rb.
  #
  #   config.navbar_avatar_badge = "components/entry_token_badge"
  #   config.navbar_avatar_badge = { partial: "components/entry_token_badge", locals: { size: :sm } }
  mattr_reader :navbar_avatar_badge, default: nil

  def self.navbar_avatar_badge=(config)
    NavbarSlots.validate_badge!(config)
    NavbarSlots.reset_reported!
    @@navbar_avatar_badge = config
  end

  # ---- Navbar header bars ----
  # Partials the engine navbar renders INSIDE its pinned header, above the row,
  # so they stay on screen while the page scrolls: a control an admin must not
  # lose, such as an impersonation bar's "Return to <admin>" button. The bar
  # stack (studio/banners/_stack) is the place for an ambient label; it renders
  # above the header and scrolls away. Skipped on a preview render. The default
  # [] renders byte-identical to before. An Array, or a callable receiving the
  # view, of partial specs. Rules: lib/studio/navbar_slots.rb.
  #
  #   config.navbar_header_bars = ->(view) { view.impersonating? ? ["shared/impersonation_banner"] : [] }
  mattr_reader :navbar_header_bars, default: []

  def self.navbar_header_bars=(config)
    NavbarSlots.validate_header_bars!(config)
    NavbarSlots.reset_reported!
    @@navbar_header_bars = config
  end

  # ---- Navbar menu trigger ----
  # One partial the signed-in user nav's icon rail (from md) and the navbar's
  # phone row render in place of the admin dropdown: the control that opens a
  # host's own menu, such as Turf Monster's gear sidebar trigger. nil, the
  # default, keeps the admin dropdown, byte-identical to before. A partial spec,
  # or a callable receiving the view. Rules: lib/studio/navbar_slots.rb.
  #
  #   config.navbar_menu_trigger = "components/gear_sidebar_trigger"
  mattr_reader :navbar_menu_trigger, default: nil

  def self.navbar_menu_trigger=(config)
    NavbarSlots.validate_menu_trigger!(config)
    NavbarSlots.reset_reported!
    @@navbar_menu_trigger = config
  end

  # ---- Navbar account sidebar ----
  # The host sidebar the signed-in user nav's account control (name and
  # avatar, one control) opens: a button toggling $store.<store>.<flag>, its
  # aria-controls naming the panels. nil, the default, keeps the account link
  # (or the link sidebar), byte-identical to before. A Hash, or a callable
  # receiving the view. Pair it with Studio.navbar_menu_trigger for the gear.
  # Rules: lib/studio/navbar_account_sidebar.rb.
  #
  #   config.navbar_account_sidebar = { flag: "gearOpen", controls: %w[gear-sidebar gear-sidebar-mobile] }
  mattr_reader :navbar_account_sidebar, default: nil

  def self.navbar_account_sidebar=(config)
    NavbarAccountSidebar.validate!(config)
    NavbarAccountSidebar.reset_reported!
    @@navbar_account_sidebar = config
  end

  # ---- Navbar phone name ----
  # true shows the signed-in name beside the avatar below md too, capped at
  # 4.5rem (6rem from 400px) and fading out at its right edge when it does not
  # fit, instead of hiding it as screen-reader text. The fade is CSS only
  # (engine.css, THE PHONE NAME): it runs on the name's own scroll timeline,
  # which is inactive when the name fits, so a short name never fades. A
  # browser without scroll timelines clips the name. false, the default,
  # renders byte-identical to before.
  #
  #   config.navbar_phone_name = true
  mattr_reader :navbar_phone_name, default: false

  def self.navbar_phone_name=(value)
    @@navbar_phone_name = navbar_boolean!(:navbar_phone_name, value)
  end

  # ---- Navbar name in rows ----
  # true moves the signed-in name out of the account control and into the user
  # nav's rows: it ends row 1 ([data-nav-tools], after the icons), so it stacks
  # directly over the row-2 slot (a level or seeds bar), and the avatar stands
  # alone in [data-nav-account]. The name stays a control of its own that opens
  # what the avatar opens, and the account group (engine.css, THE ACCOUNT
  # GROUP) lights the three together from either. Turf Monster's stacked name
  # and level, as before it adopted the engine's user nav. false, the default,
  # renders byte-identical to before.
  #
  #   config.navbar_name_in_rows = true
  mattr_reader :navbar_name_in_rows, default: false

  def self.navbar_name_in_rows=(value)
    @@navbar_name_in_rows = navbar_boolean!(:navbar_name_in_rows, value)
  end

  # ---- Navbar brand ----
  # The navbar's logo image and title words, for an app whose brand is not the
  # "Navbar Logo" image plus app_name with its last word in text-primary: a
  # logo path and size, its alt, and the title as words, each its own span
  # with the host's class (a split wordmark). nil, the default, renders
  # byte-identical to before; every key is optional. navbar_wordmark wins when
  # both are set. Rules: lib/studio/navbar_brand.rb.
  #
  #   config.navbar_brand = { logo: "/icon-192.png", logo_size: 48,
  #                           words: [{ text: "Turf" }, { text: "Monster", class: "tm-wordmark" }] }
  mattr_reader :navbar_brand, default: nil

  def self.navbar_brand=(config)
    @@navbar_brand = NavbarBrand.normalize(config)
  end

  # ---- Navbar root hook and layer tier ----
  # navbar_root_hook: true puts data-navbar-root on the header (live and
  # preview), the hook a host's tests and scripts find the navbar by.
  # navbar_z_tier: true layers the live header on the shared layer scale,
  # z-[var(--z-nav)] (engine.css), in place of z-50, so a modal (--z-modal)
  # covers it and the tiers stay one table. Both false by default, which
  # renders byte-identical to before.
  #
  #   config.navbar_root_hook = true
  #   config.navbar_z_tier = true
  mattr_reader :navbar_root_hook, default: false
  mattr_reader :navbar_z_tier, default: false

  def self.navbar_root_hook=(value)
    @@navbar_root_hook = navbar_boolean!(:navbar_root_hook, value)
  end

  def self.navbar_z_tier=(value)
    @@navbar_z_tier = navbar_boolean!(:navbar_z_tier, value)
  end

  def self.navbar_boolean!(name, value)
    return value if [true, false].include?(value)

    raise ArgumentError, "Studio.#{name} must be true or false (got #{value.inspect})"
  end
  private_class_method :navbar_boolean!

  # ---- The shared profile page (/profile) ----
  # The rows that make up /profile. `nil` — the default — means "the engine's
  # standard page", NOT "no rows": a brand-new app with an empty initializer gets
  # a working profile page, which is the entire point of standardizing it.
  #
  # Declare an Array (or a callable receiving the view) to customize. Compose
  # against Studio.default_profile_sections rather than a literal, so a later
  # engine release that adds a standard row delivers it to you:
  #
  #   Studio.configure do |config|
  #     config.profile_sections = ->(view) {
  #       Studio.default_profile_sections +
  #         [ { key: :wallet, title: "Identities", partial: "profiles/wallet" } ]
  #     }
  #   end
  #
  # Drop a standard row by key instead of restating the list:
  #
  #   config.profile_sections = Studio.default_profile_sections.reject { |s| s[:key] == :avatar }
  #
  # Shape and resolution rules: lib/studio/profile_sections.rb. A row may declare
  # `requires:` — an attribute the current user must respond to — and is dropped
  # when this host's model does not have it, so the page tolerates the fact that
  # the consuming apps' users tables genuinely disagree.
  mattr_accessor :profile_sections, default: nil

  # Whether Studio.routes draws /profile (Studio::ProfilesController).
  #
  # ON BY DEFAULT, and it is worth saying why this one can be when
  # draw_admin_emails_routes and draw_onboarding_routes could not: those two
  # claimed helper names a consumer ALREADY OWNED, so drawing them raised
  # `Invalid route name, already in use` while that app's routes.rb loaded and
  # took down its entire route set. `profile` is claimed by none of the five
  # consumers — mcritchie-studio, mcritchie-industries, turf-monster, moms-app
  # and acquisition-studio were each checked (2026-08-14) — and turf-monster's
  # nearest names are complete_profile_account_path / save_profile_account_path,
  # which do not collide.
  #
  # That is exactly why the shared page is /profile and not /account: turf owns
  # account_path, and a shared /account could never be default-on. An app that
  # wants the page gone still sets this false.
  mattr_accessor :draw_profile_routes, default: true

  # The voice row on /profile: "Set up your voice". The signed-in user reads
  # three short phrases; each take becomes a speaker embedding ON THEIR DEVICE
  # (studio/voice_profile, a WeSpeaker model run by transformers.js), the audio
  # is dropped, and only the vectors are posted. The server averages them into
  # one vector on the user's own record (users.voice_embedding, installed by the
  # engine migration add_voice_profile_to_users). Studio::VoiceMatch.identify
  # answers "who is speaking" from an embedding.
  #
  # OFF BY DEFAULT. Turning it on is a privacy decision (a voice pattern is
  # biometric data in several jurisdictions) and it makes the page fetch a model
  # from Hugging Face and its runtime from jsDelivr, which a host's CSP and
  # privacy page must both name. docs/VOICE_PROFILE.md lists what to change.
  mattr_accessor :voice_profile, default: false

  # Which speaker embedder the browser runs: "wespeaker" (the real one) or
  # "fake" (tests only; a fixed vector per window.studioFakeVoice). The server
  # refuses a voice saved by any other embedder, so a page cannot pick its own.
  mattr_accessor :voice_embedder, default: "wespeaker"

  # Understand (docs/VOICE_TRANSCRIPTION.md): POST /voice/takes turns a signed-in
  # user's take into {text, speaker, score}. OFF BY DEFAULT: every take costs a
  # speech-to-text call, so an app turns it on when a page posts takes.
  mattr_accessor :voice_transcription, default: false

  # Which transcriber answers: "openai" or "mock". nil means
  # STUDIO_VOICE_TRANSCRIBER, else "openai" in production and "mock" elsewhere
  # (Studio::VoiceTranscription.adapter_name). Tests never reach the vendor:
  # VOICE_NO_LIVE_CALLS is armed in every test environment.
  mattr_accessor :voice_transcriber, default: nil

  # The OpenAI key for the real transcriber, voice's OWN key. nil reads
  # STUDIO_VOICE_OPENAI_API_KEY, and never the app's shared OPENAI_API_KEY (on
  # the hub that is the image key, with its own budget). Missing, the endpoint
  # answers 503 with a line the page can show; nothing crashes.
  mattr_accessor :voice_openai_api_key, default: nil

  # One take's whole budget at the vendor, in seconds: the first model AND the
  # fallback share it, so a take never holds a web thread longer than this
  # (Studio::VoiceTranscription::OpenAI). A timeout or a vendor 429 is not
  # retried.
  mattr_accessor :voice_transcribe_deadline, default: 25

  # POST /voice/takes per signed-in user: at most `to` takes in any `within`
  # seconds (a fixed window), else a JSON 429 with retry_after. Every take is a
  # paid vendor call. `store:` (optional) is the counter's cache; nil uses
  # Rails.cache, or a per-process memory store when Rails.cache is a NullStore.
  # false turns the limit off.
  mattr_accessor :voice_takes_rate_limit, default: { to: 20, within: 600 }

  # The speech-to-text models (Voicebox's measured pair) and the language both
  # are told to hear. A blank fallback turns the one retry off.
  mattr_accessor :voice_transcribe_model, default: "gpt-4o-transcribe"
  mattr_accessor :voice_transcribe_fallback_model, default: "whisper-1"
  mattr_accessor :voice_transcribe_language, default: "en"

  # How long a freshly minted magic link stays live.
  mattr_accessor :magic_link_ttl, default: 15.minutes

  # RETIRED (0.31.0) — kept only so an initializer that still sets it boots.
  # It named the MessageVerifier purpose for the old :signed store, which no
  # longer exists. Delete the line from your initializer.
  mattr_accessor :magic_link_token_name, default: "magic_link_v1"

  # RETIRED (0.31.0) — magic links are ALWAYS Studio::Link rows now, so this
  # reads :database and nothing else. Assigning :signed raises rather than
  # silently downgrading: that store minted a ~350-character MessageVerifier
  # blob whose EXPIRED form cannot be decoded, so an app on it could not tell
  # whose dead link it was holding — which is exactly the fact
  # Studio::LinkResolution needs to leave a live session alone. Requires the
  # studio_links table, installed by `bin/rails studio_engine:install:migrations`
  # (never hand-copied — a hand copy collides with the task's own copy on
  # `class CreateStudioLinks`).
  mattr_reader :magic_link_store, default: :database

  # `to_s.to_sym`, not `to_sym`: this runs from an initializer, and nil or an
  # Integer would raise NoMethodError — swallowing the explanation below with a
  # message that says nothing about what to do. A blank falls through to the
  # raise instead, so the operator reads the actual instruction.
  def self.magic_link_store=(value)
    return if value.to_s.to_sym == :database

    raise ArgumentError,
          "Studio.magic_link_store = #{value.inspect} is retired (studio-engine 0.31.0). " \
          "Magic links are Studio::Link rows served at /l/<token>. Delete this line from " \
          "config/initializers/studio.rb, then install the table with " \
          "`bin/rails studio_engine:install:migrations && bin/rails db:migrate` — in that " \
          "order, because this raise fires while the initializer loads and no rake task can " \
          "boot until the line is gone."
  end

  # Whether Studio.routes draws the magic_link + solana wallet routes AT ALL. An
  # app that already defines its own auth routes (e.g. turf-monster, which has
  # battle-tested magic_link/solana routes + extras) sets this false to avoid
  # duplicate route NAMES at boot, keeping its own routes intact. New consumers
  # leave it true.
  #
  # This is the OUTER switch, and it is all-or-nothing by design: false means the
  # host draws every auth route itself. It is NOT the only gate. Each group also
  # carries its own auth_methods sub-gate, so a true app still draws only the
  # methods it declares — magic_link needs auth_method?(:magic_link), the Solana
  # trio needs auth_method?(:wallet). A web2 app therefore keeps magic-link while
  # drawing no /auth/solana/* routes, without touching this flag.
  mattr_accessor :draw_auth_routes, default: true

  # Whether Studio.routes draws the unified /l/<token> link routes
  # (Studio::LinksController — magic-link confirm/consume + referral redirect).
  # Default true; an app wanting its own /l handling sets this false and draws
  # its own routes (it can still reuse Studio::Link + Studio::LinkConsumption).
  mattr_accessor :draw_link_routes, default: true

  # Draw the session-drift rehydrate endpoint, GET /session/state
  # (Studio::SessionStatesController, helper studio_session_state_path). See
  # docs/SESSION_DRIFT.md.
  #
  # OFF by default, and not because of a name collision (no consumer owns the
  # path or the helper, checked 2026-09-16). The endpoint is a JSON GET that
  # inherits the HOST's ApplicationController filters, and the browser store calls
  # it whenever a tab returns from the background or learns another tab changed
  # the session. A host must look at its own filters before that traffic starts:
  # one that redirects every request to an onboarding page would answer the store
  # with HTML. turf-monster already runs its own copy of this loop
  # (/account/session_state), so drawing it there by default would double the
  # requests. Each app's adoption turns it on:
  #
  #   config.draw_session_routes = true
  #
  # With it off, every page still carries the stamp and the store still detects
  # drift (another tab, expiry). It cannot repair a page in place, so it stays
  # `stale` and the host decides what to do.
  mattr_accessor :draw_session_routes, default: false

  # The key Studio::SessionFingerprint signs with. nil (the default) derives one
  # from the app's secret_key_base via Rails.application.key_generator, which
  # every process of the app agrees on. Set it only to share fingerprints across
  # two apps on one origin or to pin a value in a test.
  mattr_accessor :session_fingerprint_secret, default: nil

  # Draw the shared transactional-email page at /admin/emails
  # (Studio::EmailsController). OFF by default because the path AND its helper
  # names (admin_emails_path / admin_email_path) are already taken in
  # turf-monster, where drawing them raises at route-load and kills every route
  # in the app. A host opts in from config/initializers/studio.rb:
  #
  #   config.draw_admin_emails_routes = true
  #
  # Gates only the PAGE. Studio::EmailCatalog's registry and its inherited-default
  # resolution are always on, so an app sends branded email either way.
  mattr_accessor :draw_admin_emails_routes, default: false

  # The "Email image generator" link at the top of /admin/emails: where this
  # app's operator makes a new banner. nil (the default) or blank draws no link,
  # and the page renders as it always has. A String must be an absolute http(s)
  # URL (anything else raises here, at boot); a callable receives the request and
  # returns one, and an unusable answer draws no link. The label and the line
  # under it are optional; blank means the engine's generic wording.
  # See Studio::EmailImageGenerator.
  #
  #   config.email_manager_generator_url         = "https://example.com/email-art"
  #   config.email_manager_generator_label       = "Header generator"
  #   config.email_manager_generator_description = "Open it, copy the prompt, paste it into Claude Code."
  mattr_reader :email_manager_generator_url, default: nil
  mattr_accessor :email_manager_generator_label, default: nil
  mattr_accessor :email_manager_generator_description, default: nil

  def self.email_manager_generator_url=(value)
    @@email_manager_generator_url = EmailImageGenerator.normalize_url(value)
  end

  # The link /admin/emails renders for this request, or nil for none.
  def self.email_manager_generator_link(request = nil)
    EmailImageGenerator.link(
      url: email_manager_generator_url,
      label: email_manager_generator_label,
      description: email_manager_generator_description,
      app_name: app_name,
      request: request
    )
  end

  # Draw the shared first-name onboarding endpoints
  # (Studio::OnboardingController#first_name / #skip_first_name). OFF by default,
  # and for the same hard reason as draw_admin_emails_routes above:
  # turf-monster ALREADY owns `post "/onboarding/first_name"` with the helper
  # names onboarding_first_name_path and onboarding_skip_first_name_path, so
  # drawing these unconditionally raises `Invalid route name, already in use`
  # while that app's routes.rb loads — which takes down its ENTIRE route set, not
  # just this page. Consumer CI runs each consumer's main, so a default-on flag
  # cannot be fixed from inside the engine. Each app's adoption task turns it on
  # as it deletes its local copy:
  #
  #   config.draw_onboarding_routes = true
  #
  # Gates only the ENDPOINTS. The modal partial
  # (studio/modals/onboarding/_first_name) and its /admin/style specimen are
  # always available, so a host can preview the step before it wires the writes.
  mattr_accessor :draw_onboarding_routes, default: false

  # What the onboarding endpoints report back as still-remaining after a write,
  # so the client can keep walking its chain without a second round trip.
  #
  # The engine owns ONE STEP (the first-name ask); the HOST owns the SEQUENCE
  # around it. turf-monster walks welcome → first name → age → wallet, which
  # means nothing in a hub app, so this resolver is how a host says what comes
  # next. It takes (user, session) and returns an array of step names; the
  # default — no further steps — is correct for an app whose only ask is the name.
  #
  #   config.onboarding_steps_resolver = ->(user, session) {
  #     OnboardingFlow.new(user, session).remaining.map(&:to_s)
  #   }
  mattr_accessor :onboarding_steps_resolver, default: ->(_user, _session) { [] }

  # ---- Geo (Studio::Geo, Studio::GeoSetting, Studio::GeoDetection) ---------
  #
  # An app gets geo VALIDATION — where is this visitor, render their flag, is
  # this location allowed — by including Studio::GeoDetection. It gets geo
  # LOCKING by hanging `require_geo_allowed` on the surfaces it must not serve
  # there. The engine deliberately does not decide which surfaces those are; see
  # docs/GEO.md.

  # This app's own country, ISO alpha-2. Two things read it: a bare subdivision
  # code ("WA") is resolved as a subdivision OF this country, and the fail-closed
  # rule fires only for visitors placed HERE with no detectable subdivision.
  mattr_accessor :geo_home_country, default: "US"

  # The policy a fresh app enforces before an operator has saved anything at
  # /admin/geo. Countries are alpha-2 codes; subdivisions are region tokens
  # ("US-WA"), though bare codes are accepted and normalized.
  mattr_accessor :geo_default_banned_countries, default: []
  mattr_accessor :geo_default_banned_subdivisions, default: []

  # How to treat a HOME-COUNTRY visitor whose subdivision cannot be resolved (a
  # VPN, a datacenter IP, a provider outage). true = blocked, because a blank
  # could be any of the blocked regions masked by a failed lookup. An app whose
  # geo rules are advisory rather than legal sets this false.
  mattr_accessor :geo_fail_closed, default: true

  # Freshness windows for the session-cached lookup. A RESOLVED region is trusted
  # for a day; a BLANK one is retried within minutes, so a provider blip does not
  # cache "nowhere" — and fail every gate closed — for 24 hours.
  mattr_accessor :geo_ttl, default: 24.hours
  mattr_accessor :geo_retry_ttl, default: 5.minutes

  # Where a DEVELOPMENT session stands. Loopback never geocodes, so without this
  # every geo-gated feature fails closed on a developer's own machine. Development
  # only — test and production must report an unplaceable visitor honestly.
  #
  #   config.geo_development_region = ENV.fetch("DEV_GEO_STATE", "US-CO")
  mattr_accessor :geo_development_region, default: nil

  # The region /admin/geo's "simulate" button puts the operator in, so a blocked
  # experience can be walked without a VPN. Defaults to the first blocked
  # subdivision the app actually has, which is the one worth testing.
  mattr_accessor :geo_simulated_region, default: nil

  # What a blocked visitor is told, and where an HTML request lands. The message
  # takes (subdivision, country) — both may be nil on the fail-closed path, which
  # is why the default omits an empty "( )" rather than printing one.
  mattr_accessor :geo_blocked_message, default: lambda { |subdivision, _country|
    place = subdivision.present? ? " (#{subdivision})" : ""
    "This feature is not available in your area#{place}."
  }
  mattr_accessor :geo_blocked_redirect, default: nil

  # THE OPERATOR-FACING SWITCH for the geo manager's place in the admin chrome:
  # ENABLE_GEO_BLOCKING, a plain true/false environment variable in the house
  # ENABLE_* family (ENABLE_COINFLOW, ENABLE_AGE_GATE).
  #
  # It governs the LINK AND ITS SIGNAGE, nothing else. An app with it unset still
  # detects, still blocks, still enforces — this deliberately does NOT gate the
  # gate. A default-off variable that switched enforcement would silently stop a
  # live legal blocklist on the next deploy, which is the opposite of what a
  # signpost is for.
  #
  # What it changes: the shared admin dropdown shows Geo as a DISABLED item naming
  # the variable to set, so an app that has not turned the feature on still learns
  # it exists and how to reach it — instead of the feature being invisible.
  mattr_accessor :geo_blocking_enabled, default: nil

  # nil (the default) means "read the environment"; an app that wants to decide in
  # code sets true/false in its initializer and the variable is ignored.
  def self.geo_blocking_enabled?
    return !!geo_blocking_enabled unless geo_blocking_enabled.nil?

    env_truthy?(ENV["ENABLE_GEO_BLOCKING"])
  end

  # Draw /admin/geo + /geo/check from Studio.routes. OFF by default, for the same
  # hard reason as draw_admin_emails_routes: turf-monster already owns
  # admin_geo_path, admin_geo_update_path, admin_geo_toggle_path and
  # geo_check_path, and a duplicate route NAME raises while that app's routes.rb
  # is loading — taking its entire route set down, not just this page.
  mattr_accessor :draw_geo_routes, default: false

  # ---- Link preview (Studio::LinkPreview, SiteIdentity, LinkPreviewHelper)
  #
  # What an unfurl shows when someone pastes a link to this app: the SITE
  # IDENTITY (Studio::SiteIdentity — image, title, description) the operator sets
  # at /admin/link_preview, which any page may override (`link_preview image:
  # ..., title: ...`). See docs/LINK_PREVIEW.md.

  # Whether layouts/studio/_head emits the og:/twitter: tags.
  #
  #   :auto (default)  emit once this app has INSTALLED the engine's
  #                    studio_site_identities table — installing the
  #                    migration is the adoption act — and no template under
  #                    app/views writes its own og:title/og:image. An app that
  #                    emits its own tags (turf-monster, cyvasse) gets no second
  #                    set, even after `install:migrations` brings the table in.
  #   true             always emit (the static fallback and the site name still
  #                    answer with no table).
  #   false            never emit from the head; the app renders
  #                    `studio_link_preview_tags` itself, or owns its tags.
  #
  # An app whose own tags live somewhere the scan cannot see (a helper that
  # builds them in Ruby) sets this false until its adoption deletes them.
  mattr_accessor :link_preview_tags, default: :auto

  # The Active Storage service the DEFAULT image is attached to. nil = the app's
  # default service. Unfurlers cache the og:image URL and re-fetch it days later,
  # so the tag must be a PERMANENT URL: a service whose `public?` is true answers
  # its own public URL; any other service is served through Rails' storage PROXY
  # route (a permanent URL on this app's own domain, streaming from the private
  # bucket). An app with a public-read service names it here, e.g. turf-monster:
  #
  #   config.link_preview_image_service = OgImageAttachable::PUBLIC_OG_SERVICE
  #
  # Read once, when Studio::SiteIdentity loads (has_one_attached's service
  # is a literal fixed at class load), so set it in the initializer.
  mattr_accessor :link_preview_image_service, default: nil

  # The last image rung, when neither the page nor the operator supplied one. A
  # root-relative path is used only when the file exists under public/, so an app
  # without it emits no og:image rather than a broken one. An absolute URL is
  # trusted as given.
  mattr_accessor :link_preview_fallback_image, default: "/og.png"

  # The app's CANONICAL base URL for previews, e.g. "https://cyvasse.xyz". When
  # set, og:url is this base plus the page's path (no query string), and every
  # relative preview image is made absolute on it — so a share through a
  # herokuapp.com host or a ?utm_ link does not split one page into many URLs in
  # an unfurler's share counts. nil (the default) uses the request's base URL,
  # and og:url is the URL as requested. Set it in production only, or a local
  # page's card points at production:
  #
  #   config.link_preview_base_url = "https://cyvasse.xyz" if Rails.env.production?
  mattr_accessor :link_preview_base_url, default: nil

  # THE SITE IDENTITY'S DRAFTED DEFAULTS — this app's title and description as
  # written in code, under whatever the operator saves at /admin/link_preview.
  # The standing convention is that an agent drafts these when it sets an app up
  # (`bin/rails g studio:site_identity --title "..." --description "..."` writes
  # them here) and Alex edits them on the page. nil title means Studio.app_name;
  # nil description means none. Read the resolved answer through
  # Studio.site_identity, never these directly.
  mattr_accessor :site_title, default: nil
  mattr_accessor :site_description, default: nil

  # Draw /admin/link_preview from Studio.routes. ON by default: no consumer owns
  # these paths or helper names (admin_link_preview, admin_link_preview_image),
  # checked 2026-09-30 across mcritchie-studio, turf-monster, cyvasse and
  # mcritchie-industries. The page explains itself when the table is missing.
  mattr_accessor :draw_link_preview_routes, default: true

  # Draw the public user page, GET /u/:username (Studio::PublicUsersController,
  # route helper studio_public_user_path; link to it with the view helpers
  # studio_user_profile_path(user) / link_to_user_profile(user)). See
  # docs/PUBLIC_USER_PAGE.md.
  #
  # OFF by default, like every route surface a consumer might already own. No
  # consumer owns /u or the helper name today (checked 2026-09-30 across
  # mcritchie-studio, mcritchie-industries, cyvasse and turf-monster), but the
  # page also needs a `username` column, which the two hub apps do not have yet
  # (their slug is keyed on the email, so it can never stand in). Each app's
  # adoption turns it on:
  #
  #   config.draw_public_user_routes = true
  mattr_accessor :draw_public_user_routes, default: false

  # ---- Site footer and booking (Studio::SiteFooter, Studio::Booking) -------
  #
  # The public site's footer: brand and social profiles, link columns, an
  # optional Location band with a live map, and a legal line. And the booking
  # primitives: Google Calendar's appointment page inline, in a popup, and on a
  # page. See docs/SITE_FOOTER.md and docs/BOOKING.md.

  # The footer's facts. THE FOOTER IS ON BY DEFAULT: left unset (nil), the
  # layout line `studio_site_footer` renders the DEFAULT footer, built from what
  # the engine already knows (the site name, the footer or navbar logo, and a
  # legal line linking the host's `privacy` and `terms` routes when it has
  # them). No address, no map, no email, no link columns.
  #
  #   nil (unset)   the default footer
  #   false         NO footer: the one opt-out
  #   a Hash, or a callable receiving the view: the app's own facts. Every key
  #   is optional; shape and rules: lib/studio/site_footer.rb.
  #
  #   config.site_footer = ->(view) {
  #     { tagline: "Everything, by example",
  #       address: { street: "123 Example St", city_line: "Washington, DC 20024",
  #                  lat: 38.8894, lng: -77.0352 },
  #       columns: [ [ "Company", [ [ "Home", view.root_path ], [ "Career", nil ] ] ] ],
  #       legal:   [ [ "Privacy Policy", view.privacy_path ] ] }
  #   }
  mattr_reader :site_footer, default: nil

  def self.site_footer=(declared)
    SiteFooter.validate!(declared)
    @@site_footer = declared
  end

  # True unless the app turned the footer off (`config.site_footer = false`).
  def self.site_footer_enabled?
    site_footer != false
  end

  # True when the app wrote its own facts, as against taking the default footer
  # (unset) or none (false).
  def self.site_footer_declared?
    !site_footer.nil? && site_footer != false
  end

  # THE LOCATION, AS ONE SETTING: the address the footer prints in its Location
  # band, and maps when it carries lat: and lng:. nil (the default) is no
  # location. It is how an app on the default footer adds one without writing
  # the facts callable:
  #
  #   config.site_footer_address = { street: "123 Example St", city_line: "Washington, DC 20024",
  #                                  lat: 38.8894, lng: -77.0352 }
  #
  # The keys are the facts' `address:` keys (docs/SITE_FOOTER.md). An app's own
  # facts WIN: when they carry an address this is not read, and `address: false`
  # there shows none.
  mattr_reader :site_footer_address, default: nil

  def self.site_footer_address=(declared)
    SiteFooter.validate_address!(declared)
    @@site_footer_address = declared || nil
  end

  # Controllers whose pages keep the footer for a SIGNED-IN viewer, by
  # controller name ("landing") or path ("admin/reports"). A visitor gets the
  # footer on every page; a signed-in viewer gets it only here, because every
  # other signed-in page is a working surface (a board, a queue, an editor) and
  # stays full height. The booking page (the engine's, or the app's own at
  # Studio.booking_path) is always included.
  #
  #   config.site_footer_controllers = %w[landing packages contact_submissions]
  mattr_accessor :site_footer_controllers, default: []

  # THE WHOLE RULE for where the footer shows, as one callable receiving the
  # view. The default is the rule above: every page for a visitor, the listed
  # controllers for a signed-in viewer. That default shows the footer on ANY page
  # a signed-out visitor can reach, an app page included, so an app with public
  # working pages narrows it here. Compose with the default rather than
  # restating it:
  #
  #   config.site_footer_visible = ->(view) {
  #     Studio::SiteFooter.default_visible?(view) && !view.controller_path.start_with?("games/")
  #   }
  mattr_reader :site_footer_visible, default: ->(view) { Studio::SiteFooter.default_visible?(view) }

  def self.site_footer_visible=(rule)
    SiteFooter.validate_visible!(rule)
    @@site_footer_visible = rule
  end

  # The app's Google Calendar appointment schedule: the public link Google gives
  # you to share, WITHOUT `?gv=true` (the frame and the popup add it). nil (the
  # default) means no booking: `studio_booking_frame` and `studio_booking_popup`
  # render nothing and no link opens a popup.
  #
  #   config.booking_url = "https://calendar.google.com/calendar/appointments/schedules/EXAMPLE-SCHEDULE-ID"
  mattr_reader :booking_url, default: nil

  def self.booking_url=(url)
    Booking.validate!(url)
    @@booking_url = url.to_s.strip.empty? ? nil : Booking.page_url(url)
  end

  # Draw the booking page, GET /schedule (Studio::BookingsController, route
  # helper studio_booking_path). OFF by default, like every route surface a
  # consumer might already own: mcritchie-studio draws its own /schedule today,
  # and its adoption turns this on as it deletes that route. With the flag on and
  # no booking_url the page answers 404.
  #
  #   config.draw_booking_routes = true
  mattr_accessor :draw_booking_routes, default: false

  # Draw the component gallery (Lookbook at /admin/style/components) in
  # PRODUCTION. An app whose bundle loads lookbook draws it in development and
  # test; in production only an app that also sets this does. No app sets it
  # yet; the hub is meant to, with lookbook in its production bundle. Admins
  # only, 404 to anyone else. See Studio::ComponentGallery.
  #
  #   config.lookbook_in_production = true
  mattr_accessor :lookbook_in_production, default: false

  # Whether this app draws the component gallery: its bundle loaded lookbook,
  # and this is development or test, or production with the flag.
  def self.lookbook_mounted?
    ComponentGallery.mounted?(env: Rails.env, in_production: lookbook_in_production,
                              lookbook_loaded: ComponentGallery.lookbook_loaded?,
                              load_order_ok: ComponentGallery.load_order_ok?)
  end

  # WHERE THE APP'S OWN BOOKING PAGE LIVES, for an app that renders
  # `studio_booking_frame` in a view of its own instead of drawing the engine's
  # /schedule: a path ("/schedule"), or a callable receiving the view
  # (`->(view) { view.schedule_path }`). nil (the default) leaves the engine's
  # page, when drawn, as the booking page. With it set, the page is treated as
  # the engine's own is: a footer link to it opens the popup, `studio_booking_link`
  # falls back to it, and it keeps the footer for a signed-in viewer. It wins
  # over the engine's page when both are declared. It is written into hrefs, so
  # it must be a local path (one leading "/"); see Studio::Booking.local_path?.
  #
  #   config.booking_path = "/schedule"
  mattr_reader :booking_path, default: nil

  def self.booking_path=(declared)
    @@booking_path = Booking.normalize_path(declared)
  end

  # The booking page's path for a view: Studio.booking_path, else the engine's
  # /schedule when it is drawn, else nil.
  def self.booking_path_for(view)
    Booking.path_for(booking_path, view, drawn: draw_booking_routes)
  end

  # ── Surveys (docs/SURVEYS.md) ──────────────────────────────────────────────
  # The public survey pages, /surveys/:slug (Studio::SurveysController). OPT-IN:
  # `/surveys` is a path an app may already own, and a duplicate helper name
  # raises while the host's routes.rb loads, which kills every route in it.
  #
  #   config.draw_survey_routes = true
  mattr_accessor :draw_survey_routes, default: false

  # The admin results panel, /admin/surveys (Studio::AdminSurveysController).
  # OPT-IN for the same reason, and independent of the public pages, so an app
  # can read results it collects elsewhere.
  #
  #   config.draw_admin_survey_routes = true
  mattr_accessor :draw_admin_survey_routes, default: false

  # Where the app's survey definitions live, relative to Rails.root. Every *.rb
  # in it is loaded at boot and on each development reload.
  mattr_accessor :survey_definitions_path, default: "config/surveys"

  # Attribution for an email arrival: ->(controller) { String | nil }. Called on
  # every survey request; its answer is stamped on the response as email_ref the
  # first time one is present. Cyvasse passes its EmailReferral ref here.
  mattr_accessor :survey_ref_resolver, default: ->(_controller) {}

  # Called once, after a response completes: ->(response) { ... }. A raise is
  # logged and swallowed — the respondent still lands on the thank-you screen.
  mattr_accessor :on_survey_completed, default: ->(_response) {}

  # ---- Connections (docs/CONNECTIONS.md) ------------------------------------
  #
  # The generic OAuth 2.0 connection tooling. The tooling names no provider (the
  # engine's own definitions are Studio::Integrations, below): a
  # host declares each in an initializer and draws its routes.
  #
  #   Studio.define_connection :files, label: "Acme Files", env: {...}, ...
  #   # config/routes.rb
  #   Studio.draw_connection_routes(self, :files, path: "admin/files", controller: "admin/files")
  #
  # Every option is documented on Studio::Connections::Provider#initialize.
  def self.define_connection(key, **options)
    Connections.define(key, **options)
  end

  def self.connection(key)
    Connections.fetch(key)
  end

  # Who may connect, call back and disconnect: a method name on the connection
  # controller (the host's ApplicationController, through Studio::ErrorHandling,
  # answers :require_admin), or a callable taking the controller.
  mattr_accessor :connection_admin_guard, default: :require_admin

  # Draws one provider's connect, callback and disconnect into the host's
  # routes, and records them for the log filter and the callback URL:
  #
  #   POST      /<path>/connect               <as>_connect    (also GET when the provider takes no account at Connect)
  #   GET       /<path>/callback              <as>_callback   (the redirect URI to register)
  #   DELETE    /<path>/connections/:id       <as>_disconnect
  #   GET       /<path>                       <as>            (only with show: true)
  #
  # controller: the host's own controller including Studio::ConnectionFlow
  # (default: the engine's Studio::ConnectionsController). show: draws the
  # page itself at <path> (default: true when the host names its controller).
  # return_to: the allowlist return_to may name; its first path is the default
  # (default: ["/<path>"]).
  def self.draw_connection_routes(router, key, path: "admin/#{key}", controller: nil, as: nil, return_to: nil, show: nil)
    provider = Connections.fetch(key)
    path = path.to_s.delete_prefix("/").delete_suffix("/")
    controller = (controller || "studio/connections").to_s.delete_prefix("/")
    as = (as || path.tr("/-", "__")).to_s
    show = controller != "studio/connections" if show.nil?
    return_paths = Array(return_to || ["/#{path}"]).map(&:to_s)
    Connections.record_route(Connections::Route.new(provider: provider.key, path:, as:, controller:, return_paths:))

    defaults = { studio_connection: provider.key }
    router.instance_exec do
      get "#{path}", to: "#{controller}#show", as: as, defaults: defaults if show
      # POST-only when the admin names the account at Connect: a GET would skip
      # the CSRF check, so a link carrying an attacker's account could start a
      # connection to it in a signed-in admin's session.
      connect_via = provider.account_source == :connect ? %i[post] : %i[get post]
      match "#{path}/connect", to: "#{controller}#connect", as: "#{as}_connect", via: connect_via, defaults: defaults
      get "#{path}/callback", to: "#{controller}#callback", as: "#{as}_callback", defaults: defaults
      delete "#{path}/connections/:id", to: "#{controller}#disconnect", as: "#{as}_disconnect", defaults: defaults
    end
  end

  # ---- Integrations (docs/INTEGRATIONS.md) -----------------------------------
  #
  # The engine's own connection definitions (Studio::Integrations): QuickBooks,
  # Egnyte and Microsoft 365. Connection only; a host writes its readers.
  #
  #   # config/initializers/studio_integrations.rb
  #   Studio.enable_integration :quickbooks,
  #     env: { client_id: "INTUIT_CLIENT_ID", client_secret: "INTUIT_CLIENT_SECRET", environment: "INTUIT_ENVIRONMENT" },
  #     panel: "admin/integrations/quickbooks_panel"
  #   # config/routes.rb
  #   Studio.draw_integrations_routes(self)
  #
  # env: names the host's env vars (never values); the integration stays off
  # until its client id and secret are set. panel: a host partial rendered on
  # the integration's page with locals integration: and connections:.
  def self.enable_integration(key, env:, panel: nil, label: nil, scopes: nil)
    Integrations.enable(key, env:, panel:, label:, scopes:)
  end

  def self.integration(key)
    Integrations.fetch(key)
  end

  def self.integrations
    Integrations.all
  end

  # Draws the admin integrations page and, for every enabled integration, its
  # page and connection routes (Studio.draw_connection_routes), all served by
  # Studio::IntegrationsController unless the host names its own:
  #
  #   GET    /<path>                            <as>                    the list
  #   GET    /<path>/<key>                      <as>_<key>              one integration's page
  #   POST   /<path>/<key>/connect              <as>_<key>_connect      (also GET when it takes no account at Connect)
  #   GET    /<path>/<key>/callback             <as>_<key>_callback     the redirect URI to register
  #   DELETE /<path>/<key>/connections/:id      <as>_<key>_disconnect
  #
  # path: defaults to admin/integrations, so QuickBooks's redirect URI is
  # /admin/integrations/quickbooks/callback. Call it after every
  # enable_integration (an initializer runs before the routes load).
  def self.draw_integrations_routes(router, path: "admin/integrations", controller: "studio/integrations", as: nil)
    path = path.to_s.delete_prefix("/").delete_suffix("/")
    controller = controller.to_s.delete_prefix("/")
    as = (as || path.tr("/-", "__")).to_s
    Integrations.mount_path = path
    router.instance_exec { get path, to: "#{controller}#index", as: as }
    Integrations.all.each do |integration|
      draw_connection_routes(router, integration.key, path: "#{path}/#{integration.key}", controller:, as: "#{as}_#{integration.key}",
                                                      show: true, return_to: ["/#{path}/#{integration.key}", "/#{path}"])
    end
  end

  # Define a survey in app code. See Studio::Survey for the DSL.
  def self.define_survey(slug, &block)
    Survey.define(slug, &block)
  end

  # Every defined survey, by slug.
  def self.surveys
    Survey.all
  end

  def self.survey(slug)
    Survey.find(slug)
  end

  # THE FRAME'S CROP AT REST: nil or false (the default) shows Google's whole
  # page; a Hash of the schedule's measured box crops the frame to the slot
  # picker until it is used. The numbers belong to ONE schedule, so there is no
  # default crop: measure with `bin/booking-crop-measure <booking url>` and paste
  # what it prints. Keys and derivation: lib/studio/booking.rb.
  #
  #   config.booking_crop = { top: 200, bottom: 600, frame_height: 720 }
  mattr_reader :booking_crop, default: nil

  def self.booking_crop=(declared)
    Booking.validate_crop!(declared)
    Booking.crop(declared) # reports a crop that cannot be one, at boot
    @@booking_crop = declared || nil
  end

  # THE APP'S IDENTITY COPY, resolved: { title:, description:, image_url: }.
  # The operator's saved value (Studio::SiteIdentity, edited at
  # /admin/link_preview) wins, then the drafted Studio.site_title /
  # site_description, then Studio.app_name for the title. image_url is the
  # uploaded image, else the static fallback, else nil — absolute when
  # `base_url` is given (pass request.base_url) or the image lives on a public
  # service. Reuse it anywhere the app needs to say what it is: a meta
  # description, share text, an email footer. Views have `studio_site_identity`.
  # Never raises; an app without the table answers from the drafted defaults.
  def self.site_identity(base_url: nil)
    Studio::SiteIdentity.resolved(base_url: base_url)
  rescue StandardError
    { title: site_title.presence || app_name.to_s, description: site_description.presence, image_url: nil }
  end

  # :auto emits when the table is installed AND no view of this app writes its
  # own og tags (Studio.link_preview_own_tags_file); true/false are taken as
  # given.
  def self.link_preview_tags?
    case link_preview_tags
    when :auto, "auto", nil then Studio::SiteIdentity.table_ready? && link_preview_own_tags_file.nil?
    else !!link_preview_tags
    end
  rescue StandardError
    false
  end

  # The host view that writes its own og tags, or nil — scanned once per process
  # (app/views is fixed at deploy) and logged once when it keeps :auto off.
  def self.link_preview_own_tags_file
    return @link_preview_own_tags_file if defined?(@link_preview_own_tags_file)

    views = defined?(Rails.root) && Rails.root ? Rails.root.join("app/views") : nil
    found = Studio::LinkPreview.own_tag_file(views)
    if found && defined?(Rails.logger) && Rails.logger
      Rails.logger.info("[studio.link_preview] #{found} writes its own og tags, so the engine's head tags " \
                        "stay off under link_preview_tags = :auto. Set it to true once they are removed.")
    end
    @link_preview_own_tags_file = found
  end

  def self.reset_link_preview_own_tags!
    remove_instance_variable(:@link_preview_own_tags_file) if defined?(@link_preview_own_tags_file)
  end

  # Whether the engine configures Geocoder on boot (provider, HTTPS, timeout, and
  # a Rails.cache-backed IP cache). An app that configures Geocoder itself sets
  # this false; an app with no geocoder gem is unaffected either way.
  mattr_accessor :configure_geocoder, default: true
  mattr_accessor :geo_ip_provider, default: :ipinfo_io
  mattr_accessor :geo_ip_api_key, default: nil
  mattr_accessor :geo_lookup_timeout, default: 3
  mattr_accessor :geo_cache_ttl, default: 24.hours

  # Session key recording "asked, and they said not now". Session-scoped
  # DELIBERATELY: skipping means not now, not never — the field stays blank, so a
  # later session may ask again. That is the whole reason this is not a column.
  FIRST_NAME_SKIP_SESSION_KEY = :onboarding_skipped_first_name

  # How long ONE name field may be — users.first_name, and users.last_name where
  # a host carries it. PER FIELD, which is the only thing this number has ever
  # measured: /profile caps each of the two inputs with it, and the profile
  # form's maxlength renders it. Two independently-correct caps that disagreed
  # would let one surface accept a name another then refused to save, a bug with
  # no obvious owner.
  #
  # Keeping it here rather than on either controller also keeps the VIEW off a
  # controller constant: the form needs the number, and a view reaching into
  # Studio::ProfilesController to get it would couple the two for no reason.
  FIRST_NAME_MAX_LENGTH = 40

  # The house palette for initial-circle backgrounds. /u/:username hashes the
  # username into it, so one person draws the same circle on every render.
  AVATAR_COLORS = %w[#EF4444 #F97316 #EAB308 #22C55E #06B6D4 #3B82F6 #8B5CF6 #EC4899].freeze

  # How long a WHOLE typed answer may be — one string holding a full name, which
  # the onboarding step stores as users.name and SPLITS into the two halves
  # above (Studio::NameParts).
  #
  # A SECOND CONSTANT BECAUSE THIS IS A SECOND QUESTION. Onboarding asked the
  # per-field number for a whole-answer bound, and the two readings were both
  # defensible at their own call site: "Bartholomew Fitzwilliam
  # Montgomery-Smythe" is 41 characters, so it stored 40 and handed the account
  # back its own surname misspelled — "Montgomery-Smyth". Nothing was wrong in
  # either controller alone; the number was answering two questions with one
  # value. Giving the whole-answer bound its own name makes that borrow
  # unwriteable rather than merely discouraged.
  #
  # DERIVED, NOT PICKED. It is the longest answer whose two halves BOTH still
  # fit the per-field cap — first(40) + a space + last(40) — so onboarding can
  # never accept a name /profile would later shorten, which is the drift
  # FIRST_NAME_MAX_LENGTH exists to prevent. Raising the per-field cap moves
  # this one with it, by construction.
  #
  # NOT BOUNDED BY THE COLUMN. Measured 2026-09-06 across all six consumer
  # databases (mcritchie-studio, turf-monster and mcritchie-industries, prod and
  # QA): every one of `name`, `first_name` and `last_name` is an unbounded
  # `character varying` — character_maximum_length NULL, no CHECK constraint, no
  # model length validation. So this cap is a product decision start to finish,
  # not a column ceiling, and raising it cannot trade a truncation for a
  # PG::StringDataRightTruncation.
  FULL_NAME_MAX_LENGTH = (FIRST_NAME_MAX_LENGTH * 2) + 1

  # The shared rule for "does this account still owe us a first name?" — the one
  # piece of onboarding logic every app agrees on. Hosts compose it into their own
  # flow rather than re-deriving it (turf's OnboardingFlow calls straight through).
  #
  # Tolerates a host whose users table has no first_name column: an app that has
  # not run the migration yet is simply never asked, instead of raising on every
  # signed-in request.
  def self.first_name_outstanding?(user, session = {})
    return false if user.blank?
    return false unless user.respond_to?(:first_name)
    return false if session.present? && session[FIRST_NAME_SKIP_SESSION_KEY]

    user.first_name.blank?
  end

  # Record a place this account has been seen from, if it is a place we have not
  # seen it from before. Returns true when something was actually written.
  #
  # NEW LOCATIONS ONLY, and that is the design rather than a shortcut: this is
  # called from the request path, so refreshing a counter on every hit would mean
  # a database write per request for no analytic gain. The first sign-in from a
  # place writes; the next thousand do not. A host wanting last-seen/count
  # refresh can call Studio::IpLocations.push directly on its own cadence.
  #
  # The host resolves the location — turf-monster already has Geocoder wired in
  # ApplicationController#detect_geo_state — and passes whatever it got. Pass
  # only an IP and the IP is what gets deduped on.
  #
  # Tolerates an app that has not run the migration (no ip_locations column):
  # it records nothing rather than raising on a request path.
  def self.record_ip_location!(user, ip:, country: nil, region: nil, city: nil, at: nil)
    return false if user.blank?
    return false unless user.respond_to?(:ip_locations)

    current = user.ip_locations
    return false if IpLocations.seen?(current, ip: ip, country: country, region: region, city: city)

    updated = IpLocations.push(current, ip: ip, country: country, region: region,
                                        city: city, at: at)
    return false if updated == IpLocations.normalize(current)

    # update_columns, not update!: analytics must never block a request, and a
    # validation failure elsewhere on the record is not this write's business.
    user.update_columns(ip_locations: updated)
    true
  end

  # Cap for the host app's local (development + test) log file, in bytes.
  # nil means "use the engine's defaults" — Studio::Engine::DEVELOPMENT_LOG_MAX_BYTES
  # and ::TEST_LOG_MAX_BYTES. An Integer sets your own cap; `false` opts out and
  # leaves Rails' own 100 MB default alone.
  #
  # UNLIKE every other setting here, this one is read during BOOT — before
  # config/initializers/studio.rb is loaded — so it must be set earlier than the
  # usual seam: in config/application.rb (after `require "studio"`) or in
  # config/environments/development.rb. Setting it in an initializer is too late
  # and does nothing.
  mattr_accessor :local_log_max_bytes, default: nil

  # Default From: for engine-sent mail (magic links). Apps set this to their
  # verified sending address in config/initializers/studio.rb.
  mattr_accessor :mailer_from, default: nil
  # The Resend sender when neither RESEND_MAILER_FROM nor `resend_from:` is
  # given. Unset (nil), it reads "<Studio.app_name> <team@mcritchie.studio>"
  # (Studio::MailSender.default_for): every app sends from team@ under its own
  # name, and a client's own sending domain is a paid tier upgrade.
  mattr_writer :resend_mailer_from, default: nil

  def self.resend_mailer_from
    value = @@resend_mailer_from
    value.nil? || value.to_s.strip.empty? ? default_mailer_from : value
  end

  # "<Studio.app_name> <team@mcritchie.studio>"; "McRitchie Studio" for an app
  # that never set app_name.
  def self.default_mailer_from
    Studio::MailSender.default_for(app_name)
  end

  # Local/worktree email capture. nil means "auto": enabled when AGENT_WORKTREE
  # is truthy, otherwise disabled. Production always disables capture.
  mattr_accessor :local_email_capture, default: nil

  # The role Studio::LocalReviewsController stamps on the account it provisions
  # for a local review (the board's WAITING APPROVAL button).
  #
  # It defaults to "admin" because the pages sent for review are overwhelmingly
  # admin-gated, and the operator's address is his PRODUCTION one — an address a
  # fresh worktree database has never seen, so the sign-in would otherwise CREATE
  # him at the default role and `require_admin` would bounce him to "/". The
  # sign-in succeeds and he never sees the page: the bug this knob exists to end.
  #
  # Set it to nil (or "") to provision the account WITHOUT touching its role —
  # for an app whose review pages are not admin-gated, or whose role column
  # means something else. Only ever reached behind local_tool_enabled?
  # (non-production AND loopback), so it grants nothing a local reader could not
  # already take from the local email inbox beside it.
  mattr_accessor :local_review_role, default: "admin"

  # WHO the local-review mint signs in when the caller names no `?email=`.
  #
  # The board's WAITING APPROVAL CTA is a public, sign-in-free redirect, so it
  # sends no email — putting one in that URL would publish the operator's
  # address on a public page. The local stack answers the question instead: it
  # is the machine the reviewer is sitting at.
  #
  # nil (the default) means "derive": the first user in this database already
  # holding local_review_role, by id — falling back to "admin" when that setting
  # is itself nil. So a desk that switches local_review_role OFF has no role to
  # derive FROM and should name its operator here explicitly, as should a desk
  # whose operator is not the first seeded account at that role.
  mattr_accessor :local_review_email, default: nil

  # How long a local-review magic link stays live. The operator is handed these
  # links in chat, where one can sit for hours before he clicks it, so the
  # production sign-in TTL (Studio.magic_link_ttl, 15 minutes) is too short.
  # It is still single-use, and only ever minted behind local_tool_enabled?
  # (non-production AND loopback). Emailed sign-in links keep magic_link_ttl.
  # The `?forever=1` mint (kind local_review) has no TTL at all and is never
  # single-use; see Studio::Link.create_local_review_link.
  mattr_accessor :local_review_ttl, default: 24.hours

  # The ORIGINS whose pages may READ a local-review mint answered as JSON
  # (GET /_studio/local_review.json): the task board's Magic Link card mints
  # from the operator's local server and shows the link it got back. Any loopback
  # origin is allowed besides these (LOOPBACK_ORIGIN_HOSTS: a board on another
  # desk's port). Every other origin gets no CORS header, so its page cannot read
  # the token. The endpoint's floor is unchanged: non-production, loopback only.
  mattr_accessor :local_review_board_origins, default: [ "https://mcritchie.studio" ]
  LOOPBACK_ORIGIN_HOSTS = %w[localhost 127.0.0.1 [::1] ::1].freeze

  # Theme role colors (7 roles)
  mattr_accessor :theme_primary,  default: "#8E82FE"
  mattr_accessor :theme_dark,     default: "#1A1535"
  mattr_accessor :theme_light,    default: "#f8fafc"
  # #367E3A: the default green's AA shade under a white label (5.0:1). The old
  # #4BAF50 measured 2.78:1 on btn-success. Studio::ThemeResolver::DEFAULT_SUCCESS.
  mattr_accessor :theme_success,  default: "#367E3A"
  mattr_accessor :theme_warning,  default: "#FF7C47"
  mattr_accessor :theme_danger,   default: "#EF4444"
  mattr_accessor :theme_accent,   default: "#F72585"

  # Type scale (Studio::TypeScale): the body size every type-* role multiplies.
  # type_base for public pages, type_dense_base inside a `type-dense` container
  # (admin and ops pages). Weights: title and heading take the display weight,
  # subhead, body and fine print the text weight. Set them from the brand kit.
  mattr_accessor :type_base,           default: 16
  mattr_accessor :type_dense_base,     default: 14
  mattr_accessor :type_display_weight, default: 800
  mattr_accessor :type_text_weight,    default: 400

  # S3 / object storage — host apps MUST set s3_bucket_prefix explicitly in
  # config/initializers/studio.rb before any S3-touching code runs (ImageCache,
  # Studio::S3.upload, etc.). Default is nil so external users don't accidentally
  # target someone else's bucket if they forget to configure.
  #
  # Bucket name resolves to "#{s3_bucket_prefix}-#{Rails.env.production? ? 'production' : 'dev'}".
  mattr_accessor :s3_bucket_prefix, default: nil
  mattr_accessor :s3_region,        default: "us-east-2"

  # Optional key namespace INSIDE the bucket, so a satellite app can share an
  # existing bucket instead of provisioning its own pair. Set it and every key a
  # caller passes to Studio::S3 is stored/read under that prefix — callers keep
  # passing logical keys ("email_banners/magic_link-ab12.jpg") and never see it:
  #
  #   config.s3_bucket_prefix = "mcritchie-studio"
  #   config.s3_key_prefix    = "mcritchie-industries/"
  #   # -> s3://mcritchie-studio-dev/mcritchie-industries/email_banners/...
  #
  # Default nil = no namespace, so every already-shipped app's keys are unchanged.
  # A trailing slash is added if you leave it off.
  mattr_accessor :s3_key_prefix, default: nil

  # S3-COMPATIBLE STORAGE (Cloudflare R2). All four default nil, and nil means
  # AWS exactly as before: the SDK's own endpoint, its default credential chain
  # (AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY), and the virtual-hosted
  # amazonaws.com URL. An app moves to R2 by setting them, typically from ENV:
  #
  #   config.s3_endpoint          = ENV["R2_ENDPOINT"]   # https://<account>.r2.cloudflarestorage.com
  #   config.s3_region            = "auto"               # R2's only region
  #   config.s3_access_key_id     = ENV["R2_ACCESS_KEY_ID"]
  #   config.s3_secret_access_key = ENV["R2_SECRET_ACCESS_KEY"]
  #   config.s3_public_url        = ENV["R2_PUBLIC_URL"] # https://assets.example.com
  #
  # Explicit keys exist so an app can hold its R2 pair BESIDE its AWS pair
  # during a cutover (Active Storage may still mirror to S3) without the two
  # fighting over the same AWS_* variables.
  #
  # s3_public_url is the base public objects are served from — a custom domain
  # or r2.dev URL attached to THIS environment's bucket. R2's S3 endpoint
  # serves nothing anonymously, so with an endpoint and no public base there is
  # no public URL to give, and Studio::S3.url says so rather than inventing one.
  mattr_accessor :s3_endpoint,          default: nil
  mattr_accessor :s3_access_key_id,     default: nil
  mattr_accessor :s3_secret_access_key, default: nil
  mattr_accessor :s3_public_url,        default: nil

  # SEED ASSETS LIVE IN PRODUCTION. The public base of THIS app's PRODUCTION
  # bucket (https://assets.turfmonster.media), set in every environment. A
  # non-production process (a laptop, a desk, a QA app) whose seeders call
  # Studio::ImageCache.reference_or_cache! records an ImageCache row that
  # REFERENCES production's copy of an object instead of uploading its own, and
  # that row's #url resolves on this host. Not a secret, so a literal in
  # config/initializers/studio.rb is the expected form.
  #
  # nil (the default) turns references off: reference_or_cache! is then exactly
  # cache!, and every row resolves on s3_public_url as it always has. A real
  # production process ignores it, because its own bucket IS production.
  mattr_accessor :s3_production_public_url, default: nil

  # STORAGE IS MANAGED BY DEFAULT (Studio::Storage; README.md, "Managed storage"). An app that
  # names its bucket (s3_bucket_prefix) gets the R2 boot check, Studio::S3 on R2
  # and the `amazon` / `amazon_dev` StudioTrashS3 services with no initializer of
  # its own. false opts out entirely.
  mattr_accessor :manage_storage, default: true

  # Whether R2_PUBLIC_URL is as required as the keys: true for an app that hands
  # public object URLs to strangers (og:images, email banners, headshots). An app
  # whose objects are private and served by signed URL leaves it false.
  mattr_accessor :storage_public_url_required, default: false

  # Knowledge layer — the S3-backed document store + /admin/knowledge browser
  # (Studio::KnowledgeDoc). Routes are opt-in like every route surface.
  # knowledge_agents is the roster of agent slugs the intake UI offers
  # per-agent access selects for (e.g. %w[mason hank]); the
  # access map itself accepts any agent slug regardless.
  mattr_accessor :draw_knowledge_routes, default: false
  mattr_accessor :knowledge_agents,      default: []

  # The shared agent chat (docs/AGENT_CHAT.md): `render "studio/agent_chat/chat",
  # soul:, name:, portrait:` on any page, answered by the hub's agents. The hub
  # holds every thread; the app's server proxies the browser's two calls
  # (Studio::AgentChatsController, Studio::AgentChat).
  #
  # agent_chat_souls is the app's ALLOW-LIST of agent slugs a page may chat
  # with (e.g. %w[alex]). It is the gate: an app that names no soul draws no
  # /agent_chat routes, and a request naming a soul off the list is a 404. The
  # browser's `soul` is never trusted beyond it, and the hub re-checks that this
  # app may address that soul.
  mattr_accessor :agent_chat_souls,   default: []
  mattr_accessor :agent_chat_hub_url, default: "https://mcritchie.studio"
  # The app's bearer credential for the hub. Leave nil to read
  # ENV["AGENT_CHAT_TOKEN"] (1Password agent-chat.<slug>.applications).
  mattr_accessor :agent_chat_token,   default: nil
  # Which signed-in users the hub may know by email. An email the user only
  # CLAIMS (the profile page saves a new address and clears email_verified_at;
  # password signup saves any address) would open that person's hub thread on
  # every app, so by default only a user whose email_verified_at is present is
  # sent by email; everyone else chats as an anonymous visitor (the anon
  # cookie). Set a callable ->(user) { "proven@address" or nil } to use another
  # proof; nil keeps the default. Never answer a claimed address.
  mattr_accessor :agent_chat_verified_email, default: nil

  def self.agent_chat_soul_list
    Array(agent_chat_souls).map { |soul| soul.to_s.strip }.reject(&:empty?).uniq
  end

  # Who may use the chat at all: a callable taking the user, nil when signed out.
  # The server's gate, not only the look: Studio::AgentChatsController answers a
  # refused viewer 403 on both calls before any hub call, and the chat partial
  # renders nothing for them. The footer's Chat link follows it too unless
  # site_footer_chat_allowed is set, so one setting covers both. Default: everyone
  # (a public chat). While testing:
  #
  #   config.agent_chat_allowed = ->(user) { user&.admin? }
  mattr_accessor :agent_chat_allowed, default: ->(_user) { true }

  # The one reading of Studio.agent_chat_allowed. A hook that raises answers false
  # and logs: `user.admin?` on a signed-out visitor closes the chat, never opens it.
  def self.agent_chat_allowed?(user)
    hook = agent_chat_allowed
    (hook.respond_to?(:call) ? hook.call(user) : hook) ? true : false
  rescue StandardError => e
    Rails.logger&.warn("[studio] agent_chat_allowed raised #{e.class}: treated as not allowed") if defined?(Rails.logger)
    false
  end

  # Who may talk by voice (docs/AGENT_CHAT.md, "Talking by voice"): a callable
  # taking the signed-in user. It decides who sees the chat's microphone, who
  # may post a take to POST /voice/takes (each one is a paid vendor call), and
  # whether the proxy forwards a message's `voice`. A signed-out visitor is
  # never asked about: no user, no voice. While testing, an app narrows it:
  #
  #   config.voice_chat_allowed = ->(user) { user.admin? }
  #
  # A user Studio.agent_chat_allowed refuses may not talk either, whatever this says.
  mattr_accessor :voice_chat_allowed, default: ->(user) { user.present? }

  # The one reading of Studio.voice_chat_allowed. False for no user, and for a user
  # the chat itself refuses, whatever the hook says. A hook that raises answers false and logs: the safe answer on a
  # paid, sign-in-only control, and a page never falls over because of it.
  def self.voice_chat_allowed?(user)
    return false if user.nil? || !agent_chat_allowed?(user)

    hook = voice_chat_allowed
    (hook.respond_to?(:call) ? hook.call(user) : hook) ? true : false
  rescue StandardError => e
    Rails.logger&.warn("[studio] voice_chat_allowed raised #{e.class}: treated as not allowed") if defined?(Rails.logger)
    false
  end

  class S3ConfigError < StandardError; end

  # Whether to validate the host app's User model at boot. See docs/USER_CONTRACT.md.
  # Set to false in config/initializers/studio.rb to bypass (e.g. during migrations
  # that intentionally break the contract).
  mattr_accessor :validate_user_contract, default: true

  # How loudly the boot check reports a host database missing a column the
  # engine's models write (Studio::HostSchema): :raise, :log, or false for off.
  # nil, the default, means :raise in development and test and :log elsewhere.
  mattr_accessor :host_schema_check, default: nil

  # Does the host load ActiveRecord at all? True for every app that requires
  # `rails/all` or `active_record/railtie` (all the engine's database-backed
  # consumers); false for a FOOTER-ONLY consumer, an app with no database that
  # takes the engine for its site footer and nothing else (docs/SITE_FOOTER.md,
  # "An app with no database").
  #
  # The RAILTIE, not ActiveRecord::Base: the railtie is what an app chooses in
  # config/application.rb, it is defined at require time (before any engine
  # initializer runs), and asking for it autoloads nothing.
  #
  # Three things key off it, each only when it reads false (Studio::Engine):
  # the user-contract check is skipped, the engine's ActiveRecord-dependent
  # app/ roots are kept out of eager loading, and
  # `studio_engine:install:migrations` is a no-op that exits 0. An app WITH
  # ActiveRecord sees none of them change.
  def self.active_record?
    defined?(::ActiveRecord::Railtie) ? true : false
  end

  # Only methods that consumers must explicitly define are checked here.
  # Column accessors (#email, #name, #role) are NOT validated because
  # ActiveRecord defines them lazily — they don't appear on `.instance_methods`
  # until the schema is introspected (typically first record access). Missing
  # columns are caught by the User table schema, not by this validator.
  REQUIRED_USER_INSTANCE_METHODS = %i[admin? display_name].freeze
  REQUIRED_USER_CLASS_METHODS    = %i[find_by].freeze
  # #authenticate is only required when email+password sign-in is enabled.
  # Passwordless apps (the default) never call it.
  PASSWORD_USER_INSTANCE_METHODS = %i[authenticate].freeze

  class UserContractError < StandardError; end
  class HostSchemaError < StandardError; end

  def self.configure
    yield self
  end

  # The sender for transactional mail. Resend is the only provider (SES was
  # retired 2026-10-10): RESEND_MAILER_FROM, then resend_from, then
  # Studio.resend_mailer_from (unset: "<app_name> <team@mcritchie.studio>").
  # `ses_from:` is still ACCEPTED so existing consumer initializers keep
  # booting, and IGNORED: pass resend_from: instead. Set app_name BEFORE this
  # call in the configure block, since the default reads it.
  def self.mailer_from_for_transport(env: ENV, ses_from: nil, resend_from: nil)
    env_value(env, "RESEND_MAILER_FROM") || resend_from || resend_mailer_from
  end

  # The sender for marketing mail, by the same rule; `ses_from:` is ignored.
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

  # True when the given sign-in method is enabled for this app.
  def self.auth_method?(method)
    auth_methods.include?(method.to_sym)
  end

  # True when the given capability feature is enabled for this app. Mirrors
  # auth_method? — apps opt in via config.features in their initializer (see the
  # Studio.features accessor). Tolerates String or Symbol entries and any
  # Enumerable (Array or Set), so `feature?("web3")` and `feature?(:web3)` agree.
  def self.feature?(name)
    features.any? { |f| f.to_sym == name.to_sym }
  end

  # True when the engine login should render a PASSWORD field/form: passwords are enabled
  # (`:password` in auth_methods) AND the host User model actually supports them (responds to
  # `authenticate` — i.e. `has_secure_password`). Both are required, and the second is the
  # belt-and-suspenders: without it, a passwordless app (User with no `authenticate`) rendered
  # the hardcoded password field and 500'd on submit via `user.authenticate` — the whole fleet
  # having moved off passwords, this made the engine default wrong for every consumer. The User
  # check is defensive of a mis-set auth_methods; the contract validation normally guarantees it
  # (validate_user_contract! requires PASSWORD_USER_INSTANCE_METHODS iff auth_method?(:password)).
  def self.password_login_available?
    auth_method?(:password) && user_supports_password?
  end

  # Does the host User model respond to `authenticate` (has_secure_password)? Safe when no User
  # is defined (an engine-only boot / a test with no host model) — answers false rather than raise.
  def self.user_supports_password?
    return false unless defined?(::User) && ::User.respond_to?(:instance_methods)

    PASSWORD_USER_INSTANCE_METHODS.all? { |m| ::User.instance_methods.include?(m) }
  rescue StandardError
    false
  end

  # True when the emailed/inbox magic-link URL is the short /l/<token> — the
  # standard. False means this app draws its own token route instead and owns
  # the matching consume: turf-monster keeps /magic_link/<token> because /l is
  # already its landing-page namespace. Either way the TOKEN is the same short
  # Studio::Link token; only the path in front of it differs.
  def self.magic_link_via_l_route?
    draw_link_routes
  end

  # The floor every developer-desk tool sits on: the local email inbox
  # (Studio::LocalEmailsController) and the local-review mint
  # (Studio::LocalReviewsController). Both hand out sign-in material without
  # authenticating anyone, so both are OFF in production and OFF for any request
  # that did not come from the loopback interface. One spelling, so a tool added
  # later cannot quietly ship a weaker gate. Pass request.local? in.
  def self.local_tool_enabled?(request_local:)
    return false if defined?(Rails) && Rails.respond_to?(:env) && Rails.env.production?

    !!request_local
  end

  def self.local_email_capture?
    return false if defined?(Rails) && Rails.respond_to?(:env) && Rails.env.production?
    return !!local_email_capture unless local_email_capture.nil?

    env_truthy?(ENV["LOCAL_EMAIL_CAPTURE"]) || env_truthy?(ENV["AGENT_WORKTREE"])
  end

  # ---- Shared environment banner ------------------------------------------
  # Rules live in Studio::EnvironmentBanner (pure Ruby, unit-tested); these are
  # the Rails-aware entry points `studio/banners/_environment` calls. A host
  # renders that ONE partial instead of hand-rolling its own strip.

  # True for a stable QA app: Rails-production, but a non-production review
  # target that must identify itself as one. Keyed off QA_ENV, the signal the
  # release conductor already sets on every QA app.
  def self.qa_environment?
    EnvironmentBanner.qa_environment?
  end

  def self.show_environment_banner?(rails_env: rails_env_name)
    EnvironmentBanner.show?(rails_env: rails_env, qa_environment: qa_environment?)
  end

  def self.environment_banner_message(rails_env: rails_env_name, extra: [])
    EnvironmentBanner.message(rails_env: rails_env, qa_environment: qa_environment?, extra: extra)
  end

  # Whether the local email inbox is actually REACHABLE for this request, which
  # is the only honest reason to render a link to it. Deliberately the same
  # gate the controller enforces (local_tool_enabled?), so the banner can never
  # advertise a page that answers 404 — QA gets a status chip instead.
  def self.local_inbox_reachable?(request_local:)
    local_tool_enabled?(request_local: request_local)
  end

  def self.rails_env_name
    return "development" unless defined?(Rails) && Rails.respond_to?(:env)

    Rails.env.to_s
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

  # Verifies that the host app's User model satisfies the engine's expected
  # contract. Raises Studio::UserContractError with a clear pointer to
  # docs/USER_CONTRACT.md if anything required is missing. Called from
  # Engine#after_initialize. Opt out via Studio.validate_user_contract = false.
  def self.validate_user_contract!(user_class)
    return unless validate_user_contract
    return unless user_class.is_a?(Class)

    missing = []
    REQUIRED_USER_CLASS_METHODS.each do |m|
      missing << "User.#{m}" unless user_class.respond_to?(m)
    end
    instance_methods = REQUIRED_USER_INSTANCE_METHODS.dup
    instance_methods.concat(PASSWORD_USER_INSTANCE_METHODS) if auth_method?(:password)
    instance_methods.each do |m|
      missing << "User##{m}" unless user_class.instance_methods.include?(m)
    end

    return if missing.empty?

    raise UserContractError, <<~MSG
      The studio-engine gem's expected User model contract is not satisfied.

      Missing: #{missing.join(", ")}

      See the USER_CONTRACT.md doc in the studio-engine repo for the full
      contract + a minimal compliant example:
        https://github.com/McRitchie-Studio/studio-engine/blob/main/docs/USER_CONTRACT.md

      To bypass this check temporarily, set Studio.validate_user_contract = false
      in config/initializers/studio.rb.
    MSG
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

  # Find a logo from theme_logos by title, with fallback chain:
  # 1. Exact title match
  # 2. "Navbar Logo" fallback
  # 3. First logo in the list
  def self.logo_for(title)
    logos = theme_logos.map { |l| l.is_a?(Hash) ? l : { file: l, title: l } }
    entry = logos.find { |l| l[:title] == title }
    entry ||= logos.find { |l| l[:title] == "Navbar Logo" }
    entry ||= logos.first
    entry ? "/#{entry[:file]}" : nil
  end

  # Sidebar sections resolved for a view context: a callable config is called
  # with the view, keys symbolize, and admin-only sections drop for non-admin
  # viewers. Rendering gates on `.any?`, so [] keeps the navbar untouched.
  def self.sidebar_sections_for(view)
    SidebarSections.resolve(sidebar_sections, view)
  end

  # The standard Chat entry in the footer's Contact column (docs/SITE_FOOTER.md,
  # "The Chat link"). OFF until the app names a path: no path, no entry.
  #
  #   config.site_footer_chat_path = "/chat"       # or ->(view) { view.chat_path }
  #   config.site_footer_chat_label = "Chat"       # the default
  #   config.site_footer_chat_allowed = ->(user) { user&.admin? }  # default: Studio.agent_chat_allowed
  #
  # site_footer_chat_allowed takes the viewer, nil when signed out; a path or a hook
  # that raises hides the entry and logs (SiteFooter.chat_row). Unset, the link follows
  # Studio.agent_chat_allowed, so the link shows to whom the chat answers.
  mattr_accessor :site_footer_chat_path, default: nil
  mattr_accessor :site_footer_chat_label, default: "Chat"
  mattr_accessor :site_footer_chat_allowed, default: nil

  # The site footer's facts resolved for a view (lib/studio/site_footer.rb), or
  # nil when the app turned the footer off (or its own callable answered nil).
  # Unset, the facts are the default footer's. The name defaults to the site
  # identity's title and the logo to the navbar logo, so an app that has set
  # those up says them once; Studio.site_footer_address is the address of any
  # facts that carry none.
  def self.site_footer_for(view)
    return nil unless site_footer_enabled?

    declared = site_footer.nil? ? SiteFooter.default_facts(view, routes: host_route_set) : site_footer
    SiteFooter.resolve(declared, view, name: site_identity[:title], logo: logo_for("Footer Logo"),
                                       booking_path: booking_path_for(view), address: site_footer_address,
                                       chat: SiteFooter.chat_row(view, path: site_footer_chat_path,
                                                                       label: site_footer_chat_label,
                                                                       allowed: site_footer_chat_allowed.nil? ? agent_chat_allowed : site_footer_chat_allowed),
                                       marketing_kit: MarketingKit.page_path(view, host_route_set))
  end

  # The host's route set, for the default footer's legal links. nil outside a
  # booted Rails app.
  def self.host_route_set
    return nil unless defined?(::Rails) && ::Rails.respond_to?(:application) && ::Rails.application

    ::Rails.application.routes
  end

  # The marketing kit: the public page at /marketing-kit (lib/studio/marketing_kit.rb,
  # docs/SITE_FOOTER.md). A Hash, or a callable receiving the view. Unset, the logos
  # and colours derive from the app's own brand artwork and the colours it paints,
  # so a new app has a working page with no setup.
  mattr_reader :marketing_kit, default: nil

  def self.marketing_kit=(declared)
    MarketingKit.validate!(declared)
    @@marketing_kit = declared
  end

  # Whether Studio.routes draws /marketing-kit (Studio::MarketingKitController).
  #
  # ON BY DEFAULT: every app should have a kit. The helper is
  # studio_marketing_kit_path, not marketing_kit_path, because the hub already
  # owns that name, and a second claim on it raises `Invalid route name, already
  # in use` and takes down the host's route set (see draw_admin_emails_routes).
  # The PATH can be shared: a host's own /marketing-kit wins, whichever side of
  # Studio.routes it is drawn on (Studio.marketing_kit_routes).
  mattr_accessor :draw_marketing_kit_routes, default: true

  # The kit for a view. `declared` lets a page render a kit other than the app's.
  def self.marketing_kit_for(view, declared: marketing_kit)
    colors = marketing_kit_colors
    MarketingKit.resolve(declared, view, logos: theme_logos, theme: colors,
                                         artwork: [["Navbar logo", navbar_wordmark], ["Footer logo", marketing_kit_lockup(view)]],
                                         name: site_identity[:title], dark_ground: colors[:dark])
  end

  # What the app paints: an /admin/theme edit included, as studio_theme_css_tag
  # reads it. An app with no database, or no table yet, paints its config.
  def self.marketing_kit_colors
    return theme_config unless active_record? && defined?(::ThemeSetting)

    ::ThemeSetting.current.resolved_colors
  rescue StandardError
    theme_config
  end

  # The footer's lockup, already resolved for this request where the view is one.
  def self.marketing_kit_lockup(view)
    view.studio_site_footer_facts&.dig(:lockup) if view.respond_to?(:studio_site_footer_facts)
  end

  # Draws the page into `router`, unless the host's own /marketing-kit got there
  # first: then this draws nothing, and the host's page is the only route. A host
  # route drawn later is handled at request time, by the route's constraint.
  #
  # Studio.routes calls this. An app with no database cannot call Studio.routes
  # (docs/SITE_FOOTER.md, "An app with no database") and calls this alone.
  def self.marketing_kit_routes(router)
    router.instance_exec do
      next if MarketingKit.host_route?(@set)

      get MarketingKit::PATH.delete_prefix("/"), to: "#{MarketingKit::CONTROLLER}#show", as: MarketingKit::ROUTE_NAME,
          format: false, constraints: MarketingKit::YieldToHostRoute.new(@set)
    end
  end

  # Navbar links resolved for a view context (lib/studio/navbar_links.rb).
  def self.navbar_links_for(view)
    NavbarLinks.resolve(navbar_links, view)
  end

  # The signed-out CTA for a view, or nil for the sign-in button
  # (lib/studio/navbar_signed_out_cta.rb).
  def self.navbar_signed_out_cta_for(view)
    NavbarSignedOutCta.resolve(navbar_signed_out_cta, view)
  end

  # The navbar item partial specs for a view (lib/studio/navbar_slots.rb).
  def self.navbar_items_for(view)
    NavbarSlots.resolve_items(navbar_items, view)
  end

  # The avatar badge partial spec for a view, or nil (lib/studio/navbar_slots.rb).
  def self.navbar_avatar_badge_for(view)
    NavbarSlots.resolve_badge(navbar_avatar_badge, view)
  end

  # The in-header bar partial specs for a view (lib/studio/navbar_slots.rb).
  def self.navbar_header_bars_for(view)
    NavbarSlots.resolve_header_bars(navbar_header_bars, view)
  end

  # The menu trigger partial spec for a view, or nil (lib/studio/navbar_slots.rb).
  def self.navbar_menu_trigger_for(view)
    NavbarSlots.resolve_menu_trigger(navbar_menu_trigger, view)
  end

  # The account control's host sidebar for a view, or nil
  # (lib/studio/navbar_account_sidebar.rb).
  def self.navbar_account_sidebar_for(view)
    NavbarAccountSidebar.resolve(navbar_account_sidebar, view)
  end

  # The signed-in user's navbar name for a view (lib/studio/navbar_identity.rb).
  def self.navbar_user_name_for(user, view = nil)
    NavbarIdentity.user_name(user, view, config: navbar_user_name)
  end

  # The engine's standard /profile rows. Hosts compose against this rather than
  # restating a literal list, so a later release that adds a standard row
  # delivers it to every app that used the seam as intended.
  def self.default_profile_sections
    ProfileSections.defaults
  end

  # Profile rows resolved for a view context: a callable config is called with
  # the view, keys symbolize, admin-only rows drop for non-admin viewers, and
  # rows this host's user model cannot serve drop entirely. `nil` config resolves
  # to the standard page.
  def self.profile_sections_for(view, page: nil)
    ProfileSections.resolve(profile_sections, view, page: page)
  end

  # The purpose headers a speculative fetch carries: Turbo's X-Sec-Purpose, the
  # browser's Sec-Purpose (link prefetch, speculation rules) and the older
  # Purpose. A prefetch must not act: Studio::ErrorHandling refuses a prefetched
  # sign-out with it, and a host can ask it of any other GET that writes.
  PREFETCH_PURPOSE = /\bprefetch\b/i
  PREFETCH_HEADERS = %w[X-Sec-Purpose Sec-Purpose Purpose].freeze

  def self.prefetch_request?(request)
    PREFETCH_HEADERS.any? { |name| request.headers[name].to_s.match?(PREFETCH_PURPOSE) }
  end

  def self.env_truthy?(value)
    %w[1 true yes on].include?(value.to_s.strip.downcase)
  end

  def self.routes(router)
    router.instance_exec do
      get  "login",  to: "sessions#new"

      # Email + password sign-in, drawn only for an app that declares :password.
      # SessionsController#create calls user.authenticate, which a passwordless
      # User does not define: on a passwordless app this POST answered 500 for a
      # member's address and 422 for a stranger's, which told anyone who asked
      # who the members are. Undrawn, it answers 404 for every address.
      # GET /login stays drawn for every app: it is the sign-in page, and
      # login_path names it.
      post "login", to: "sessions#create" if Studio.auth_method?(:password)

      post "sso_continue", to: "sessions#sso_continue"
      get  "sso_login",    to: "sessions#sso_login"
      # Sign-out answers GET (every host's Log out link) and DELETE (a button_to
      # form). A prefetch of either is refused before the action runs
      # (Studio::ErrorHandling#refuse_prefetched_sign_out).
      match "logout", to: "sessions#destroy", via: %i[get delete], as: :logout
      get  "signup", to: "registrations#new"
      post "signup", to: "registrations#create"
      get  "auth/:provider/callback", to: "omniauth_callbacks#create"
      get  "auth/failure", to: "omniauth_callbacks#failure"

      # "Request Google setup", the button in the Google modal an app shows
      # while its OAuth client is unset (Studio::GoogleSignIn). Mails the team
      # once per app per day, and answers 404 once the
      # button posts; unauthenticated, since the person asking cannot
      # sign in yet. Drawn whenever the Google button can be.
      if Studio.auth_method?(:google)
        post "_studio/google_setup_request", to: "studio/google_setup_requests#create",
             as: :studio_google_setup_request
      end

      # The daily health report as JSON, for the hub's central 07:00 pull
      # (Studio::HealthReportsController). Drawn in EVERY environment, production
      # included: the controller is the gate, answering 404 until the app names
      # a token (Studio.health_report_token / STUDIO_HEALTH_TOKEN) and 401 to a
      # request that does not present it.
      get "_studio/health_report", to: "studio/health_reports#show", as: :studio_health_report,
          defaults: { format: :json }

      # The on-demand modal fragments (Studio::ModalsController, Studio.modals).
      # Drawn for every app: the controller is the gate, answering 404 for any
      # id the registry does not name, so an app that registers nothing serves
      # nothing. HTML only; studio/modal_host is its one caller.
      get "_studio/modals/:id", to: "studio/modals#show", as: :studio_modal,
          constraints: { id: /[a-z0-9][a-z0-9_-]*/ },
          defaults: { format: :html }

      # Developer-desk tools. Drawn outside production, and each controller
      # re-checks Studio.local_tool_enabled? per request (loopback only) — the
      # route being absent is the outer gate, not the only one.
      unless defined?(Rails) && Rails.respond_to?(:env) && Rails.env.production?
        get "_studio/local_emails", to: "studio/local_emails#index", as: :studio_local_emails
        get "_studio/local_review", to: "studio/local_reviews#show",  as: :studio_local_review
      end

      # Passwordless email (magic link) — the REQUEST half only. Helper:
      # magic_link_request_path (POST an email address, get a link mailed).
      #
      # The token-bearing half moved to /l/<token> below (0.31.0). There is one
      # token format now — a short Studio::Link row — and one place that burns
      # it, so the old /magic_link/:token confirm+consume pair would have been a
      # second door onto the same lock.
      if Studio.draw_auth_routes && Studio.auth_method?(:magic_link)
        post "magic_link", to: "magic_links#create", as: :magic_link_request
      end

      # Unified short-token links — /l/<token> for magic sign-in links + referral
      # links (Studio::Link). Studio::LinksController dispatches by kind: a
      # magic_link renders the scanner-safe confirm interstitial then POSTs to
      # consume; a referral captures attribution + redirects. Helpers: link_path
      # / link_url(token:) and link_consume_path. Drawn for every consumer
      # (including draw_auth_routes=false apps) unless draw_link_routes is off.
      if Studio.draw_link_routes
        get  "l/:token", to: "studio/links#show",    as: :link,
             constraints: { token: %r{[^/]+} }
        post "l/:token", to: "studio/links#consume", as: :link_consume,
             constraints: { token: %r{[^/]+} }
      end

      # The shared agent chat's proxy (Studio::AgentChatsController): the
      # browser's two calls, which the app's server forwards to the hub. Drawn
      # only for an app that names a soul (Studio.agent_chat_souls).
      if Studio.agent_chat_soul_list.any?
        post "agent_chat/messages", to: "studio/agent_chats#create", as: :studio_agent_chat_messages,
             defaults: { format: :json }
        get  "agent_chat/turns",    to: "studio/agent_chats#turns",  as: :studio_agent_chat_turns,
             defaults: { format: :json }
      end

      # The session-drift rehydrate endpoint (Studio::SessionStatesController).
      # OPT-IN — see Studio.draw_session_routes. JSON only: the browser store is
      # its one caller, and an HTML answer would only ever be a mistake.
      if Studio.draw_session_routes
        get "session/state", to: "studio/session_states#show", as: :studio_session_state,
            defaults: { format: :json }
      end

      # Knowledge layer — /admin/knowledge (Studio::KnowledgeDoc): folder/flat
      # document browser, upload-to-inbox intake, per-agent access map,
      # 15-minute presigned downloads, and the inline document preview. Opt-in (default off) like every route
      # surface, so no app grows an admin page it never asked for.
      if Studio.draw_knowledge_routes
        get   "admin/knowledge",     to: "studio/knowledge_docs#index", as: :admin_knowledge
        post  "admin/knowledge",     to: "studio/knowledge_docs#create"
        # Coverage (expected vs uploaded) — MUST precede the :id route below,
        # or "coverage" is swallowed as a document id.
        get   "admin/knowledge/coverage", to: "studio/knowledge_docs#coverage",
              as: :admin_knowledge_coverage
        post  "admin/knowledge/expectations", to: "studio/knowledge_docs#create_expectation",
              as: :admin_knowledge_expectations
        patch "admin/knowledge/expectations/:id", to: "studio/knowledge_docs#update_expectation",
              as: :admin_knowledge_expectation
        get   "admin/knowledge/:id", to: "studio/knowledge_docs#show",  as: :admin_knowledge_doc
        patch "admin/knowledge/:id", to: "studio/knowledge_docs#update"
        get   "admin/knowledge/:id/download", to: "studio/knowledge_docs#download",
              as: :admin_knowledge_doc_download
        # The inline preview the show page lazy-loads (Studio::KnowledgePreview).
        get   "admin/knowledge/:id/preview", to: "studio/knowledge_docs#preview",
              as: :admin_knowledge_doc_preview
      end

      # Solana / Phantom wallet sign-in (nonce challenge + signature verify),
      # plus the MOBILE deep-link callback Phantom redirects back to. The
      # callback used to be listed here as app-specific and is not any more —
      # it was promoted with the deep link itself, because the hub had no
      # mobile wallet path at all and copying 400 lines of SIWS protocol per
      # app is how the picker came to exist three times. Account-linking and
      # the OAuth popup DO stay app-side.
      #
      # The gate is auth_methods, NOT auth_methods && feature?(:web3), even though
      # an app's auth modal computes its wallet button from both (the engine's
      # standard card is studio/auth/_sign_in_modal, which takes the wallet
      # button as an extras: partial; until turf-monster adopts it, its own
      # app/views/modals/_auth.html.erb computes the button). Deliberate: auth_methods says
      # which CREDENTIALS this app accepts, features gates PRODUCT SURFACES, and
      # these three paths are the credential exchange itself. phantom_callback is
      # the mobile deep-link RETURN url — a wallet app that declared :wallet but
      # forgot :web3 would dead-end the handshake inside the user's wallet app
      # with no server-side trace, which is a worse failure than an endpoint that
      # draws while the UI hides its button. Keying on the app's own declaration
      # also keeps the two knobs independent, so an app may offer wallet SIGN-IN
      # without shipping on-chain product surfaces.
      #
      # What stops a plain web2 app from publishing these is that :wallet is no
      # longer in the auth_methods default — see that accessor above.
      if Studio.draw_auth_routes && Studio.auth_method?(:wallet)
        get  "auth/solana/nonce",  to: "solana_sessions#nonce",  as: :solana_nonce
        post "auth/solana/verify", to: "solana_sessions#verify", as: :solana_verify
        get  "auth/phantom/callback", to: "solana_sessions#phantom_callback",
             as: :phantom_callback
      end

      # The shared profile page. ON by default — unlike /admin/emails and the
      # onboarding pair, `profile` is claimed by no consumer, so drawing it
      # cannot take an app's route set down. See Studio.draw_profile_routes.
      #
      # Avatar is its own PATCH rather than a field on #update: an attachment
      # param submitted empty PURGES the attachment, so a single form carrying
      # both would delete someone's photo every time they edited their name.
      if Studio.draw_profile_routes
        get    "profile",        to: "studio/profiles#show",   as: :profile
        get    "profile/edit",   to: "studio/profiles#edit",   as: :edit_profile
        patch  "profile",        to: "studio/profiles#update"
        patch  "profile/avatar", to: "studio/profiles#avatar", as: :profile_avatar
        # DELETE, because unlinking removes an identity. Linking is not drawn
        # here: it is OmniAuth's own /auth/:provider, which the middleware owns.
        delete "profile/google", to: "studio/profiles#unlink_google",
               as: :profile_unlink_google

        # POST joins, DELETE leaves — the verbs the two actions actually are, on
        # one path. Not a PATCH on the profile: subscribing is its own decision
        # with its own confirmation, and folding it into the bulk field save would
        # mean every name change re-asserted a mailing-list preference.
        post   "profile/newsletter", to: "studio/profiles#subscribe_newsletter",
               as: :profile_newsletter
        delete "profile/newsletter", to: "studio/profiles#unsubscribe_newsletter"

        # The voice row. POST saves (or replaces) the voice from the setup's
        # vectors; DELETE removes it. Drawn with the page, like the newsletter
        # pair; the actions refuse unless the row renders (Studio.voice_profile
        # on, and the user has the columns).
        post   "profile/voice", to: "studio/profiles#save_voice", as: :profile_voice
        delete "profile/voice", to: "studio/profiles#delete_voice"
      end

      # Understand: one signed-in take in, {text, speaker, score} out
      # (Studio::VoiceTakesController, docs/VOICE_TRANSCRIPTION.md). Drawn only
      # for an app that turns it on, because every take is a paid vendor call.
      if Studio.voice_transcription
        post "voice/takes", to: "studio/voice_takes#create", as: :studio_voice_takes
      end

      resources :error_logs, only: [:index, :show]

      # Admin
      get   "admin/theme",            to: "theme_settings#edit",       as: :admin_theme
      patch "admin/theme",            to: "theme_settings#update",     as: :admin_theme_update
      post  "admin/theme/regenerate", to: "theme_settings#regenerate", as: :admin_theme_regenerate
      get   "admin/schema",           to: "schema#index",              as: :admin_schema

      # The shared geo manager (/admin/geo) + the public detection probe
      # (/geo/check). OPT-IN — see Studio.draw_geo_routes: turf-monster owns all
      # four of these helper names today, and drawing a name an app already has
      # raises `Invalid route name, already in use` while that app's routes.rb
      # loads, which kills every route in it. An app opts in from its initializer
      # once its local copies are deleted:
      #
      #   config.draw_geo_routes = true
      #
      # This gates only the PAGE and the probe. Detection, the badge, the policy
      # and the gate are always available to an app that includes
      # Studio::GeoDetection — an app is geo-aware whether or not it draws these.
      if Studio.draw_geo_routes
        get   "geo/check",        to: "studio/geo_settings#check",           as: :geo_check
        get   "admin/geo",        to: "studio/geo_settings#edit",            as: :admin_geo
        patch "admin/geo",        to: "studio/geo_settings#update",          as: :admin_geo_update
        post  "admin/geo/toggle", to: "studio/geo_settings#toggle_override", as: :admin_geo_toggle
      end

      # The link-preview default (/admin/link_preview): the image, title and
      # description every page unfurls with unless it overrides them. ON by
      # default (Studio.draw_link_preview_routes) because no consumer owns these
      # names; an app can still switch it off from its initializer.
      if Studio.draw_link_preview_routes
        get    "admin/link_preview",       to: "studio/site_identities#edit",          as: :admin_link_preview
        patch  "admin/link_preview",       to: "studio/site_identities#update"
        delete "admin/link_preview/image", to: "studio/site_identities#destroy_image", as: :admin_link_preview_image
      end
      # The public user page (/u/:username): avatar and username only, and the
      # user's avatar as its link-preview image. OPT-IN — see
      # Studio.draw_public_user_routes. `format: false` because usernames may
      # carry a dot, which would otherwise be read as a format extension.
      if Studio.draw_public_user_routes
        get "u/:username", to: "studio/public_users#show", as: :studio_public_user,
            format: false, constraints: { username: %r{[^/]+} }
      end

      # The booking page (/schedule): Google Calendar's appointment page inline,
      # with the site footer. OPT-IN — see Studio.draw_booking_routes.
      if Studio.draw_booking_routes
        get "schedule", to: "studio/bookings#show", as: :studio_booking
      end

      # The marketing kit (/marketing-kit): public, ON by default. A host's own
      # page of the same path wins. See Studio.marketing_kit_routes.
      Studio.marketing_kit_routes(self) if Studio.draw_marketing_kit_routes

      # The living style guide (StyleController#index).
      get   "admin/style",            to: "style#index",               as: :admin_style
      # One page of the Loaders section's demo feed (its live infinite scroll).
      get   "admin/style/loaders_feed", to: "style#loaders_feed",      as: :admin_style_loaders_feed

      # The component gallery: Lookbook over the engine's ViewComponent previews.
      # The router refuses anyone but a signed-in admin, so a visitor and a
      # non-admin get 404 (Studio::ComponentGallery::AdminConstraint). Drawn
      # only where the host's bundle loaded lookbook: in development and test,
      # and in production only where Studio.lookbook_in_production is set.
      if Studio.lookbook_mounted?
        constraints(Studio::ComponentGallery::AdminConstraint.new) do
          mount Lookbook::Engine, at: Studio::ComponentGallery::MOUNT_PATH, as: :studio_component_gallery
          mount Rack::Files.new(Studio::ComponentGallery.lookbook_assets_root),
                at: Studio::ComponentGallery::ASSETS_PATH, as: :studio_component_gallery_assets
        end
      end

      # The standard transactional-email page. Canonical at /admin/emails
      # (Studio::EmailsController): index lists every registered email with its
      # live banner and whether that banner is inherited or app-owned; update
      # stores this app's own override; destroy drops it back to the inherited
      # default. Surfaced from each app's admin sidebar.
      #
      # OPT-IN, and it has to be. turf-monster ALREADY owns /admin/emails —
      # `namespace :admin { get "emails", as: :emails }` (its EmailCatalog
      # manager) — which claims the SAME path and the SAME helper names,
      # admin_emails_path and admin_email_path. Drawing these unconditionally
      # raises `ArgumentError: Invalid route name, already in use: 'admin_emails'`
      # while turf-monster's own routes.rb is loading, which takes down its
      # ENTIRE route set (every admin_*_path in the app goes undefined) — not a
      # shadowed page, a dead app. Confirmed on consumer CI, PR #86.
      #
      # A host cannot opt out of something that breaks it before its config is
      # read, and consumer CI runs each consumer's `main` — so default-on cannot
      # be fixed from inside the engine. Default-off, and each app's adoption
      # task turns it on. Flip the default once no consumer's main owns the name.
      #
      # This gates only the PAGE. The registry and the two-layer image resolution
      # are always on, and the engine's own UserMailer already calls
      # Studio::EmailCatalog.resolved_url — so an app is branded on day one whether
      # or not it draws the page.
      if Studio.draw_admin_emails_routes
        get    "admin/emails",          to: "studio/emails#index", as: :admin_emails
        # /raw is drawn BEFORE /:key so "raw" is never captured as a key.
        get    "admin/emails/:key/raw", to: "studio/emails#raw",   as: :admin_email_raw,
               constraints: { key: /[a-z0-9_]+/ }
        get    "admin/emails/:key",     to: "studio/emails#show",  as: :admin_email,
               constraints: { key: /[a-z0-9_]+/ }
        # Same path, same helper (admin_email_path) — a named route only needs
        # to be declared once per name, and these share the show route's URL.
        patch  "admin/emails/:key",     to: "studio/emails#update",
               constraints: { key: /[a-z0-9_]+/ }
        delete "admin/emails/:key",     to: "studio/emails#destroy",
               constraints: { key: /[a-z0-9_]+/ }
        # Operator-tunable per-email settings (the banner scrim today). Separate
        # from #update, which takes an image upload.
        patch  "admin/emails/:key/settings", to: "studio/emails#settings",
               as: :admin_email_settings, constraints: { key: /[a-z0-9_]+/ }
        # The banner's words and logo. Its own route so writing a sentence and
        # nudging the tint save independently.
        patch  "admin/emails/:key/copy", to: "studio/emails#copy",
               as: :admin_email_copy, constraints: { key: /[a-z0-9_]+/ }
        # The per-email logo. Separate from the banner upload above — different
        # picture, different ImageCache purpose, independently revertible.
        patch  "admin/emails/:key/logo", to: "studio/emails#logo",
               as: :admin_email_logo, constraints: { key: /[a-z0-9_]+/ }
      end

      # The shared first-name onboarding step's two writes. OPT-IN — see
      # Studio.draw_onboarding_routes above: turf-monster owns these exact helper
      # names today, and drawing them there before its adoption task deletes the
      # local pair kills every route in that app.
      #
      # The paths match the partial's defaults, so a host that opts in and has no
      # other onboarding of its own needs no further wiring.
      if Studio.draw_onboarding_routes
        post "onboarding/first_name",      to: "studio/onboarding#first_name",
             as: :onboarding_first_name
        post "onboarding/skip_first_name", to: "studio/onboarding#skip_first_name",
             as: :onboarding_skip_first_name
      end

      # Surveys (docs/SURVEYS.md). Both halves OPT-IN — see
      # Studio.draw_survey_routes and Studio.draw_admin_survey_routes.
      if Studio.draw_survey_routes
        slug = { slug: Studio::Survey::ROUTE_SLUG }
        get   "surveys/:slug",              to: "studio/surveys#show",   as: :studio_survey, constraints: slug
        post  "surveys/:slug",              to: "studio/surveys#submit", constraints: slug
        patch "surveys/:slug/answers/:key", to: "studio/surveys#answer", as: :studio_survey_answer,
              constraints: slug.merge(key: Studio::Survey::ROUTE_KEY)
        get   "surveys/:slug/thanks",       to: "studio/surveys#thanks", as: :studio_survey_thanks, constraints: slug
      end

      if Studio.draw_admin_survey_routes
        get "admin/surveys",              to: "studio/admin_surveys#index",  as: :admin_surveys
        get "admin/surveys/:slug/export", to: "studio/admin_surveys#export", as: :admin_survey_export,
            constraints: { slug: %r{[^/.]+} }, defaults: { format: :csv }
        get "admin/surveys/:slug",        to: "studio/admin_surveys#show",   as: :admin_survey,
            constraints: { slug: %r{[^/.]+} }
      end

      # Model-page protocol (v1) — a reusable per-record inspector. Drawn into
      # every consuming app: /models/:model/:id renders one record as pretty JSON
      # plus a copy/paste rails-console command; /models/:model/random bounces to
      # a random record of that model. Admin-only (Studio::ModelsController).
      # Ships an EMPTY registry — a host enables a model in an initializer with
      # `Studio::ModelPage.register("release", Release, lookup: :slug)`. `random`
      # is drawn BEFORE `:id` so it is not captured as a record identifier.
      get "models/:model/random", to: "studio/models#random", as: :studio_model_random
      get "models/:model/:id",    to: "studio/models#show",   as: :studio_model
    end
  end
end
