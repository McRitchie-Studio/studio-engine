# New App Setup Guide

Step-by-step checklist for spinning up a new McRitchie app with the Studio engine.

Reference apps: Tax Studio (simplest), Turf Monster (full-featured with Solana).

---

## 1. Rails New

```bash
rails new x_app --database=postgresql
cd x_app
```

Pick the next available app range in McRitchie Studio's port registry (`mcritchie-studio/config/satellites.yml`; agent workflow notes live in `mcritchie-studio/docs/agents/modules/ports-and-processes.md`):

- 3000-3099 = McRitchie Studio
- 3100-3199 = Turf Monster
- 3200-3299 = Tax Studio (planned/reserved)
- 3300-3399 = next candidate range unless the registry says otherwise

Use the first port in the range as the primary callback-ready server. Reserve the rest for worktrees and parallel test stacks.

## 2. Gemfile

```ruby
# Studio engine. A two-segment `~>` admits every 0.x below 1.0, so this is a
# FLOOR, not what resolves — read Gemfile.lock for that. TWO floors matter,
# and the higher one wins. Local log capping starts at 0.33 (`studio.logger`);
# an app locked below it grows dev/test logs to Rails' 100 MB default,
# silently. But this document also instructs APIs that landed later, and the
# highest is `Studio::GeoDetection` at 0.57.0 — measured across every
# `Studio::` / `Studio.` / `config.` token these pages name that CHANGELOG.md
# dates. Re-derive it whenever you add an instruction here: a lock below the
# floor raises NameError at boot while the pin itself still looks satisfied.
gem "studio-engine", "~> 0.57"

# CSS
gem "tailwindcss-rails", "~> 4.5"

# Password hashing (only if enabling Studio.auth_methods :password)
# gem "bcrypt", "~> 3.1.7"

# Environment variables
gem "dotenv-rails", groups: [:development, :test]

```

No Google gems: `omniauth`, `omniauth-google-oauth2` and
`omniauth-rails_csrf_protection` come with studio-engine (see
[GOOGLE_AUTH_SETUP.md](GOOGLE_AUTH_SETUP.md)).

```bash
bundle install
bin/rails tailwindcss:install
```

## 3. Tailwind

There is no `config/tailwind.config.js` to write (delete one if the app has
it). Make `app/assets/tailwind/application.css` start with:

```css
@import "tailwindcss";
@import "../builds/tailwind/studio_engine";
```

