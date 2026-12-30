# Environment Variables Setup

`studio-engine` is a shared Rails engine. It does not own a global `.env` file
and should not document live secret values. Each consuming app owns its local
`.env` and production config vars. McRitchie Studio owns the cross-repo
credential inventory and 1Password item naming.

Start with:

- McRitchie Studio: `docs/agents/modules/credentials.md`
- McRitchie Studio: `docs/agents/modules/credential-inventory.md`
- McRitchie Studio: `docs/agents/system/house-burn-down.md`

## Local File Locations

Use per-app env files:

```text
/Users/alex/projects/mcritchie-studio/.env
/Users/alex/projects/turf-monster/.env
```

A parent `/Users/alex/projects/.env` may exist as legacy/bootstrap context, but
new docs and scripts should prefer app-local files unless a value is truly
cross-app and intentionally shared.

## Engine-Level Variables

The engine reads these values only through consumer apps.

| Variable | Used by | Notes |
| --- | --- | --- |
| `SECRET_KEY_BASE` or `RAILS_MASTER_KEY` | Rails session/cookie encryption | Apps that participate in shared SSO need compatible session secrets. Turf Monster intentionally isolates its money-app cookie. |
| `GOOGLE_CLIENT_ID` | Google OAuth consumers | Register each app callback URL in Google Cloud Console. |
| `GOOGLE_CLIENT_SECRET` | Google OAuth consumers | Keep per environment; never commit. |
| `MAIL_TRANSPORT` | Apps that send mail | Optional; unset or `resend`. `ses` is no longer supported (SES retired 2026-10-10) and only logs a warning. |
| `RESEND_API_KEY` | Apps that send mail | Selects the Resend transport. |
| `RESEND_MAILER_FROM` | Apps that send mail | Transactional sender on a Resend-verified domain. Unset, the engine sends as `<app_name> <team@mcritchie.studio>`; set it only for a client domain (a paid tier upgrade). |
| `RESEND_MARKETING_FROM` | Apps with newsletters/broadcasts | Optional marketing sender; falls back to `RESEND_MAILER_FROM`. |
| `STUDIO_HEALTH_REPORT_TO` | `Studio::HealthReportJob` | Optional; who gets the daily health report (comma-separated). Unset means no report. `config.health_report_to` wins over it. See [`HEALTH_REPORT.md`](HEALTH_REPORT.md). |
| `STUDIO_HEALTH_TOKEN` | `GET /_studio/health_report` | Optional; the bearer token the McRitchie Studio hub presents to pull the daily health report as JSON. Unset means the endpoint answers 404. `config.health_report_token` wins over it. See [`HEALTH_REPORT.md`](HEALTH_REPORT.md#the-hub-endpoint). |
| `STUDIO_ERROR_ALERTS` | `Studio::ErrorAlerts` | Optional; `off` stops the app's error alerts to the hub. They are on in production when `STUDIO_HEALTH_TOKEN` is set, which also signs them. See [`ERROR_ALERTS.md`](ERROR_ALERTS.md). |
| `STUDIO_APP_SLUG` | `Studio::ErrorAlerts` | Optional; the app's hub registry slug when `Studio.app_name` parameterized does not give it. `config.error_alerts_app_slug` wins over it. |
| `STUDIO_ERROR_ALERTS_NO_LIVE_CALLS` | Error alerts, tests | `1` makes the alert POST raise `LiveCallAttempted` for any host but this machine; armed by the unit suite, and always on under `RAILS_ENV=test`. |
| `STUDIO_TOOL_SESSION_NO_LIVE_CALLS` | Tool sessions, tests | `1` makes `Studio::ToolSession.verify` answer `hub_unreachable` for any hub but this machine, without opening a socket; always on under `RAILS_ENV=test`. The verifier needs no secret: the caller's session token is the credential. It reads `STUDIO_APP_SLUG` above for the `app` it sends (`config.tool_session_app_slug` wins), and the hub is `config.tool_session_hub_url` (default `https://mcritchie.studio`). See [`TOOL_SESSIONS.md`](TOOL_SESSIONS.md). |
| `AGENT_CHAT_TOKEN` | The shared agent chat (`Studio::AgentChat`) | Optional; the app's own bearer credential for the hub's agent chat API (1Password `agent-chat.<slug>.applications`). Unset means the chat answers "can't reach" and the proxy logs why. `Studio.agent_chat_token` wins over it; the hub is `Studio.agent_chat_hub_url` (default `https://mcritchie.studio`). See [`AGENT_CHAT.md`](AGENT_CHAT.md). |
| `STUDIO_VOICE_OPENAI_API_KEY` | Voice transcription (`POST /voice/takes`) | Optional; voice's OWN OpenAI key for speech-to-text, on its own budget, never copied from another app. The app's shared `OPENAI_API_KEY` is never read for voice. Unset means a take answers 503 "Voice isn't set up on this app yet" and an `ErrorLog` row says why (`STUDIO_VOICE_OPENAI_API_KEY is not set`). `Studio.voice_openai_api_key` wins over it. See [`VOICE_TRANSCRIPTION.md`](VOICE_TRANSCRIPTION.md). |
| `STUDIO_VOICE_TRANSCRIBER` | Voice transcription | Optional; `openai` or `mock`. Unset means `openai` in production and `mock` elsewhere. `Studio.voice_transcriber` wins over it. |
| `VOICE_NO_LIVE_CALLS` | Voice transcription, tests | `1` makes the real transcriber raise `LiveCallAttempted` before opening a socket; it is armed by default in every Rails test environment, and `0` disarms it. |

App-specific variables such as `SOLANA_ADMIN_KEY`, RPC URLs, AWS bucket names,
or product API keys belong in the owning app's docs and McRitchie Studio's
credential inventory. Do not copy wallet addresses or private key material into
engine docs.

## Example Consumer App `.env`

```env
RAILS_MASTER_KEY=...
GOOGLE_CLIENT_ID=...
GOOGLE_CLIENT_SECRET=...

RESEND_API_KEY=...
RESEND_MAILER_FROM="McRitchie Studio <team@mcritchie.studio>"
```

Turf Monster also needs Solana and wallet-encryption variables. Use its
`README.md`, `docs/LOCAL_STACK.md`, and McRitchie Studio credential inventory
for the current item names.

## Production

Set config vars per deployed app. Do not assume all apps share every credential.

```bash
heroku config:set GOOGLE_CLIENT_ID=... GOOGLE_CLIENT_SECRET=... --app mcritchie-studio
heroku config:set GOOGLE_CLIENT_ID=... GOOGLE_CLIENT_SECRET=... --app turf-monster-mainnet
```

Use McRitchie Studio's recovery scripts to hydrate local env files from Heroku
and 1Password during a fresh-machine rebuild.

## Email Transport

Consumer apps should call:

```ruby
# config/initializers/studio_mail_transport.rb
Studio::MailTransport.configure!
```

See [`EMAIL_TRANSPORT.md`](EMAIL_TRANSPORT.md) for the transport selection rules.

## Security Notes

- `.env` files are gitignored and must never be committed.
- Use 1Password item names in docs and handoffs, not secret values.
- Keep app-specific secrets app-local unless a shared value is intentional.
- Rotating Rails session secrets logs users out; coordinate across apps that
  still rely on shared SSO behavior.
