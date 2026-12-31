# Studio Engine

Shared Rails engine for McRitchie apps. Provides authentication, error handling, dynamic theming, and common concerns used by [McRitchie Studio](https://app.mcritchie.studio), [Turf Monster](https://app.turfmonster.media) and the other McRitchie hosts: Rantly, McRitchie Industries, Cyvasse, Moms App, Alex Build and Commercial Welding.

> **Part of the McRitchie ecosystem** — see [`ECOSYSTEM.md`](https://github.com/McRitchie-Studio/mcritchie-studio/blob/main/docs/ECOSYSTEM.md) for the 5-repo map; [`house-burn-down.md`](https://github.com/McRitchie-Studio/mcritchie-studio/blob/main/docs/agents/system/house-burn-down.md) for fresh-Mac recovery.

## Installation

```ruby
# Gemfile — install from RubyGems (recommended)
gem "studio-engine", "~> 0.56"   # EXAMPLE — pin the floor YOUR app needs
```

Then `bundle install`. That number is an example, not a statement about the
current release: this README deliberately makes no such claim, because a
hand-written one rots silently — it read `v0.6.1` for fifty minors. For what is
live, see [RubyGems](https://rubygems.org/gems/studio-engine); for what changed,
[`CHANGELOG.md`](./CHANGELOG.md).

Pin the floor your app actually needs rather than copying the example. Each
consumer pins its own and records WHY beside it, and they differ on purpose. A
two-segment `~>` admits everything under `1.0`, so the pin documents the floor
rather than constraining the resolve — read the `Gemfile.lock` for what really
resolved.

> Published to RubyGems as of v0.4.0 (2026-05-17). New installs should use the
> RubyGems form, which every consumer Rails app (`mcritchie-studio`,
> `turf-monster`, `rantly`, `mcritchie-industries`, `cyvasse`, `moms-app`,
> `alex-build`, `commercial-welding`) already uses.

## What It Provides

- **Authentication**: Passwordless magic-link auth, optional password auth, Google OAuth via OmniAuth (ships ready: strategy, default `User.from_omniauth` and a setup modal until the OAuth client is set; docs/GOOGLE_AUTH_SETUP.md), Solana wallet sign-in, and optional one-way SSO patterns; one standard sign-in card (Google, or, email magic link) as a page partial and a modal ([`docs/SIGN_IN_CARD.md`](docs/SIGN_IN_CARD.md))
- **Error handling**: `Studio::ErrorHandling` concern with `rescue_and_log`, `ErrorLog` model with `capture!`, error log viewer at `/error_logs`. `rescue_and_log` writes one row per failure: an unsaved `target:` or `parent:` is named on the row by its slug (else `unsaved User`), never linked, so the logger never saves it. If the row itself cannot be written, the original error still raises and `Rails.logger.error` records both.
- **Session drift**: every page carries a session stamp and loads `window.StudioSession`, which notices when another tab signs in or out, the session expires, or the server revokes it; `session:changed` / `session:mismatch` events, cross-tab sync, an identity-source plug-in interface, and `expectChange` holds for deliberate switches. The rehydrate endpoint (`GET /session/state`) is opt-in. See [`docs/SESSION_DRIFT.md`](docs/SESSION_DRIFT.md).
- **Device sessions**: a logout ends that device's session on the server, so a copy of the pre-logout cookie no longer signs in; other devices stay signed in. One indexed lookup per signed-in request, legacy cookies accepted until a grace date, rows pruned after 90 idle days, no host code. See [`docs/DEVICE_SESSIONS.md`](docs/DEVICE_SESSIONS.md).
- **Tool sessions**: `Studio::RequiresToolSession` guards an endpoint with a short-lived, scoped session token the McRitchie Studio hub minted (`requires_tool_session scope: "cw:prospect_intake"`), so no app holds a static tool secret. `Studio::ToolSession.verify` asks the hub at that moment and fails closed, fast: one total deadline and a per-process circuit breaker keep a slow hub from holding the app's web threads. `tool_session_door` is the guard plus the two host-guard skips in one line. A refusal tells the caller what to do next ([`docs/TOOL_SESSIONS.md`](docs/TOOL_SESSIONS.md)).
- **Theme system**: Dynamic CSS custom properties generated from 7 role colors (primary, dark, light, success, accent, warning, danger). Dark/light mode toggle. Admin theme editor at `/admin/theme`.
- **Glass is the standard** (Alex McRitchie, 2026-11-09): a new app sets `config.surface_style = :glass` and `config.sidebar_style = :glass`, and writes `data-surface-style` on its layout's `<html>` ([`docs/NEW_APP_SETUP.md`](docs/NEW_APP_SETUP.md) § 4 and § 9). The engine default stays `:default`, so an existing app moves only when it asks. The glass sidebar takes the app's colours from four root tokens, `--glass-sidebar-fill`, `--glass-sidebar-ink`, `--glass-sidebar-soft-ink` and `--glass-sidebar-tint`, whose defaults are the hub's violet. `.lit-tile` and `.lit-tile-soft` light an app's own call-to-action tile.
- **UI primitives**: Shared component partials and CSS primitives such as `components/emoji_swap` for nav/sidebar emoji hover transitions.
- **Operator tooling**: Shared `studio/banners/environment` banner with Dev Mode + email connector controls and `studio/banners/impersonation`.
- **Sluggable concern**: a human-readable slug written once at create (`to_param` returns it); `rename_slug!` changes it and cascades to every child column in one transaction, any other write that changes a persisted slug is invalid, and a refused rename answers 422
- **ThemeSetting model**: Per-app DB overrides with fallback to config defaults
- **Geo**: `Studio::GeoDetection` places every visitor (IP → country + subdivision, session-cached), `Studio::GeoSetting` stores the operator's blocked countries and regions, `require_geo_allowed` locks whichever surfaces an app chooses, and the shared badge + `/admin/geo` manager ship with it. See [`docs/GEO.md`](docs/GEO.md).
- **Site identity and link previews**: `Studio::SiteIdentity` holds the app's title, description and image, edited at `/admin/link_preview` beside a live unfurl card and read anywhere through `Studio.site_identity`. Every page unfurls with it unless it calls `link_preview image:, title:, description:`, and `Studio::LinkPreviewBots` serves preview fetchers a slim page under iMessage's 1 MiB limit. Adopt with `bin/rails g studio:site_identity`. See [`docs/LINK_PREVIEW.md`](docs/LINK_PREVIEW.md).
- **Branded loader**: `studio_loader`, `studio_loader_pending` and `studio_loader_overlay` draw the app's own icon in its theme colours for page loads, long waits and pending buttons, in the style `config.loader` names (Breathe by default). See [`docs/LOADER.md`](docs/LOADER.md).
- **App-to-app page transitions**: `config.page_transition_direction` (`:left`, `:right`, `:top`, `:bottom`) moves an app's pages one way on every page change, full page loads included, with the navbar and banners held still. `config.page_transition_style` (`:slide`, the default, or `:unfold`) names the one move an app plays; nothing is drawn at random. The direction turns smooth-load on. See [`docs/PAGE_TRANSITIONS.md`](docs/PAGE_TRANSITIONS.md).
- **Public user page**: `/u/:username` shows a user's avatar and username (nothing else), and unfurls with their avatar, falling back to the site image. Link any username to it with `link_to_user_profile(user)` or `studio_user_profile_path(user)`. Opt in with `config.draw_public_user_routes = true`. See [`docs/PUBLIC_USER_PAGE.md`](docs/PUBLIC_USER_PAGE.md).
- **Transactional emails**: `Studio::EmailCatalog` — every email an app sends, its type, a live preview, and its banner — plus the shared `/admin/emails` page. Every app inherits the standard emails and their artwork on day one, and can register its own workflows and upload its own banners. See [Transactional emails](#transactional-emails).
- **Site footer**: `<%= studio_site_footer %>` in the layout renders the public site's footer. It is on by default: with nothing configured it prints the app's name, logo and the legal links the app has routes for, and no address. `config.site_footer` declares the app's own facts (brand, social profiles, link columns, an address with a live map, legal links), every part optional; `config.site_footer_address` adds a location in one setting; `config.site_footer = false` turns the footer off; `config.site_footer_chat_path` adds a standard Chat link to the Contact column. Leaflet is vendored and served by the engine. See [`docs/SITE_FOOTER.md`](docs/SITE_FOOTER.md).
- **Not-found page**: `config.exceptions_app = Studio::ExceptionsApp.new` in `config/application.rb` gives a lost visitor a friendly 404 with the app's name, brand mark and a button home, inside the app's layout. The status stays 404, JSON requests keep Rails' 404 JSON, and `public/404.html` is the fallback if the page cannot render. See [`docs/NOT_FOUND_PAGE.md`](docs/NOT_FOUND_PAGE.md).
- **Booking**: a simple scheduler on Google Calendar appointment schedules, with or without the footer. With `config.booking_url`, `studio_booking_frame` embeds Google's booking page, `studio_booking_link` opens it in a popup, and `config.draw_booking_routes = true` draws `/schedule` (or name the app's own page with `config.booking_path`). `config.booking_crop` crops the frame to the slot picker at rest, from numbers `bin/booking-crop-measure` reads off the app's own schedule. See [`docs/BOOKING.md`](docs/BOOKING.md).
- **Voice profile**: an opt-in row on `/profile` ("Set up your voice"): the person reads three phrases with a live level meter, their device turns each take into a speaker embedding (WeSpeaker via transformers.js), and only the averaged vector is saved on their user, never audio. `Studio::VoiceMatch.identify(embedding, among: User.all, model:)` answers who is speaking. Turn it on with `config.voice_profile = true` after installing the migration. See [`docs/VOICE_PROFILE.md`](docs/VOICE_PROFILE.md).
- **Voice capture**: the microphone chip (names the microphone a page records from, picks another, Chrome help dialog), one level meter, and a record button that refuses a silent take and hands a heard one to the page as a `studio:voice-recorder:take` event with the blob; it uploads nothing. Render `studio/voice/microphone_chip` and `studio/voice/recorder`. See [`docs/VOICE_CAPTURE.md`](docs/VOICE_CAPTURE.md).
- **Voice transcription**: `POST /voice/takes` (opt-in, `config.voice_transcription = true`) turns a signed-in user's take into `{text, speaker, score}`: a mock-first transcriber (OpenAI `gpt-4o-transcribe` in production, a mock elsewhere, a no-live-calls trap in every test environment) and `Studio::VoiceMatch` against the user's own saved voice. Nothing is kept. See [`docs/VOICE_TRANSCRIPTION.md`](docs/VOICE_TRANSCRIPTION.md).
- **Connections**: generic OAuth 2.0 tooling to connect a third-party account. A host declares each provider with `Studio.define_connection` (endpoints, static or per-account; scopes; form or HTTP Basic client auth; a rotating, cached or client-credentials refresh policy). The engine gives it `Studio::Connection` (one table, tokens encrypted, `bin/rails g studio:connections`), the connect, callback and disconnect actions (`Studio::ConnectionFlow`) behind the host's admin guard, `Studio.draw_connection_routes`, an exact-key log filter, and a stand-in for the e2e lane. The tooling names no provider; the engine's own definitions are the Integrations below. See [`docs/CONNECTIONS.md`](docs/CONNECTIONS.md).
- **Integrations**: ready connection definitions on that tooling for QuickBooks, Egnyte and Microsoft 365: the URLs, scopes, token behaviour and a minimal describe, never a reader. A host turns one on with `Studio.enable_integration :quickbooks, env: { client_id: "...", client_secret: "..." }` (env var names) and mounts the admin page with `Studio.draw_integrations_routes(self)`: a list with each status and Connect, and one page per integration with Disconnect and a host panel for the host's own live read. See [`docs/INTEGRATIONS.md`](docs/INTEGRATIONS.md).
- **Surveys**: define a survey in app code (`config/surveys/*.rb`, `Studio.define_survey`) with six question types — emoji scale, 1–5 rating, single and multiple choice, short and long text — and the engine serves it at `/surveys/:slug`: one question per screen, autosave, resume, keyboard shortcuts, and a no-JavaScript fallback. `config.on_survey_completed` and `config.survey_ref_resolver` let the app fire its own goals and attribute email arrivals. An admin panel at `/admin/surveys` breaks results down per question and exports CSV. Opt in with `config.draw_survey_routes = true` and `config.draw_admin_survey_routes = true`. See [`docs/SURVEYS.md`](docs/SURVEYS.md).
- **System tests**: `Studio::SystemTestCase`, the one Capybara base every host's `ApplicationSystemTestCase` inherits (`require "studio/system_test_case"`). It resets the window before each test, restores the script timeout Capybara 3.40.0's `evaluate_async_script` leaves at 2s, clears phone emulation after each test, and gives Selenium a 180s read timeout. An app keeps its own settings (`phone_width`), setup, helpers and tests, and opts out of one hook by name with `skip_harness_hook`, which is logged. See [`docs/SYSTEM_TESTS.md`](docs/SYSTEM_TESTS.md).

## Tailwind

The engine's Tailwind 4 layer is CSS-first. A host's whole adoption is two
lines in `app/assets/tailwind/application.css`:

```css
@import "tailwindcss";
@import "../builds/tailwind/studio_engine";
```

tailwindcss-rails writes `app/assets/builds/tailwind/studio_engine.css` from
Ruby on every build and watch (`bin/rails tailwindcss:engines` by hand), as an
absolute `@import` of the gem's `engine.css`. The engine then points that entry
at `app/assets/tailwind/studio_engine/host.css` (`Studio::TailwindEntry` wraps
the contract's `bundle`), and that one import brings everything a host used to
wire by hand:

| What | Where it lives | What it replaced |
|------|----------------|------------------|
| The design tokens (surfaces, inks, the primary ladder, brand palettes, `text-2xs`/`text-3xs`, Montserrat) and the class-based `dark:` variant | `theme.css`, `@theme inline reference` | the deleted JS preset `tailwind/studio.tailwind.config.js` and the host's `@config` |
| The scan of every engine directory that emits a class (views, components, helpers, both JavaScript trees) | `host.css`, `@source` | the host's content glob over the gem's views, found with a bundler call from Node |
| Every engine class, with no safelist | the scan above; no class is assembled at render time | the host's primary-colour safelist (about 240 classes) |
| The motion, effect and leveling primitives (`.spinner`, `.hold-btn`, `.level-badge-*`, ...) | `engine-motion.css`, imported last by `host.css` | `lib/tasks/tailwindcss_engine_motion.rake` and its `studio_engine_motion` import |

`test/integration/tailwind_probe_build_test.rb` and
`test/integration/component_tailwind_source_test.rb` build the engine exactly as
a host does and hold all four; `test/integration/tailwind_entry_test.rb` runs
the real `Tailwindcss::Engines.bundle` and reads the entry it leaves.

`engine.css` on its own stays the narrow layer: the theme and the component
`@utility` definitions, with no `@source` and no motion. A build that imports it
by path, such as the hub's client kit (`ClientApps::StudioKit::Css`, held to
100 KB), compiles only the classes it names.

### Migrating a host from `@config`

Every host has migrated: hub, Turf Monster, Rantly, McRitchie Industries,
Cyvasse, Moms App, Alex Build and Commercial Welding.
The deprecated JS preset `tailwind/studio.tailwind.config.js` and its parity
test are **deleted**, so a host still on `@config` that bumps the gem past
0.114.3 fails at its own Tailwind build (`require` of a file the gem no longer
ships). Run this recipe in the same change as that bump (CHANGELOG, Breaking).

1. **Bump** `studio-engine` to the release that carries this section.
2. **`application.css`**: delete the `@config` line. Keep `@import
   "tailwindcss";` and `@import "../builds/tailwind/studio_engine";` first.
3. **Motion**: delete `@import "../builds/tailwind/studio_engine_motion";`,
   `lib/tasks/tailwindcss_engine_motion.rake` and the generated
   `app/assets/builds/tailwind/studio_engine_motion.css`.
4. **`config/tailwind.config.js`**: delete it, moving only what is the host's
   own into `application.css`:
   - **`content:`** goes. Tailwind 4 detects the app's own sources from the
     project root and skips what `.gitignore` names; the engine scans itself.
     If CI or Heroku installs gems into `vendor/bundle` inside the app, exclude
     only their Markdown: `@source not "../../../vendor/bundle/**/*.md";`.
     Never exclude the whole directory: the gem lives under it there, and the
     hub's build once lost every engine class that way. A file the default scan
     misses (say `config/initializers/studio.rb` carrying navbar word classes)
     takes its own `@source` line.
   - **`safelist`** goes. The engine's own classes no longer need it. If a host
     class is genuinely data-driven, spell its variants whole in source; as a
     last resort, `@source inline()` takes brace expansion. The hub's whole
     safelist is
     `@source inline("{bg,text,border}-primary{,-{50,{100..900..100}}}{,/{5,10,20,30,40,50}}");`
     (231 classes).
   - **`theme` extensions** become `@theme inline { ... }` after the engine
     import: a screen is `--breakpoint-pill-narrow: 530px;`, a palette is
     `--color-warning-500: #FF7C47;`, and a text-only colour is
     `--text-color-violet-ink: var(--color-violet-ink);` (the same name
     overrides the engine's, as Turf's `text-primary` does with
     `--text-color-primary: rgb(var(--color-primary-ink-rgb));`).
   - **`darkMode: 'class'`** goes; `theme.css` declares it.
5. **Verify** with `bin/rails tailwindcss:build`, then compare the class set of
   `app/assets/builds/tailwind.css` before and after. It may only grow (the
   engine now also scans its helpers and scripts). Spot-check one class from
   each column above: `.text-heading`, `.btn-primary`, `.spinner`.

A migrating host also moves every other reader of the preset, not only the
build: any production code or test that `require`s or reads the preset's text
reads `theme.css` instead.

## Node tooling

The gem ships the one Node tooling package every app shares, in
`lib/studio/node_tooling/` (its `README.md` lists the files): the pins
(`versions.json`: Node 22, `@playwright/test` 1.62.1, `axe-core` 4.11.0), a
Playwright config base, the shared e2e helpers, and the `node --test` importmap
hooks.

```bash
bin/rails studio:node:link    # node_modules/.studio-engine -> the package; run after npm ci
bin/rails studio:node:check   # exits 1, naming each pin this app drifts from
```

An app pins Node in `.tool-versions` (`nodejs 22`), the file mise and
`actions/setup-node`'s `node-version-file` both read.
`docs/FRONT_END_STANDARD.md`, "Node tooling", has the rest.

## Configuration

Each consuming app configures the engine in `config/initializers/studio.rb`:

```ruby
Studio.configure do |config|
  config.app_name = "My App"
  config.session_key = :my_app_user_id
  config.welcome_message = ->(user) { "Welcome, #{user.display_name}!" }
  config.auth_methods = %i[magic_link google]
  config.registration_params = [:name, :email]
  config.mailer_from = Studio.mailer_from_for_transport # RESEND_MAILER_FROM, else "<app_name> <team@mcritchie.studio>"
  config.theme_primary = "#4BAF50"   # Override default violet
  config.theme_logos = ["logo.svg"]

  # Smooth-load convention (default OFF). Renders the view-transition +
  # no-preview metas: Turbo page swaps materialize behind the current page and
  # present with a view transition, exactly one render per navigation. Fix any
  # multi-second pages BEFORE opting in — no-preview holds the old page until
  # the fresh response arrives.
  config.smooth_load = true
  # config.page_transition_direction = :left  # the app's page move; also turns smooth-load on
  # config.page_transition_style = :unfold     # default :slide
  # Nav spinner minimum display (default 2500). Smooth-load apps typically
  # drop to ~300; keep the high floor if multi-second ops ride the spinner.
  config.nav_spinner_min_ms = 300
end
```

`auth_methods` draws both auth pages. `/login` and `/signup` render the password
form only when `:password` is enabled and the User has `authenticate`
(`Studio.password_login_available?`); otherwise they render the email-only
sign-in-link form when `:magic_link` is enabled, and the Google button only with
`:google`. A passwordless signup stores nothing from the form: it mails a link,
and using the link creates the account. So `registration_params`' `:name` shows a
Name field only on a password app. If the link cannot be minted or mailed, the
failure is logged to ErrorLog and the visitor goes back to `/signup` with one
alert, the same for every address.

`POST /login`, the password exchange, is drawn only when `auth_methods` includes
`:password`. A passwordless app answers it with 404 for every address, so it
cannot tell a member from a stranger. `GET /login` and `login_path` are drawn for
every app.

### Local log rotation (automatic — nothing to configure)

The engine caps the host app's **development** log at 16 MB and its **test** log
at 8 MB, keeping one rotated sibling each. There is nothing to install, run, or
remember: it rides the gem, so every checkout and every worktree is born with it.

It exists because Rails' own default is far too generous for a machine that
carries many worktrees. `config.load_defaults "7.1"` sets `log_file_size` to
**100 MB** for development *and* test, and each keeps a rotated sibling — up to
~400 MB of log per checkout.

**Production is untouched.** The cap applies only where `Rails.env.local?`, so
apps that hand their stream to STDOUT for the platform keep doing exactly that.
A host that names its own `config.logger` is never overridden.

To choose your own cap, or to opt out:

```ruby
# config/application.rb (after `require "studio"`) or config/environments/development.rb
Studio.local_log_max_bytes = 64.megabytes  # your own cap
Studio.local_log_max_bytes = false         # opt out; Rails' 100 MB default returns
```

**This one setting cannot go in `config/initializers/studio.rb`.** It is read
during boot — Rails builds the logger in a bootstrap initializer, long before
`config/initializers` is loaded — so an initializer would be too late and would
silently do nothing. Every *other* `Studio.*` setting belongs in the initializer
as usual.

Transactional mail transport is shared through `Studio::MailTransport`:

```ruby
# config/initializers/studio_mail_transport.rb
Studio::MailTransport.configure!
```

It selects Resend when `RESEND_API_KEY` is present. The SES transport was
removed with AWS on 2026-10-10; `MAIL_TRANSPORT=ses` now only logs a warning
([`docs/EMAIL_TRANSPORT.md`](docs/EMAIL_TRANSPORT.md)).

## Routes

In the consuming app's `config/routes.rb`:

```ruby
Rails.application.routes.draw do
  Studio.routes(self)
  # ... app routes
end
```

This draws the enabled auth routes (`/login`, `/signup`, `/logout`, `POST /magic_link` to request a link, `GET`/`POST /l/:token` for the link itself, Solana routes), OAuth callbacks, optional SSO routes, `/error_logs`, and `/admin/theme`. Set `Studio.draw_geo_routes = true` to add the geo manager (`/admin/geo`) and its public probe (`/geo/check`) — off by default because turf-monster owns those helper names until its adoption lands. If `POST /magic_link` cannot mint or mail the link, it logs the failure and answers the same for every address: the login page with one alert, or a `503` with `{ success: false, error: "delivery_failed", message: … }` for JSON. Magic-link emails point at the inert `GET /l/:token` confirmation page; the single-use token is burned only by the CSRF-protected `POST` to `link_consume_path`.

Set `Studio.draw_session_routes = true` to add the session-drift rehydrate endpoint (`GET /session/state`) — off by default because it inherits the host's filters, which an app should check first ([`docs/SESSION_DRIFT.md`](docs/SESSION_DRIFT.md)).

Set `Studio.draw_booking_routes = true` to add the booking page (`GET /schedule`, helper `studio_booking_path`) — off by default because mcritchie-studio draws its own `/schedule` until it adopts this one. An app that keeps its own booking page names it with `Studio.booking_path` instead ([`docs/BOOKING.md`](docs/BOOKING.md)).

Set `Studio.draw_survey_routes = true` to add the public survey pages (`/surveys/:slug`, helper `studio_survey_path`) and `Studio.draw_admin_survey_routes = true` to add the admin results panel (`/admin/surveys`, helpers `admin_surveys_path` / `admin_survey_path`) — both off by default because an app may already own those paths. Both need the `studio_survey_responses` table ([`docs/SURVEYS.md`](docs/SURVEYS.md)).

For each connection provider a host declares, `Studio.draw_connection_routes(self, :files, path: "admin/files")` adds its connect (`GET`/`POST /admin/files/connect`), callback (`GET /admin/files/callback`, the redirect URI to register) and disconnect (`DELETE /admin/files/connections/:id`) routes. Nothing is drawn for a provider the host has not declared. They need the `studio_connections` table (`bin/rails g studio:connections`; [`docs/CONNECTIONS.md`](docs/CONNECTIONS.md)).

`Studio.draw_integrations_routes(self)` draws the admin integrations page at `GET /admin/integrations` and, for each integration enabled with `Studio.enable_integration`, its page (`GET /admin/integrations/<key>`) and its connection routes under that path. QuickBooks's callback is then `/admin/integrations/quickbooks/callback` ([`docs/INTEGRATIONS.md`](docs/INTEGRATIONS.md)).

**Magic links need the `studio_links` table.** Install it with `bin/rails studio_engine:install:migrations && bin/rails db:migrate` (install all of them) before enabling `:magic_link` — never by hand-copying the migration, which collides with the task's own copy on `class CreateStudioLinks`. Without the table, the first sign-in raises `Studio::Link::MissingTable`.

Set `Studio.agent_chat_souls = %w[alex]` to add the shared agent chat's proxy (`POST /agent_chat/messages`, `GET /agent_chat/turns`), which forwards to the McRitchie Studio hub with the app's `AGENT_CHAT_TOKEN`; then `render "studio/agent_chat/chat", soul: "alex", name: "Alex", portrait: ...` on any page, with `voice: true` for hold to talk in the composer ([`docs/AGENT_CHAT.md`](docs/AGENT_CHAT.md)). To open that chat in a modal from any button, render `studio/agent_chat/talk_modal` once and mark the buttons with `studio_talk_to_agent_link` ([`docs/AGENT_CHAT.md`](docs/AGENT_CHAT.md), "Talk to an agent in a modal").

In non-production local requests, this also draws `/_studio/local_emails`, a local email inbox for agent/worktree proof flows. Set `LOCAL_EMAIL_CAPTURE=1` or run with `AGENT_WORKTREE=1` to record outbox rows without sending real email.

In every environment, production included, it also draws `/_studio/health_report`: the daily health report as counts-only JSON, which the McRitchie Studio hub pulls at 07:00 and posts to Discord. It answers 404 until the app sets `STUDIO_HEALTH_TOKEN` (or `config.health_report_token`), and 401 to a request without that bearer token ([`docs/HEALTH_REPORT.md`](docs/HEALTH_REPORT.md#the-hub-endpoint)).

## Non-Production Banners

Consumer layouts can render the shared environment banner inside their sticky
header:

```erb
<%= render "studio/banners/environment", devnet: false %>
```

The environment banner includes:

- a Dev Mode toggle button backed by `Alpine.store("devMode")`
- an Email status button that links to `/_studio/local_emails`
- a send/capture signal plus Resend/unknown connector icon

Apps with admin Act As / impersonation state can render the matching banner
with their own users and return route:

```erb
<%= render "studio/banners/impersonation",
           impersonated_user: current_user,
           admin_user: true_user,
           stop_path: admin_stop_impersonating_path %>
```

Each app owns its Act As session, authorization rule, audit log and enter/exit
actions; the engine supplies only the banner.

## UI Primitives

### Button, empty state and table — `Studio::ButtonComponent`, `Studio::EmptyStateComponent`, `Studio::TableComponent`

Three ViewComponents every app renders instead of hand-building the part. Each
one's class comment lists its public surface; `/admin/style` draws every tone,
size and state live (Components section), and the gallery has a preview per state.

```erb
<%= render Studio::ButtonComponent.new(label: "Save", type: "submit") %>
<%= render Studio::ButtonComponent.new(label: "Delete", tone: :danger, size: :sm) %>
<%= render Studio::ButtonComponent.new(label: "Docs", tone: :quiet, href: docs_path) %>
<%= render Studio::ButtonComponent.new(label: "Export", tone: :outline) %>
<%= render Studio::ButtonComponent.new(label: "Save", type: "submit", loading: true, busy_label: "Saving…") %>

<%= render(Studio::EmptyStateComponent.new(detail: "Invite someone to start.")) do |empty| %>
  <% empty.with_action(label: "Invite", href: new_invite_path) %>
  No members yet.
<% end %>

<%= render Studio::TableComponent.new(
      rows: @users, sort: params[:sort], direction: params[:direction], empty: "No users yet.",
      caption: "Team members",
      columns: [
        { key: :name, label: "User", sortable: true },
        { key: :created_at, label: "Joined", align: :right, cell: ->(u) { l(u.created_at.to_date) } }
      ]) %>
```

- **Button.** Tones map onto the shipped utilities: `primary` is `btn-primary`,
  `secondary` is `btn-secondary` (the success role, or the app's
  `--btn-secondary-*` retune), `quiet` is `btn-neutral`, `danger` is `btn-danger`,
  `outline` is `btn-outline` (a primary border, unfilled until hover).
  Sizes are `btn-sm`, `btn-md` and `btn-lg`. `btn-md` puts the medium label on
  the type scale at body size (1x `--type-base`); a bare `btn` keeps `text-sm`,
  so hand-built buttons do not move. `loading:` uses the aria-busy
  contract (docs/LOADER.md): the button is `aria-busy` and disabled and shows the
  pending spinner. A submit button always carries the hidden spinner, so a Turbo
  form that marks itself busy shows it with no script. A link cannot be loading.
  **A busy form hides the icon on every button in it**, not only on the submit
  button: the aria-busy contract hides every `[data-loader-idle]` under the busy
  element, and the icon slot is idle content. A Cancel or Back button with an
  icon inside the form loses its icon while the form submits. Put such a button
  outside the form, or give it no icon.
- **Empty state.** The `.empty-state` card, the message at `type-body`, the
  detail at `type-fine`, an optional icon, and at most one action, which is a
  `Studio::ButtonComponent`. `framed: false` drops the card. The
  `components/empty_state` partial renders it for one release.
- **Table.** Columns and rows. Sorting is plain links: a sortable header links to
  the current URL with `?sort=<key>&direction=<asc|desc>` (page dropped), the
  sorted header carries `aria-sort` and an arrow, and the controller sorts.
  `sort_url:` takes a callable for another URL shape. No rows renders one row with
  a bare empty state. On a phone the table scrolls sideways, as every engine table
  does; `min_width:` sets where. `sticky_header: true` adds
  `data-sticky-table-header`. Give every table a name: `caption:` renders a
  visually hidden `<caption>`, `aria_label:` labels the table without one. The
  scroll wrapper is always `tabindex="0"`, so a keyboard user can scroll it, and a
  name also makes it a labelled `role="region"`.

### The page header — `studio/_page_header`

An admin page's title: a crumb trail from the app's one parent map (`Studio.crumbs`,
`studio_crumbs`) above an h2-size title, the right side's four kinds of control (tabs or
anchors with a gliding pill, a Links menu, one action, then tools, in that order and at one
height), and the page's other links on a line under it. A plain header at rest, a bar once stuck under
the navbar, in the pinned stack so a table's sticky header sits under it
([`docs/PAGE_HEADER.md`](docs/PAGE_HEADER.md)).

```erb
<%= render "studio/page_header", title: "Deployments", crumbs: studio_crumbs(:deployments),
      label: "Views", tabs: [{ label: "Board", href: deployments_path, current: "page" },
                             { label: "Triage", href: triage_path }],
      menu: [{ label: "Stages", href: stages_path }, { label: "Docs", href: docs_path }],
      action: { label: "New Task", href: new_task_path },
      links: [{ label: "Epics", href: epics_path }] %>
```

`actions_html:` is gone; the strict locals refuse it. The decision rule for which kind a link is
lives in [`docs/PAGE_HEADER.md`](docs/PAGE_HEADER.md#the-four-kinds-of-control).

A plain-CSS app (no engine Tailwind build) sets `config.page_header_self_styled = true`, and
the row brings its own scoped CSS and script, once per page, as the site footer does
([`docs/PAGE_HEADER.md`](docs/PAGE_HEADER.md#in-a-plain-css-app)). `studio/_legal_page` is the
shared privacy and terms frame: the header and a readable column
([`docs/PAGE_HEADER.md`](docs/PAGE_HEADER.md#the-legal-page)).

### The section header — `studio/_section_header`

A section's title that sticks under the page row until the next section's takes its place,
with a bar once stuck ([`docs/PAGE_HEADER.md`](docs/PAGE_HEADER.md#the-section-header)).

```erb
<%= render "studio/page_header", title: "Models", meta: "v1.2.3", label: "Models",
      tabs: [{ label: "Users", href: users_path, current: "page" }, { label: "Teams", href: teams_path }] %>
```

### The carousel — `studio/_carousel`

The apps' standard for a set too long to grid: a swipeable scroll-snap row with
arrows, dots and arrow keys, a peek of the next slide, and an edge fade. Render it
as a layout; the block draws each slide. `per_view:` is the wide row's count
(default 3). `/admin/style` shows it under Tricks.

```erb
<%= render layout: "studio/carousel", locals: { label: "Portfolio", items: @apps, per_view: 3 } do |app| %>
  <%= render "apps/card", app: app %>
<% end %>
```

`caption:` (a callable on the item) writes a small line under each slide.

`dots: false` draws no dots: the row has no dot group in the tab order or the
accessibility tree, and the arrows, keys, swipe and status line stay. The default,
`dots: true`, renders exactly what leaving it out does.

`style: :spotlight` snaps each slide to the centre: the centred slide is full size and
colour, with its caption under it (the spotlight shows the centred slide's only), and its
neighbours are smaller, faded and grey. The arrows ("Previous slide", "Next slide") and
keys move one slide. Where the browser has scroll-driven animations the look follows the
scroll; elsewhere the controller marks the centred slide (`data-current`) and CSS
transitions it. Reduced motion only dims.

`start:` is the slide the row opens on: an index from 0, or `:middle`. A spotlight that
does not loop opens on its middle slide by default, so neither half of the row is empty at
load; a standard row and a looping spotlight open on their first (a looping row's wrap
already shows the last slide left of the first). An explicit `start:` wins. The browser sets it before the first paint where it has
`scroll-initial-target`; elsewhere the controller jumps there when it connects, with no
glide and nothing announced. A `#fragment` link to an element inside the row wins.

`loop: true` wraps the row, and a row of more than one slide is visually continuous: the
controller copies the last slides before the first and the first slides after the last, so
with the first slide centred the last one shows beside it. Next at the last slide glides on
to the first and Previous at the first back to the last; once the row rests, it jumps with no
glide onto the real slide, which looks the same. Under reduced motion it goes straight there.
Neither arrow is ever disabled, and every slide of a looping row is a stop. A copy is
`aria-hidden` and `inert`, and drops its ids, names, test hooks (`data-test`, `data-testid`)
and Stimulus wiring, so a screen reader and Tab meet each slide once, a `#fragment` finds the
real slide, and the dots and the status line count the real slides. A slide that a controller
fills after load shows its server-rendered copy beside the seam.

`autoplay:` is the seconds between moves (default `nil`, off). The row moves one slide each
interval, in both styles. It holds still while the pointer is over the slides, while keyboard
focus is in the row, while the tab is hidden or the row is off screen, and after a swipe,
wheel, arrow, dot or key until the reader leaves it alone for one interval (never under five
seconds). A pause button ("Pause slideshow", then "Play slideshow") sits before the arrows,
for WCAG 2.2.2. Under reduced motion the row starts stopped, and Play starts it. Autoplay
never writes the status line. Without `loop:` it stops at the last slide, and Play starts
again from the first.

```erb
<%= render layout: "studio/carousel",
      locals: { label: "Portfolio", items: @apps, style: :spotlight, autoplay: 5, loop: true } do |app| %>
  <%= render "apps/card", app: app %>
<% end %>
```

```erb
<%= render layout: "studio/carousel",
      locals: { label: "Team", items: @people, style: :spotlight, caption: ->(person) { person.title } } do |person| %>
  <%= render "people/card", person: person %>
<% end %>
```

`style: :cascade` is a 3D stack. The open slide sits in front at full size, and the slides
either side step back behind it: each step further aside, smaller, deeper (`perspective`,
`translateZ`), dimmer and turned a little toward the centre, with the open slide on top.
`visible: 5` (the default) shows two each side and `visible: 3` one; a region under 36rem
wide shows one each side whatever it asks, so a phone keeps its cards legible. `visible:`
on another style raises. The row does not scroll: each slide wears `data-cascade-step`
(`-2` to `2` in view, `before` and `after` past the window, hidden), which the partial writes
for the first paint and the controller rewrites on a move. The arrows, dots, keys
(arrows, Home, End), a swipe or drag, autoplay, a click on a side slide (which opens
nothing) and keyboard focus landing in a side slide bring that slide to the front, and the
status line says "Slide N of M". `start:`, `caption:` (under the open slide only),
`autoplay:` and `loop:` behave as on the spotlight; a looping cascade needs no clones,
since the steps wrap round the set. Under reduced motion the stack lays flat as a spotlight
row, the neighbours only dimmed, and a move swaps at once. A controller that fails leaves
a plain scrolling row. A region under 36rem wide fades its side cards at the track's edge
instead of cutting them, and a card that crosses a looping stack round the seam fades in at
its new place on every move.

Tab skips the cards past the window (they are hidden). Tab from the track lands on the
first card in view and brings it to the front, and each Tab after moves one card on. A
cascade that does not loop and opens mid-row (the default) has cards before the window that
forward Tab never reaches: Shift+Tab from the first card in view, Home, the arrow keys,
Previous and the dots reach them.

```erb
<%= render layout: "studio/carousel",
      locals: { label: "Portfolio", items: @apps, style: :cascade, autoplay: 6, loop: true } do |app| %>
  <%= render "apps/card", app: app %>
<% end %>
```

**The change event.** Every style dispatches `studio:carousel:change` from the region
(`section.carousel`), bubbling, once each time the open slide changes, after the
controller has moved `data-current`. `event.detail` is `{ index, previous, slide, total }`:
the open slide's index among the real slides (from 0), the one open before, its element
(never a looping row's copy) and the count. Follow the open slide with it; do not observe
`data-current`. The first paint's slide fires nothing, and a row that opens elsewhere
when its controller connects (a `#fragment`, a restored scroll) fires once. A cascade
fires once per move. A scrolling row (standard or spotlight) fires for each slide its
glide passes, as its `data-current` moves; a looping one fires for the real slide once it
has jumped home off the seam copy. A standard row's open slide is the one at its first
stop, and it marks none `data-current`.

**The image-only pattern** (the hub Portfolio, `/lab/carousel_cascade`, `/admin/style`):
each card is only its picture, filling the card; the open card wears a ring; and one caption
sits under the stack and follows the open card. A caption inside each slide would ride the
slide's 3D move, so the captions live outside the row, one per item in item order, all in one
grid cell. The engine's `carousel-captions` controller (lazy) marks the open one
`data-current` and the rest `aria-hidden` on each change event; the page needs no script:

```erb
<div data-studio-controller="carousel-captions">
  <%= render layout: "studio/carousel",
        locals: { label: "Portfolio", items: @apps, style: :cascade, loop: true, dots: false,
                  slide_label: ->(app) { app.name } } do |app| %>
    <%= link_to app.url, aria: { label: app.name },
          class: "block aspect-[4/3] overflow-hidden rounded-2xl transition-shadow duration-300 motion-reduce:transition-none in-data-current:ring-2 in-data-current:ring-primary" do %>
      <%= image_tag app.image, alt: "", class: "h-full w-full object-cover" %>
    <% end %>
  <% end %>
  <div class="grid pt-4 text-center">
    <% @apps.each_with_index do |app, index| %>
      <div class="col-start-1 row-start-1 opacity-0 invisible transition-opacity motion-reduce:transition-none data-current:opacity-100 data-current:visible"
           data-carousel-captions-target="caption"<%= " data-current".html_safe if index.zero? %><%= ' aria-hidden="true"'.html_safe unless index.zero? %>>
        <h2 class="type-h4 text-heading"><%= app.name %></h2>
        <p class="text-sm text-secondary"><%= app.blurb %></p>
      </div>
    <% end %>
  </div>
</div>
```

The server marks the caption of the slide the row opens on (`start:`; index 0 for a
looping row). Both controllers load lazily, so a row that opens elsewhere (a `#fragment`)
may announce it before the captions connect: `carousel-captions` reads the row's open slide
(`data-current`) when it connects, then follows the change event. The ring keys on
`data-current`, which the cascade and the spotlight set on the open slide
(`in-data-current:` matches the card inside it). The row's status line
already says which slide is open, so the caption stack is not a live region. A host that
needs more than a caption listens for `studio:carousel:change` itself.

**One row per caption wrapper.** The captions follow the wrapper's own row: the region
marked `data-carousel-captions-target="carousel"` (pass `data: { carousel_captions_target:
"carousel" }` to the partial), else the first carousel inside the wrapper. A change event
from any other row inside it moves nothing. Keep `motion-reduce:transition-none` on the
caption fade and the card's ring: under reduced motion both swap at once, as the stack
does.

**A shadow under a narrow stack.** A narrow region's cascade fades its side cards at the
track's edge with a mask, and a mask paints only inside the track's box. The track keeps
`--carousel-cascade-shadow-room` (2.5rem, Tailwind's `shadow-xl`) of room under the cards
for the open card's shadow and gives it back with a negative margin, so nothing moves. A
deeper shadow (`shadow-2xl`) raises it: `[--carousel-cascade-shadow-room:4rem]` on the
partial's `class_name:`.

### The "at" time stamp — `at_time_tag`

Stamps WHEN something happened, on the reader's own clock: `at 3:53p`, gaining a
date only when the stamp is not today and the year only when it differs. A
country flag trails the clock when the reader's timezone is outside the US, and
inside the US there is no flag at all — it carries signal only because it is
unusual. The relative phrase ("7 minutes ago") moves to the hover title.

Render the re-stamper **once per page, near the end of the layout body**, then
use the helper anywhere:

```erb
<%# near the end of <body>, once %>
<%= render "studio/at_time_script" %>

<%# anywhere %>
<%= at_time_tag(release.shipped_at) %>
<%= at_time_tag(task.created_at, prefix: nil) %>
```

**Near the END of the body matters.** The script's first pass runs synchronously
as it parses, so rendering it in `head` finds zero stamps on that pass and leaves
them until the next one.

The server renders the app-timezone form as a no-JS fallback and never renders a
flag — it cannot know where the reader is sitting, so only the reader's machine
may assert one. A host that omits the script still gets working stamps, just
frozen in the app's timezone. Specimen: `/admin/style` → Tricks → Time stamps.

### Type scale — `type-*`

The one set of text sizes every Studio app uses (Alex McRitchie's standard,
2026-10-28; the hub's `/logos/<brand>` Type Scale card shows it per brand).
Each role is a multiple of one base:

| Utility | Multiple | Public base (16 px) | Dense base (14 px) | Weight |
|---|---|---|---|---|
| `type-title` | 6x | 96 px | 84 px | display |
| `type-heading` | 3x | 48 px | 42 px | display |
| `type-subhead` | 1.5x | 24 px | 21 px | text |
| `type-body` | 1x | 16 px | 14 px | text |
| `type-fine` | 0.75x | 12 px | 10.5 px | text |

```erb
<h1 class="type-title text-heading">Winter Run 2026</h1>
<p class="type-body text-body">Since 2016 ...</p>

<%# an admin or ops page: everything inside takes the dense base %>
<main class="type-dense">
  <h1 class="type-heading text-heading">Releases</h1>
</main>
```

- **Public pages** use the public base. **Admin and ops pages** put
  `type-dense` on their container: the roles inside keep their ratios on the
  dense base.
- **Set the base and weights from the brand kit**, in
  `config/initializers/studio.rb`: `Studio.type_base`,
  `Studio.type_dense_base`, `Studio.type_display_weight`,
  `Studio.type_text_weight`. The theme tag (`studio_theme_css_tag`) writes them
  as `--type-base`, `--type-dense-base`, `--type-display-weight` and
  `--type-text-weight`; a bad value raises, naming the setting.
- **A role sets size, weight and line height only.** Colour stays with
  `text-heading`, `text-body` and the rest, which are colour utilities, not
  sizes.
- **Nothing is smaller than `type-fine`.** A new page uses the roles, not
  `text-xs` or `text-2xs`; existing pages move over app by app.
- The multiples live in `Studio::TypeScale::ROLES` and in `engine.css`;
  `test/lib/type_scale_contract_test.rb` keeps the two the same.

### Tints and shades — `.scrim`

Text laid over media on a PAGE (a hero photo, a video, a banner) reads through
a **scrim**, a wash between the two. (The transactional email banner's scrim,
below, is a separate inline shade built for mail clients.) A scrim comes in one of two tones, and the tone is the
design decision:

| Tone | What it lays over the media | Ink that reads on it | Token |
|------|-----------------------------|----------------------|-------|
| **Shade** | the dark base; it darkens the media | light | `--color-shade` |
| **Tint** | the light base; it lightens the media | dark | `--color-tint` |

The shade is the dark theme's natural scrim and the tint the light theme's, so
`.scrim` on its own picks by theme. Force a tone when the media needs it, not
the theme: a pale photo that only a shade can carry, or a brand moment that
wants dark ink in both themes.

```erb
<section class="relative overflow-hidden">
  <img src="/hero.avif" alt="" class="absolute inset-0 w-full h-full object-cover">
  <div class="scrim absolute inset-0"></div>
  <div class="relative z-10 text-center">
    <h1 class="scrim-ink text-5xl font-extrabold">Solutions For Business</h1>
    <p class="scrim-ink-muted">An acquisition entrepreneur ...</p>
  </div>
</section>

<%# Forced: a shade in both themes. The tone goes on the shared PARENT. %>
<section class="scrim-shade relative overflow-hidden"> ... </section>
```

| Class | Effect |
|-------|--------|
| `.scrim` | Paints the wash: a 135deg gradient, heavier at both corners than in the middle. Theme-aware with no tone class: a tint in light mode, a shade in dark. |
| `.scrim-tint` · `.scrim-shade` | Force the tone, in either theme. |
| `.scrim-soft` · `.scrim-strong` | Step the strength: 15 points lighter, or 10 heavier, from the tone's default. |
| `.scrim-ink` | The strong ink for the tone (headlines): the dark text colour on a tint, white on a shade. |
| `.scrim-ink-muted` | The quieter ink (subtitles): the body ink at weight 600 on a tint, the secondary ink at 400 on a shade. |

- **Put the tone on the shared parent.** The tone classes set custom
  properties, which inherit. The wash and the text are usually siblings (an
  `absolute inset-0` scrim, then a `relative z-10` content box), so a tone on the
  wash alone leaves the text on the theme's ink.
- **Default strengths.** A tint is 75% at the corners and 58% in the middle (the
  hub hero's approved light treatment); a shade is 85% and 70%, which on the
  default theme is the old hero navy, `rgba(26,21,53,.85/.7/.85)`, exactly. For an
  exact value set `--scrim-edge` and `--scrim-mid` on the scrim element.
- **Muted ink on a tint is bolder, not greyer.** The secondary grey washes into
  the media behind a pale tint, so the tint's muted ink is the body colour at
  semibold. `.scrim-ink-muted` sets that weight; do not add a `font-*` beside it.
- **Tokens.** `Studio::ThemeResolver` emits `--color-shade` (the dark base) and
  `--color-tint` (the light base) with the SAME value in both theme blocks, plus
  their ink pairs `--color-{shade,tint}-ink` and `--color-{shade,tint}-ink-muted`.
  They follow a custom theme's `dark` and `light` colours. Each ink clears WCAG AA
  on its own base; contrast over a busy photo depends on the photo, so pick
  `.scrim-strong` for small or long text.
- A scrim needs no theme switch of its own: there is no `dark:` variant, because
  the tone is read from `:root` and the root `.dark` class.

Specimen: `/admin/style` → Tricks → Tints & shades. Definitions and the
reasoning: `engine.css` (Scrims: tints and shades). Browser proof:
`e2e/scrim_tones.spec.js`.

### Smooth-load header pin — `.vt-pinned-header`

When `Studio.smooth_load` is on, put `vt-pinned-header` on the app's sticky
header: it gets its own named view-transition group, so page content
transitions beneath a navbar that stays put (or smoothly morphs heights).
**Exactly one element per page** — a duplicate `view-transition-name` makes
the browser silently skip the whole transition, with no error and no animation.

```erb
<header class="sticky top-0 vt-pinned-header ...">
```

Render `components/emoji_swap` inside a link or button with the `group` class to
slide between two emoji on hover and keyboard focus. The CSS ships through
`studio_theme_css_tag`, including a reduced-motion fade fallback.

```erb
<%= link_to root_path, class: "group inline-flex items-center gap-2" do %>
  <%= render "components/emoji_swap", base: "📊", hover: "✨" %>
  <span>Dashboard</span>
<% end %>
```

### Modal host

`studio/modals/_host.html.erb` is the single shared shell for every modal. It
owns the backdrop, scroll lock, escape + click-outside dismissal, ARIA dialog
role, mount/unmount animations, and bfcache/Turbo snapshot cleanup. Animation
keyframes ship inline in the partial — consumers need no extra CSS.

Render it once near the end of the layout `<body>`, registering each modal in
the block:

```erb
<%= render "studio/modals/host" do %>
  <template x-if="$store.modals.current().id === 'crop-photo'">
    <%= render "studio/modals/crop_photo" %>
  </template>
<% end %>
```

#### Modals on demand — `Studio.modals`

A layout that renders every modal template into every page ships them all on
every request, opened or not. Register a modal instead, and the shared host
fetches it the first time it opens:

```ruby
# config/initializers/studio.rb
Studio.modals.register :contest_rules, partial: "modals/contest_rules"
Studio.modals.register :wallet_setup,  partial: "modals/wallet_setup",
                       auth: :user, locals: :wallet_setup_modal_locals
Studio.modals.register :auth,          partial: "modals/auth", prefetch: true
```

Then delete that modal's `<template x-if>` from the layout. Call sites do not
change: `$store.modals.open("contest_rules", props)` works as before.

| Option | Meaning |
|--------|---------|
| `partial:` | The content partial, as the layout rendered it. The two rules below still apply (one root, no double quote in `x-data`). |
| `auth:` | `:any` (default) or `:user`. A `:user` modal answers `401` to a signed-out request and is never prefetched for one. |
| `prefetch:` | `true` fetches the modal when the browser idles after load and after every Turbo visit (`requestIdleCallback`, else a timeout), so it opens with no wait. Use it for a modal opened on most visits. |
| `locals:` | A Hash, a Symbol naming a helper the view answers (an existing `*_modal_locals` helper), or a callable taking the view. Resolved per request, in the view. |

Ids are lower-case letters, digits, `-` and `_`.

**Locals run in the modal endpoint, not on the page.** The view that resolves
`locals:` belongs to `Studio::ModalsController`, so it has the helpers and the
session (`current_user`, `logged_in?`) but none of the page's instance
variables. A `*_modal_locals` helper that reads `@contest` or any other
page-scoped ivar gets `nil` there. Such a helper cannot move as it is: derive
what it needs from the session or the user, or keep that modal in the layout.

**The fetch timeout.** `Studio.modals.fetch_timeout_ms` (default `8000`) is how
long the host waits for a fragment. Set it in the initializer:
`Studio.modals.fetch_timeout_ms = 12_000`.

**What happens.** The host advertises the registered ids on its template
(`data-modal-host-remote-value`). `open(id)` for one that is not in the page
yet fetches `GET /_studio/modals/<id>` (`Studio::ModalsController`), wraps the
fragment in the same `<template x-if>` a layout would render, appends it to the
card, and opens. A fetch that answers within 150 ms opens with no loading state.
A slower one opens the card with the engine's processing card, held at least
`StudioModals.MIN_LOAD_MS`, then the content replaces it. A failed fetch (a
network error, a `500`, a `401`, a host filter's redirect, or no answer within
`fetch_timeout_ms`) shows the engine's error card. **Try again** re-runs the
fetch with the card in place; **Close** closes it, even on a card opened
`dismissible: false` (Escape and the backdrop still respect that flag). The next
open tries again too. The loading card is `role="status"` (`aria-live`
polite); the error card is `role="alert"`.

**A fragment with a `<script>` is refused**, never inserted: it shows the error
card. In development and test the card names the reason; in production it shows
the generic line. Nothing is logged to the console either way; the endpoint
records an `ErrorLog` row instead, once per modal id per process. Put behaviour in a module or a Stimulus
controller.

The fragment is held across Turbo visits: a later open inserts it from memory
into the new page's host, once, with no second request. A fetch that lands
after a Turbo visit opens nothing on the new page.

**The cache follows the session.** A fragment can carry the viewer's data and a
form's CSRF token. The host advertises a session marker
(`Studio::Modals.session_marker`: a digest of the session id and the user id
under `Studio.session_key`). The browser compares it on every open and every
`turbo:load`. When it changes (sign-out, a sign-in, a user switch, by Turbo
visit, or a `session:changed` from studio/session that is a real identity
change: `signed_out`, `changed`, or another viewer's identities, never the first
seating at load or a `stale` → `authenticated` revalidation), the browser drops
every cached fragment, every fetch in flight and every template already
inserted, so the next open fetches fresh. A modal open at that moment keeps its
template until it closes: a card is never emptied in place. The session id is
what `reset_session` rotates, and the CSRF secret rotates with it; the user id
catches a sign-in that keeps the session. The `csrf-token` meta is not used: it
is masked anew on every render, so it would empty the cache on every visit.

**Prefetch** runs when the browser idles after the first load and again after
every Turbo visit (`turbo:load`). An id already cached or in flight is not
fetched twice.

**What does not change.** An id the registry does not name takes the old
synchronous `open()` path, and an app that registers nothing renders the host
exactly as before (no advertisement, no card marker, no loading or error card).
One difference for a registered id: during the first open's fetch,
`isOpen(id)` is false until the card appears.

**The endpoint.** It renders only registered ids (any other answers `404`),
with no layout. It skips the host's `require_authentication` so an `:any`
modal serves a signed-out visitor, and answers a `:user` modal's signed-out
request with a bare `401`, never the `/login` redirect. Each answer is
`private` with `Vary: Cookie` and an ETag. A fragment carries no script (the
browser refuses one that does), so the page's CSP is unchanged. Only the shared host (`$store.modals`) loads on
demand; a scoped host renders its modals as before.

**Do not do both.** An id that the registry names and the layout still
renders mounts twice. Move each modal in one change.

#### Writing a modal's content partial — two rules the host imposes

Both rules let the card render and then do less than it looks like it does.
They differ in whether anything reaches the CONSOLE, which is the first thing
to check when a registered partial misbehaves.

**1. SINGLE ROOT — fails in total silence.** A content partial's outer `<div>`
is the host's required root. Alpine's `<template x-if>` clones only the FIRST
root element of its content, so a second top-level sibling — a stray `<span>`,
a trailing `<style>` block, a comment-turned-node — is dropped on the floor.
Nothing raises and nothing logs: `x-if` takes `.firstElementChild` and asks no
questions. (Alpine DOES warn on a multi-root `x-for` template — *"x-for
templates require a single root element, additional elements will be ignored"*
— which is exactly why this one catches people out. The modal host is `x-if`,
and `x-if` ships no such check.) Bake anything extra inside the wrapping
`<div>`.

**2. NO DOUBLE QUOTE INSIDE `x-data` — this one LOGS.** The attribute is
double-quoted, so an inner double quote CLOSES it. Alpine then mounts a
component whose expression is truncated mid-statement: every element still
renders and every handler does nothing. It is NOT silent. The truncation
leaves a JavaScript syntax error, Alpine's evaluator catches it, and the
default handler prints `Alpine Expression Error: …` together with the
offending expression — a `console.warn`, followed by an async rethrow. That
warning is the best clue this rule was broken, so send a debugging engineer to
the console rather than to the markup. Single-quote everything inside
`x-data`.

Interpolated values are the same rule arriving from the server, and Rails
already guards the ordinary case: `<%= value %>` inside `x-data` renders a
double quote as `&quot;`, and the HTML tokenizer never reads a character
reference as the closing quote — it decodes it straight into the value — so
the attribute survives. The vector is a value that SKIPS that escaping —
`raw`, `.html_safe`, or a helper returning a SafeBuffer — which puts a bare
`"` into the attribute and closes it exactly as a typed one would.
`escape_javascript` (`j`) is NOT the guard here: it escapes for a JavaScript
string literal (`\"`) and PRESERVES the html_safe flag, so the raw quote still
reaches the attribute. Let Rails escape it.

That settles the ATTRIBUTE, not the JavaScript inside it. A value spliced into
a single-quoted JS string — the shape rule 2 steers you to — has a second way
out: a `'`. ERB escapes it to `&#39;`, the parser decodes that straight back
into the value, and the bare `'` ends the string: the same
`Alpine Expression Error`. Route such a value through
`Studio::JsLiteral.in_attribute(value)`. It runs `escape_javascript` and
returns an UNMARKED String, so ERB's `<%= %>` does the HTML half on output —
both escapers, in the order that works, provided you never `raw` it; `lib/studio/js_literal.rb` carries the full contract, identifier
position (`Studio::JsIdentifier`) included.

These are properties of the HOST, not of any one card, and they apply to every
consumer partial an app registers — not only to the specimens in this gem.

They are recorded HERE because this is the host's CONTRACT, and nothing else
in the repo is. Plenty of files state one or both rules, but each of them is
describing ITSELF — a specimen header explaining its own markup, an asset
partial explaining its own root. Someone writing a NEW partial has no specimen
to read; they read the host's documentation, so that is where the rules have
to live.

And a specimen could not DEMONSTRATE rule 1 even in principle — many specimen
headers state it, but none can show it failing — which is what settles it: the style guide wraps EVERY registration's partial in a `<div>` of its own
— `<template x-if="…"><div><%= render … %></div></template>` — and that
wrapper supplies the single root the rule is about. A specimen that broke the
rule would still render correctly in the guide, so the specimens cannot
demonstrate the failure they would be documenting. Pinned by
`test/docs/modal_host_contract_docs_test.rb`.

#### Wallet modals moved to `solana-studio`

The Connect Wallet picker, the Web3 step-up card and the Phantom deep link used
to ship here as `studio/modals/wallet_connect`, `studio/modals/web3_step_up`
and `studio/solana/phantom_deeplink`. They now live in the **solana-studio**
gem as `solana_studio/modals/wallet_connect`, `solana_studio/modals/web3_step_up`
and `solana_studio/phantom_deeplink`; render them from those paths and read
that gem's README for their locals and hooks.

This is the two-template split: **BASE** is studio-engine + mcritchie-studio,
**WEB3 ADD** is solana-studio + turf-monster. The engine has no business
shipping wallet UI — as the call was made, *"the real op sec vector is managing
sessions safely. Anything wallet based should be in the app."*

What the engine **keeps** is the SESSION half of Solana sign-in:
`SolanaSessionsController`, `Solana::SessionAuth`, the `/auth/solana/nonce` and
`/auth/solana/verify` routes, the `solana_sessions/phantom_callback` view, and
`Studio.wallet_sign_in_statement` — the single source for the signed statement,
which the gem's deep link reads so the two cannot drift.

The callback view is also where a redirect-transport transaction waits while
the server cosigns and confirms, and it does not know what the user was doing.
The registered intent does, so the intent narrates: from its `complete()` it
dispatches `studio:wallet-progress` with `{ detail: { text: '…' } }`, and the
page writes that text into its status line. With nothing pushed the line reads
"Processing your wallet's response...", which names no wallet brand. On the
inline transport nothing listens, so the dispatch is a harmless no-op there.

#### The auth modal's credential slot

**This engine ships the standard sign-in card:** `studio/auth/_sign_in_card`
(a page) and `studio/auth/_sign_in_modal` (a modal), Google, then "or", then the
email magic link, built from `studio/modals/shared/_email_field` and
`studio/modals/auth/_resend_footer` ([`docs/SIGN_IN_CARD.md`](docs/SIGN_IN_CARD.md)).
It is the one authority `lib/studio.rb` cites beside the Solana routes. It
reverses the 2026-09-09 call (PR #319) that the engine ships only the fragments
(Alex McRitchie, 2026-11-06). Until the apps adopt it, each still renders its
own card: turf-monster's `app/views/modals/_auth.html.erb` computes its wallet
button from `auth_methods` and `feature?(:web3)`.

**The wallet credential slot is the card's `extras:` local.** solana-studio
still ships `solana_studio/auth/_wallet_credential`, a Solana button written to
be *contributed* into a sign-in card rather than copied into one. The engine
card takes extra providers as named partials, after Google and before "or", so
an app passes `extras: "solana_studio/auth/wallet_credential"` (or its own
wallet button). Turf's adoption decides which one it keeps.

**A card that does host it owns the gate.** The retired mirror's rules still
hold; they simply live in that app's view now. Two layers answer two different
questions, and they are not merged:

| Question | Answered by | Where it is decided |
|---|---|---|
| Is it **implemented**? | the picker is registered, **and** the credential partial resolves (`lookup_context.exists?`, the same three-term check as `modals/_host_extras`) | Ruby, in the hosting card — gates the render |
| Should it **show**? | `methodOn('wallet')`, falling back to `Studio.auth_method?(:wallet) && Studio.feature?(:web3)` | Alpine, inside the contributed partial — gates visibility |

Both terms of the Ruby gate are load-bearing, and they fail differently. Without
the **registration** term a layer that ships the credential but not the picker
draws a button that opens an empty panel — not hypothetical, solana-studio 0.5.2
shipped exactly that pair. Without the **existence** term a card whose picker
resolves but whose credential does not raises `Missing partial` in front of
someone signing in, instead of quietly rendering no button. Keep policy out of
the Ruby gate: folding `auth_method?(:wallet)` and `feature?(:web3)` into the
render deletes the button from the DOM, while an "or" divider that reads
`methodOn('wallet')` still draws above the gap.

The partial renders inside the hosting card's Alpine scope, so it may use
`methodOn(...)`, `attested()` (the legal-age gate — call it, or wallet becomes
the one credential that skips attestation) and `props.submitting`. It receives
one local, `modal_store`, the store backing that card's host. solana-studio's
own header for the partial still describes the engine as its renderer; that is
the same stale claim, one repo over.

**Name a store like a JavaScript identifier.** Partials splice this local in as a
bare name — `$store.<name>.current()` — rather than as a string, so a value
carrying a quote, a dot or a space is not a mangled store name: it is a
SyntaxError in the whole `x-data`, and Alpine mounts a component that renders
every element and does nothing. Escaping is not the repair (an escaped identifier
is a different SyntaxError); a name that matches `/\A[A-Za-z_$][A-Za-z0-9_$]*\z/`
is. `studio/modals/onboarding/_first_name` enforces exactly that and raises
`ArgumentError` on anything else, and every store-taking partial now does the
same through `Studio::JsIdentifier.validate!` — the shell, the blocks and the
templates alike. Note the shape decides the repair, not the
name of the local: `blocks/_birthday` passes `modal_store` in *string* position
(`store: '…'`) and correctly `escape_javascript`s it instead.

It also keeps two blocks the gem renders **by name** across the gem boundary:
`studio/modals/blocks/wallet_brand_sprite` and `studio/modals/blocks/card_header`.
Renaming either is a cross-repo change.

**Page-scoped hosts — `studio/modals/scoped_host`.** When a page must bring its
own modals (because not every consuming app renders a shared host, and the ones
that do register their own modal set), render a second host on its own Alpine
store:

```erb
<%= render "studio/modals/scoped_host", store: "emailModals" do %>
  <template x-if="$store.emailModals.current()?.id === 'crop-photo'">
    <%= render "studio/modals/crop_photo", store: "emailModals" %>
  </template>
<% end %>
```

`studio/modals/_crop_photo` and `_saving` take the same `store:` local, and
`imageUploadHost({ store: "emailModals", ... })` /
`submitFormWithProgress(form, { store: "emailModals" })` route through it — all
default to `"modals"`, so existing call sites are unchanged. The engine's
`/admin/emails` is the live example.

Two things that will bite you:

- **Render `scoped_host`, not `host`.** `scoped_host` mounts the page's modals
  on the page's OWN store, which is the point of a page-scoped host; `host` is
  the app's shared one. The path matters too: this is a non-isolated engine, so
  an app view at `app/views/studio/modals/_host.html.erb` would shadow the
  engine's. No consumer ships one today — mcritchie-studio and turf-monster
  deleted their forks on 2026-08-28 — but nothing stops the next app, and
  `scoped_host` has never been forked.
- **Guard registrations with `current()?.id`.** The outer template unmounts one
  tick *after* the stack empties, so a bare `.id` throws on every close.

The scoped host takes its animations from `engine-motion.css` rather than an
inline copy, so every host (the layer rides the engine's one Tailwind import)
gets the same spring as the shared host.

It carries the store API below with three deliberate differences: there is no
`advance()`; `swap()` replaces the top entry immediately rather than running the
shared host's directional slide — so no entry is ever left mid-transition; and it
does not read the `window.ModalAnimations` registry, so the `enterAnim` /
`exitAnim` props documented under the table are ignored and the exit always plays
the 220ms unmount from `engine-motion.css`. `isOpen` and `isLive` behave
identically on both.

Store API (`Alpine.store('modals')`):

| Call | Behavior |
|------|----------|
| `open(id, props, opts)` | Push a modal onto the stack. `opts.replace: true` swaps the top entry with a directional slide. |
| `swap(id, props, opts)` | Sugar for `open(id, props, { replace: true })`. `opts.direction: 'back'` mirrors the slide. |
| `advance(propsPatch, opts)` | Patch the current entry's props with the same directional slide, without replacing the stack entry — for steps inside one modal whose outer `x-data` scope must survive. |
| `close()` | Animated close of the current modal (no-op if already closing). |
| `closeAll()` | Instant, unanimated clear (used by navigation cleanup). |
| `closeAllDismissible()` | Clears all modals except those opened with `dismissible: false`. |
| `isOpen(id)` / `current()` | Introspection. `isOpen` is true while a card is ON THE STACK — including the whole exit animation, because `close()` flips `_closing` at once and splices only after it. |
| `isLive(id)` / `isLive([id, …])` | True when a card with that id is up and **not on its way out**. Pass an array to ask about a set of ids ("is any card of this flow still up?"). |

**`isOpen` or `isLive`?** A guard that means "don't open this twice" almost
always wants `isLive`. `isOpen` stays true for the ~220ms exit window, so an
idempotence check built on it refuses to reopen a card the user just dismissed.
The one asymmetry worth knowing: `advance()` slides the *same* card between
steps of its own flow and sets only `_swappingOut`, so a mid-advance card is
still **live** — only `close()` and the outgoing half of a `swap()` set
`_closing`. `isLive` tests `_closing` alone, deliberately; conflating it with
`_swappingOut` makes an in-flow hand-off look like a dismissal.

Recognized props: `dismissible: false` disables escape/click-outside dismissal
(e.g. an in-flight transaction); `enterAnim` / `exitAnim` pick a named
animation from the registry (`'pop'` default, `'shake'`, `'slide'`).

`window.ModalAnimations` is the animation registry — each key maps a CSS class
to its duration. `studio/modal_host` (an ES module the engine head imports on
every page, which also owns `$store.modals`, the focus trap and
`window.StudioModals`) merges an app's entries over the engine defaults once
the document has parsed. To add a custom animation, define
`window.ModalAnimations` in a script anywhere in the page with your extra keys
and ship the matching CSS class in the app stylesheet:

```html
<script>
  window.ModalAnimations = { enter: { wobble: { cls: 'my-modal-wobble', ms: 400 } } };
</script>
```

An inline script anywhere in the page, as above, or a host module (it
evaluates before the engine's) both merge. A script that assigns
`window.ModalAnimations` LATER, after the page has loaded, **replaces** the
merged registry rather than extending it: the store guards against this
(unknown keys and gutted registries fall back to the built-in `'pop'`), but
your other custom keys are lost unless the late script merges into the existing
object instead of assigning over it.

`window.StudioModals.CARD_WIDTHS` is the **card-width registry**, and it works
exactly like the animation one: define it in the page and your entries merge
over the engine defaults. Keys are modal ids, values are the
Tailwind `max-w-*` class that card should use. `DEFAULT_CARD_WIDTH` (default
`max-w-sm`) covers every id you don't name:

```html
<script>
  window.StudioModals = window.StudioModals || {};
  window.StudioModals.CARD_WIDTHS = { 'wallet-setup': 'max-w-md' };
</script>
```

By modal **id** rather than by prop on purpose: a card opened from several
places would have to carry the prop at every opener, and one miss renders the
same card at two widths depending on how the user got there. The width is
resolved inside `cardClasses()`, so the card element carries no static
`max-w-*` — don't add one, or the winner is left to stylesheet source order.

**App-wide registrations — `app/views/modals/_host_extras.html.erb`.** The
block above registers modals per *call site*. An app that renders the host from
more than one layout (a live one and, say, an `/admin` preview harness) would
have to repeat every registration in each. Define this optional partial instead
and the host renders it inside the card on **every** render path:

```erb
<%# app/views/modals/_host_extras.html.erb %>
<template x-if="$store.modals.current().id === 'cosign-rejected'">
  <%= render "modals/cosign_rejected" %>
</template>
```

It's a convention, not a local — an app that ships no such file renders nothing
and needs no call-site change. Use it for modals that belong to the *app*; keep
page-specific ones in the block where their call site can see them.

`window.StudioModals.holdAtLeast(ms)` returns a thenable that resolves no
sooner than `ms` after creation — stamp it when a processing view becomes
visible so fast operations don't flash the spinner.

**Behavioral deltas vs the previous engine host (0.12 and earlier).** The
store's API surface is a superset, but three behaviors changed, and a consumer
deleting its shadow copy inherits them — regression-test these paths rather
than assuming drop-in equivalence:

- `close()` is now **asynchronous**: the entry animates out and is spliced
  after its exit animation's registered duration (previously an immediate
  `pop()`).
- `close()` **no-ops while the current entry is already closing** — a double
  `close()` inside the animation window now pops ONE stacked entry, not two —
  and `close()` on an empty stack no longer runs `_sync()`.
- `open(id, props, { replace: true })` (and `swap()`) is now **asynchronous**:
  the replacement lands after the 220ms slide-out (previously an immediate
  top-of-stack assignment).

### Style guide — your app's own section

`/admin/style` is the engine's living style guide, and every section on it is
the engine's: Theme, Modals, Tricks, Tasks. Each card under Tricks, Loaders and
Tasks carries a short trick name ("Sheen", "Border Glow · clear") that you can say
to an agent: [`docs/TRICKS.md`](./docs/TRICKS.md) maps every name to its class or
helper, generated from `config/studio_tricks.yml` by `bin/tricks-doc`. An app grows a
**fifth section, its own**, by defining one partial:

A host may also define `app/views/style/host/_logos.html.erb`, which replaces the Theme section's
default logo grid.

```erb
<%# app/views/style/host/_modals.html.erb %>
<div class="card p-4 space-y-3">
  <p class="label-upper">Wallet setup</p>
  <button type="button" class="btn btn-primary btn-sm"
          @click="$store.modals.open('wallet-setup', { returnUrl: window.location.href })">
    Open
  </button>
</div>
```

That is the whole registration — the same optional-partial convention as
`modals/_host_extras`, resolved by the same three-term `lookup_context.exists?`.
An app that ships no such file gets no section, no heading, and no nav pill; its
page is byte-for-byte what it was.

**The gem keeps dictating the structure.** It renders the section element, the
`#host-modals` anchor, the heading (your `Studio.app_name`), the intro line, and
the sticky nav pill, and it places the section between Modals and Tricks. Your
partial supplies specimens only — no `<section>`, no `<h2>`, nothing to register
in a nav.

**Drive `$store.modals`, not `dsModals`.** The guide's own Modals section stands
up a page-scoped store because its specimens are the *engine's* ids, and pushing
an id your layout host has never registered opens that host onto an empty card.
Your own ids are already registered there, so
`$store.modals.open(id, props)` renders the **real** card, in production chrome,
with production behavior. There is nothing to mirror and no second registration
list to keep in sync — building one is the mistake this note exists to prevent.
This assumes your layout mounts the shared host. Not every consuming app does
(see "Page-scoped hosts" above); where none is mounted `$store.modals` is
undefined, so mount `studio/modals/host` before writing a trigger.

Full contract, including what the partial may assume: the doc comment at the top
of `app/views/style/_host.html.erb`.

### Navigation — `Studio.sidebar_sections` and `Studio.navbar_links`

Two seams, both empty by default, so the navbar is unchanged until an app opts in.

- `sidebar_sections` fills the slide-out link sidebar (the cog trigger in the icon
  rail). Rules: `lib/studio/sidebar_sections.rb`. `Studio.sidebar_style = :glass` floats it
  as an inset translucent panel with line icons (`studio_icon`, `lib/studio/icons/README.md`);
  see `docs/NAVBAR_SETUP.md`. Glass is the standard for a new app.
- `navbar_links` fills the navbar's own link slots: the desktop bar beside the
  logo and the phone row under it. Rules: `lib/studio/navbar_links.rb`.

```ruby
Studio.configure do |config|
  # An Array, or a callable receiving the view (so a badge can read current_user).
  config.navbar_links = ->(view) {
    [ { label: "Contests", href: view.contests_path, active: %r{\A/contests} },
      { label: "Rank", href: "/rank",
        badge: (view.logged_in? ? "##{view.current_user.rank}" : nil) } ]
  }
end
```

- `label:` and `href:` are required; both are escaped.
- `active:` is `true`/`false`, a Regexp, or a callable taking `request.path`.
  Omitted, a link is active when the path equals its href's path. The active
  link gets `aria-current="page"` and the primary tone.
- `badge:` is optional short text, such as `"#12"`, shown as a pill in the link.
- A bad entry raises `Studio::NavbarLinks::InvalidLink` naming its index: at
  assignment for a static Array, at render for a callable.

### Navbar identity — `Studio.navbar_user_name` and `Studio.sign_in_label`

Two words the navbar says about the viewer. The name defaults to the user's
first name: the `first_name` column, else the first word of `name`, else
`display_name` whole. Rules: `lib/studio/navbar_identity.rb`.

```ruby
Studio.configure do |config|
  # The signed-in name in components/_user_nav. nil (the default) is the first name.
  config.navbar_user_name = :player_name                        # a method on the user
  # config.navbar_user_name = ->(user, view) { user.player_name } # or a callable

  # The signed-out button in layouts/_navbar and components/_user_nav, and the
  # sign-in wording on the engine's own auth pages (below).
  config.sign_in_label = "Sign in"                              # default "Log in"
end
```

- `navbar_user_name` is `nil`, a method name (Symbol or String), or a callable.
  A two-argument callable gets `(user, view)`; a one-argument callable gets the
  user alone.
- The name is always escaped, even when the method or callable returns an
  `html_safe` string.
- A method or callable that answers blank falls back to `display_name`. One
  that raises also falls back, and the error is reported once per process per
  error class (to `ErrorLog` when the app has it, else the Rails log), so a
  broken setting never 500s the layout.
- The engine has no I18n catalogue, so the label is plain config, not a locale
  key. A blank or non-String label, or a `navbar_user_name` of any other type,
  raises `Studio::NavbarIdentity::InvalidConfig` at assignment.
- The label also sets the sign-in words on the engine's own auth pages, so the
  navbar and `/login` never disagree. Rules: `lib/studio/auth_labels.rb`.

  | Where | `"Log in"` (default) | `"Sign in"` |
  |-------|----------------------|-------------|
  | `/login` prompt | Log in to continue | Sign in to continue |
  | `/login` password button | Log In | Sign In |
  | `/login` magic-link button | Send sign-in link | Send sign-in link |
  | `/login` SSO divider | or sign in below | or sign in below |
  | `/signup` link back to `/login` | Log in | Sign in |
  | Magic-link confirm page button | Sign in to *App* | Sign in to *App* |
  | Link-sent notice | …emailed you a sign-in link. | …emailed you a sign-in link. |

  The default reproduces the pages' earlier wording byte for byte, including the
  four places that already said "sign in". Any other label derives every form:
  `"Log on"` gives *Log On*, *Log on to continue*, *or log on below* and
  *log-on link*. The "Sign in with Google" and "Sign up" buttons are not
  sign-in labels and do not change.

### Signed-out call to action — `Studio.navbar_signed_out_cta`

What the signed-out navbar's primary button does. Unset (`nil`, the default),
it is the sign-in button, `Studio.sign_in_label` to `login_path`, and the navbar
renders the same bytes as before the setting. Rules:
`lib/studio/navbar_signed_out_cta.rb`.

```ruby
Studio.configure do |config|
  config.navbar_signed_out_cta = { label: "Build App", path: "/build" }
  # or a callable receiving the view; nil keeps the sign-in button for that render
  # config.navbar_signed_out_cta = ->(view) { { label: "Play", path: view.contests_path } }
end
```

- Set, the primary button carries `label:` to `path:`, and sign-in stays one tap
  away as a quiet text link (`Studio.sign_in_label` to `login_path`): beside the
  button from `md`, and in the phone row under the header below `md`, where the
  top row has no room for two controls beside the brand. Both sign-in links
  carry `data-nav-sign-in`; the button carries `data-nav-signed-out-cta`.
- It is a separate setting from `sign_in_label` on purpose: that label also
  words the engine's auth pages, so it cannot double as a marketing CTA.
- Signed in, the setting changes nothing.
- `label:` and `path:` are required non-blank text, both escaped. A bad Hash
  raises `Studio::NavbarSignedOutCta::InvalidConfig` at assignment, a callable's
  bad answer at render. A callable that raises falls back to the sign-in button
  and is reported once per process per error class, never a 500.
- A host on an older engine can set it safely with
  `Studio.navbar_signed_out_cta = … if Studio.respond_to?(:navbar_signed_out_cta=)`.
- Three optional keys; absent, the CTA renders as before:
  - `modal:` `"auth"`, or `{ id: "auth", props: { step: "credentials" } }`. The
    button opens that modal on the engine's modal host
    (`$store.modals.open(id, props)`), and `path:` stays its `href`, the
    fallback with no script or no modal host. The engine builds the expression
    from this data: the id must be a plain name and the props JSON, so no host
    JavaScript reaches the page as a string. The button carries
    `data-nav-cta-modal="<id>"` and `aria-haspopup="dialog"`.
  - `sign_in_link: false` drops the quiet sign-in link in both rows, for an app
    whose CTA is its sign-in (one Sign in, not two).
  - `sign_in_path:` points the quiet sign-in link somewhere other than
    `login_path`.

```ruby
config.navbar_signed_out_cta = { label: "Sign in", path: "/signin", sign_in_link: false,
                                 modal: { id: "auth", props: { step: "credentials", mode: "signup" } } }
```

### Header bars — `Studio.navbar_header_bars`

Partials the navbar renders INSIDE its pinned header, above the row, so they
never scroll away: a control an admin must not lose, such as an impersonation
bar's JS-free "Return to <admin>" button. An ambient label (the environment
bar) belongs in the bar stack above the header, which scrolls. Empty (`[]`, the
default), the navbar renders as before. Rules: `lib/studio/navbar_slots.rb`.

```ruby
config.navbar_header_bars = ->(view) { view.impersonating? ? ["shared/impersonation_banner"] : [] }
```

- They render in `[data-nav-header-bars]`, the header's first child, signed in
  and out, never on a preview.
- The cost of being in the header: it is a stacking context, so these bars do
  not rise over an open modal the way the bar stack does.
- On the scroll timeline `engine.css` (*THE IN-HEADER BARS*) carries them down
  by the band, so they hold at the top of the window while the compact bar
  sticks under them.
- Validation and the raising-callable fallback are `navbar_items`'s.
- **A callable that raises, the navbar renders no header bars** for that render
  (all of them, not just the one that failed), and the error is reported once
  per process per error class. A bar that carries an OPSEC control (Turf
  Monster's impersonation bar and its "Return to <admin>" button, OPSEC-046)
  would vanish without a trace on the page, so the callable must not raise:
  guard each lookup it makes (`view.impersonating?` on a page whose controller
  lacks the helper, say) and answer `[]` for none.

### Navbar items — `Studio.navbar_items`

Partials the navbar renders after its links, for the things an app shows in
the bar that are not links: a location badge, a wallet signal. Empty (`[]`, the
default), the navbar renders the same bytes as before. Rules:
`lib/studio/navbar_slots.rb`.

```ruby
Studio.configure do |config|
  # A partial path, or { partial:, locals: }.
  config.navbar_items = ["components/geo_badge",
                         { partial: "shared/wallet_signal", locals: { tone: "muted" } }]
  # or a callable receiving the view; nil renders none for that render
  # config.navbar_items = ->(view) { view.logged_in? ? ["shared/wallet_signal"] : [] }
end
```

- Each item renders in BOTH rows: inside the desktop `<nav>` after the links
  (from `md`), and in the phone row after its links (below `md`). So every item
  is on the page twice; give its markup no `id`, and let it size itself for
  either row.
- Items render signed in and signed out, and in `preview: true` renders, as the
  links do.
- A bad static list raises `Studio::NavbarSlots::InvalidConfig` at assignment,
  naming its index; a callable's bad answer raises it at render. A callable
  that raises renders no items and is reported once per process per error
  class, never a 500.
- A host on an older engine can set it safely with
  `Studio.navbar_items = … if Studio.respond_to?(:navbar_items=)`.

### Avatar badge — `Studio.navbar_avatar_badge`

One partial the signed-in user nav draws over the avatar's upper-left corner,
the way a notification dot rides a profile picture. `nil`, the default, renders
the user nav byte-identical to before. Rules: `lib/studio/navbar_slots.rb`.

```ruby
Studio.configure do |config|
  config.navbar_avatar_badge = "components/entry_token_badge"
  # or { partial:, locals: }, or a callable receiving the view (nil for no badge)
end
```

- The badge renders in a `[data-nav-avatar-badge]` seat right after the
  account control, never inside it: the name and avatar stay one control and
  one tab stop, and the badge may carry its own button.
- `engine.css` (*THE AVATAR BADGE*) seats it out of flow, so the row gives it
  no width: an avatar-sized box over the avatar, z-index 20, the badge's root
  8px left and 4px up from the avatar's corner. The seat tracks the one-row
  40px avatar and scales with it on the scroll timeline. Only the badge takes
  the pointer; the rest of the avatar still opens the account.
- Signed out it never renders. Validation and the raising-callable fallback
  are `navbar_items`'s.
- A host on an older engine can set it safely with
  `Studio.navbar_avatar_badge = … if Studio.respond_to?(:navbar_avatar_badge=)`.

### User nav slots

`components/_user_nav.html.erb` renders the right-side navbar user section.
Apps customize it through partial slots — each an optional local naming a
partial (String path, or `{ partial:, locals: }`):

- `balance_slot` — balance display at the start of the top row
- `extra_icons_slot` — app icon buttons between the theme toggle and the gear
- `div2_slot` — replaces the default second row (wallet address + level bar)

```erb
<%= render "components/user_nav",
      balance_slot: "components/wallet_balance",
      div2_slot: { partial: "components/seeds_bar", locals: { compact: true } } %>
```

The legacy string locals (`balance_html`, `extra_icons_html`, `div2_html` —
pre-rendered HTML injected via `raw`) are deprecated but still honored when the
matching slot is absent, so existing call sites render unchanged.

`layouts/_navbar` takes the same four (`balance_slot`, `extra_icons_slot`,
`div2_slot`, `div2_html`) and forwards them, so an app rendering the engine
navbar fills these seats without forking either partial:

```erb
<%= render "layouts/navbar", div2_slot: { partial: "components/seeds_bar", locals: { compact: true } } %>
```

A `balance_slot` reserves the balance column as `balance_html` does, and the
link sidebar's trigger still follows an `extra_icons_slot`.

### Menu trigger and account sidebar — `Studio.navbar_menu_trigger`, `Studio.navbar_account_sidebar`

For an app whose menu is its own sidebar (Turf Monster's gear sidebar), not
the admin dropdown or the engine's link sidebar. Both `nil` by default, which
renders as before.

```ruby
config.navbar_menu_trigger = "components/gear_sidebar_trigger"
config.navbar_account_sidebar = { flag: "gearOpen", controls: %w[gear-sidebar gear-sidebar-mobile] }
```

- `navbar_menu_trigger` is one partial spec (or a callable) rendered in the
  admin dropdown's seat: the icon rail from `md` (in
  `[data-nav-menu-trigger]`), and the phone row. Rules:
  `lib/studio/navbar_slots.rb`. **It renders the partial twice**, once in each
  seat, and both are in the page at every width, so the partial carries no
  `id` (nor anything keyed to one, such as a `<label for>`): a second copy of
  an id is invalid, and `getElementById` and `aria-controls` find only the
  first. Point at the panel by its own id from the trigger, never the reverse.
- `navbar_account_sidebar` makes the account control a button that toggles
  `$store.<store>.<flag>` (`store:` defaults to `"sidebars"`), with
  `aria-controls` naming the panels, `aria-haspopup="dialog"` and a bound
  `aria-expanded`. It wins over the link sidebar and the account link. The
  engine builds the toggle from the names, which must be plain identifiers. It
  carries `data-profile-image-toggle`, so a host handler that claims its
  triggers in the capture phase, before Alpine binds, claims it too. Its
  `controls:` may not name the engine's own link sidebar
  (`studio-link-sidebar`, `studio-link-sidebar-mobile`): `studio/link_sidebar`
  claims a click on any trigger whose `aria-controls` names it, so the button
  would open the engine's panel instead of the host's. That is refused with
  `InvalidConfig` at assignment (a callable's answer, when it resolves). Rules:
  `lib/studio/navbar_account_sidebar.rb`.

### Sidebar panel lead and close hook

`components/_sidebar_panel` takes three opt-in locals; unset, the panel renders
as before:

- `edge: true` draws a soft blurred band, 100px wide, along the panel's inner edge from `md`
  up, through a `data-sidebar-edge` hook and engine.css. It takes no clicks. The
  link sidebar passes it. It softens the page beside the panel, so leave it off
  a panel kept open beside live content.
- `title_html:` HTML in the title's place, for a panel whose header leads with
  a live status line. It is content, not a name: it never feeds
  `aria-labelledby` or `aria-label`, so a caller that passes it instead of
  `title:` passes `aria_label:`. `title:` wins when both are passed.
- `close_hook: true` (with an `id:`) adds `data-sidebar-panel-close="<id>"` to
  the close button, beside `data-link-sidebar-close`. The contract is the
  host's: its own document handler matches the button to its panel by id
  (Turf Monster's gear sidebar does). `studio/link_sidebar` reads only
  `data-link-sidebar-close`, and only inside its own panels.

### Phone name — `Studio.navbar_phone_name`

`true` shows the signed-in name beside the avatar below `md` too, capped at
4.5rem (6rem from 400px), and fades it out over its right half when it does not
fit. The fade is CSS only (`engine.css`, *THE PHONE NAME*): it runs on the
name's own scroll timeline, which is inactive while the name fits, so a short
name never fades. A browser without scroll timelines (Firefox today) ends a long
name in an ellipsis instead. `false`, the default, keeps the name
screen-reader text below `md`.

### Name in rows — `Studio.navbar_name_in_rows`

`true` ends the user nav's row 1 with the signed-in name, after the icons, so
it stacks over the row-2 slot (`div2_slot`, or the engine's wallet-and-level
row), and leaves the avatar alone in `[data-nav-account]` with the name as its
`aria-label`. The name is its own control (`[data-nav-name-trigger]`) of the
avatar's kind and opens what the avatar opens. It may shrink and truncate; the
icons may not. `Studio.navbar_phone_name` still decides whether it shows below
`md`. `false`, the default, keeps the name inside the account control.

### Brand, root hook and layer tier — `Studio.navbar_brand`, `Studio.navbar_root_hook`, `Studio.navbar_z_tier`

```ruby
config.navbar_brand = { logo: "/icon-192.png", logo_size: 48, alt: "Turf Monster",
                        words: [{ text: "Turf" }, { text: "Monster", class: "tm-wordmark" }] }
config.navbar_root_hook = true   # data-navbar-root on the header, live and preview
config.navbar_z_tier = true      # the live header at z-[var(--z-nav)], not z-50
```

- `navbar_brand`: every key optional. `logo:` replaces the "Navbar Logo" theme
  image, `logo_size:` adds `width` and `height`, `alt:` replaces `app_name` as
  its alt, and `words:` replaces the `app_name` split: each word its own
  truncating span with the host's class and nothing else. `navbar_wordmark`
  wins when both are set. Rules: `lib/studio/navbar_brand.rb`.
- **The word classes live in the host's initializer**
  (`config/initializers/studio.rb`), which a host's Tailwind scan may not
  read (Tailwind's automatic detection and the engine's own `@source` lines
  may both miss it). A utility
  named only there, `text-heading` say, compiles only if some view also uses
  it. Add the initializer to the scan (`@source "../../../config/initializers/studio.rb";`),
  or give the word a class the host's CSS defines (`tm-wordmark`). See
  [Tailwind](#tailwind).
- `navbar_root_hook` and `navbar_z_tier` are booleans, `false` by default.

### The account row

From 768px the user nav's right end reads theme toggle, gear, name, avatar,
one gap apart (0.75rem, measured ink to ink), with the moon at 14px and the
gear's 16px glyph in a 24px box. A nav with no second row (no level, no
wallet, no `div2_slot`; `data-nav-rows="1"`) takes a 40px avatar that shrinks
to 32px on the navbar's scroll ramp, and the name on the rule of 3 against it:
its capitals a third of the avatar's height. A two-row nav keeps the 2rem
avatar. The rules are `engine.css`, *THE ACCOUNT ROW*, layered like the
collapse band table, so an app's own `@layer utilities` can override them.

Wherever the link sidebar renders (`studio_sidebar?`, which is every signed-in
app with `/profile`), the name and avatar are one button that opens it, as the
gear does: the sidebar heads with the profile. A host can define the view
helper `studio_account_opens_sidebar?` to decide otherwise; with no sidebar
the account stays a link to the account page. Log out lives in the sidebar,
never the bar.

Since the gear and the account open the same sidebar, they read as one control:
pointing at or focusing any of the gear, the name or the avatar lights all three
(the primary colour, a turn of the gear, a primary glow on the avatar). The
same holds for a host sidebar: a host that sets both `navbar_menu_trigger` and
`navbar_account_sidebar` gets its gear and account lit as one menu. An account
link is never grouped (`engine.css`, *THE ACCOUNT GROUP*). Pointing needs a
pointer: the hover half sits inside `@media (hover: hover)`, so a tap on a touch
screen lights nothing, and a keyboard still does.

## Transactional emails

Every consuming app can render the same admin page — **`/admin/emails`** —
listing each transactional email it sends with the banner riding at the top of
that email, and whether that banner is the **inherited default** or an
**app-owned override**.

**The page is opt-in:**

```ruby
# config/initializers/studio.rb
config.draw_admin_emails_routes = true
```

Off by default because `turf-monster` already owns `/admin/emails` and both of
its helper names; drawing them there raises at route-load and kills every route
in the app. The gate covers only the page — the registry and the inherited
defaults are always on.

### The image generator link

An app can put a link to its own banner generator at the top of the page: a
short line and a button that opens the generator in a new tab. Unset (the
default), nil or blank draws nothing, and the page renders exactly as it did
before the setting existed.

```ruby
# config/initializers/studio.rb
config.email_manager_generator_url = "https://example.com/email-art"
# or worked out per request; the callable receives the request:
config.email_manager_generator_url = ->(request) { "#{request.base_url}/admin/email-art" }

config.email_manager_generator_label       = "Header generator"   # default "Email image generator"
config.email_manager_generator_description = "Open it, copy the prompt, paste it into Claude Code."
```

The default line reads "Make a new header with <app name>'s character model:
open the generator, copy the prompt, paste it into Claude Code." The URL must be
an absolute `http`/`https` URL with a host: any other String (a `javascript:`
URL, a relative path) raises `ArgumentError` at boot, and a callable that
answers one draws no link. Every value is escaped.

### The catalog

A registered email carries a key, a label, a description, what **type** it is,
how to build a **live preview** of it, and its banner image. The engine
pre-registers the two every Studio app sends, so a new app inherits both without
declaring anything:

| Key | Label |
|-----|-------|
| `magic_link` | Magic-link sign-in |
| `newsletter_subscribed` | Newsletter subscribed |

A host adds its own workflows from an initializer, mirroring
`Studio::ModelPage.register`:

```ruby
# config/initializers/studio_emails.rb
Rails.application.config.to_prepare do
  Studio::EmailCatalog.register("winnings",
    label: "Contest winnings",
    description: "Sent when a player wins a contest.",
    type: :transactional,                                  # or :marketing
    preview: -> { ContestMailer.winnings(Entry.where.not(rank: nil).first) })

  Studio::EmailCatalog.register("wallet_export", label: "Wallet export")
end
```

Every keyword is optional, and omitting one on a re-register **keeps** the
existing value — attach a preview to an inherited email, or relabel it, without
restating its artwork. An unknown `type` falls back to `:transactional` rather
than raising.

### Layered banners — a background image with live text on it

An email's banner can be a picture with the header, sub-text and logo rendered
as HTML **on top**, rather than drawn into the image:

```ruby
def magic_link(email, token)
  # The mailer supplies WHO the recipient is. What the banner SAYS about them —
  # the greeting, the sub-text, whether the name is used at all — belongs to the
  # operator, editable on /admin/emails. Pass a finished `header:` here and those
  # fields still accept edits no inbox ever sees.
  @banner = Studio::Banner.for(:magic_link, name: recipient_name(email))
  # ...
end
```

`layouts/branded_mailer` renders it. The engine's own `UserMailer#magic_link`
does exactly the above, and /admin/emails builds its preview from the same
`Studio::Banner.for` call — so preview and send cannot disagree.

A mailer that sets `@banner_url` instead still renders a plain `<img>` exactly
as before, and `Studio::Banner.for` returns `nil` when the app has registered no
layered artwork, so the flat path is what an unadopted app keeps getting —
layered is opt-in, never a migration.

Register the artwork once and every app inherits it:

```ruby
Studio::EmailCatalog.register("magic_link",
  background: "emails/magic-link-background.gif",
  logo: "emails/our-own-mark.png",   # a path THIS app ships — see below
  scrim: 0.40)
```

**A background is shareable; a logo is not.** Artwork rides the gem on purpose,
so a brand-new app sends good-looking mail on day one. A wordmark is somebody's
identity, so `logo:` must name a file **your app** ships. Two traps make getting
this wrong silent:

- **A logical path that your app does not ship resolves to the ENGINE's copy.**
  turf-monster registered `"emails/logo-horizontal.png"`, shipped no such file,
  and Sprockets served studio-engine's — its sign-in email went out carrying the
  McRITCHIE STUDIO wordmark. Nothing raised.
- **The alt text agrees with you, not with the pixels.** `Studio::Banner` sets it
  from `Studio.app_name`, so it reads as your app's name over whatever picture
  actually loaded.

`logo:` merges three ways: omitted or `nil` **inherits** whatever the entry
already had, `""` **clears** it, and a path **sets** it. So deleting a `logo: ""`
line does not remove the logo — it restores the inherited one.

**No `STANDARD` entry seeds a logo** — not `magic_link`, not
`newsletter_subscribed`, and not the next one added. A host that names no mark
sends no mark, and there is nothing to opt out of.

That is an invariant, not a coincidence: `test/lib/studio/email_catalog_test.rb`
reads `STANDARD` and fails on any entry carrying a logo, because this mechanism
was fixed three times as an instance before it was fixed as a rule. Artwork still
rides the gem, which is what gives a new app good-looking mail on day one.

**Adopting a mark** is one line, in an initializer or on `/admin/emails`:

```ruby
Studio::EmailCatalog.register("magic_link", logo: "emails/our-mark.png")
```

If you are **bumping this gem** ACROSS this change — that is, from any release
that still seeded the mark, which is **every version up to and including
0.47.0** — note what CHANGED rather than what to fear: `magic_link` used to seed
the Studio wordmark, so an app that registered no logo inherited it. If your app
WANTED that mark, it now has to name it — see the CHANGELOG entry, which lists
who that affects.

**Why layered rather than composited.** Drawing the text into the image gives
pixel-exact brand typography everywhere, but it cannot have an ANIMATED
background AND per-recipient text — composing a greeting into sixty frames means
a multi-megabyte GIF per recipient, per send. Layering separates them.

**What it costs.** Gmail and Outlook strip webfonts, so the heading falls back to
a system face rather than the brand font. In exchange the text survives blocked
images (Outlook desktop blocks by default), stays selectable, and nothing is
generated at send time.

**The scrim** is a wash between artwork and type, on by default at 0.40.
Background art is chosen to look good, not to guarantee contrast, and white text
over a pale sky cannot be read. Pass `scrim: 0` for artwork dark enough to carry
the type itself. This email scrim is its own fixed shade (`24,16,64`, inline for
mail clients); it is not the page primitive in [Tints and shades](#tints-and-shades--scrim),
which mail clients could not render.

**The markup is deliberately old-fashioned.** Outlook on Windows renders through
Word and ignores `background-image`, so the picture is carried by the `<td
background>` attribute, by CSS, and by a VML block inside an `mso` conditional.
Remove any one of the three and a client loses the banner.

### Live preview

`preview:` is any callable returning a `Mail`. It powers `/admin/emails/:key`,
which renders the real email in an iframe from `/admin/emails/:key/raw`.

Builders run **only** on that page — listing the emails never executes one — and
every call is contained. A builder that raises yields no preview, records why,
and shows the reason in the frame. One broken builder costs one preview, not the
manager. That matters because a builder runs against whatever sample data an
environment happens to hold, which is exactly the thing that rots.

Re-registering an inherited key updates it in place and keeps its position, so
relabeling `magic_link` does not reorder the page or drop its default artwork.

### Resolution — inherit, then own

```
Studio::EmailCatalog.resolved_url(:magic_link)
  1. this app's ImageCache row  (its own S3 bucket)   -> uploaded here
  2. the registered default_asset                     -> a committed file
  3. nil                                              -> sends bannerless
```

`source(key)` says WHOSE the live banner is — `:app` (uploaded here, revertible),
`:app_asset` (registered by this app, committed in its repo), `:engine_default`
(the shared artwork in the gem), or `:none`. The origin is recorded when the
email is registered, because a resolved asset path looks identical either way by
the time the page asks. Passing `default_asset:` makes that artwork the host's;
relabelling an inherited email leaves it the engine's.

Note the method: **`resolved_url` walks all three layers; `url` returns only
layer 1** (this app's own image, or nil). That split is deliberate — it keeps
every caller written before the registry behaving exactly as it did. A mailer
that already falls back on its own, `url(:magic_link) || own_banner`, must stay
on `url`; moving it to `resolved_url` makes that fallback unreachable and swaps
the app's committed artwork for the engine's default.

Defaults **ride the gem** (`app/assets/images/emails/*`), so a brand-new app with
an empty bucket sends branded email on day one and needs no cross-app S3
permission. Uploading on an app's `/admin/emails` writes to **that** app's bucket
and **that** app's `image_caches` row — which is exactly "the asset now belongs
to this app". Every app has its own bucket and table, so an override never leaks
between apps.

Three accessors, and picking the wrong one changes what real people receive:

| Call | Returns | Use for |
|---|---|---|
| `url(key)` | this app's **own** image, or `nil` | the pre-registry contract; a host doing its own `\|\| fallback` |
| `resolved_url(key)` | own → inherited default → `nil`, **absolute** | mailers |
| `preview_url(key)` | own → inherited default (root-relative) | the admin page |

`url` deliberately does **not** resolve to the default. `turf-monster`'s mailer
reads `Studio::EmailCatalog.url(:magic_link) || email_banner_url("magic-link-banner.jpg")`
— making `url` resolve would turn that `||` into dead code and swap its committed
branded banner for the engine placeholder in live email.

```ruby
class UserMailer < ApplicationMailer
  layout "branded_mailer"

  def magic_link(email, token)
    @banner_url = Studio::EmailCatalog.resolved_url(:magic_link) # nil renders bannerless
    # ...
  end
end
```

Do **not** fork `layouts/branded_mailer.html.erb` — the engine's copy is
app-name-aware through `Studio.app_name`.

### Sharing a bucket — `s3_key_prefix`

Uploads need `Studio.s3_bucket_prefix`. A satellite app that has no bucket of its
own can share an existing one under its own key namespace:

```ruby
config.s3_bucket_prefix = "mcritchie-studio"
config.s3_key_prefix    = "mcritchie-industries/"
# -> s3://mcritchie-studio-dev/mcritchie-industries/email_banners/...
```

`Studio::S3` applies the prefix to every operation, so callers keep passing
logical keys and never see it. Unset (the default) leaves keys byte-identical to
what every already-shipped app wrote.

### Managed storage — `Studio::Storage` (on by default)

Object storage is Cloudflare R2, and only R2: AWS S3 was retired on 2026-10-10.
An app that names its bucket (`config.s3_bucket_prefix`) gets all of this from
the engine, with no initializer of its own:

- **A boot check** (`studio.storage`, after the host's initializers). Both
  switches, `ACTIVE_STORAGE_BACKEND` and `STUDIO_S3_BACKEND`, may be unset or
  `r2`; a retired value (`s3`, `mirror_to_r2`, `mirror_to_s3`) or any other
  value refuses the boot in every environment. In production (QA boots
  `RAILS_ENV=production` too) a missing `R2_ENDPOINT`, `R2_ACCESS_KEY_ID` or
  `R2_SECRET_ACCESS_KEY` refuses the boot, naming every missing variable and the
  1Password item `r2.<prefix>`. Elsewhere, none set boots on a placeholder
  connection (`https://r2-not-configured.invalid`, which never resolves, and
  placeholder keys), and some set raises: half a configuration is a mistake.
- **`Studio::S3` on R2**: endpoint, region `auto`, keys and public URL, filled in
  only when the app left `s3_endpoint` unset. A public URL the app set is kept.
- **Active Storage services** `amazon` (this environment's bucket) and
  `amazon_dev` (always the dev bucket), both `service: StudioTrashS3` on R2 with
  `request_checksum_calculation` / `response_checksum_validation` set to
  `when_required`. The bucket is `<prefix>-production` on real production only;
  QA (`QA_ENV`), development, test and CI resolve `<prefix>-dev`, the same
  resolution `Studio::S3` uses. They are merged UNDER the app's own
  `config/storage.yml`: a service of the same name there wins, and an app with
  no storage file still gets both.

```ruby
# config/initializers/studio.rb: the whole adoption
config.s3_bucket_prefix = "turf-monster"
config.storage_public_url_required = true # only an app that serves public object URLs
```

`storage_public_url_required` makes `R2_PUBLIC_URL` as required as the keys
(a keyless process then gets the placeholder host as its public URL). Leave it
false for an app whose objects are private and served by signed URL.
`config.manage_storage = false` opts out entirely.

For app code: `Studio::Storage.configured?` (every required variable set, so
false on placeholders), `.remote_in_development?` (any R2 variable set),
`.credential_hint`, `.bucket` / `.dev_bucket`, and `.connection`. Every method
takes the environment hash and `strict:` as arguments, so each rule can be
tested without booting.

### S3-compatible storage (Cloudflare R2)

`Studio::S3` talks to any S3-compatible endpoint. The McRitchie fleet is moving
to R2 (one account, McRitchie Studio's); an app switches in its initializer:

```ruby
config.s3_endpoint          = ENV["R2_ENDPOINT"]   # https://<account>.r2.cloudflarestorage.com
config.s3_region            = "auto"
config.s3_access_key_id     = ENV["R2_ACCESS_KEY_ID"]
config.s3_secret_access_key = ENV["R2_SECRET_ACCESS_KEY"]
config.s3_public_url        = ENV["R2_PUBLIC_URL"] # custom domain on this env's bucket
```

All four are nil by default. For an app that names its bucket, the engine fills
them from the R2 variables at boot ([Managed storage](#managed-storage--studiostorage-on-by-default));
setting `s3_endpoint` yourself keeps the connection yours. With managed storage
off, nil is AWS exactly as before. The keys must be set as a pair. R2 serves nothing anonymously from its S3 endpoint, so with an
endpoint and no `s3_public_url`, `Studio::S3.url` raises `NotConfigured` and
`upload` writes but returns `nil`; serve private objects with `signed_url`.

`signed_url` also takes `response_content_disposition:` and
`response_content_type:`, which are signed into the URL. On S3 they override the
headers the object is served with, and Cloudflare documents the same for R2; the
engine's tests cover the signing against an R2-style endpoint, and nobody has yet
verified the served headers against a live R2 bucket. `"inline"` plus a content
type the caller chose is how the knowledge layer shows a private PDF or image in
the page (`Studio::KnowledgeDoc#signed_url(inline_as:)`).
`download(key:, max_bytes:)` reads only the head of an object; `max_bytes` must
be a positive Integer.

`Studio::S3.delete` moves the object to `trash/` for three days rather than
deleting it; see [Trash and restore](#trash-and-restore).

### Seed assets reference production

Seed assets (NFL headshots, Pokémon sprites) live in the **production** bucket.
A laptop, desk or QA app points at production's copy instead of uploading a
duplicate into the dev bucket, and uploads only what production lacks. Set
production's public host in every environment (it is not a secret):

```ruby
config.s3_production_public_url = "https://assets.turfmonster.media"
```

and have seeders call `Studio::ImageCache.reference_or_cache!` (same arguments
and answer as `cache!`). Off production it HEADs each missing variant in
`<prefix>-production` (read-only; the dev R2 token holds Item Read there).
Found: an `ImageCache` row with `stored_in = "production"`, whose `#url`
resolves on `s3_production_public_url`. Absent: an ordinary upload to the own
bucket. A HEAD failing for any reason but not-found raises. In production, or
with the setting unset, it is exactly `cache!`.

`stored_in` arrives by the engine migration `AddStoredInToImageCaches`
(nullable; nil and `"own"` mean the own bucket, so existing rows keep their
URLs). Read an object's bytes with `ImageCache#download` and remove it with
`ImageCache#delete_object!`, never `Studio::S3.download/delete(key: row.s3_key)`:
those read and delete the OWN bucket. Off production, `delete_object!` on a
production reference deletes nothing, and `Studio::S3` has no write, copy or
delete that targets the production bucket.

An app with **no** bucket configured does not error — `/admin/emails` renders
read-only, showing the inherited defaults it is genuinely sending and naming the
one setting that turns uploads on.

### Linking it

Add it to the app's admin sidebar section:

```ruby
{ label: "Emails", href: admin_emails_path, emoji: "✉️", desc: "Transactional email banners" }
```

## Trash and restore

A delete through the engine is recoverable for three days. R2 has no object
versioning, so instead of deleting, the engine **moves** the object under
`trash/` in the same bucket, and a lifecycle rule on the bucket expires
`trash/` after three days:

```text
avatars/abc.png  ->  trash/2026-10-01/1759302000123/avatars/abc.png
                     trash/<UTC date>/<epoch ms>/<original key>
```

The copy goes first and the delete second. A copy that fails raises and the
delete is never sent, so a failure leaves the original in place; the failed
copy is also recorded through the host's `ErrorLog.capture!` as a
`Studio::S3::Trash::CopyFailed` naming the bucket and key, before the original
error is re-raised. The trash copy
keeps the object's content type, cache headers and metadata, and adds
`original-key`, `deleted-at`, `deleted-env`, and what an Active Storage blob row
needs to be rebuilt (`blob-content-type`, `blob-byte-size`, `blob-checksum`
from a single-part ETag, and `blob-filename` when the upload carried a
Content-Disposition). A single CopyObject moves at most 5 GiB, so a larger
object raises `Studio::S3::Trash::TooLarge` and stays where it is.

`trash/` always sits at the bucket **root**, even for an app under a
`s3_key_prefix` in a shared bucket, so one lifecycle rule and one Cloudflare
rule cover every app in the bucket.

### What deletes, and what purges

| Call | Effect |
|------|--------|
| `Studio::S3.delete(key:)` | Moves to trash; returns the trash key (nil if nothing was there) |
| `Studio::S3.purge!(key:)` | Hard delete, gone at once |
| `Studio::S3.list` | Leaves `trash/` keys out; `include_trash: true` keeps them |
| Active Storage `service: StudioTrashS3`, `delete` | Moves the blob's object to trash (`Blob#purge`, a replaced attachment) |
| Active Storage `service: StudioTrashS3`, `delete_prefixed` | Hard delete: Active Storage calls it for `variants/<key>/`, which regenerate from the original |

**The production guard.** All four destructive paths refuse a bucket whose name
ends in `-production` when the process is not production, by `Studio::S3`'s own
resolution (`QA_ENV` first, so a QA app running Rails as production is NOT
production, then `Rails.env`). They raise
`Studio::S3::Trash::ProductionBucketRefused` before sending any request. The
guard reads the bucket NAME, so it protects only buckets that follow the
`<app>-production` convention.

### Set up the bucket (once per bucket, before an app adopts)

Without the lifecycle rule, trash never expires. In the Cloudflare dashboard:
R2 → the bucket → Settings → Object lifecycle rules → add a rule for prefix
`trash/` that deletes objects 3 days after upload. A trash copy is a new object,
so "uploaded" is the moment it was deleted. The same rule as S3 lifecycle JSON
(R2's S3 API and AWS both take it). `aws s3api
put-bucket-lifecycle-configuration` REPLACES the bucket's whole lifecycle
configuration, R2's default abort-incomplete-multipart rule included, so read
the current rules first (`get-bucket-lifecycle-configuration`) and send them
together with this one, or use the dashboard:

```json
{
  "Rules": [
    {
      "ID": "expire-trash-3d",
      "Status": "Enabled",
      "Filter": { "Prefix": "trash/" },
      "Expiration": { "Days": 3 }
    }
  ]
}
```

A public bucket also serves `trash/` from its custom domain unless it is
blocked, which would keep a "deleted" profile picture reachable by URL for three
days. Add a Cloudflare WAF custom rule on the zone, action **Block**:

```text
(http.host in {"assets.example.com"} and starts_with(http.request.uri.path, "/trash/"))
```

Name every `assets.<domain>` host the bucket answers on. If the bucket has the
`r2.dev` public URL enabled, turn it off; a WAF rule cannot cover it.

### Adopt it in an app

Active Storage: name your bucket and the engine supplies the trash services.
With `config.s3_bucket_prefix` set, `amazon` and `amazon_dev` are
`service: StudioTrashS3` on R2 with no storage.yml entry of your own
([Managed storage](#managed-storage--studiostorage-on-by-default)); select one in
`config/environments/*.rb` as usual (`config.active_storage.service = :amazon`).

A service under another name, or an app with `manage_storage = false`, names the
service itself in `config/storage.yml`:

```yaml
archive:
  service: StudioTrashS3
  bucket: my-app-archive
  endpoint: <%= ENV["R2_ENDPOINT"] %>
  region: auto
  access_key_id: <%= ENV["R2_ACCESS_KEY_ID"] %>
  secret_access_key: <%= ENV["R2_SECRET_ACCESS_KEY"] %>
  request_checksum_calculation: when_required
  response_checksum_validation: when_required
```

An app with its own S3 service subclass (turf-monster's
`ActiveStorage::Service::R2PublicService`) inherits from the trash service
instead:

```ruby
require "active_storage/service/studio_trash_s3_service"

module ActiveStorage
  class Service::R2PublicService < Service::StudioTrashS3Service
    # ...
  end
end
```

`Studio::S3` callers need no change: `delete` trashes from this release on. Call
`purge!` where an object truly has no value after deletion.

### Find and restore a deleted object

```bash
bin/rails "studio:trash:list"                      # everything in trash
bin/rails "studio:trash:list[avatars/abc.png]"     # one key's trash copies
bin/rails "studio:trash:restore[trash/2026-10-01/1759302000123/avatars/abc.png]"
```

Both read `Studio::S3`'s bucket. `SERVICE=<storage.yml service name>` reads an
Active Storage service's bucket instead, e.g. `SERVICE=r2`. A restore copies the
object back to its original key and leaves the trash copy for the lifecycle rule
to expire. It refuses to overwrite an object already at the original key unless
`FORCE=1`.

Restoring an Active Storage object restores its **bytes only**. The blob row was
destroyed before the object was trashed, so the task prints the
`ActiveStorage::Blob.create!(...)` to run, filled from the trash copy's metadata,
and the record must be re-attached by hand. `filename` is known only when the
upload carried a Content-Disposition; supply it otherwise.

## Knowledge recordings

A knowledge document (`Studio::KnowledgeDoc`) is usually a meeting's transcript.
Its recording can be stored beside it, in the same private bucket, so the audio
or video does not stay on a notetaker's servers. The document page plays it
beside the transcript: see [The document page](#the-document-page) below.

**Adopting it needs a migration.** Run `bin/rails studio_engine:install:migrations
&& bin/rails db:migrate`. It adds four nullable columns to
`studio_knowledge_docs`: `recording_key`, `recording_mime_type`,
`recording_byte_size` (bigint) and `recording_source_url`. An app that has not
run it keeps working: `recording?` is false and `recording_link` is nil, and only
the two attach methods raise (`Studio::KnowledgeDoc::Recording::MissingRecordingColumns`,
before any byte moves).

```ruby
doc.attach_recording!("/tmp/standup.mp4", source_url: "https://notes.example.com/calls/abc")
doc.attach_recording_from_url!("https://files.example.com/standup.mp4", filename: "standup.mp4")
doc.recording?        # => true
doc.recording_kind    # => :video (or :audio)
doc.recording_url     # presigned GET, six hours
doc.recording_link    # the external page, when it is an http(s) link
```

From a one-off dyno or a laptop:

```bash
bin/rails studio:knowledge:attach_recording ID=42 FILE=/tmp/standup.mp4
bin/rails studio:knowledge:attach_recording ID=42 URL=https://files.example.com/standup.mp4
echo "$DOWNLOAD_URL" | bin/rails studio:knowledge:attach_recording ID=42 URL=-
```

`NAME=<file name>` names the object (a fetched recording is otherwise
`recording.<ext>`) and `SOURCE_URL=<page>` sets the link.

**Keep a download URL off the command line.** It carries a credential, and a
command line is logged: by shell history, by `ps`, and by a platform's record of
the command it started. `URL=-` reads the URL from standard input instead.
Whether a given platform's one-off runner passes standard input through has not
been tested here; check before relying on it.

**What is printed and stored.** The task prints the document's id, the bucket,
the key, the type and the size. It does not print the title or the link (a
title is content of the layer, and the output goes to a log). The download URL
is never stored, never printed, and no part of it names the object: a failure
message names the URL's scheme and host only. `SOURCE_URL` is the one URL kept.

**What is stored.** Audio and video only: MP4, M4V, MOV, M4A, WebM, MP3, WAV and
Ogg. The file's first 16 bytes decide, and the stored content type comes from
that check (`Studio::KnowledgeRecording::TYPES`), never from a header a remote
server sent. A file name's extension picks within a container (`.m4a` is
`audio/mp4`) and must agree with the bytes; an extension off the list is
refused, and a name with no extension is judged by its bytes alone. An old
QuickTime file with no `ftyp` box is refused; re-export it as MP4.

**The object.** `knowledge/<entity>/<path>/<timestamp>-<random>-recording-<name>`,
beside the document's own object. Replacing a recording uploads the new object,
saves the row, then moves the old object to `trash/` for three days (see
[Trash and restore](#trash-and-restore)).

**The playback URL** is good for six hours (`RECORDING_URL_TTL`), not the
document link's fifteen minutes: a player makes a new request each time the
viewer seeks, and each one is checked against the URL's expiry.

### The fetch, phase by phase

`attach_recording_from_url!` is a server-side fetch of a URL the caller
supplied, run with the bucket's credentials in the process. Each hop, the first
URL and every redirect, must be https on port 443, may carry no user or
password, and goes through `Studio::ImageCache.vet_source_url!` (see
[Remote image URLs](#remote-image-urls)); the connection is then made to an
address that hop was vetted against. A host that vets to no address is refused.

The whole fetch has one deadline, `FETCH_DEADLINE` (3,600 seconds), and every
time bound below is also cut to what is left of it. It is enforced on every
read and write of the socket, by `Studio::KnowledgeRecording::Meter`, not only
as body arrives.

| Phase | Time bound | Size bound | Left if the process dies here |
|-------|------------|------------|-------------------------------|
| URL check and DNS, each hop | 6 s a lookup (`Studio::ImageCache::RESOLVE_DEADLINE`). **Not cut to the fetch's time left**: a lookup in flight can run the fetch up to 6 s over | URL 8,192 bytes (`MAX_URL_BYTES`) | an empty temporary file |
| Connect and TLS, each address | 20 s (`CONNECT_DEADLINE`); at most 4 addresses a hop (`MAX_ADDRESSES`) | the TLS library's own handshake limits | an empty temporary file |
| Sending the request | the fetch's time left | the URL | an empty temporary file |
| Status line, `1xx` responses, headers | 30 s for all of them together (`HEADER_DEADLINE`) | 64 KB for all of them together (`MAX_UNDELIVERED_BYTES`) | an empty temporary file |
| A redirect | counts as a hop: 3 followed (`MAX_REDIRECTS`), each vetted and bounded as above | Location 8,192 bytes; its body is never read | an empty temporary file |
| Chunk-size lines and trailers | the fetch's time left; 30 s for any one silent wait | 64 KB between two pieces of body | a partial temporary file |
| The body | the fetch's time left; 30 s for any one silent wait (`Studio::ImageCache::READ_TIMEOUT`) | 4 GB (`MAX_BYTES`), counted before each write; a declared `Content-Length` over it is refused before the body | a partial temporary file |

- **A complete body or nothing.** A response that declares a `Content-Length`
  and sends any other number of bytes fails (`FetchFailed`) before anything is
  uploaded, and so does a chunked body that ends before its last chunk. The
  recording already stored is untouched. **A body with no `Content-Length` and
  no chunking cannot be checked**: it ends when the server closes the
  connection, and a download cut short there looks the same as one that
  finished. Compare the printed size with the source's when a server sends such
  a response.
- **The temporary file** is in the system temporary directory, takes up to the
  recording's size (4 GB at most) and is deleted on every way out, an interrupt
  or `SIGTERM` included. After a `SIGKILL` it stays on that machine's disk; on a
  one-off dyno that disk goes with the dyno.
- A compressed body is refused, a redirect or error response's body is never
  read, a failed request is not retried, and only a failure to connect moves on
  to the host's next address.
- Any port but 443 is refused, on the first URL and on every redirect.
- The meter reads Net::HTTP's socket through two of its instance variables,
  because net-http has no hook for it. On a net-http where they are not what it
  expects, the fetch is refused instead of run unmetered. Written against
  net-http 0.9.1 and net-protocol 0.2.2.

### The upload, phase by phase

`Studio::S3::Multipart.upload_file` sends the file in 16 MB parts, one in memory
at a time (`PART_SIZE`), at most 10,000 of them (`MAX_PARTS`). The whole upload
has a deadline, `UPLOAD_DEADLINE` (7,200 seconds), read before each part. One
request to the store is bounded by the SDK client, not by that deadline: 15 s to
connect, 60 s for any one silent read, 3 retries (the SDK's defaults, pinned by
a test).

| Phase | Time bound | Size bound | Left in the bucket if it fails here | Left after a `SIGKILL` here |
|-------|------------|------------|--------------------------------------|------------------------------|
| Create the upload | one SDK request | none | nothing | an upload with no parts |
| Each part | `UPLOAD_DEADLINE` before it starts; one SDK request | 16 MB; the file's size at open; 4 GB | nothing: the upload is aborted on any error or signal | the parts sent so far |
| Complete | one SDK request | none | nothing: aborted. If the store completed and the answer was lost, a whole object no row points at | the parts, or a whole object |
| Confirm the stored size | one SDK request | none | nothing: the object is deleted on a wrong size, an error or a signal | a whole object no row points at |
| Save the row | the database's own statement timeout; the engine sets none | none | nothing: the new object is moved to `trash/` on any error or signal | a whole object no row points at |
| Trash the replaced recording | three SDK requests | 5 GiB a copy (`Studio::S3::Trash::MAX_COPY_BYTES`) | the row points at the new recording; the old object stays where it was | the same |

- **Parts left by a killed process** are not visible in a bucket listing. The
  bucket's abort-incomplete-multipart lifecycle rule removes them; R2's default
  rule does so after 7 days. No process can clean up after its own `SIGKILL`.
- **A whole object no row points at** sits under
  `knowledge/<entity>/<path>/` with `-recording-` in its name. List that prefix
  and compare against `recording_key` to find one.
- **Two attaches to one document at the same time** leave one recording and no
  orphan: the save reads the key it replaces from the database under a row
  lock, so whichever saves second trashes the first one's object.

**Checksums and R2.** `Studio::S3::Multipart` uploads through its own client,
built from `Studio::S3.client_options` with `request_checksum_calculation` and
`response_checksum_validation` at `when_required`, and sends a Content-MD5 with
each part. Newer `aws-sdk-s3` versions add a CRC32 by default, and R2 has refused
some of the combinations that produces. The request shape is tested against a
stubbed client; **a multipart upload to a live R2 bucket has not been verified.**

### Transcripts

`Studio::KnowledgeTranscript.parse(text)` (`require
"studio/knowledge_transcript"`) turns transcript text into cues of `seconds`,
`speaker` and `text`. It reads two layouts, `0:02 - Speaker` with the text
indented below and `Speaker • 0:02` with the text below, and `M:SS` or
`H:MM:SS` stamps. It reads at most 2 MB of text and 5,000 cues, keeps 8 KB of
text per cue, never raises, and answers no cues for text that is not a
transcript. `read(text)` answers the cues and whether a bound cut them short.

### The document page

`/admin/knowledge/:id` shows a meeting as its recording beside its transcript.
Everything below is in the page's preview frame (`GET /admin/knowledge/:id/preview`,
admin only, `Cache-Control: no-store`); the show page itself reads nothing from
the bucket and holds no signed URL.

- **The player.** A document with a recording (`recording?`) gets a native
  `<video controls preload="metadata">`, or `<audio controls>` when the
  recording is audio (`recording_kind`).
- **The transcript.** A text document whose first 256 KB holds at least two cue
  lines (`Studio::KnowledgePreview::TRANSCRIPT_MIN_CUES`) is shown as cues: the
  time, the speaker and what was said. The same text is kept under them, closed,
  as "Plain text", so a file read as a transcript by mistake is still readable
  and the lines above the first cue are still on the page. Any other text file
  previews exactly as before.
- **Click to play.** With a recording, a click on a cue's time or its line sets
  the player to that cue and plays. While it plays, the cue being spoken is
  marked and kept in view inside the cue list. Only the list is ever scrolled,
  never the page, and not for five seconds after the reader last scrolled the
  list. Without a recording the cues still render, with each time as plain text.
- **The external link.** A document with no stored recording whose
  `recording_link` is an http(s) link shows "Open it where it was recorded", in
  a new tab with `rel="noopener noreferrer"`. A stored recording is played, not
  linked.
- **Audio and video files.** A document whose own file is `mp4`, `m4v`, `mov`,
  `webm`, `ogv`, `mp3`, `m4a`, `wav`, `ogg`, `oga` or `weba` plays in the same
  player. It is served as the type its extension names (signed into the URL),
  never as the type that was stored.
- **Layout.** From 64rem wide the player sits beside the cues; below that it sits
  above them. The cue list scrolls inside itself in both, so the player stays in
  view while the lines scroll.

**How the player gets its source.** The preview frame writes a presigned GET
(`recording_url`, six hours) into the player's `src`. The alternative, an
admin-only endpoint that redirects each request to a fresh URL, was not taken.
It would keep the URL out of the frame's source, but not shorten its life: a
browser that sends its later ranged requests straight to the redirected URL
needs that URL to outlive the sitting all the same. And how each browser's
player behaves through a cross-origin redirect is not something this gem's
browser lane, which is Chromium only, could establish. The frame already
writes a signed URL into a `src` for a PDF and an image; this is the same
move with a longer life. The recording's bytes are reachable only through that
URL, which is written only into an admin-only, `no-store` response. A page
left open past six hours needs a reload before it will seek again.

**Stored content is text.** A cue's speaker and words are escaped. The only
attribute a cue writes is its whole number of seconds. A player's `src` is a
URL the engine signed and checked to be http(s); the external link is
`recording_link`, which answers http(s) links only.

**The script.** `studio/knowledge_transcript` (logic, with `node:test` tests) and
the `knowledge-transcript` controller, registered lazily by `studio/stimulus`
like the geo manager's: a page with no recording never fetches either. The
markup arrives inside a lazy `<turbo-frame>` and the controller connects when it
does. If the module fails to load, the player keeps its own controls, the cues
stay readable, and the page says click-to-play did not load.

**An app without the recording columns** renders the page as before: no player,
no link, nothing signed. A transcript still shows as cues there, since that
needs no column.

**The bounds.**

| What | Bound |
|------|-------|
| Bucket reads for one text preview | Two ranged GETs at most: 256 KB + 1 byte, then, only when that head was cut and already holds two cues, 2 MB + 1 byte (`Studio::KnowledgeTranscript::MAX_TEXT_BYTES`). 2,359,298 bytes in all |
| Recording bytes read by the app | None. The URL is signed locally; the browser streams by range |
| Text parsed | 2 MB a pass, two passes (the head, then the longer read) |
| Cues rendered | 5,000 (`MAX_CUES`), all of them; past it, or past 2 MB, a notice says the transcript is longer than shown and links the download |
| One cue | 8 KB of text, a 120-character speaker |
| Plain text under the cues | The first 256 KB, as a text preview shows |
| Page size | Six times the text kept (HTML escaping at its worst) plus about 250 bytes of markup a cue. 3.6 MB for 4,951 cues of ordinary speech at the 2 MB cap; 14.7 MB for 5,000 cues of nothing but quote characters, under a 16.2 MB ceiling the suite pins |
| Script, on connect | One pass over the cues and one sort |
| Script, per `timeupdate` | One binary search: 13 comparisons at 5,000 cues. The page is written only when the current cue changes (two class changes and one scroll of the list) |

Measured in headless Chromium on a development Mac, at 4,951 cues and 2 MB of
text: 19,891 elements, the page loaded in 0.76 s and click-to-play was ready at
0.90 s; a `timeupdate` inside one cue took 4 microseconds, and one that changed
the cue 0.23 ms. Not measured: Safari, Firefox, or a phone.

**Not verified against a live bucket:** that R2 answers the player's ranged
requests on a six-hour presigned URL, and that it serves a document's own audio
or video file with the overridden content type.

## Remote image URLs

`Studio::ImageCache.validate_source_url!(url)` is the check to run before the
server fetches a URL someone else supplied. It returns the parsed URI or raises
`Studio::ImageCache::InvalidSourceURL`.

It refuses anything but `http`/`https`, and any host that is not public:

- **An address, however it is written.** Loopback, private (`10/8`,
  `172.16/12`, `192.168/16`), link-local (`169.254/16`, `fe80::/10`),
  unique-local (`fc00::/7`), carrier-grade NAT (`100.64/10`), unspecified,
  multicast and reserved ranges. IPv4 inside IPv6 (`[::ffff:127.0.0.1]`) is
  unwrapped. Numeric IPv4 is decoded as `inet_aton` decodes it (`127.1`,
  `2130706433`, `0x7f.1`, `017700000001`), and a numeric host that is not a
  plain dotted quad is refused whatever it decodes to.
- **An internal name.** `localhost`, `*.localhost`, `*.local`, `*.internal`,
  `*.lan`, with or without a trailing dot, in any case.
- **A name that resolves to a non-public address.** The hosts file is read,
  then every A and AAAA record; one non-public address refuses the URL. A name
  that cannot be resolved raises `UnresolvedSourceHost` (a subclass).

### The check and the fetch are two moments

A name can resolve differently a moment after it was checked. What that means
depends on who fetches:

| Who fetches | What to call | The gap |
|-------------|--------------|---------|
| The engine | `Studio::ImageCache.cache!`, `fetch_remote` or `fetch_response` | None. Each hop, redirects included, is vetted and the connection goes to the vetted address |
| Your own HTTP client | `vet_source_url!`, then `pinned_http` | None, when you connect through `pinned_http` and vet each redirect yourself |
| Your own client, by name | `validate_source_url!`, then a fetch of the URL | Open. The socket resolves the name again |
| A third party you hand the URL to | `validate_source_url!` | Open, and theirs to close. The check says where the name pointed for us |

```ruby
vetted = Studio::ImageCache.vet_source_url!(url)        # raises InvalidSourceURL
http   = Studio::ImageCache.pinned_http(vetted.uri, vetted.addresses.first)
http.start { |h| h.request(Net::HTTP::Get.new(vetted.uri.request_uri)) { |response| … } }
```

`pinned_http` keeps the name for the `Host` header and the TLS certificate, sets
the timeouts, and uses no proxy. It does not follow redirects: vet the
`Location` the same way before you request it.

### Tests, and choosing the resolver

Under `Rails.env.test?` the default is **no resolution**: names are judged on
their text, so a suite that passes `https://cdn.example.com/a.png` through the
guard needs no network and gets a stable answer. Addresses and internal names
are judged the same in every environment. To test what a name resolves to,
pass a resolver, a callable from a host to its addresses:

```ruby
Studio::ImageCache.validate_source_url!(url, resolver: ->(host) { ["10.0.0.5"] })   # raises
Studio::ImageCache.resolver = ->(host) { my_lookup(host) }                           # app-wide
```

`resolver: nil` on a call checks the text only.

## Overriding Views

This is a non-isolated engine -- app views at the same path automatically override engine views. For example, placing `app/views/sessions/new.html.erb` in the consuming app replaces the engine's login page.

## Releasing

Engine releases use semantic versions and are published to RubyGems. The full
checklist — split by whether you are building or conducting the release — lives
in [`docs/RELEASE.md`](./docs/RELEASE.md).

**Building an engine change?** Do **not** edit `lib/studio/version.rb`. The
release owns the version, and McRitchie Studio's `bin/dor-check` refuses any PR
that touches that file. Do not edit [`CHANGELOG.md`](./CHANGELOG.md): add a
fragment, `changelog.d/<slug>.<kind>.md` (format in
[`changelog.d/README.md`](./changelog.d/README.md)). Engine CI runs
`bin/changelog-check`, which fails a PR that changes what the gem ships and adds no
fragment, or that adds lines under `## Unreleased`. Run `bin/release-check --build`
and open your PR into `accepted`. That is the whole of your part.

**Conducting the release?** Run `bin/release prepare` from mcritchie-studio and
let it allocate the version — it derives the bump, commits `lib/studio/version.rb`
with its `Gemfile.lock` onto **`origin/release`**, then publishes, tags, and bumps
each consumer's lock. **Do not set the version by hand.** A hand-set number makes
the allocation read the current version as already past the last tag and skip, so
the hand number silently wins over the derived one, and the skip rolls no
changelog. **When it allocates, the release compiles the fragments
(`bin/changelog-compile`) and `prepare` rolls [`CHANGELOG.md`](./CHANGELOG.md)** in
the same commit: everything under
`## Unreleased` moves beneath the new version's heading, written even when the
bucket is empty, and `## Unreleased` stays first and empty. It refuses the sweep,
with nothing published, when the roll would lie or it cannot read the file.
[`docs/RELEASE.md`](./docs/RELEASE.md), *Rolling `Unreleased` into a version*,
says exactly when it rolls, refuses or skips, and what to do by hand.

**Semver guide** — the release *derives* the bump from its members (a `breaking`
risk tag → major, a `feature` → minor, otherwise patch), so this is what those
levels mean, not a menu to pick from:
- **PATCH**: bug fix; no API change. Consumers can update the gem with zero diff elsewhere.
- **MINOR**: backward-compatible feature add. Consumers may opt in to new APIs.
- **MAJOR**: breaking change. Consumers will need code changes alongside the tag bump.

## Local development (against an unreleased engine)

When iterating on engine code from a consumer app, point bundler at the local path so you don't need to push + tag for every edit:

```bash
# in the consumer app
bundle config set --local local.studio /Users/alex/projects/studio-engine
bundle install
# ... iterate in both repos ...
bundle config unset --local local.studio  # restore RubyGems resolution
```

For short local experiments, temporarily point a consumer Gemfile at `path: "../studio-engine"` and restore the RubyGems dependency before merging.

## Development Notes

Use the docs in [`docs/`](./docs) for engine setup, release, email transport,
and host-app contracts. Current cross-repo setup, ports, credentials, and
workflow guidance live in McRitchie Studio's
[`docs/agents/`](https://github.com/McRitchie-Studio/mcritchie-studio/tree/main/docs/agents).