That second line brings the engine's design tokens (`@theme`), the class-based
`dark:` variant, the scan of the engine's own views, components, helpers and
scripts, the component classes (section 14) and the motion layer. No
`@config`, no safelist, no rake task, and no bundler call from Node. The app's
own sources are found by Tailwind 4's automatic detection. App-specific tokens
go in an `@theme inline { ... }` block after the import. The full contract and
the upgrade recipe for an app still on `@config` (CHANGELOG, Breaking, past
0.114.3): [README, "Tailwind"](../README.md#tailwind).

## 4. Initializers

### `config/initializers/studio.rb`

```ruby
Studio.configure do |config|
  config.app_name = "X App"
  config.session_key = :x_app_user_id          # unique per app
  config.welcome_message = ->(user) { "Welcome to X App, #{user.display_name}!" }
  config.auth_methods = %i[magic_link google]  # add :wallet or :password only when needed
  config.registration_params = [:name, :email]
  config.mailer_from = Studio.mailer_from_for_transport # RESEND_MAILER_FROM, else "X App <team@mcritchie.studio>"
  config.configure_sso_user = ->(user) { user.role = "viewer" }
  # Optional: defaults check wallet_address, then solana_address.
  # Set this if your User exposes a different wallet column/helper.
  # config.wallet_address_method = :solana_address
  config.theme_logos = [
    { file: "favicon.png", title: "Favicon" },
    { file: "logo.png",    title: "Navbar Logo" },
    { file: "logo.png",    title: "Auth Logo" },
  ]
  config.theme_primary = "#8E82FE"             # pick your brand color
  # Glass is the standard (Alex McRitchie, 2026-11-09): glass cards and lit buttons,
  # and the floating glass link sidebar. The layout's <html> also writes
  # data-surface-style (§ 9). Set the sidebar's colours from the brand (§ 9, "Glass
  # in the brand's colours"); unset, it takes the hub's violet. Check white on a light
  # primary first: the lit buttons are tuned on the hub's.
  config.surface_style = :glass
  config.sidebar_style = :glass
  # Smooth-load convention (default OFF): view-transition page swaps + a
  # single render per navigation. Opt in only once every page answers fast —
  # no-preview holds the old page until the fresh response arrives. Pair with
  # `vt-pinned-header` on the sticky header (exactly one per page).
  # config.smooth_load = true
  # config.nav_spinner_min_ms = 300            # default 2500
  # App-to-app page transition (default nil, docs/PAGE_TRANSITIONS.md): the way
  # this app's pages move, :left, :right, :top or :bottom. The one switch: a set
  # direction also turns smooth-load on, with its cost above. It covers full page
  # loads too, under a strict policy as well. Mark any inline view-transition-name
  # with data-vt-morph.
  # config.page_transition_direction = :left
  # config.page_transition_style = :unfold      # default :slide; one style, never a draw
  # Branded loader (docs/LOADER.md): the app's own icon in its theme colours
  # for page loads, long waits and pending buttons. Breathe by default. Page loads
  # come with the engine's head: none under 350ms, then at least 750ms.
  # config.loader_overlay = false               # opt out of the page-load overlay
  # config.loader = :orbit                      # breathe | liquid | orbit | steel
  # Out-of-the-box navigation (default OFF — empty sections render nothing):
  # declare link sections and the engine navbar mounts a link-sidebar trigger
  # + slide-out panel. A callable receives the view context (route helpers,
  # logged_in? walls); sections flagged admin: true show to admins only. A group
  # shows a divider and no word; header: true also shows its title above its rows.
  # With sidebar_style = :glass (above) a link's icon: draws a line icon.
  # config.sidebar_sections = ->(view) {
  #   [ { title: "Site", links: [
  #         { label: "Home", href: view.root_path, emoji: "🏠", desc: "Front door" } ] },
  #     { title: "Ops", admin: true, links: [
  #         { label: "Errors", href: "/error_logs", emoji: "🚨" } ] } ]
  # }
end
```

### `config/initializers/studio_mail_transport.rb`

```ruby
Studio::MailTransport.configure!
```

This shared transport selects Resend when `RESEND_API_KEY` is present, and
`Studio.mailer_from_for_transport` answers `RESEND_MAILER_FROM`, then
`resend_from:`, else `"<app_name> <team@mcritchie.studio>"` (set `app_name`
first in the configure block). It ignores the retired `ses_from:` keyword, so
pass `resend_from:` if you pass anything. SES was retired on 2026-10-10; do not
set `MAIL_TRANSPORT=ses` (see [`EMAIL_TRANSPORT.md`](EMAIL_TRANSPORT.md)).

**Every app sends from `team@mcritchie.studio`, under its own name.** A client's
own sending domain is a paid tier upgrade: verify the domain in Resend, then set
`RESEND_MAILER_FROM` on that app.

**Delete or re-point the scaffold mailer.** `rails new` writes
`app/mailers/application_mailer.rb` with `default from: "from@example.com"`.
That class shadows the engine's `ApplicationMailer`, so every mailer, the magic
link included, sends from the placeholder and Resend refuses it. Delete the file
(the engine's `ApplicationMailer` then applies), or, if the app needs its own
layout, re-point it:

```ruby
class ApplicationMailer < ActionMailer::Base
  default from: -> { Studio.mailer_from.presence || "X App <team@mcritchie.studio>" }
  layout "mailer"
end
```

The engine refuses to boot in production while `ApplicationMailer` or
`UserMailer` resolves to an example.com sender (`Studio::MailSender`). Heroku's
build boots production for `assets:precompile`, so the build fails and the
placeholder never releases.

### `config/initializers/session_store.rb`

```ruby
Rails.application.config.session_store :cookie_store,
  key: "_x_app_session",
  secure: Rails.env.production?,
  httponly: true,
  same_site: :lax
```

Use an app-specific cookie key by default. Shared-domain SSO is optional and should be enabled only after the hub/satellite cookie contract is deliberately reviewed.

### No `config/initializers/omniauth.rb`

Google sign-in ships ready. The engine registers the `google_oauth2` strategy
(POST-only request phase, `scope: "email,profile"`, `prompt: "select_account"`)
and a default `User.from_omniauth`, and `/login`, `/signup` and `/profile` draw
the Google button. Until the app has an OAuth client the button opens a modal
whose "Request Google setup" mails the team the redirect URI to register; see
§ 13. An app that does write its own `OmniAuth::Builder` initializer keeps it,
and the engine registers no second provider. Custom Google entrypoints should
POST to `/auth/google_oauth2`, never redirect with GET.

## 5. Database Migrations

### Engine migrations — install these FIRST

The engine's migrations also create `studio_user_sessions`, one small row per signed-in
browser session. With it, `Studio::UserSession` records sessions by itself and the admin
models page gains a standard Sessions tab. With its `sid` and `revoked_at` columns, a
logout also ends that device's session on the server
([`DEVICE_SESSIONS.md`](DEVICE_SESSIONS.md)).

The engine ships its own migrations (the email outbox, `Studio::Link`,
`Studio::Enumeral`, the geo settings table, and the three tables the engine's
models write in your database: `error_logs`, `theme_settings` and
`image_caches`). Copy them in with
the standard Rails engine task — note the task is `studio_engine:`, not
`studio:`, and each copied file lands with a `.studio_engine.rb` suffix and a
provenance comment naming the original timestamp:

```bash
bin/rails studio_engine:install:migrations
bin/rails db:migrate
```

**Install all of them, and re-run both commands after every engine upgrade.**
Every engine migration is safe on every app: the ones that create tables add a
table you may not use yet, and the one that ALTERS an app-owned table
(`allow_null_image_cache_owner`) no-ops when that table is absent
(studio-engine >= 0.30.1).

`ensure_error_logs_table`, `ensure_theme_settings_table` and
`ensure_image_caches_table` create each table when it is absent. On an app that
already has one, they add any column the engine writes that the table lacks, as a
nullable column, and change nothing else: no column is altered or dropped, and no
index or NOT NULL is added. At boot the engine checks those columns
(`Studio::HostSchema`): a missing one raises `Studio::HostSchemaError` in
development and test, and is logged (and sent to Sentry) in production, where a
raise would also stop the release-phase `db:migrate` that fixes it. Set
`Studio.host_schema_check` to `:raise`, `:log` or `false` to override.

Give the app its **site identity** (title, description and preview image;
see [`LINK_PREVIEW.md`](LINK_PREVIEW.md)). Draft the title and description
yourself; the operator edits them at `/admin/link_preview`:

```bash
bin/rails g studio:site_identity --title "App Name" --description "One or two sentences."
bin/rails db:migrate
```

One limit worth knowing: `install:migrations` skips **by migration name**, so an
app already holding an older copy of a migration never receives an updated one
from a later engine release — re-running brings you NEW migrations, not revised
versions of ones you already have. If a release note says a migration changed,
replace your copy by hand.

Do **not** try to slim the set down by deleting copies you think you don't need.
`install:migrations` builds its skip-list from the files **present**, so a
deleted copy is re-copied with a fresh timestamp on your next upgrade — deletion
is not durable, which is why the guard lives in the migration instead.

The outbox is the one that bites if you skip the step entirely:
`Studio::Email.deliver` records mail only when `studio_email_deliveries` EXISTS,
and falls back to a plain async `deliver_later` when it doesn't — silently, with
no error. An app missing the migration therefore drops every captured email and
shows an always-empty `/_studio/local_emails`. That was a real bug in
mcritchie-industries, fixed 2026-08-08.

Verify the install rather than trusting it:

```ruby
Studio::EmailDelivery.available?  # => true
```

### Users

```ruby
class CreateUsers < ActiveRecord::Migration[7.2]
  def change
    create_table :users do |t|
      t.string :name
      t.string :email
      t.string :provider
      t.string :uid
      t.string :role, default: "viewer"
      t.string :slug

      t.timestamps
    end

    add_index :users, :email, unique: true
    add_index :users, :slug, unique: true
    add_index :users, [:provider, :uid], unique: true
  end
end
```

Add `password_digest` only if the app deliberately enables password auth:

```ruby
add_column :users, :password_digest, :string, null: false, default: ""
```

### Error Logs, Theme Settings and Image Caches

Do not write these by hand: the engine's migrations above create `error_logs`,
`theme_settings` (with the `slug` column `ThemeSetting` writes at create) and
`image_caches`. A later engine migration backfills `slug` and makes it unique on
`error_logs` and `theme_settings`, and on `studio_geo_settings` and
`studio_site_identities` when the app has them. A release after that,
`AddEngineNotNullChecks` adds a CHECK `slug IS NOT NULL` to each of them (and
`role IS NOT NULL` to a nullable `users.role`).

```bash
bin/rails db:create db:migrate
```

## 6. User Model

```ruby
class User < ApplicationRecord
  include Sluggable
  # Only add this when Studio.auth_methods includes :password and the users
  # table has password_digest:
  # has_secure_password validations: false

  def name_slug
    name.present? ? name.parameterize : "user-#{id}"
  end

  def display_name
    name.presence || email&.split("@")&.first || "User"
  end

  # `include Studio::Account` gives admin?, display_name, the role list and the
  # safe email lookup in one line (docs/USER_CONTRACT.md, "The account concern").
  def admin?
    role == "admin"
  end

  # No from_omniauth: the engine's default (Studio::OmniauthUser) finds by Google
  # id, links a verified address case-insensitively, creates otherwise, and gives
  # a same-name newcomer user-<id> rather than failing on the slug index. Define
  # `def self.from_omniauth(auth, email_verified: false)` only to change that.
end
```

Passwordless apps should not assign throwaway passwords. Email proof comes from
consuming a magic link — `Studio::LinkConsumption#consume_magic_link`, which
burns the row via `Studio::Link#burn`; Google proof comes from OmniAuth and any
host-level token validation you add.

## 7. Application Controller

```ruby
class ApplicationController < ActionController::Base
  include Studio::ErrorHandling

  # Optional: place every visitor (IP -> country + subdivision, session-cached)
  # and gain `geo_country` / `geo_state` / `geo_blocked?` in every view, plus
  # `require_geo_allowed` to lock whichever surfaces this app must not serve
  # from a blocked location. See docs/GEO.md — the policy is configured in
  # config/initializers/studio.rb, and the manager at /admin/geo is drawn with
  # `config.draw_geo_routes = true`.
  include Studio::GeoDetection
end
```

## 8. Routes

```ruby
Rails.application.routes.draw do
  # Optional but recommended for passwordless apps: make /signin the canonical
  # create-or-login page and redirect legacy GETs there.
  get "signin", to: "sessions#new", as: :signin
  get "login",  to: redirect("/signin"), as: nil
  get "signup", to: redirect("/signin"), as: nil

  Studio.routes(self)

  root "pages#index"

  # Admin: Navbar review (engine controller)
  get "admin/navbar", to: "navbar#show", as: :admin_navbar

  # App-specific routes here...
end
```

`Studio.routes(self)` draws each auth group from your own declaration, so the
groups are independent: `POST /magic_link` (request a link) when
`Studio.auth_methods` includes `:magic_link`, the Solana trio
(`/auth/solana/nonce`, `/auth/solana/verify`, `/auth/phantom/callback`) only when
it includes `:wallet` — a web2 app keeps magic-link and draws no Solana route —
`POST /login` (email and password) only when it includes `:password`, so a
passwordless app answers that POST with 404, and `GET`/`POST /l/:token` (the
scanner-safe confirm page and the consume that burns the token) whenever
`Studio.draw_link_routes` is on. **A magic link needs the `studio_links`
table**, which section 5's `bin/rails studio_engine:install:migrations` already
copies — run that (and `db:migrate`) before enabling `:magic_link`. Do **not**
hand-copy the engine's `create_studio_links` migration on top: the rake task
installs it as `<timestamp>_create_studio_links.studio_engine.rb`, a hand copy
keeps its own name, and both declare `class CreateStudioLinks` — so
`db:migrate` dies on `ActiveRecord::DuplicateMigrationNameError`.

The stock engine sign-in view now renders from `Studio.auth_methods`: a
passwordless app gets the magic-link request form (posting to
`magic_link_request_path`) and the Google button (`/auth/google_oauth2`) out of
the box, and the password field appears only when `Studio.password_login_available?`
(passwords enabled AND the User responds to `authenticate`). A passwordless app no
longer needs to override the sign-in page for correctness — override it only for a
bespoke layout. Use Turf Monster's `/signin` flow as the full-featured reference.

## 9. Layout

### `app/views/layouts/application.html.erb`

```erb
<!DOCTYPE html>
<html data-surface-style="<%= Studio.surface_style %>">
  <head>
    <title><%= content_for(:title) || "X App" %></title>
    <%= render "layouts/studio/head" %>
  </head>

  <body x-data class="bg-page text-body min-h-screen" :class="{ 'dev-mode': $store.devMode }">
    <%= render "studio/banners/stack" %>
    <%= render "layouts/navbar" %>

    <div class="max-w-7xl mx-auto px-4 py-6">
      <%= render "layouts/studio/flash" %>
      <%= yield %>
    </div>

    <%= studio_site_footer %>
  </body>
</html>
```

The last line of `<body>` is the site footer (§ 10).

**Glass is the standard.** `data-surface-style` on `<html>` is what turns the glass
cards, the lit buttons and the ambient page on; `Studio.surface_style` alone does
not reach the CSS. A new app writes it as above, with `surface_style = :glass` and
`sidebar_style = :glass` in its initializer (§ 4). An existing app moves only when
it sets both: the engine's default stays `:default`.

**Glass in the brand's colours.** The glass sidebar reads four tokens from the
root, and the glass surfaces (the card hairline and shadow, and the soft light on a
neutral button, a badge and an input) read two more. Their defaults are the hub's
violet. Set them in `app/assets/tailwind/application.css`, after the engine import.

- **Outside any layer.** Write the tokens as plain, unlayered rules. Never put them
  in `@layer components`, even when the file's header suggests that layer for app
  CSS. The engine declares the defaults in `@layer utilities`, and that layer wins
  over `components`, so a token there is ignored and nothing reports it. An
  unlayered rule wins over every layer.
- **Both themes.** A token set only on `:root` also applies in the dark theme,
  because the root element matches `:root` in both themes. Set each sidebar token
  again on `.dark`. The surface tokens are the exception: the dark theme's
  hairline, lights and shadows are white and black and read no token, so a
  `:root`-only surface tint is safe.

```css
:root {
  --glass-sidebar-fill: 249 251 253;   /* the panel, "R G B" */
  --glass-sidebar-ink: #0B1824;        /* labels */
  --glass-sidebar-soft-ink: #3B4F63;   /* headers, descriptions: 4.5:1 on the fill */
  --glass-sidebar-tint: 11 24 36;      /* light hover, hairline, shadow, "R G B" */
  --glass-surface-tint: 11 24 36;      /* light card hairline, soft lights' shade, "R G B" */
  --glass-surface-shadow-tint: 31 95 168; /* light card shadow, "R G B" */
}
.dark {
  --glass-sidebar-fill: 18 41 63;
  --glass-sidebar-ink: #F1F5F9;
  --glass-sidebar-soft-ink: #D5E2EE;
}
```

A call to action that is not a `.btn`, such as a square brand tile, takes the
buttons' light with `.lit-tile` (a filled tile) or `.lit-tile-soft` (an outlined
or pale one). Both do nothing without glass on the root. `engine.css`, THE GLASS
SIDEBAR and THE GLASS SURFACES, hold the rest.

**Bar stack**: render `studio/banners/stack` — not the individual banners — as
the navbar's **sibling, immediately above it**. The stack decides which bars
appear (environment always; impersonation when you pass
`impersonated_user:`/`admin_user:`/`stop_path:`) and renders them in one block.

Two rules, and they are the whole layout contract:

| Rule | Why |
|---|---|
| The stack goes **before** the navbar, as a sibling — never nested inside it | Bars compose. There is already a second one, and nesting meant every new bar edited the navbar. |
| The bars sit in **normal flow**; the navbar is the only pinned chrome (`sticky top-0`) | The bars reserve their space by taking it, so the navbar needs no offset to compute. Give either one a measured offset and the header moves after first paint — that was the `--studio-bars-h` jump fixed in `fix-navbar-offset-jump`. Two pinned siblings of unknown height cannot stack in CSS alone. |

The bars therefore scroll away with the page and the navbar stays. An overlay
that must clear the chrome positions off `--nav-bottom` (published by
`layouts/studio/head`), which reports the header's live bottom edge.

**Environment banner**: the stack renders it for you; render
`studio/banners/environment` directly only in a layout that wants that one bar
and nothing else. Earlier versions of this guide pasted a hand-rolled yellow
`<div>` here, and every app that copied it drifted — different show rules,
different labels, and no link to the local email inbox.
`studio/banners/environment` owns all three decisions:

| Decision | Rule |
|---|---|
| Whether it appears | Every environment except real production. A QA app (Rails production + `QA_ENV=true`) is a review target, so it appears there too. |
| What it says | `"<Env> Environment"`, or `"QA Environment · Non-production"` on QA. Add segments with `extra:`. |
| Whether the inbox links | Only where `/_studio/local_emails` actually resolves — the same gate the controller enforces. Off-box (QA) the button degrades to an inert status chip, never a dead link. |

Locals, all optional: `preview:` (suppress inside a navbar-preview render — a
duplicate `vt-pinned-header` silently kills view transitions), `extra:`
(message segments), `devnet:` (chip), `environment_label:` (override the whole
message).

The banner uses inline styles rather than Tailwind classes so it renders
identically across apps with different CSS builds. The `devMode` Alpine store is
initialized by `studio/alpine_stores`, which `_head.html.erb` imports by its
own module tag so it survives a boot that fails to load, and the `dev-mode` body class
drives dev-only UI.

**QA and email, stated plainly:** on QA the inbox page is unreachable and email
capture is off, both because `Rails.env.production?` hard-closes
`Studio.local_tool_enabled?` / `Studio.local_email_capture?`. QA sends real
mail through the real transport. Setting `LOCAL_EMAIL_CAPTURE=1` on a QA dyno
does nothing.

**Local review** (`/_studio/local_review`) sits on that same floor and needs no
setup — it is the local half of the task board's WAITING APPROVAL button. The
board redirects here; this endpoint provisions the reviewer's account and mints
a sign-in link that lands on the page under review. Because those pages are
usually admin-gated, and the reviewer's address is his **production** one — an
address a fresh worktree database has never seen — the account is provisioned at
`Studio.local_review_role` (default `"admin"`); otherwise the sign-in succeeds
and `require_admin` drops the reviewer on `/`. Set it to `nil` if your review
pages are not admin-gated:

```ruby
config.local_review_role = nil # provision the account, leave its role alone
```

`?email=` is optional, and an explicit one always wins. A board that sends none
— its CTA is a public, sign-in-free redirect, so an address in that URL would be
published — leaves the local stack to decide who signs in:
`Studio.local_review_email` if set, else the first user **already holding
`Studio.local_review_role`**, by id (that query falls back to `"admin"` when the
setting is `nil`). A desk with nobody at that role mints nothing rather than
guessing — so an app that sets `local_review_role = nil` should name its
operator explicitly instead of relying on the derive.

```ruby
config.local_review_email = "someone@example.com" # nil (default) = derive
```

The minted link is the standard single-use `/l/<token>`, with `return_to`
stored in its `Studio::Link` row. It lives for `Studio.local_review_ttl`
(default 24 hours), not the 15-minute `Studio.magic_link_ttl`, because agents
hand these links to the operator in chat, where one can wait hours for a click.
Emailed sign-in links keep `magic_link_ttl`.

```ruby
config.local_review_ttl = 24.hours # default
```

`?forever=1` mints the **forever** kind instead (`kind: local_review`): no
expiry, and it signs in on every click. `bin/task begin` saves one on the task
so the board's Local URL card is one click in, every time. The JSON answer
carries `"forever": true` and `"expires_at": null`. It is development-only:
production refuses to mint it and to redeem it, and only a loopback request
redeems it. Its row lives in the desk's own database, so it dies with the desk.
The kind needs the CHECK widened by
`AddLocalReviewToStudioLinksKindCheck`; until an app installs that migration
(`bin/rails studio_engine:install:migrations && bin/rails db:migrate`), the
forever mint falls back to the 24-hour link and says `"forever": false`.

When you send a page for review, verify the WHOLE hop rather than the page:
mint → confirm → POST consume → follow, and check the final URL is the review
path **and** that it answered `200`. A bare `curl /admin/whatever` returning
`302` only proves the logged-out gate works.

### `app/views/layouts/_navbar.html.erb`

Copy from the engine base and add your nav links to the desktop `<nav>` and mobile sub-navbar sections. See [NAVBAR_SETUP.md](NAVBAR_SETUP.md).

## 10. Site Footer

The app owns its layout, so the footer is one line you write: the engine does
not inject it. End `<body>` with it, as the layout in § 9 does:

```erb
<%# app/views/layouts/application.html.erb, the last line of <body> %>
<%= studio_site_footer %>
```

**That line is the whole step.** With nothing configured it renders the default
footer: the app's name (the site identity's title, else `config.app_name`), its
logo (`config.theme_logos`), a `©` line, and a Privacy Policy and Terms of
Service link for each of the routes named `privacy` and `terms` the app has. It
carries no address, no map, no phone, no email and no link columns. A signed-out
visitor sees it on every page; a signed-in viewer only on the controllers in
`config.site_footer_controllers`.

