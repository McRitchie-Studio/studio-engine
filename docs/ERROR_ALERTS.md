# Error Alerts

Every `ErrorLog` row an app writes becomes one signed alert to the McRitchie
Studio hub. The hub posts it to Discord with a plain-English headline, a count,
and a link to a hub page that explains the error in words. A **front-door**
alert (the way in is broken) pings the owner; every other alert posts without a
ping. Code: `Studio::ErrorAlerts` (`lib/studio/error_alerts.rb`).

## Turn it on

An app wired for the [daily health report](HEALTH_REPORT.md#the-hub-endpoint)
is already wired for alerts. The alert is signed with the same
`STUDIO_HEALTH_TOKEN`, and the hub verifies it with its `HEALTH_TOKEN_<SLUG>`
twin. There is no new secret.

It sends only when **all** of these hold:

1. `Rails.env.production?`, and the app is not a QA copy (`QA_ENV`).
2. A token is set (`STUDIO_HEALTH_TOKEN` or `config.health_report_token`).
3. `STUDIO_ERROR_ALERTS` is not `off`.

`config.error_alerts_enabled = true / false` forces it either way.

The hub reads the app by its registry slug (`config/apps.yml` in the hub). The
engine sends `config.error_alerts_app_slug`, else `STUDIO_APP_SLUG`, else
`Studio.app_name` parameterized ("Commercial Welding" becomes
`commercial-welding`). Set the slug only when the name does not give it.

## What counts as the front door

| Category | When | Kind |
|---|---|---|
| `magic_link_delivery` | A mail job (`Studio::EmailDeliveryJob`, `ActionMailer::MailDeliveryJob`) fails on a transport error (SMTP, a refused socket, Resend), or any failure while sending a sign-in mail | `front_door` |
| `sign_in` | A failure in a sign-in controller (`SessionsController`, `MagicLinksController`, `OmniauthCallbacksController`, …), on a sign-in path (`/login`, `/magic_link`, `/auth/…`, `/sso_…`), an auth error class (`InvalidAuthenticityToken`, `OmniAuth::…`), or in the engine's sign-in code | `front_door` |
| `mail_transport_missing` | A production boot whose mail goes nowhere real: no Resend, and ActionMailer still on the Rails default SMTP at localhost | `front_door` |
| `login_page_down` | Raised by the hub's hourly probe, not the app | `front_door` |
| `error` | Everything else | `error` |

`Studio::EmailDeliveryJob` now writes an `ErrorLog` row before it re-raises. An
app with no worker runs it on the `:async` adapter, which only logs the raise,
so a dead transport used to leave no trace.

## The contract

`POST <Studio.error_alerts_hub_url>/api/v1/error_alerts` (default
`https://mcritchie.studio`), JSON, with three headers:

| Header | Value |
|---|---|
| `X-Studio-App` | the app slug |
| `X-Studio-Timestamp` | Unix seconds |
| `X-Studio-Signature` | `v1=` + hex HMAC-SHA256 of `"<timestamp>.<body>"`, keyed by the token |

The hub refuses a timestamp more than 300 seconds off (`Studio::ErrorAlerts.verify`).
The token itself never travels.

The body (`SCHEMA` 1):

```json
{
  "schema": 1, "app": "commercial-welding", "app_name": "Commercial Welding",
  "engine_version": "0.145.0", "environment": "production",
  "kind": "front_door", "category": "magic_link_delivery",
  "alert_fingerprint": "3f…", "count": 1, "occurred_at": "2026-11-28T18:00:00Z",
  "error_class": "Errno::ECONNREFUSED", "message": "Connection refused - connect(2) for \"localhost\" port 25",
  "backtrace": ["…"], "context": { "job": "Studio::EmailDeliveryJob", "mailer_action": "UserMailer#magic_link" },
  "error_log_slug": "error-log-812",
  "mail_transport": { "configured": false, "transport": "default", "delivery_method": "smtp" }
}
```

`context` comes from Rails' `ActiveSupport::ExecutionContext`: for a request, the
path (never the query string), method, controller, action and request id; for a
job, its class, id, and an email job's `mailer#action`. Addresses and long
opaque tokens are scrubbed from the message, the backtrace and the context.

## Never in the way

- The POST runs on its own thread with 3s/5s timeouts. A failure is a log line
  (`[studio-error-alerts]`), never an `ErrorLog` row, which would alert again.
- `ErrorLog.capture!` writes no extra row and never raises because of an alert.
- Each process sends a fingerprint at most once an hour. The next send carries
  the count it held back. The hub dedupes across processes the same way.
- The fingerprint is the app, category, class and message with numbers, ids,
  addresses and tokens blanked, so "user 12" and "user 99" are one alert.

## The health endpoint's front door

`GET /_studio/health_report` now carries an additive `front_door` key, which the
hub's hourly probe reads:

```json
"front_door": { "mail_transport": { "configured": true, "transport": "resend", "delivery_method": "resend" },
                "login_path": "/login" }
```

`Studio::MailTransport.status` answers it. `configure!` now records its result
in `Studio::MailTransport.last_result`.

## The hub itself

The hub runs the engine too. It sets `config.error_alerts_sink` to a callable
that records the alert in-process, so it never POSTs to itself.

## Tests

`STUDIO_ERROR_ALERTS_NO_LIVE_CALLS=1` (armed by `test/test_helper.rb`, and always
under `RAILS_ENV=test`) makes `deliver` raise `LiveCallAttempted` for any host but
this machine. A test that wants the payload sets `Studio.error_alerts_sink`.
