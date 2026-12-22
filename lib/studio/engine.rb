require_relative "log_rotation"
require_relative "component_gallery"
# Components (docs/FRONT_END_STANDARD.md). Required here, not left to the host's
# Gemfile, because every app takes ViewComponent through this engine.
#
# Lookbook, the gallery, is NOT required here: an app that wants it bundles it
# (see the gemspec), and Bundler.require loads it. Listed AFTER studio-engine, so
# view_component is required first: its after_initialize, which decides whether
# to draw its own preview routes, must run before Lookbook's, which turns
# previews on for its own use. Studio::ComponentGallery.load_order_ok? records
# the order this file saw; out of order, the gallery is not mounted.
Studio::ComponentGallery.lookbook_loaded_before_engine = defined?(::Lookbook::Engine) ? true : false
require "view_component"
# Google sign-in ships ready (Studio::GoogleSignIn): the strategy, and the CSRF
# check on its POST-only request phase. Required here because Bundler.require
# loads only the gems a host's Gemfile names, and a new app names none of these.
# The CSRF gem registers a Railtie, so it has to load before the app initializes,
# which a require at engine load does. Idempotent beside a host's own require.
require "omniauth"
require "omniauth-google-oauth2"
require "omniauth/rails_csrf_protection"
require_relative "google_sign_in"