Three settings in `config/initializers/studio.rb`, all optional:

```ruby
# A location: the Location band, and the map when lat: and lng: are given.
config.site_footer_address = { street: "123 Example St", city_line: "Washington, DC 20024",
                               lat: 38.8894, lng: -77.0352 }

# The app's own facts (tagline, email, social, link columns, legal), instead of the default.
config.site_footer = ->(view) { { tagline: "Everything, by example",
                                  columns: [ [ "Company", [ [ "Home", view.root_path ] ] ] ] } }

# No footer at all.
config.site_footer = false
```

Every key, the rules a row can carry, and where the footer shows are in
[SITE_FOOTER.md](SITE_FOOTER.md).

**The marketing kit comes with it.** `Studio.routes` (§ 8) draws a public page at
`/marketing-kit`, and the footer links it with nothing declared. With no setup it
shows the app's logos (`config.navbar_wordmark`, the footer's lockup,
`config.theme_logos`) and the colours it paints; a click on a colour copies its hex.

To finish it, put each logo's files in `public/brand/`, a transparent PNG and an SVG
for each tone, and declare them with the typefaces and the tagline:

```ruby
config.marketing_kit = {
  tagline:   "Everything, by example",
  logos:     [ { title: "Icon", light: { png: "/brand/icon-light.png", svg: "/brand/icon-light.svg" },
                                dark:  { png: "/brand/icon-dark.png",  svg: "/brand/icon-dark.svg" } } ],
  typefaces: [ { role: "Headings", family: "Montserrat", weight: 800, name: "Montserrat ExtraBold" } ]
}
```

