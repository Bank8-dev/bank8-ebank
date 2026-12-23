# Bank8:eBank - Detailed Design Document

Overview-level material lives in `README.md`; the business view lives in
`BUSINESS.md`. This document carries the wire-level app contract (bootstrap,
proxy surface, page routing, scope manifest) and the internal invariants.

## 1. Scope & Context

**What eBank owns:** the customer browser/mobile presentation layer; the
client-side state composition (`EBankContext`); customer journey pages
(dashboard, accounts, products, transfers, payments history, statements,
messages, FDX consents); the staff admin surface (instance overview, ledger
product activation, FDX provider administration); the app's listing manifest
(`app8-listing.json`, mirrored in `app.json`) and BFF scope whitelist
(`bff8/scope_whitelist.rs`).

**What eBank does NOT own (delegates):** identity and consent issuance
(Sentin8:Auth); financial truth (Bank8:Ledger); payment orchestration
(Bank8:Payments); the FDX provider gateway and consent enforcement
(OpenFin8 - the open-banking vertical); persistence (Sentin8:DB, via BFF); object storage (storage,
via BFF); notifications (post, via BFF); session/token custody (Sentin8:BFF);
policy decisions (Shield within each backend service).

```mermaid
graph TD
    B[Customer browser / mobile] --> EB[Bank8:eBank Flutter app]
    ST[Staff browser] --> EB
    EB -->|session cookie + CSRF| BFF[Sentin8:BFF bff domain]
    BFF --> AUTH1[Sentin8:Auth]
    BFF --> LED[Bank8:Ledger]
    BFF --> PAY[Bank8:Payments]
    BFF --> FDX["OpenFin8<br/>(open banking)"]
    BFF --> DB[db]
    BFF --> STG[storage]
    BFF --> POST[post]
    REC[External FDX recipients] --> FDX
```

## 2. Runtime Architecture

```mermaid
graph TD
    subgraph SGectf6y["eBank process (Flutter web)"]
        MAIN[main.dart - bootstrap + theme] --> CTX[EBankContext inherited provider]
        CTX --> SVC[EBankServices six BffApiClients]
        CTX --> AUTH[AuthProvider - BFF session]
        CTX --> PROV[ensureLedgerCustomer provisioning]
        SHELL[ebank_shell - hash router + sidebar] --> PAGES[pages/*]
        SHELL --> BRAND[SidebarBrand - tenant logo + app name, collapse toggle]
        SHELL --> SSE[NotificationSseClient /subscribe]
        PAGES --> HOOKS[hooks.dart + fdx_hooks.dart DataState adapters]
        HOOKS --> SVC
        PAGES --> ADMIN[pages/admin - instance / products / fdx]
        ADMIN --> SVC
    end
```

Request lifecycle (customer reads account balances):

```mermaid
sequenceDiagram
    participant P as eBank page
    participant H as AccountsHook / BalancesHook
    participant B as BffApiClient
    participant F as Sentin8:BFF
    participant L as Bank8:Ledger
    P->>H: widget build (dashboard / detail)
    H->>B: GET proxy/bank8-ledger/v1/accounts
    B->>F: HTTPS GET /proxy/bank8-ledger/v1/accounts (Cookie + X-BFF-CSRF + x-sentin8-correlation-id)
    F->>F: session lookup, CSRF check, scope gate, token attach
    F->>L: GET /v1/accounts (Bearer customer token)
    L-->>F: balances + accounts (RLS-scoped)
    F-->>B: 200 JSON
    B-->>H: decoded DTOs
    H-->>P: DataState.data
    note over F,L: 401/403 on expired session or scope gap - hook surfaces error frame
```

Request lifecycle (internal transfer):

```mermaid
sequenceDiagram
    participant P as TransferPage
    participant S as EBankServices (ledger)
    participant F as Sentin8:BFF
    participant L as Bank8:Ledger
    P->>S: postTransfer(debit, credit, amount)
    S->>F: POST /proxy/bank8-ledger/v1/postings (batch_id, idempotency_key, instructions[transfer])
    F->>L: POST /v1/postings (Bearer customer token)
    L->>L: policy (Shield), RLS context, posting, outbox event
    L-->>F: 201 posting batch
    F-->>S: 201
    S-->>P: receipt state
    note over P,L: retry with same idempotency_key is safe (201/200 replay) - 4xx surfaces inline
```

