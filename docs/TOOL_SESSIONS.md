# Tool Sessions

No app holds a static tool secret. A soul holds one root key that can only mint
sessions. The McRitchie Studio hub mints a short-lived, scoped session token
(`<soul> · <tool> · <scope> · <ttl>`, one hour). An app that receives a token
asks the hub, at that moment, whether it is good. The hub logs every session and
every call.

Code: `Studio::ToolSession` (`lib/studio/tool_session.rb`) and
`Studio::RequiresToolSession`
(`app/controllers/concerns/studio/requires_tool_session.rb`).

## Guard an endpoint

```ruby
class Studio::ProspectsController < ActionController::API
  include Studio::RequiresToolSession
  requires_tool_session scope: "cw:prospect_intake", only: [:create]

  def create
    current_tool_session.soul    # => "hank"
    current_tool_session.label   # => "hank · email-to-prospect · cw:prospect_intake · 1h"
  end
end
```

The caller sends `Authorization: Bearer <token>`. The options after `scope:` are
`before_action`'s (`only:`, `except:`, `if:`, `unless:`). The app needs no new
secret and no migration.

`current_tool_session` answers a `Studio::ToolSession::Result`: `active?`,
`session` (the hub's slug for it), `soul`, `tool`, `scope`, `caller`,
`expires_at` (a `Time`) and `label`. It never holds the token.

### In a full-stack controller

Prefer `ActionController::API`. A controller that inherits the host's
`ApplicationController` runs the host's own guards first, so the caller gets a
login redirect or a CSRF refusal in place of the answer below. Skip both for the
guarded actions. The token is the credential; a session cookie plays no part.

```ruby
class ProspectIntakeController < ApplicationController
  include Studio::RequiresToolSession

  skip_before_action :require_authentication, only: [:create]
  skip_forgery_protection only: [:create]
  requires_tool_session scope: "cw:prospect_intake", only: [:create]
end
```

## What a refused caller gets

A refusal never reaches the action. It is an answer the caller can act on at
once, with no bookkeeping of its own:

```http
HTTP/1.1 401 Unauthorized
WWW-Authenticate: Bearer error="invalid_token", error_description="expired"

{"error": "The tool session has expired.", "code": "expired", "fix": "mint a new session and retry once"}
```

| Code | Status | `fix` |
|------|--------|-------|
| `missing` | 401 | mint a new session and retry once |
| `expired` | 401 | mint a new session and retry once |
| `revoked` | 401 | mint a new session and retry once |
| `unknown` | 401 | mint a new session and retry once |
| `wrong_scope` | 403 | this tool is not registered for `<scope>`; do not retry |
| `wrong_app` | 403 | this tool is not registered for `<scope>`; do not retry |
| `hub_unreachable` | 503 | retry later; the hub did not answer |

`missing` means the request carried no bearer token; the hub is not asked. A
token in the query string or the body is not read. `unknown` means the hub did
not mint that token. `hub_unreachable` is the engine's own code: a caller must
not mint a new session on it, because the token may be good.

## How it verifies

`Studio::ToolSession.verify(token, scope:, endpoint:)` sends
`POST <hub>/api/v1/tool_sessions/verify` with the JSON body
`{token, scope, app, endpoint}` and no other authentication. The hub answers
HTTP 200:

```json
{"active": true, "session": "<slug>", "soul": "hank", "tool": "email-to-prospect",
 "scope": "cw:prospect_intake", "caller": "...", "expires_at": "<ISO 8601>",
 "label": "hank · email-to-prospect · cw:prospect_intake · 1h"}
```

```json
{"active": false, "code": "expired", "message": "<one sentence>"}
```

- **It fails closed.** A hub that cannot be reached, a timeout, any status but
  200, a body that is not JSON, and any answer the contract does not name are
  all inactive with `hub_unreachable`. `verify` never raises.
- **It is bounded.** Two seconds to connect, three to read, no retry.
- **It remembers nothing by default.** Every call asks the hub. So the hub logs
  every call, and a revoked session is refused on the very next call.
- **The token is never logged.** The log line names the session and the code:
  `[studio-tool-session] session=<slug> code=active`.

### Opting in to a memory

An app with a hot endpoint may set `config.tool_session_memory_seconds` to a
positive number. A positive answer then stays in that process's memory for that
many seconds, never past the session's `expires_at`, keyed by a digest of the
token and the scope. A negative answer is never remembered, so a freshly minted
token still works at once.

An app that opts in gives up two things:

- **Calls are not logged one by one.** The hub's log counts one use per token
  and scope per process for each remembered window, not one per request.
- **A revoke lags.** A revoked session can keep working in a process for up to
  that many seconds.

Leave it at 0 unless the hub round trip is a measured problem.

## Settings

All are optional.

| Setting | Default | What it is |
|---------|---------|------------|
| `config.tool_session_hub_url` | `https://mcritchie.studio` | The hub that minted the session. It must be `https`; plain `http` is accepted only for a hub on this machine. |
| `config.tool_session_memory_seconds` | `0` | Seconds a positive answer is remembered in process. `0` asks the hub on every call. See *Opting in to a memory*. |
| `config.tool_session_app_slug` | `STUDIO_APP_SLUG`, else `Studio.app_name` parameterized | The app's registry slug at the hub, sent as `app`. Set it only when the name does not give it. |

## In an app's tests

Under `RAILS_ENV=test` the verifier never calls a hub that is not on this
machine: it answers `hub_unreachable`. Stub the one method, with the app's own
stubbing library, to test a guarded endpoint:

```ruby
session = Studio::ToolSession::Result.new(active: true, session: "s-1", soul: "hank", scope: "cw:prospect_intake")
Studio::ToolSession.stub(:verify, session) { post prospects_path, headers: { "Authorization" => "Bearer t" } }
```

`Studio::ToolSession.refusal("expired")` builds the refusal for a code, and
`Studio::ToolSession.reset!` forgets every remembered answer.