A file that is not there shows no link and no broken image. The rest is in
[SITE_FOOTER.md, The marketing kit](SITE_FOOTER.md#the-marketing-kit).

## 11. Public Assets

Place in `public/`:
- `favicon.png` — browser tab icon. The head links it as `/favicon.png?v=<8 hex of its SHA-256>` (`Studio::PublicFileVersion`), so a redrawn favicon is a new URL no browser has cached
- `logo.png` — navbar + auth page logo
- `studio-logo.svg` — optional, only if the app participates in one-way SSO

## 12. Seeds

Seed **three** identities, not one. This is the standard every McRitchie app
forks with:

| Identity | Role | Why |
|----------|------|-----|
| `alex@mcritchie.studio` | admin | The shared operator. Same person, same address, in every app — so an example means the same thing wherever you are. |
| `mack@mcritchie.studio` | **not** an admin | The ordinary member. |
| `alex@<your-domain>` | admin | An admin on THIS app's own domain. |

```ruby
# db/seeds.rb
[
  { email: "alex@mcritchie.studio",   name: "Alex McRitchie",           role: "admin" },
  # THE MEMBER IS NOT OPTIONAL. Without one, every seeded account is an admin
  # and nothing in the app can be looked at as an ordinary user: admin-only
  # pages, member-facing copy, and anything branching on role each have exactly
  # one answer available locally. McRitchie Industries shipped without one and
  # its /admin/emails page had no member to offer as an example recipient.
  #
  # Mack rather than an invented account: he is already the non-admin in
  # turf-monster and mcritchie-studio, so one person means the same thing
  # everywhere instead of each app growing its own stand-in.
  { email: "mack@mcritchie.studio",   name: "Mack McRitchie",           role: "viewer" },
  # AN ADMIN ON YOUR OWN DOMAIN, so a session can be "the operator of THIS app"
  # without borrowing Studio's identity. Substitute your app's domain.
  { email: "alex@your-app.com",       name: "Alex McRitchie (Your App)", role: "admin" }
].each do |attrs|
  user = User.find_or_create_by!(email: attrs[:email]) do |u|
    u.name = attrs[:name]
    u.role = attrs[:role]
  end
  puts "Seeded #{user.role}: #{user.email}"
end
```

```bash
bin/rails db:seed
```

**Names must be distinct.** If the app uses `Sluggable`, the slug is derived
from `name.parameterize` at create under a unique index, so any two names that parameterize to
the same slug collide on insert — hence "Alex McRitchie (Your App)" rather than
a second "Alex McRitchie". The rule is the slug, not the spelling: "Alex
McRitchie" and "Alex Mcritchie" look distinct and are not.

Distinct from the rows **already there**, too — the case that actually bites,
because `users` is rarely empty by the time you seed. Any existing row whose
name parameterizes to the same slug collides, and `find_or_create_by!` reports
it unrecognizably: on Rails 8.1 it creates first, then rescues `RecordNotUnique`
by retrying `find_by!(email:)`. That retry misses, so a SLUG conflict surfaces
as `ActiveRecord::RecordNotFound: Couldn't find User with [WHERE
"users"."email" = $1 AND "users"."email" = $2]` — naming only `email`, twice —
and the seed stops there with the rest of the list uncreated. Rename or remove
the existing row, then re-seed. Reproduced on mcritchie-industries, whose sole
account was already "Alex McRitchie" under a different address.

**`role:` values come from the engine.** `Studio::Roles` is the one list:
`viewer`, `member`, `admin`. An app may narrow it (`studio_roles %w[viewer admin]`
on a model that includes `Studio::Account`), never widen it. Turf's old `user`
spelling moved to `viewer` on 2026-11-08. See docs/USER_CONTRACT.md, "The
account concern".

### The list is yours from here

This is a STARTING POINT, not a shared constant. Each app owns its own identity
list and diverges freely — turf-monster's carries usernames and Solana wallets
that no other app has; mcritchie-industries splits admins from members because
its admin seed is also a release command.

Do not factor these three into a `Studio::` constant that every app references.
It was proposed and declined: it would couple every app forever for the sake of
two email addresses, and the apps already differ in ways such a constant could
not hold. The commonality belongs HERE, at the fork.

**If an identity has no wallet**, check that nothing keys on one unconditionally.
`find_by(some_wallet_column: nil)` does not mean "no match" — it matches the
first row that happens to have no wallet, so a seed adopting rows by wallet will
adopt a stranger's account and overwrite it. turf-monster hit exactly this when
it added an email-only admin.

## 13. Google OAuth client (the one manual step)

The Google button works the moment the app has an OAuth client. Until then it
opens the setup modal, and "Request Google setup" mails team@mcritchie.studio the
exact redirect URI, built from the app's canonical host: set `APP_HOST` (or
`Studio.google_canonical_host`) to the production hostname so the email can name
it. To finish:

