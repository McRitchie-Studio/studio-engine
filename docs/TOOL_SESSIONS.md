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

### One line for a whole door: `tool_session_door`

```ruby
class ProspectIntakeController < ApplicationController
  include Studio::RequiresToolSession
  tool_session_door scope: "cw:prospect_intake", only: [:create]
end
```

`tool_session_door` takes the same arguments as `requires_tool_session`. For
exactly the actions it names (all of them with no `only:`), it does four things:

1. It skips the host's sign-in guard (`require_authentication`).
2. It skips the host's forgery check.
3. It runs the guard above.
4. For a call that gets in, it sets `Cache-Control: no-store` and writes one log
   line: `[tool-session] soul="hank" tool="email-to-prospect" caller="..."
   session="<slug>" scope=cw:prospect_intake endpoint=POST /_studio/prospects`.

An action the macro does not name keeps both host guards. The token is the
credential; a session cookie plays no part. In an `ActionController::API`
controller there is nothing to skip, and the line is still valid there.

The action can call `tool_session_stamp` for a note on the record it writes:
`"hank · email-to-prospect · alex at the desk (session s-1)"`.

Call the macro after any `before_action :require_authentication` the class
declares itself. A guard the class inherits is already there to skip.

### In a full-stack controller, by hand

A controller that inherits the host's `ApplicationController` runs the host's
own guards first, so the caller gets a login redirect or a CSRF refusal in place
of the answer below. `tool_session_door` skips both. With
`requires_tool_session` alone, skip both yourself for the guarded actions:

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

A bearer that is longer than 512 bytes, or that is not printable ASCII with no
space, is `unknown` (401). The hub mints neither, so the hub is not asked.

### The headers

The headers follow RFC 6750, section 3.1. The JSON body is the same for every
status: `{error, code, fix}`.

| Status | Header |
|--------|--------|
| 401 | `WWW-Authenticate: Bearer error="invalid_token", error_description="<code>"` |
| 403 | `WWW-Authenticate: Bearer error="insufficient_scope", error_description="<code>", scope="<scope>"` |
| 503 | `Retry-After: <seconds>`, and no `WWW-Authenticate`: the token may be good |

Every refusal also carries `Cache-Control: no-store`. `Retry-After` is the
breaker's open period (10 by default).

## How it verifies

`Studio::ToolSession.verify(token, scope:, endpoint:)` sends
`POST <hub>/api/v1/tool_sessions/verify` with the JSON body
`{token, scope, app, endpoint}` and no other authentication. The hub answers
HTTP 200:

```json
{"active": true, "session": "<slug>", "soul": "hank", "tool": "email-to-prospect",
 "scope": "cw:prospect_intake", "app": "commercial-welding", "caller": "...",
 "expires_at": "<ISO 8601>",
 "label": "hank · email-to-prospect · cw:prospect_intake · 1h"}
```

```json
{"active": false, "code": "expired", "message": "<one sentence>"}
```

- **It fails closed.** A hub that cannot be reached, a timeout, any status but
  200, a body that is not JSON, and any answer the contract does not name are
  all inactive with `hub_unreachable`. `verify` never raises.
- **An active answer is checked.** It must name the scope asked for, this app's
  slug as `app`, and an `expires_at` that is still ahead. An answer past its
  `expires_at` is `expired`. An answer with no readable `expires_at`, or with
  another `app` or none, is `hub_unreachable`.
- **It is bounded.** The whole call has one deadline, two seconds by default,
  and no retry. See *Failing fast* below.
- **It remembers nothing by default.** Every call asks the hub. So the hub logs
  every call, and a revoked session is refused on the very next call.
- **The token is never logged.** The log line names the session and the code:
  `[studio-tool-session] session=<slug> code=active`.

### Failing fast: the deadline and the breaker

A guarded request waits on the hub, on one of the app's few web threads. A slow
hub must not hold those threads, so the verifier has two limits.

**One total deadline.** The whole call (connect, TLS, write and every read)
ends at `config.tool_session_verify_deadline_seconds`, two seconds by default.
The deadline is on the call, not on each read. A hub that sends one byte at a
time cannot extend it. At the deadline the answer is `hub_unreachable` (503).

**A circuit breaker, per process.** The breaker counts hub calls that end in
`hub_unreachable`: no connection, a reset, the deadline, any status but 200, a
body that is not JSON, an answer the contract does not name.

1. **Closed.** Every call asks the hub. After
   `config.tool_session_breaker_failures` failed calls in a row (3), all inside
   `config.tool_session_breaker_window_seconds` (30), the breaker opens.
2. **Open.** For `config.tool_session_breaker_open_seconds` (10) the hub is not
   called. Every verify answers `hub_unreachable` at once.
3. **Half open.** After that period one call goes through as a probe. Every
   other call is still refused at once. A contract answer from the hub closes
   the breaker. A failed probe opens it for another period.

Any contract answer is a success, a refusal included. A bad or expired token
never opens the breaker. A bearer the engine refuses without asking the hub
does not count.

The breaker writes one log line when it opens and one when it closes. `refused`
is the number of calls answered without the hub:

```text
[studio-tool-session] breaker=open reason=3 failed calls in a row open_for=10s
[studio-tool-session] breaker=open reason=the probe failed open_for=10s
[studio-tool-session] breaker=closed reason=the hub answered refused=41
```

The state lives in the process's memory, behind a `Mutex`. There is no Redis.
Each Puma worker and each dyno has its own breaker, so each one pays its own
three failed calls before it opens. `config.tool_session_breaker_failures = 0`
turns the breaker off. `Studio::ToolSession.breaker_open?` reads the state, and
`Studio::ToolSession.reset!` closes it.

What this costs when the hub is down, with the defaults: three callers wait up
to two seconds each, and then one caller waits up to two seconds in every ten.
Every other caller gets its 503 at once.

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
| `config.tool_session_verify_deadline_seconds` | `2` | Seconds the whole verify call may take. A value that is not a positive number is `2`. |
| `config.tool_session_breaker_failures` | `3` | Failed hub calls in a row that open the breaker. `0` turns the breaker off. |
| `config.tool_session_breaker_window_seconds` | `30` | The failed calls must all fall inside this many seconds. |
| `config.tool_session_breaker_open_seconds` | `10` | Seconds the breaker stays open before one probe goes through. Also the `Retry-After` of a 503. |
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
`Studio::ToolSession.reset!` forgets every remembered answer and closes the
breaker. A test that points the verifier at a stub hub on this machine and makes
it fail three times opens the breaker for the tests after it: call `reset!` in
the test's setup.

A stub hub's active answer must carry `app` (the app's slug) and an `expires_at`
that is ahead, as the real hub's does.