### The Android application (APP-1)

One application source serves the browser and Android. There is no separate
mobile repository and no per-tenant build flavour: the identity an install
carries is **brand data**, and the tenant origin is discovered at first run
(runtime enrollment), so one artifact serves every customer.

**The brand document is the identity.** `brand/ebank.json` names the
application identifier, the display name, the colours, the splash colour and
the icon raster. `tool/brand_identity.py` (`make brand-android`) renders that
one document into every place the identity is carried, and the generated files
are committed so a plain build never depends on the script:

| Place | What it carries |
|---|---|
| `android/brand.properties` | the application id and name, read by `android/app/build.gradle.kts` |
| `lib/brand_identity.g.dart` | the same values for Dart: the app name, and the deep-link scheme (which IS the application id) |
| `res/values/brand.xml`, `res/values-night/brand.xml` | `@string/app_name` and the brand colours |
| `res/mipmap-*` + `res/mipmap-anydpi-v26` | the launcher icon (legacy raster and adaptive icon) |
| `res/drawable*/launch_background.xml`, `res/drawable-nodpi/ic_splash_mark.png`, `res/values-v31/styles.xml` | the splash: the brand colour with the centred mark, on the API 26-30 window path and the Android 12+ SplashScreen API |
| `pubspec.yaml` (Patrol block) | the package the harness installs and drives |

`make brand-check` fails when the committed files have drifted from the
document, and `test/brand_identity_test.dart` asserts the same agreement from
the app's own suite.

**The manifest takes the name and the scheme from the brand**, never a literal:
`android:label="@string/app_name"` and the handoff intent filter's scheme is
`${applicationId}`. A brand change therefore moves the label, the launcher
icon, the splash, the Gradle application id, the Kotlin package (unchanged -
`namespace`), the Dart handoff scheme and the listing's `native_app_scheme`
together, or the drift check fails. The listing's scheme is copied to each
installed instance (`sys.app_instances.native_app_scheme`), and the BFF
redirects that instance's handoff to `{scheme}:/oauth2redirect`; the app
accepts exactly the scheme it was installed under.