1. Register `https://<host>/auth/google_oauth2/callback` (and
   `http://localhost:{PORT}/auth/google_oauth2/callback` for a local desk) on the
   shared production OAuth client, Google Cloud project
   `enduring-maxim-491202-t6`. Steffon does this from the admin@ Chrome profile.
2. Set `GOOGLE_CLIENT_ID` and `GOOGLE_CLIENT_SECRET` on the app and restart it.

See [GOOGLE_AUTH_SETUP.md](GOOGLE_AUTH_SETUP.md) for full instructions.

## 14. CSS Component Classes

The engine ships the shared component classes — do NOT copy them from another
app. Add ONE line to `app/assets/tailwind/application.css` (after
`@import "tailwindcss";`):

```css
@import "../builds/tailwind/studio_engine";
```

That entry point is auto-generated by tailwindcss-rails on every build/watch
(or manually with `bin/rails tailwindcss:engines`) from the engine's
`app/assets/tailwind/studio_engine/engine.css`. It defines `.card`,
`.card-hover`, `.badge`, `.input-field`, `.empty-state`, `.json-debug`,
`.label-upper`, `.studio-link-sidebar-layer` (the link-sidebar stacking
layer), the Alpine `[x-cloak]` pre-init rule, and the button system (`.btn`,
`.btn-primary`, `.btn-secondary`, `.btn-outline`, `.btn-danger`,
`.btn-warning`, `.btn-success`, `.btn-google`, `.btn-neutral`, `.btn-sm`,
`.btn-lg`) as Tailwind v4 utilities wired to the theme CSS custom properties
(`--color-cta` etc.), so they follow the app's 7-role theme in dark and light
mode. The same import carries the theme tokens they `@apply`
(`surface`/`heading`/`subtle`/`primary`) and `text-2xs` (11px) and `text-3xs`
(10px) for dense UI instead of `text-[11px]`/`text-[10px]` arbitrary values.

