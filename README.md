# Bank8:eBank - Customer Banking App (FDX Data Provider Side)

> Third-party Sentin8:App application. It is NOT part of the Sentin8 platform
> source tree; it uses the Sentin8 Flutter SDK (`sdk/flutter/sentin8`) as a
> published package. For wire-level detail read `DESIGN.md`; for the business
> view read `BUSINESS.md`.

[![License: Apache 2.0](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](../../LICENSE)
[![Built with Flutter](https://img.shields.io/badge/Built%20with-Flutter-blue.svg)](https://flutter.dev/)
[![Docs](https://img.shields.io/badge/docs/read-3aa757.svg)](https://bank8.dev/docs/services/ebank)
[![Website](https://img.shields.io/badge/website-bank8.dev-1a73e8.svg)](https://bank8.dev)

## 1. Summary

eBank is the retail customer Flutter app of the Bank8 vertical: account
opening, balance and transaction viewing, internal transfers, external
payment history, statements, notifications, and the customer side of FDX data
sharing (consent review and revocation). It also carries a small staff admin
surface (instance overview, ledger product activation, FDX provider
administration). All backend access rides the Sentin8:BFF proxy - tokens
never reach the client.

## 2. Motivation

A digital bank needs a customer-facing channel that is *thin by design*: the
app can never be trusted to hold credentials or OAuth tokens, can never touch
databases or object storage, and must derive its entire runtime wiring from
the Sentin8:App instance it was installed for. eBank demonstrates the full
"customer + provider" side of open banking: the customer both banks and
grants/revokes consent for external FDX data recipients, while the financial
source of truth remains Bank8:Ledger/Bank8:Payments; open
banking rides OpenFin8.

## 3. Architecture & High-Level Design

```mermaid
graph TD
    B[Browser / Mobile] --> M[main.dart bootstrap]
    M --> RC[fetchRuntimeContext - own origin, fail-closed]
    M --> C[EBankContext - inherited app state]
    C --> S[EBankServices - six BFF ApiClients]

    subgraph SGcvnbup["Via Sentin8:BFF - session cookie, tokens server-side"]
        S --> L[bank8-ledger]
        S --> P[bank8-payments]
        S --> F["OpenFin8<br/>(open banking)"]
        S --> D[db]
        S --> ST[storage]
        S --> PO[post]
        S --> SSE[/subscribe - notification SSE/]
    end
```

Components:

- **Bootstrap** - `fetchRuntimeContext()` (SDK) resolves the
  `AppRuntimeContext` from the app's own origin; unknown host or missing
  context fails closed to `BootstrapErrorPage`.
- **`EBankContext`** (`app_context.dart`) - the app's single `ChangeNotifier`
  state holder (`AppRuntimeContext` + `AuthProvider` + `EBankServices`) and
  customer provisioning (`ensureLedgerCustomer` - idempotent, 409-tolerant).
- **`EBankServices`** (`services.dart`) - typed BFF proxy clients:
  `ledger`, `payments`, `fdx`, `db`, `storage`, `post`; every call carries the
  BFF session cookie + `X-BFF-CSRF` + `x-sentin8-correlation-id`.
- **Hooks** (`hooks.dart`, `fdx_hooks.dart`) - `DataState<T>` adapters over
  the proxy clients (`AccountsHook`, `BalancesHook`, `TransactionsHook`,
  `PaymentsHook`, `PayeesHook`; FDX consents/providers/recipients).
- **Shell + routing** (`ebank_shell.dart`) - hash routing, sidebar, and the
  `NotificationSseClient` wiring (`/subscribe`, exponential reconnect). The
  sidebar carries the shared brand header (tenant logo + the app's own name)
  and collapses to a 72px icon rail (preference persisted via the platform
  seam); the signed-in user menu with sign-out stays pinned to the bottom.
- **Admin surface** (`pages/admin/`) - instance dashboard, ledger product
  activation/override, FDX provider administration.

## 4. Key Traits and Data Structures

- **`EBankServices`**: the six-client registry that names every backend the
  app may reach; there is deliberately no direct-service client.
- **`DataState<T>` hooks**: unified `loading / data / error` boundary for all
  pages; every backend read is expressed as a hook, not a `Future` in a widget.
- **`ensureLedgerCustomer`**: the post-sign-in provisioning step that links
  the authenticated subject to a Bank8:Ledger customer record (idempotent -
  replays are tolerated as `409`).
- **Transfer command shape**: a single `POST /v1/postings` call with
  `batch_id`, `idempotency_key`, and one `transfer` instruction - retries are
  safe by construction.
- **Branding via `AppRuntimeContext`**: display-name fallback chain
  (instance → org → slug), primary/accent colors, logo URLs, theme mode -
  applied through `sentin8ThemeForContext`. The sidebar brand header shows
  the tenant logo (`brandLogoUrl`) beside the app's own name (`appName`),
  never the tenant's display name.
- **Brand identity document** (`brand/ebank.json`): the application
  identifier, name, colours, splash and icon raster. `tool/brand_identity.py`
  (`make brand-android`) renders that one document into the Gradle
  `applicationId`, the Android resource tree, the generated Dart identity
  (`lib/brand_identity.g.dart`) and the Patrol block; `make brand-check`
  fails when they drift. The manifest takes its label from `@string/app_name`
  and its handoff scheme from `${applicationId}`, so a brand change moves the
  OS install identity, the splash and the sign-in redirect together.

## 5. Rationale, Trade-offs, and Alternatives

- **Custom context provider instead of generic auth provider at the root.**
  The app composes runtime context + auth + services + provisioning in one
  place so pages never reach for globals. Rejected: scattering provider
  lookups across pages (hard to test, easy to race at sign-in).
- **Hooks over Futures.** Every page renders from a `DataState`, so loading
  and error frames are uniform and testable. Rejected: ad-hoc `setState` +
  raw HTTP calls in widgets (inconsistent UX, untestable error paths).
- **Internal transfer through Ledger postings, external payments listed via
  Payments.** The transfer form posts a Ledger instruction directly (BFF
  proxy); the payments page lists payment/payee history. Keeping the two
  surfaces distinct mirrors the service split and avoids double entry.
- **Statements via signed URLs.** The app never buffers statement bytes
  itself; it requests a signed read URL from `storage` and hands it to the
  viewer. Rejected: proxying file bytes through the app (higher memory, no
  benefit).
- **SSE for notifications, not WebSocket.** Notifications are one-way;
  SSE with exponential reconnect is simpler and stateless.
- **Fail-closed bootstrap.** An app that cannot prove its instance identity
  is not allowed into any page. Rejected: degraded mode with defaults
  (would cross-tenant on a mis-hosted instance).
- **One artifact for browser and Android, identity from brand data.** The
  browser bundle and the Android application are one source; the tenant origin
  is discovered at first run (runtime enrollment), so no hostname, OAuth client
  id or org name is compiled in and one build serves every customer. The
  install identity (identifier, name, icon, splash) is a brand document, not a
  per-tenant build flavour. Rejected: per-org flavours (a release matrix per
  customer, plus the user must be told which artifact to install).
- **Release signing from the environment, never from the repository.** A
  release build without a configured keystore fails at the signing step rather
  than shipping a debug-signed artifact under the bank's application id.

## 5.1 Android application

One application source serves the browser and Android. The install identity is
brand data (`brand/ebank.json`); the app builds and installs with
`make build-apk`, the release bundle with `make build-aab` (needs the release
keystore environment), and the device harness runs with `make test-android`.
The generated identity is committed: a build never depends on the generator
having run, and `make brand-check` plus `test/brand_identity_test.dart` fail
when it drifts. Full design in `DESIGN.md` ("The Android application").

## 5.2 Statements and external links

A statement download fetches the signed URL's bytes and saves them to the
device (`fetchSignedUrl` / `saveStatementFile` per platform); the signed URL is
never shown as the result. A message link is classified first - only https with
a host and no credentials may open - and passes through an interstitial naming
the destination. The pure rules live in `statement_download.dart` and
`external_links.dart` with unit tests.

## 6. Internal Implementation & Invariants (Private Design)

- **Routing is hash-based inside the shell**; `url_router.dart` only
  re-exports SDK navigation helpers. Adding a page = shell route case +
  sidebar entry.
- **`ensureLedgerCustomer` runs once per session** and tolerates `409`
  (customer already exists) - it never blocks sign-in itself.
- **Transactions pagination** uses the ledger's `pageKey` cursor; `loadMore`
  appends. Balances and account detail share one refresh cycle on page enter.
- **The unread badge** is derived from `GET /proxy/post/v1/messages?unread`,
  then kept live by the SSE stream (`sentin8:notification.received` /
  `.read`).
- **Invariants:**
  - No page builds a service URL itself; all URLs come from the runtime
    context + `BffApiClient` path composition.
  - No OAuth token is ever stored, logged, or serialized in the client.
  - Customer tokens are env-locked; internal ledger accounts never appear in
    any customer-visible list (holder-scoped RLS upstream).
  - Every mutating call carries an idempotency key.
  - The FDX provider admin surface is staff-only; customers only ever view
    and revoke consents.

## 7. Unresolved Questions / Future Designs

- Push notifications are SSE-only; mobile push channels are a platform
  concern not yet exposed to apps.
- Statement download currently opens signed URLs in a new view; native
  PDF/preview embedding is UI polish not yet designed.
- External payment initiation (the counterpart to the existing payment
  history view) is intentionally absent from the page surface today.

---

**Architecture & Design:** bank8:ebank and its underlying concepts were designed by [Hamid Jahanzad](https://www.linkedin.com/in/hamidjahanzad/).