**Two build types, one identity, signing from the environment.** `debug` and
`release` share the application id on purpose: the handoff scheme IS the id,
so a debug suffix would leave a debug build unable to complete sign-in against
the instance the release build uses. `release` is signed from
`ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and
`ANDROID_KEY_PASSWORD`; with no keystore configured the signing config is left
absent, so `flutter build appbundle --release` fails at the signing step rather
than shipping a debug-signed artifact under a bank's application id. No
keystore, password or store listing is ever committed (`android/app/release.jks`
and `android/key.properties` are git-ignored; `make sign-prep` decodes a
base64 keystore into the git-ignored path for a local build).

**No tenant data is compiled in.** Runtime enrollment means the artifact is
tenant-agnostic: no hostname, no OAuth client id, no org name appears in the
manifest, the resources or the brand document. The app boots to the enrollment
screen when it holds no origin (fail closed) and reads its brand from the
runtime context once enrolled - the launcher icon and splash are the only brand
surface a build fixes, and they come from the brand document rather than from
any tenant row.

| Target | What it does |
|---|---|
| `make brand-android` | re-render the Android identity from `brand/ebank.json` |
| `make brand-check` | fail when the committed identity has drifted from the document |
| `make build-apk` | Android debug APK (same application id as release) |
| `make build-aab` | Android release App Bundle; refuses without a release keystore |
| `make sign-prep` | decode `ANDROID_KEYSTORE_BASE64` into the git-ignored `android/app/release.jks` |
| `make install-android` | install the debug APK on the attached device |
| `make test-android` | the device harness: Patrol (`E2E_ANDROID_DRIVER=integration` for the legacy widget-tree leg) against `E2E_APP_ORIGIN` |

**The device harness** is the app's own leg of the shared Android harness
(`@sentin8/e2e-engine/android`, which supplies device discovery and boot proof,
device-side reachability, the loopback port forward, runner resolution and the
always-on screenshot + logcat artefacts). A consuming suite drives it
through its own `scripts/android-e2e.mjs`; `make test-android` runs the same
targets directly and requires `E2E_APP_ORIGIN` because the
instance origin is deployment data, never hardcoded. Patrol is the default
runner because it reaches native surfaces the widget tree cannot see (the
system back gesture, the notification shade, permission dialogs, the launcher);
the instrumentation entry point is `patrol_test/e2e_android_test.dart`, built
on `MainActivityTest` in the app's namespace.

## 3. Data Model

eBank persists **no tables of its own**. It is a presentation layer over
service-owned data; the only durable state eBank participates in is
service-owned and referenced by id:

| Domain object | Owned by | eBank access |
|---|---|---|
| Customer record | Bank8:Ledger `ledger.customers` | created idempotently via `ensureLedgerCustomer` (`POST /v1/customers`, `409` tolerated) |
| Credit line, certificate, draws, sweep settings | the credit-decisioning service (the generic credit-line contract in the SDK) | read via proxy when the instance enables the credit feature; the certificate's plain-language rows render as-is (no policy, pricing or LTV arithmetic client-side) |
| Customer record | Bank8:Ledger `ledger.customers` | created idempotently via `ensureLedgerCustomer` (`POST /v1/customers`, `409` tolerated) |
| Accounts, balances, postings, statements | Bank8:Ledger | read via proxy; account opening via `POST /v1/accounts` |
| Products (open product factory: ready-made blueprints - current, savings, US checking/savings, Shariah savings, time deposit, loan, credit card, mortgage, LOC, wallet, BNPL, home-loan redraw - plus any bank-created type; the catalog is data, not an enum) | Bank8:Ledger | read via `GET /v1/products`; admin activation/override via `POST /v1/products/{id}/versions` |
| Payments, account links (payees) | Bank8:Payments | read via `GET /v1/payments`, `GET /v1/account-links` |
| Provider profile, recipients, open-banking consents | OpenFin8 | read/revoke via `/fdx/v6/*` + `/v1/admin/recipients` |
| Statement objects | storage | signed-read URLs only (`POST /v1/storage/sign-read`) |
| Notifications | post | inbox read + mark-read (`/v1/messages*`) |

The client keeps only ephemeral UI state (form drafts, page navigation,
current route). There is no local persistence beyond the browser session.

### Statements and external links on mobile (APP-6)

**A statement download saves to the device.** The storage service issues a
short-lived signed URL for the statement object, and the app fetches the bytes
from it and hands them to the platform seam
(`platform.fetchSignedUrl`, `platform.saveStatementFile`): the phone writes the
file under the app's external files directory (`Download/`, no runtime storage
permission on any supported Android version), the browser triggers a download.
The signed URL is never shown to the customer as the result of a download -
that is a link they would have to copy somewhere else, not a saved statement.
The pure half (`statement_download.dart`) owns the decision of WHAT is saved:
the filename (period and date, sanitised against path separators, control
characters and trailing dots, extension from the content type), the 32 MB size
guard (a statement is a PDF, not a stream), the content sniff (a JSON envelope
is never saved as a statement), and the URL check (only http/https with a host
is fetched). A failed read is reported in the customer's words, never saved.

**A message link opens safely.** Message bodies are untrusted text, so a URL in
one never goes straight to the OS browser. `classifyExternalLink`
(`external_links.dart`) permits only an absolute `https` URL with a host and no
embedded credentials: `http`, `javascript:`, `data:`, `intent:`, `file:`,
`mailto:` and `tel:` links are refused with a plain reason. A permitted link
passes through an interstitial that names the full destination (host, path and
query) and asks the customer to confirm before the OS browser opens it - the
destination is the one piece of evidence a customer can check. The CIBA
approval flow opens its verification URI directly (the URL is not message
content: it came from the platform's own request), so approval is not slowed by
an interstitial.

## 4. API Surface

All backend calls are BFF-proxied (`https://{bff}/proxy/{service}/path`); the
app itself has no listening port.

| Consumer | Method + path (via BFF) | Gate | Notes |
|---|---|---|---|
| Dashboard | `GET /proxy/bank8-ledger/v1/accounts` | customer session | overview + balances |
| Account list/detail | `GET /v1/accounts`, `GET /v1/accounts/{id}`, `GET /v1/accounts/{id}/balances` | customer session | detail + balances |
| Transactions | `GET /v1/accounts/{id}/transactions?pageKey=…` | customer session | paged cursor |
| Products | `GET /v1/products` | customer session | catalog (data-driven, no fixed list) |
| Account opening | `POST /v1/accounts` (+ idempotent `POST /v1/customers` first) | customer session; `ledger:accounts:write` | product enrollment |
| Transfer | `POST /v1/postings` (`batch_id`, `idempotency_key`, `instructions[{instruction_type: transfer, …}]`) | customer session; `ledger:postings:write` | money movement (Ledger) |
| Payments history | `GET /proxy/bank8-payments/v1/payments`, `GET /v1/account-links` | customer session | payee + payment view |
| Statements | `GET /v1/accounts/{id}/statements`, `GET /v1/accounts/statements`; `POST /proxy/storage/v1/storage/sign-read` | customer session; `storage:env:read` | signed download URLs |
| Messages | `GET /proxy/post/v1/messages?mine&unread&limit`, `GET /v1/messages/{id}`, `POST /v1/messages/{id}/read` | customer session; `post:read/write` | inbox + unread badge |
| Open-banking consents (customer side) | `GET /proxy/openfin8-ca/fdx/v6/consents`, `PUT /fdx/v6/consents/{id}/revocation` | customer session; open-banking provider scopes | review + revoke sharing |
| FDX capability | `GET /v1/fdx/v6/capability` | customer session | provider meta |
| Open-banking recipients (admin) | `GET /v1/admin/recipients` | staff; `openfin8:ca:admin` | registration monitoring |
| Admin products | `GET /v1/products`, `POST /v1/products/{id}/versions` | staff; `bank8:ledger:products:write` (+`accounts:write:any` onboarding assist) | activate / parameter override |
| Admin dashboard | runtime context only | staff | no backend calls |

Event flow eBank participates in (consumer side only):

```mermaid
flowchart LR
    P8[Bank8:Payments / Ledger domain change] --> PO[post notification]
    PO -->|XADD bus stream| BUS[Sentin8:Bus]
    BUS -->|SSE /subscribe session cookie| SSE[NotificationSseClient in eBank]
    SSE -->|unread refresh| BADGE[eBank unread badge]
```

## 5. Cross-Cutting Concerns

- **Authentication / token custody.** The app holds a BFF session cookie only.
  OAuth tokens are attached by the BFF server-side; no client code path ever
  serializes or logs a token. Sign-in/sign-up redirect through the BFF to the
  Sentin8:Auth hosted UI.
- **Tenant resolution.** Bootstrap reads the runtime context from the app's
  own origin (the TLS proxy injects instance identity); unknown host or
  context failure is fatal (`BootstrapErrorPage`) - never defaulted.
- **Authorization.** Pages render by role: `/admin` is staff-only (staff group
  membership + admin scopes as resolved by the BFF); customers never see
  internal accounts (holder-scoped RLS upstream makes them nonexistent).
- **Idempotency.** All mutating calls (`POST /v1/postings`, `POST /v1/accounts`,
  `POST /v1/customers`) carry idempotency keys or tolerate replay (409).
- **Correlation.** `x-sentin8-correlation-id` is generated per session and
  attached to every proxy call; the shared `AppLogger` records entries under
  the same correlation id (no metrics sink in-app).
- **Realtime posture.** Notifications are SSE (`/subscribe?types=…`),
  one-way, with exponential reconnect (cap 30s); WebSocket is not used in
  this app.
- **TLS.** All calls are `https://` to the `{auth}` / `{bff}` domains; no
  HTTP fallback exists in the client.

## 6. Failure Modes & Recovery

- **Bootstrap failure** → `BootstrapErrorPage` (fail closed; no degraded
  mode). Recovery: redeploy/fix instance DNS, reload the app.
- **Session expiry mid-journey** → BFF `401`; hooks surface the error frame;
  user re-authenticates via BFF sign-in (tokens refresh server-side without
  user-visible intervention whenever a refresh token is valid).
- **SSE disconnect** → exponential reconnect (1,2,4,… cap 30s); the unread
  badge falls back to the periodic unread poll until the stream returns.
- **Posting failure** → the transfer page keeps state inline; a retry
  re-submits the same idempotency key (safe replay), never a fresh key.
- **`ensureLedgerCustomer` race** → two concurrent first-session calls
  resolve to one customer record (`409 Conflict` tolerated by design).
- **Statement download failure** → error frame in the statement list; no
  partial file is ever cached client-side.

## 7. Concurrency & Performance Model

- Single Flutter web isolate; all I/O is async via `BffApiClient` (one
  `http`-based client per service, cookie jar shared per app session).
- Hooks cache their last `DataState` per page mount; refetch loops are
  page-enter driven, not polling (except the unread-badge poll until SSE is
  live).
- Transaction lists are cursor-paginated and request only the visible window
  (`pageKey`); no unbounded list fetch exists in the app.
- The SSE client is a dedicated connection; it never rides the same fetches
  as data calls.

## 8. Invariants, Insecure-Defaults Rejected, Unsafe Rationale

- No OAuth token (access or refresh) is ever present in the client.
- No direct HTTP calls to backend services (only the BFF proxy); no config
  import; no hardcoded JWT/secret anywhere in `lib/` (CI guards enforce).
- Unknown hostname / failed runtime context = fatal, never defaulted.
- Internal ledger accounts never appear in customer-visible lists.
- Consent revocation (`PUT /fdx/v6/consents/{id}/revocation`) is always
customer-visible; a customer can always see and revoke who shares their data.
- No `unsafe` code exists in this app (pure Dart, no FFI).

## 9. Testing Strategy

| Layer | Ownership | Tooling |
|---|---|---|
| Widget tests | page rendering, theme injection, branding fallbacks | `flutter_test` (`test/widget_test.dart`) |
| Contract tests | BFF proxy path composition + scope whitelist shape | `test/contract_test.dart`, `bff8/scope_whitelist.rs` |
| Integration tests | hook → service flows (accounts → balances → transactions; consent list/revoke) | `test/integration_test.dart` |
| Security tests | no-token-on-client, no direct-service call, fail-closed bootstrap | `test/security_test.dart` + `scripts/ci-guards.sh` |
| E2E (UI only, browser) | customer journeys through the real BFF (sign-up → account opening → transfer → statements → consent grant/revoke) | Playwright + Flutter semantics bridge (`e2e-ts/tests/ui/`) |

Not tested here (platform scope): token issuance, consent enforcement
internals, ledger posting math, RLS isolation - covered by the owning
services' test suites.

```mermaid
graph TD
    E2E[Playwright E2E over real BFF] --> INT[Integration: hook→service flows]
    INT --> CT[Contract: proxy paths + scope manifest]
    INT --> WT[Widget: pages, branding, fallbacks]
    WT --> SEC[Security guards: ci-guards.sh]
```

## 10. Open Questions

- External payment initiation UI (the write counterpart of payment history)
  is not yet part of the page surface; when added it must route through
  Bank8:Payments instructions with server-side policy validation.
- Cross-device session continuity (resume on second device) is a platform
  BFF concern, not yet designed for apps.

---

**Architecture & Design:** bank8:ebank and its underlying concepts were designed by [Hamid Jahanzad](https://www.linkedin.com/in/hamidjahanzad/).