`@utility` classes are only emitted when Tailwind sees them used. The engine's
`@source` lines (in `host.css`, which that import resolves to) make sure it sees every one the engine's own markup uses, so an
app needs no glob over the gem. A class the APP names (`btn-primary` in its own
view) is found by the app's own scan.

## 15. Hub Link (McRitchie Studio)

Add a nav link in McRitchie Studio only after the app is registered in `mcritchie-studio/config/satellites.yml`. If the app participates in one-way SSO, point the link at `/sso_login`; otherwise point at the app root or a public landing page.

## 16. Lint And CI

Two things a fresh app gets wrong by default. Both fail as a RED CI lane on the
app's very first push, and both look like code defects when they aren't.

### Lint — run it before your first commit

The generated `.rubocop.yml` inherits `rubocop-rails-omakase`, which enforces
`[ a, b ]` (spaces inside array brackets). Hand-written and scaffolded code
routinely uses `[a, b]`, so a brand-new app is usually born with a red `lint`
lane:

```bash
bin/rubocop -a      # autocorrects the Layout cops
bin/rubocop         # must print "no offenses detected" before your first PR
```

**Most of the house keeps the cop and formats to it**; two apps opt out. Surveyed
against `origin/main` on 2026-08-09 — note that a `.rubocop.yml` may disable the
cop indirectly through `inherit_from`, so follow that line before concluding
anything:

| Opts OUT of `Layout/SpaceInsideArrayLiteralBrackets` | Keeps it |
|---|---|
| mcritchie-studio (`.rubocop.yml:6`), turf-monster (`.rubocop_todo.yml:59`, 658 suppressed offences) | mcritchie-industries · moms-app · rolio · acquisition-studio · chain-ops |

Either answer is defensible — the template ships the override commented out for
exactly this reason. What is NOT defensible is a red lane nobody owns: moms-app's
`lint` lane was red from its very first CI run and stayed red, so by the time it
mattered nothing downstream could tell a new break from the standing one.

### CI — declare your system dependencies

The generated workflow installs a short fixed list and nothing else — on a Rails
8.1 app that is `libpq-dev` and `libvips`:

```yaml
- name: Install packages
  run: sudo apt-get update && sudo apt-get install --no-install-recommends -y libpq-dev libvips
```