module Studio
  class Engine < ::Rails::Engine
    # Cap the local (development + test) log files, for every host app and
    # every future one, with nobody running anything.
    #
    # ORDERING IS THE WHOLE TRICK — do not demote this to a bare initializer.
    # Rails' `:initialize_logger` is a BOOTSTRAP initializer, so it runs before
    # every railtie/engine initializer and does `Rails.logger ||= config.logger
    # || <default>`. An engine that assigns `app.config.logger` from an ordinary
    # initializer is a silent NO-OP: Rails.logger is already built. Verified,
    # not assumed — a probe boot kept Rails' 100 MB cap and its own file.
    # So this hands Rails the size BEFORE Rails builds the logger, which is
    # exactly the knob `:initialize_logger` reads:
    #   ActiveSupport::Logger.new(config.default_log_file, 1, config.log_file_size)
    # and Rails keeps ownership of the path, formatter, level, and tagging.
    #
    # `after: :load_environment_hook` pins the lower edge of that window for two
    # reasons: config/environments/*.rb is loaded by `:load_environment_config`
    # (declared `before: :load_environment_hook`), so the host's own choices are
    # already visible here; and it keeps Railtie's implicit `after: <previous
    # initializer>` chaining from dragging `studio.assets` forward with us.
    # WHICH cap (and whether to touch anything at all) is Studio::LogRotation's
    # decision — Rails-free, and unit-tested a branch at a time.
    #
    # The host's escape hatch, `Studio.local_log_max_bytes`, is read here rather
    # than from config.x.<key>: an unset config.x key returns an empty
    # ActiveSupport::OrderedOptions, NOT nil, so `config.x.foo || default`
    # silently assigns the OrderedOptions and rotation then dies inside a
    # rescued comparison. The behavioral test caught that; a config read-back
    # would have called it green.
    # STORAGE, PART 1: THE ACTIVE STORAGE SERVICES (Studio::Storage). Active
    # Storage builds its service registry in an on_load(:active_storage_blob)
    # hook its "active_storage.services" initializer registers, reading
    # config.active_storage.service_configurations, or config/storage.yml when
    # that is nil. Hooks run in registration order, so this one, registered
    # BEFORE that initializer, runs first and hands it the app's own services
    # with the engine's `amazon` / `amazon_dev` merged under them (an app's
    # service of the same name wins). Lazy like Active Storage's own read: it
    # runs when Blob first loads, after every host initializer, so it sees the
    # host's s3_bucket_prefix. An app still configuring Studio::S3 itself
    # (Studio::Storage.owns_connection? false) keeps its services as they are.
    # Declared first in this class so Railtie's
    # implicit `after: <previous initializer>` chaining ties it to nothing.
    initializer "studio.storage.services", before: "active_storage.services" do |app|
      ActiveSupport.on_load(:active_storage_blob) do
        next unless Studio::Storage.enabled? && Studio::Storage.owns_connection?

        storage = app.config.active_storage
        storage.service_configurations = Studio::Storage.merge_services(
          storage.service_configurations || Studio::Storage.storage_file_configurations(Rails.root, Rails.env)
        )
      end
    end

    initializer "studio.logger", before: :initialize_logger, after: :load_environment_hook do |app|
      cap = Studio::LogRotation.cap_for(
        env: Rails.env,
        host_logger: app.config.logger,
        override: Studio.local_log_max_bytes
      )
      app.config.log_file_size = cap if cap
    end

    initializer "studio.assets" do |app|
      # app/assets/javascripts/studio: the vendored third-party builds, each
      # loaded as an ES module (Alpine by the head's type="module" tag,
      # canvas-confetti and SortableJS through their importmap pins, Leaflet by
      # studio/footer_map's import(), Cropper.js by studio/_cropper_assets'
      # two tags), and studio/session.js, the one classic
      # script (layouts/studio/_head says why), with studio/page_transition_reveal.js,
      # the other classic one. The engine's own modules are under app/javascript,
      # enumerated below.
      app.config.assets.precompile += %w[
        studio/sticky_table_header.css
        studio/alpine.js
        studio/canvas_confetti.js
        studio/sortable.js
        studio/leaflet.js
        studio/leaflet.css
        studio/cropper-1.6.2.min.js
        studio/cropper-1.6.2.min.css
        studio/session.js
        studio/page_transition_full_load.css
        studio/page_transition_reveal.js
        studio/montserrat-latin.woff2
        studio/montserrat-latin-ext.woff2
      ]

      # The INHERITED default email banners (Studio::EmailCatalog). They ride the
      # gem so a brand-new app sends branded email on day one with an empty S3
      # bucket. Enumerated from disk rather than listed by hand so adding a
      # default is a one-file change. Sprockets hosts (mcritchie-studio,
      # turf-monster) need the explicit precompile entry; propshaft hosts
      # (mcritchie-industries, moms-app) serve everything on config.assets.paths
      # and ignore this list.
      # Named on the CLASS, not bare: an initializer block is instance_exec'd on
      # an Engine INSTANCE, where a bare call resolves to nothing and boots red.
      app.config.assets.precompile += Studio::Engine.default_email_banner_logical_paths

      # The subdivision flags behind the shared geo badge. Same reasoning as the
      # banners above: a sprockets host needs each logical path enumerated, and
      # enumerating from disk means adding a flag is a one-file change. Only the
      # US set ships — every other country's badge renders an emoji flag, which
      # costs no bytes at all.
      app.config.assets.precompile += Studio::Engine.subdivision_flag_logical_paths

      # The engine's ES modules (app/javascript), which config/importmap.rb pins.
      # On the asset paths so an importmap pin resolves on sprockets and propshaft
      # alike, and enumerated for sprockets' precompile list like the banners.
      javascript_root = Studio::Engine.root.join("app/javascript").to_s
      if app.config.assets.respond_to?(:paths) && app.config.assets.paths.is_a?(Array)
        app.config.assets.paths << javascript_root unless app.config.assets.paths.map(&:to_s).include?(javascript_root)
      end
      app.config.assets.precompile += Studio::Engine.javascript_module_logical_paths
    end

    # ---- THE ENGINE'S IMPORTMAP PINS ------------------------------------------
    #
    # A host draws the engine's pins with no edit of its own: this adds the
    # engine's config/importmap.rb to importmap-rails' list of maps BEFORE
    # importmap-rails draws them (its "importmap" initializer appends the host's
    # config/importmap.rb last). The host's map is drawn after the engine's, so a
    # host that pins the same name wins. This is the mechanism importmap-rails
    # documents for engines ("Composing import maps").
    #
    # The contract a module joins by being here:
    #   - it lives under app/javascript/studio/ and is pinned as "studio/<name>";
    #   - pins are NOT preloaded, so a page fetches only the modules it imports;
    #   - its logical asset path shares the studio/ prefix with the files in
    #     app/assets/javascripts/studio (vendored builds, studio/session.js), so
    #     a module may not reuse one of those names (test/integration/engine_importmap_pins_test.rb).
    # A host without importmap-rails (a footer-only consumer) skips this.
    initializer "studio.importmap", before: "importmap" do |app|
      next unless app.config.respond_to?(:importmap)

      app.config.importmap.paths << Studio::Engine.root.join("config/importmap.rb")
      app.config.importmap.cache_sweepers << Studio::Engine.root.join("app/javascript")
    end

    # ---- COMPONENTS AND THE GALLERY -------------------------------------------
    #
    # ViewComponent reads its preview settings in "view_component.set_configs",
    # so these land first. The previews live in app/components/previews, which
    # is its own autoload root (below): Studio::BadgeComponentPreview, not
    # Previews::Studio::BadgeComponentPreview. ViewComponent's own preview pages
    # move behind the admin wall (PREVIEWS_ROUTE, PREVIEWS_CONTROLLER), and each
    # preview renders in a layout carrying the host's stylesheets.
    paths.add "app/components/previews", autoload: true

    initializer "studio.view_component", before: "view_component.set_configs" do |app|
      previews = app.config.view_component.previews
      preview_path = Studio::Engine.root.join("app/components/previews").to_s
      previews.paths << preview_path unless previews.paths.include?(preview_path)
      previews.route = Studio::ComponentGallery::PREVIEWS_ROUTE
      previews.controller = Studio::ComponentGallery::PREVIEWS_CONTROLLER
      previews.default_layout = Studio::ComponentGallery::PREVIEW_LAYOUT
    end

    # Lookbook's settings, before Lookbook's after_initialize reads them and
    # before the host's config/initializers, so a host can still change one.
    #
    # It also takes Lookbook's UI assets off the public middleware stack.
    # Lookbook serves /lookbook-assets through a Rack::Static it adds for every
    # request; Studio.routes serves the same files from inside the admin
    # constraint instead, so an app that does not draw the gallery serves none
    # of Lookbook and a visitor never learns it is there. The delete matches by
    # class, so a host cannot add a Rack::Static of its own (none does).
    initializer "studio.component_gallery", after: "lookbook.assets.serve" do
      next unless Studio::ComponentGallery.lookbook_loaded?

      warn Studio::ComponentGallery::LOAD_ORDER_WARNING unless Studio::ComponentGallery.load_order_ok?
      Studio::ComponentGallery.configure_lookbook!(::Lookbook.config)
      config.app_middleware.delete(::Rack::Static)
    end

    # Logical asset paths ("emails/magic-link.png") for every default banner the
    # gem ships.
    def self.default_email_banner_logical_paths
      Dir[File.expand_path("../../app/assets/images/emails/*", __dir__)]
        .select { |path| File.file?(path) }
        .map { |path| "emails/#{File.basename(path)}" }
        .sort
    end

    # The engine's browser boot, which layouts/studio/_head imports on every page.
    JAVASCRIPT_BOOT_MODULE = "studio/application"

    # A static `import ... from "x"` or `import "x"`, across lines.
    JAVASCRIPT_STATIC_IMPORT = /^\s*import\s+(?:[\w$*{}\s,]+?\s+from\s+)?["']([^"']+)["']/

    # Every "studio/<name>" module the boot imports statically, followed through
    # their own imports. config/importmap.rb preloads exactly these, so the boot
    # costs one round trip and a page still fetches no other engine module until
    # it imports one. Derived from the import statements, so a controller the boot
    # registers is preloaded by being imported.
    def self.javascript_boot_graph
      base = File.expand_path("../../app/javascript", __dir__)
      graph = []
      queue = [JAVASCRIPT_BOOT_MODULE]
      while (name = queue.shift)
        path = File.join(base, "#{name}.js")
        next if graph.include?(name) || !File.file?(path)

        graph << name
        imports = File.read(path).scan(JAVASCRIPT_STATIC_IMPORT).flatten
        queue.concat(imports.select { |dependency| dependency.start_with?("studio/") })
      end
      graph.sort
    end

    # Logical asset paths ("studio/local_path.js") for every ES module the
    # engine pins (config/importmap.rb).
    def self.javascript_module_logical_paths
      base = File.expand_path("../../app/javascript", __dir__)
      Dir[File.join(base, "**/*.js")]
        .select { |path| File.file?(path) }
        .map { |path| path.delete_prefix("#{base}/") }
        .sort
    end

    # Logical asset paths ("state-flags/wa.svg") for every subdivision flag the
    # gem ships.
    # Both the vector art and the small rasters behind it: the badge renders one
    # SVG, /admin/geo's grid renders 52 PNGs (the SVG set is ~10 MB of real
    # vector art, which is not a page's worth of downloads for 16px squares).
    def self.subdivision_flag_logical_paths
      Dir[File.expand_path("../../app/assets/images/state-flags/*", __dir__),
          File.expand_path("../../app/assets/images/state-flags/thumb/*", __dir__)]
        .select { |path| File.file?(path) }
        .map { |path| path.include?("/thumb/") ? "state-flags/thumb/#{File.basename(path)}" : "state-flags/#{File.basename(path)}" }
        .sort
    end

    rake_tasks do
      load File.expand_path("../tasks/studio_email.rake", __dir__)
    end

    # ---- A FOOTER-ONLY CONSUMER: a host with no ActiveRecord ------------------
    #
    # An app with no database can take the engine for its site footer alone
    # (docs/SITE_FOOTER.md, "An app with no database"). Each block below changes
    # nothing for a host that loads ActiveRecord; each one used to be a
    # workaround in the consumer (rantly). Studio.active_record? is the switch.
    # test/integration/footer_only_consumer_test.rb boots that host.

    # The engine's app/ roots a footer-only host must not EAGER load: every one
    # but app/helpers. Its models subclass ApplicationRecord, its controllers
    # skip :require_authentication, its mailers and jobs subclass ActionMailer
    # and ActiveJob, and the two concerns roots (app/controllers/concerns,
    # app/models/concerns) are roots of their OWN to Zeitwerk: excluding
    # app/models does not exclude app/models/concerns, and Sluggable sits
    # there. They stay lazily loadable, and nothing in a
    # host that draws no Studio.routes asks for them.
    #
    # Read off the engine's own eager-load paths rather than listed, so a root
    # added later is excluded by default: the footer-only surface is the helpers
    # (studio_site_footer and its siblings), and a new root earns a place beside
    # them by being made to load without ActiveRecord.
    FOOTER_ONLY_EAGER_ROOTS = %w[app/helpers].freeze

    def self.active_record_dependent_roots
      root_path = root.to_s
      config.all_eager_load_paths.map(&:to_s)
            .select { |path| path.start_with?("#{root_path}/") && File.directory?(path) }
            .reject { |path| FOOTER_ONLY_EAGER_ROOTS.include?(path.delete_prefix("#{root_path}/")) }
            .sort
    end

    # GOOGLE SIGN-IN, the engine's registration (Studio::GoogleSignIn). The
    # middleware is added to every host and decides per request whether it is
    # the google_oauth2 strategy or a pass-through: a host whose own
    # config/initializers/omniauth.rb registers google_oauth2 keeps its own, and
    # the engine never registers a second. It cannot decide here, because the
    # host's initializers have not run yet. `use` appends, and this runs before
    # the host's initializers, so the engine's middleware sits outside the
    # host's OmniAuth::Builder and hands the request on to it.
    #
    # The request phase is POST-only by OmniAuth 2's own default
    # (allowed_request_methods [:post]), and omniauth-rails_csrf_protection
    # checks the token on it; nothing here changes either.
    initializer "studio.google_sign_in" do |app|
      app.config.middleware.use Studio::GoogleSignIn::Middleware
    end

    # The voice row's vectors stay out of every consumer's request log and
    # User#inspect: POST /profile/voice carries voice[embeddings], and the user
    # holds voice_embedding (Voicebox logged vectors until it filtered them).
    # `(\A|\.)` also masks the JSON param wrapper's copy (profile.voice.embeddings).
    # POST /voice/takes carries voice[embedding] (one take's vector) and
    # voice[audio] (the take itself); both are masked the same way.
    initializer "studio.voice_profile.filter_parameters" do |app|
      app.config.filter_parameters += [/(\A|\.)voice\.(embeddings|embedding|audio)\z/, /\Avoice_embedding\z/]
    end

    # The connections' log filter (Studio::Connections::LOG_FILTER): each
    # provider's filter_keys by exact key, and the auth code on the connection
    # controllers. One lambda that reads the registry when it runs, so a
    # provider declared in a host initializer, after this, is covered.
    initializer "studio.connections.filter_parameters" do |app|
      app.config.filter_parameters += [Studio::Connections::LOG_FILTER]
    end

    initializer "studio.footer_only_eager_load" do
      next if Studio.active_record?

      Studio::Engine.active_record_dependent_roots.each do |path|
        Rails.autoloaders.main.do_not_eager_load(path)
      end
    end

    # STORAGE, PART 2: THE BOOT CHECK and Studio::S3 on R2 (Studio::Storage),
    # for an app that names its bucket. After the host's config/initializers,
    # where s3_bucket_prefix and storage_public_url_required are set, and before
    # anything serves. Raising here fails a release phase's db:migrate instead of
    # crash-looping web and worker afterwards. Both switches are always checked;
    # the connection is checked and applied only when the host left s3_endpoint
    # unset, so an app still carrying its own StorageBackend keeps its own rules.
    # Declared LAST among this class's initializers: Railtie chains each
    # initializer `after:` the one declared before it, so anything declared
    # below this would be dragged after the host's initializers too.
    initializer "studio.storage", after: :load_config_initializers do
      next unless Studio::Storage.enabled?

      Studio::Storage.validate!(check_connection: false)
      Studio::Storage.apply_studio_s3_settings!
    end

    # `studio_engine:install:migrations` with no ActiveRecord. Rails defines it
    # for every engine that ships db/migrate, and it invokes
    # `railties:install:migrations`, which only ActiveRecord's tasks define, so
    # it raised and rake exited 1. The hub's release sweep runs it in every
    # member after each engine publish (mcritchie-studio bin/release.rb,
    # install_engine_migrations!) and aborts on a non-zero exit. With no
    # ActiveRecord, Rails' version is not drawn (has_migrations? below) and this
    # one says so and exits 0, writing nothing.
    rake_tasks do
      next if Studio.active_record?

      namespace railtie_name do
        namespace :install do
          desc "No-op: this app loads no ActiveRecord, so it installs none of studio-engine's migrations"
          task :migrations do
            puts "studio-engine: this app loads no ActiveRecord, so there are no migrations to install"
          end
        end
      end
    end

    private

    # Rails' engine reads this to decide whether to draw
    # `<engine>:install:migrations` (Rails::Engine, its rake_tasks block).
    def has_migrations?
      Studio.active_record? && super
    end

    public

    # Survey definitions (docs/SURVEYS.md): every *.rb under
    # Studio.survey_definitions_path, loaded on boot and again on each
    # development reload so an edited definition takes effect without a restart.
    # Surveys defined in an initializer instead stay registered either way.
    # The host's Tailwind entry for this engine imports host.css, not the bare
    # engine.css (Studio::TailwindEntry says why). Rake's tailwindcss:engines
    # runs after :environment, so every initializer has run by then.
    initializer "studio.tailwind_entry", after: :load_config_initializers do
      Studio::TailwindEntry.install!
    end

    config.to_prepare do
      dir = Studio.survey_definitions_path
      Studio::Survey.load_definitions!(Rails.root.join(dir)) if dir.present? && Rails.root
    end

    config.after_initialize do
      # Refuse to boot in production when ApplicationMailer (or the magic-link
      # UserMailer) sends from an example.com placeholder: the Rails scaffold's
      # app/mailers/application_mailer.rb shadows the engine's and Resend
      # refuses every send. Boot, not the email smoke: Heroku's build boots
      # production for assets:precompile, so the build fails and the bad slug
      # never releases, while the smoke is an operator step a deploy can skip.
      # Rake tasks are checked too, on purpose. Studio::MailSender.
      if defined?(::ActionMailer::Base)
        Studio::MailSender.verify!(
          mailer_classes: %w[ApplicationMailer UserMailer].filter_map(&:safe_constantize),
          rails_env: Rails.env,
          logger: Rails.logger
        )
      end

      # Configure the IP -> location provider for every app that has the gem,
      # so geo detection works the same way everywhere: HTTPS (without which
      # ipinfo silently returns nothing), a 3s timeout, and a Rails.cache-backed
      # IP cache. AFTER initialize, because the cache duck needs Rails.cache to
      # exist. An app that configures Geocoder itself sets
      # Studio.configure_geocoder = false — or simply configures Geocoder itself,
      # which `force: false` leaves alone. An app with no geocoder gem is
      # unaffected either way (configure! returns false and does nothing).
      Studio::Geo::Lookup.configure!(force: false) if Studio.configure_geocoder

      # Validate the host app's User model satisfies the engine's contract.
      # See docs/USER_CONTRACT.md. Opt out with Studio.validate_user_contract = false.
      #
      # ONLY A HOST WITH ACTIVERECORD, and only an ActiveRecord User. The
      # contract is what the engine's sign-in, admin and error-log surfaces call
      # on a user RECORD, and every one of them needs a database. A host with no
      # ActiveRecord (a footer-only consumer) has no such surface to break, and
      # a ::User it does define is its own business: rantly's is a sample
      # profile read from YAML. The rule is ActiveRecord's absence rather than
      # "drew no Studio.routes", because the routes are drawn after this check's
      # inputs exist and an app can call the helpers without drawing them.
      if Studio.active_record? && defined?(::User) && ::User.is_a?(Class) &&
         ::User.ancestors.include?(::ActiveRecord::Base)
        Studio.validate_user_contract!(::User)
      end

      # The host's error_logs, theme_settings and image_caches carry every
      # column the engine's models write (Studio::HostSchema). Skipped in a
      # rake task, which boots to migrate rather than to serve.
      # Then the device-session columns, which only warn (docs/DEVICE_SESSIONS.md).
      if Studio.active_record? && !Studio::HostSchema.inside_rake_task?
        Studio::HostSchema.check!
        Studio::HostSchema.device_session_check!
      end

      # A production boot whose mail goes nowhere real (no RESEND_API_KEY, so
      # ActionMailer is still the Rails default SMTP on localhost:25): every
      # magic link dies while the login page looks fine. Raise the front-door
      # alert once at boot. Inert outside production, in QA, with no hub token,
      # and in a rake task (assets:precompile boots production too).
      # Studio::ErrorAlerts, docs/ERROR_ALERTS.md.
      Studio::ErrorAlerts.boot_check! unless Studio::HostSchema.inside_rake_task?
    end

  end
end