**Harden that step before your first push.** The generated form has no fetch
timeout, so a stalled Ubuntu mirror hangs it until the job's six-hour bound
(on 2026-10-26 a stalled mirror held the engine's consumer CI red). Make apt drop a
silent socket in 30s and re-fetch it, bound the step, and retry it whole:

```yaml
- name: Install packages
  # 3 x (120s index + 420s fetch) + pauses, so all three attempts fit.
  timeout-minutes: 30
  run: |
    APT_OPTS=(-o Acquire::Retries=5 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30)
    for attempt in 1 2 3; do
      if sudo timeout -k 10 120 apt-get "${APT_OPTS[@]}" update && \
         sudo timeout -k 10 420 apt-get "${APT_OPTS[@]}" install --no-install-recommends -y libpq-dev libvips; then
        exit 0
      fi
      echo "::warning::apt attempt $attempt failed or hung; retrying"
      sudo dpkg --configure -a || true
      sleep 10
    done
    exit 1
```

A step that runs its own apt underneath, such as `npx playwright install
--with-deps chromium`, never sees those `-o` options. Set them machine-wide in
a step before it, and bound it:

```yaml
- name: Harden apt fetches
  run: printf 'Acquire::Retries "5";\nAcquire::http::Timeout "30";\nAcquire::https::Timeout "30";\n' | sudo tee /etc/apt/apt.conf.d/80-retries
- name: Install Playwright browser
  timeout-minutes: 15
  run: npx playwright install --with-deps chromium
```

The engine's own CI no longer runs apt at all: `consumer-ci.yml` and `engine-ci.yml`
run their package jobs inside the hub's lane image,
`ghcr.io/mcritchie-studio/ci-rails:24.04` (every package pre-installed; built weekly by
the hub's `mirror-ci-images.yml`), and `test/lib/ci_lane_image_test.rb` guards that.
An app on the hub's `reusable-ci.yml` gets the same image through its `lane-image`
input (its `system` lane stays on the bare runner: a Selenium Chrome would need
`--no-sandbox` in the container). The image runs as the runner's user (uid 1001) with a
reaping PID 1. Prefer the image to an apt step: the apt mirror stalling was the largest single
cause of a red-then-green CI run (task deterministic-ci).

**If your app shells out to any other binary, add it to that step in EVERY job
that runs tests.** How many jobs that is depends on your Rails version, and this
engine supports both (`studio-engine.gemspec:24` — `rails >= 7.2, < 8.2`):

| Generated by | Test jobs | Install steps |
|---|---|---|
| railties 8.1 (`ci.yml.tt:120`, `:193`) | separate `test` and `system-test` | **two** — updating one and not the other is the common miss |
| railties 7.2 (`ci.yml.tt:103`, `:131`) | one job running `test test:system` together | one, and it already includes `google-chrome-stable` |

Check yours rather than assuming — and count install steps, not jobs, because an
app may have added lanes of its own beyond what the generator emitted:

```bash
grep -n 'apt-get install' .github/workflows/ci.yml   # every step you must update
```

mcritchie-studio answers **2** at `92e3e284` (`:124` for its `playwright` lane and
`:274` for `test`) despite not having the generated `test`/`system-test` split —
which is the point: the number you need is however many install steps your file
actually has.

The failure mode is misleading: the test that exercises the missing binary raises
inside its own setup, so the lane reads as a code defect rather than a missing
package. moms-app's `BookStitcher` shells out to `ffmpeg`; its suite failed on
fixture generation, and the app's README had listed `ffmpeg` as a requirement the
whole time — the requirement was documented for humans and never told to CI.

### System tests — the lane runs; the tests may not exist

`rails new` wires a `test:system` invocation into CI and puts `capybara` +
`selenium-webdriver` in the Gemfile. **What sits behind that invocation depends on
your Rails version**, and the two versions fail in opposite directions:

| Generated by | `test/system/` + `application_system_test_case.rb` | A fresh app's lane |
|---|---|---|
| railties 7.2 (`app_generator.rb:254-258`, called at `:459`) | **created** — the call site is `build(:system_test) if depends_on_system_test?`, true for a plain `rails new` | **GREEN**, having run zero tests |
| railties 8.1 (`:257-262`) | **not created** — guarded by `devcontainer? && depends_on_system_test?` | **RED**: `cannot load such file -- test/system` |

Note the CI shape differs too: 7.2 runs `test:system` inside its single `test` job
(`ci.yml.tt:131`), while 8.1 emits a separate `system-test` job.

Either way the lane is not testing your app, and **the green one is the harder to
notice** — a red lane announces itself. Check yours before trusting it:

```bash
git ls-files test/system     # `.keep` alone means it has never tested anything
```

On 8.1 you must create both files; on 7.2 you already have them and need only add
a real test:

```ruby
# test/application_system_test_case.rb
require "test_helper"
require "studio/system_test_case"

class ApplicationSystemTestCase < Studio::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1400 ]
end
```

`Studio::SystemTestCase` carries the browser harness fixes (window reset, script
timeout, phone emulation, a 180s read timeout, a reset! that Chrome 158 accepts) and the app's own customizations
sit on top of it: [`SYSTEM_TESTS.md`](SYSTEM_TESTS.md).

**The mechanic is in the generator:** on Rails 8, `test/system` and
`application_system_test_case.rb` are scaffolded only behind a
`devcontainer? && depends_on_system_test?` guard (`railties app_generator.rb:257-262`, 8.1.3.1 — Rails 7.2 has no such guard),
while the CI template emits the `test:system` invocation regardless. A plain
`rails new` as in § 1 therefore hands you the lane without the tests.

Surveyed against `origin/main` on 2026-08-09 — refs given so you can re-check
rather than trust this table, and **so you can tell a stale answer from a current
one.** (Two of these you cannot re-fetch: rolio and acquisition-studio have
unreachable remotes, so their rows are only as current as the local clone.) Every app below runs `test:system` in CI (e.g.
`turf-monster/.github/workflows/ci.yml:115`, `chain-ops/.github/workflows/ci.yml:93`);
acquisition-studio has no `ci.yml` at all.

| App (`origin/main`) | `test/system/*_test.rb` | `.keep` | What the lane reports |
|---|---|---|---|
| mcritchie-studio `92e3e284` | 7 | yes | a true verdict |
| rolio `f40ca94` | 2 | yes | a true verdict |
| mcritchie-industries `847254e` | 1 | yes | a true verdict |
| moms-app `80648fe` | 1 | no | a true verdict |
| turf-monster `da1dc87` | **0** | yes | **permanently GREEN, testing nothing** |
| chain-ops `d44060f` | **0** | yes | **permanently GREEN, testing nothing** |

So most apps do have real system tests. The trap is the pair that do not: a
committed `test/system/.keep` makes `bin/rails test:system` glob an existing
directory, find zero tests, and exit **green** — where an absent directory would
raise `cannot load such file` and go red.

**And the `.keep` may not have been anyone's decision.** Rails 7.2's generator
creates it — and `application_system_test_case.rb` with it — for any plain
`rails new` (`railties 7.2.3.1 app_generator.rb:254-258`, called at `:459` under
`depends_on_system_test?`), so a 7.2-era app inherits a green-forever lane without
choosing one. Do not read those
two rows as a deliberate posture; read them as what happens by default.

Check your own lane before you trust it: `git ls-files test/system`. If the answer
is `.keep` alone, that lane has never tested anything. Give it real tests or delete
the job — what you must not do is leave a green that means nothing, because an
unquestioned green hides far better than a red.

Pick assertions the cheaper tiers genuinely cannot make. A system test earns its
cost through the real browser — JS actually executing, a redirect actually
followed — so asserting only server-rendered markup here duplicates an integration
test at many times the runtime.

## 17. Verify

```bash
bin/rails server -p {PORT}
```

- [ ] Homepage loads with navbar, logo, brand title
- [ ] Signed out, the homepage ends with the site footer: the app's name and the © line (§ 10)
- [ ] Environment banner shows "Development Environment" + DEV MODE + the Local Inbox link (§ 9)
- [ ] Dark/light mode toggle works
- [ ] `/signin` (or the app's chosen auth page) shows logo + enabled auth methods
- [ ] Legacy `/login` and `/signup` GETs redirect to `/signin`, if using the unified auth pattern
- [ ] Magic-link sign-in works
- [ ] The Google button shows on `/login` and `/signup`; it opens the setup modal until the OAuth client is set (§ 13), and signs in after
- [ ] `/admin/style` loads (logged in as admin)
- [ ] `/admin/navbar` loads (admin preview page)
- [ ] `/error_logs` loads
- [ ] SSO from McRitchie Studio works, if enabled

Optional: the daily health report (signups, errors, contact messages). The
McRitchie Studio hub pulls it from every app at 07:00 and posts it to Discord
once the app sets `STUDIO_HEALTH_TOKEN`; an email copy is one schedule entry and
one recipient away. See [`HEALTH_REPORT.md`](HEALTH_REPORT.md). The same token
signs the app's error alerts to the hub, so its errors reach Discord, and a
broken front door (magic-link mail, sign-in, no mail transport) pings the
owner. See [`ERROR_ALERTS.md`](ERROR_ALERTS.md).

---

## Optional: Solana Integration

If the app needs Solana wallet auth and/or on-chain operations, add this on top of the base setup. Reference: Turf Monster (`docs/SOLANA.md`).

### Additional Gems

```ruby
gem "solana-studio", "~> 0.4.7"
gem "ed25519"           # Signature verification
gem "sidekiq"           # Background jobs (ATA creation, balance sync)
```

### Additional User Columns

```ruby
add_column :users, :web2_solana_address, :string             # Managed wallet (server-signed)
add_column :users, :web3_solana_address, :string             # Phantom wallet (user-signed)
add_column :users, :encrypted_web2_solana_private_key, :text  # Encrypted keypair
add_column :users, :level, :integer, default: 1, null: false
add_column :users, :username, :string
```

Do not add DB balance columns for new Solana apps unless you are intentionally
building a ledger. Turf Monster's current model keeps USDC/USDT in each user's
token account and reads balance from chain/cache.

### Solana Initializer

```ruby
# config/initializers/solana.rb
require Rails.root.join("app/services/solana/keypair")
```

### Solana Routes

Solana is the **web3 bolt-on**, not part of the base template: `:wallet` is not
in the `Studio.auth_methods` default, so a web2 app draws no `/auth/solana/*`
routes and needs nothing from this section. Turning it on takes **both** knobs —
`auth_methods` draws the routes, `features` renders the button, and an app that
sets only the first gets endpoints its own auth modal never offers:

```ruby
# config/initializers/studio.rb
Studio.configure do |config|
  config.auth_methods = %i[magic_link google wallet]  # draws the Solana routes
  config.features     = %i[web3]                      # renders the wallet button
end
```

```ruby
# With :wallet declared, Studio.routes draws /auth/solana/nonce,
# /auth/solana/verify and /auth/phantom/callback for you.
#
# Add app-specific routes that can conflict with OmniAuth wildcards BEFORE
# Studio.routes.
get "auth/phantom/callback", to: "solana_sessions#phantom_callback"

Studio.routes(self)
```

If the host needs fully custom magic-link or wallet routes, opt out before
`Studio.configure` and draw every auth route yourself:

```ruby
# config/initializers/studio.rb
Studio.draw_auth_routes = false
```

```ruby
# config/routes.rb
get  "auth/solana/nonce",  to: "solana_sessions#nonce"
post "auth/solana/verify", to: "solana_sessions#verify"

# Wallet
resource :wallet, only: [:show] do
  get  :sync
end
```

### Services to Copy

From `turf-monster/app/services/solana/`:
- `config.rb` — env var accessors
- `keypair.rb` — Rails extensions (admin keypair, encryption)

Signature verification, RPC, transaction building, Borsh, and SPL helpers come
from the `solana-studio` gem. Local apps should only copy app-specific wrappers
when they truly need app behavior beyond the gem.

### JS Modules to Copy

From `turf-monster/app/javascript/`:
- `solana_utils.js` — Base58, balance refresh, shared utilities
- `phantom_deeplink.js` — Mobile Phantom deep linking

Pin in `config/importmap.rb` and import in `application.js`.

### Environment Variables

Add to `.env` (see [ENV_SETUP.md](ENV_SETUP.md)):
```env
SOLANA_ADMIN_KEY=...
SOLANA_RPC_URL=https://api.devnet.solana.com
```

Use the owning app docs and McRitchie Studio credential inventory for the
current 1Password item names. Do not copy wallet addresses or private key
material into this engine setup guide.

### Wallet Types

| Type | Column | Who Signs | Use Case |
|------|--------|-----------|----------|
| Managed | `web2_solana_address` | Server (keypair in DB) | Users who don't have Phantom |
| Phantom | `web3_solana_address` | User's browser extension | Web3 native users |

Expose one wallet helper for shared session/SSO awareness:

```ruby
def solana_address
  web3_solana_address || web2_solana_address
end
```

Then set `config.wallet_address_method = :solana_address`, or rely on the
engine default fallback when the method is named `solana_address`.

### Key Concepts

- **Nonce-based auth**: Server generates nonce → client signs with Phantom → server verifies Ed25519 signature
- **Managed wallets**: Server generates a keypair on user creation, encrypts the secret with `MANAGED_WALLET_ENCRYPTION_KEY`, and signs only the flows the app explicitly allows.
- **Balance**: read token balances from chain/cache; avoid a parallel DB-balance source of truth.
- **Seeds/Level**: on-chain progression system; Turf Monster's current default season schedule is `[25, 19, 14, 10, 7]`.

See `turf-monster/docs/SOLANA.md` and `turf-monster/docs/AUTH.md` for full architecture.
