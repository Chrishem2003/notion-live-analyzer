# Bio-Research Analysis Run Write-back

## Purpose

The Research Run write-back path links the Streamlit Research Analyzer to the private Bio-Research Enterprise workspace. It records a reproducibility entry in the private Analysis Runs register, with verified relations to project, protocol, samples, experimental-data records and source literature, plus the input dataset version.

This feature is synthetic/staging only until a live acceptance test passes. It does not approve research or validate scientific correctness.

## Components

- modules/research_run_adapter.py: Notion API data-source adapter, schema payload builder, relation-parent validation, read-back and ambiguous-write recovery.
- modules/research_run_idempotency.py: SQLite ledger with stable run IDs and payload fingerprints.
- api_server.py: authenticated POST /api/v1/research-runs.
- modules/research_run_client.py: Streamlit-facing API client with no automatic POST retry.
- pages/09_Integrations_Hub.py: Bio-Research Runs tab.

## Required server-side environment

Set these values in the API deployment's secret/environment configuration. Never commit actual credentials.

- PLATFORM_API_KEY: high-entropy service-to-service secret.
- NOTION_TOKEN: Notion integration token with access only to the required private research sources.
- NOTION_ANALYSIS_RUNS_DATA_SOURCE_ID: private Analysis Runs data source.
- NOTION_PROJECTS_DATA_SOURCE_ID: private Project Master data source.
- NOTION_PROTOCOLS_DATA_SOURCE_ID: private Protocol Register data source.
- NOTION_SAMPLES_DATA_SOURCE_ID: private Sample Collection data source.
- NOTION_EXPERIMENTAL_DATA_DATA_SOURCE_ID: private Experimental Data Engine data source.
- NOTION_LITERATURE_DATA_SOURCE_ID: private Literature data source used to validate source-evidence page IDs.
- RESEARCH_RUN_IDEMPOTENCY_DB: absolute path to a persistent SQLite file. All API workers must share the same file on storage that supports SQLite locking.

For the **full relation-graph preflight**, also configure these private source IDs in the API environment:
- NOTION_GENOMIC_SEQUENCE_DATA_SOURCE_ID: private Genomic Sequence Log source.
- NOTION_TASKS_DATA_SOURCE_ID: private Daily Task source.
- NOTION_BRAIN_NOTES_DATA_SOURCE_ID: private Brain Notes source.

The API endpoint writes only to Analysis Runs, validates the parent data source for project/protocol/sample/data/evidence pages, and stores linked Source Evidence plus Input Dataset Version. The extra three IDs let the preflight check the rest of the connected private graph, including project-task and genomic-sequence links.

Use the exact private source IDs shown by the Notion data-source schema. Configure each value using the data-source schema in the **private Bio-Research Enterprise** workspace. Do not copy IDs from the published template, and do not commit private workspace IDs or credentials into this repository.

| Environment variable | Required source |
|---|---|
| `NOTION_ANALYSIS_RUNS_DATA_SOURCE_ID` | Private Analysis Runs — Reproducibility Register |
| `NOTION_PROJECTS_DATA_SOURCE_ID` | Private Project Master |
| `NOTION_PROTOCOLS_DATA_SOURCE_ID` | Private Protocol Register |
| `NOTION_SAMPLES_DATA_SOURCE_ID` | Private Sample Collection |
| `NOTION_EXPERIMENTAL_DATA_DATA_SOURCE_ID` | Private Experimental Data Engine |
| `NOTION_LITERATURE_DATA_SOURCE_ID` | Private Literature |
| `NOTION_GENOMIC_SEQUENCE_DATA_SOURCE_ID` | Private Genomic Sequence Log |
| `NOTION_TASKS_DATA_SOURCE_ID` | Private Daily Task |
| `NOTION_BRAIN_NOTES_DATA_SOURCE_ID` | Private Brain Notes |

The preflight fails closed if these IDs point to the wrong relation graph. Re-fetch the data-source schema and verify the ancestor path before changing the environment values.

Start the API in a trusted deployment only after environment variables and the read-only preflight are ready:

    sh scripts/start_research_run_api.sh

Put the API behind HTTPS and network controls before exposing it outside a trusted environment. For real research, do not use a per-container ephemeral SQLite path or multiple replicas with separate ledgers.

## Input integrity gates

Before the endpoint writes a run, it validates not only each page's parent data source but also the relationships between the selected records:
- The selected Project must be classified `Demo` or `Synthetic/Test`.
- The selected Protocol must already relate to the chosen Project; a protocol linked to another project or with a missing Project relation is rejected.
- Each selected Sample must already relate to the chosen Project and Protocol and be classified `Demo` or `Synthetic/Test`.
- Each selected Experimental Data record must already relate to the same Project and Protocol, link to at least one Sample selected for the run, and be classified `Demo` or `Synthetic/Test`. Data records cannot be submitted without at least one selected Sample.
- Each supplied Source Evidence page must belong to the private Literature source and be classified `Demo` or `Synthetic/Test`.
- The selected dataset version and source-evidence page IDs are stored on the run and included in its deterministic manifest fingerprint. The API recomputes the SHA-256 manifest from submitted inputs and rejects a client-supplied mismatch; the UI does not accept a manually entered hash.

Invalid or incomplete relationships return HTTP 422 before the Analysis Runs record is created. This is intentional: the current three Demo samples have missing Project and Protocol links, so they must be mapped by a human before they can be used as run inputs. Do not bypass the gate or infer the intended mapping from names.

## Deployment inventory and separate API service

The Render blueprint now declares a separate `notion-live-analyzer-api` service, health-checks it at `/api/v1/health`, and starts it through `scripts/start_research_run_api.sh`. That startup script runs the read-only schema/relation preflight before starting Uvicorn; a mismatch or missing source ID stops the API from starting. The Streamlit service points to `https://notion-live-analyzer-api.onrender.com` by default. Confirm the actual Render service hostname after Blueprint sync.

**The free-tier blueprint is synthetic staging only.** It opts into an ephemeral SQLite ledger under `/tmp` because free service disks are not persistent. Never use this deployment for real research, regulated data, or production-grade idempotency. Before any real-research workflow, use an appropriate plan with persistent storage mounted at `/var/data`, set `RESEARCH_RUN_IDEMPOTENCY_DB=/var/data/research_run_idempotency.sqlite3`, and set `RESEARCH_RUN_ALLOW_EPHEMERAL_LEDGER=false`. Do not create paid resources without reviewing their cost.

Set `PLATFORM_API_KEY` to the same high-entropy value on both the Streamlit and API services. Set `NOTION_TOKEN` and all nine private data-source IDs only in the API service's Render dashboard. These values are marked `sync: false` in the Blueprint and are intentionally absent from Git. The API integration token should have access only to the required private sources.

The API endpoint is protected by `X-API-Key`; keep the key server-side. Authentication rejects missing, mismatched, whitespace-only, or duplicate `X-API-Key` headers; a blank/whitespace-only server key fails closed. Nonblank keys are compared exactly without trimming. Do not expose the key in browser code or paste it into Streamlit inputs.

## Required Streamlit environment

- RESEARCH_RUN_API_URL: base URL of the private API service, e.g. https://api.example.org.
- PLATFORM_API_KEY: same service secret configured on the API host.

Keep these in deployment secrets, not in the Streamlit page or source code. The new UI is intentionally disabled when either is absent.

## Preflight before starting the API

Run this from the repository root after setting the API service environment variables and mounting the persistent disk:

    python scripts/research_run_preflight.py

The command performs read-only GET requests against nine configured private Notion data sources. It checks required properties and validates 23 relation edges across Analysis Runs, Project Master, Protocols, Samples, Experimental Data, Literature, Genomic Sequence Log, Daily Tasks and Brain Notes. It also initializes the SQLite idempotency ledger at the configured absolute path to verify that the mounted directory is writable. It does not create or modify any research records.

A successful result means the configured schema graph and local ledger path are ready for a synthetic staging test; it does **not** prove the API is reachable from Streamlit, that all workers share the same disk, or that a live research run can be persisted. Keep the service on HOLD until the staging checklist below passes.

## Staging acceptance checklist

1. Confirm Notion integration access to all nine private data sources.
2. Confirm the source IDs above point to private workspace data sources, not template sources.
3. Run the read-only startup preflight. The free Render blueprint is for synthetic staging only and explicitly uses an ephemeral ledger; use persistent shared storage before any real-research workflow.
4. Open Integrations Hub → Bio-Research Runs in Streamlit.
5. Submit a synthetic test with private Project and Protocol page IDs and optional private Sample/Data page IDs.
6. Confirm the returned Notion URL opens the new Analysis Run and the linked relations point to the intended private records.
7. Submit again with the exact same run ID and payload. It must return the existing page rather than create a duplicate.
8. Change the payload while keeping the same run ID. The API must return a conflict.
9. Simulate an ambiguous write/timeout. A retry must use the same run ID and reconcile read-only; it must not create a second page if no match is visible.
10. Verify run state remains Draft / Intake / Pending QC / Not Checked / Synthetic/Test until a human reviewer completes the workflow.

## Repeatable synthetic acceptance runner

Use `scripts/research_run_staging_smoke.py` after the API is deployed and the read-only preflight passes. The default command is a dry run and sends no requests. The execution mode performs three authenticated calls: initial synthetic run, exact same-ID/same-payload retry (must reuse the page), and changed-payload/same-ID retry (must return HTTP 409). The synthetic Analysis Run is retained as acceptance evidence and is not automatically deleted.

Configure these values in your local shell or trusted runner, never in Git or ChatGPT messages:
- `RESEARCH_RUN_API_URL`: HTTPS base URL of the staging API.
- `PLATFORM_API_KEY`: same secret configured on the Streamlit/API services.
- `RESEARCH_RUN_SMOKE_PROJECT_PAGE_ID`: verified private Demo project page ID.
- `RESEARCH_RUN_SMOKE_PROTOCOL_PAGE_ID`: verified private draft protocol page ID whose existing `Project` relation points to the selected Demo project.
- `RESEARCH_RUN_SMOKE_CONFIRM_SYNTHETIC=true`: explicit confirmation that this is a synthetic staging test.

First run the dry run:

    python scripts/research_run_staging_smoke.py

Then execute only with a recorded stable run ID:

    python scripts/research_run_staging_smoke.py --execute --run-id staging-smoke-YYYYMMDD-001

If the response is ambiguous, reuse the exact same `--run-id`; do not create a new ID until the prior attempt is reconciled. The script requires HTTPS, uses no sample/data/evidence records, and stops unless the protocol already belongs to the selected project and the returned classification and workflow gates remain Synthetic/Test / Draft / Intake / Pending QC.

## Recovery behavior

- 401: API key missing or invalid.
- 503: API configuration missing or write outcome is ambiguous.
- 409: run ID is already in progress or has been reused with a different payload.
- 422: invalid request data.
- 502: Notion rejected the request, relation parent validation failed, or read-back failed.

After a timeout, reuse the same run ID. Do not mint a new ID until the prior attempt is reconciled. An ambiguous reservation intentionally fails closed when no matching Notion record is visible; an operator must inspect Notion and reconcile the ledger before clearing it.

## Current status

The adapter compares the submitted Run Manifest Hash with an existing Analysis Run before returning it as an idempotent retry. This check applies to direct existing-record lookup, timeout recovery, ambiguous-write recovery, and completed-ledger read-back. A reused External Run ID with a missing or different manifest is rejected for manual reconciliation rather than silently returning a record for different inputs. This protects against a reset or lost local ledger but does not replace persistent storage or live acceptance testing.

The automated tests cover the adapter, ledger, API authentication/configuration, relation validation, client behavior, manifest fingerprinting and UI syntax. These tests use mocks and do not prove that the deployed service can authenticate to Notion. PRs #25 and #32–#36 are merged; the PR-head CI runs for #33, #34, #35 and #36 passed. The retry path now verifies manifests on direct lookup, timeout recovery, ambiguous recovery and completed-ledger read-back, with an API test asserting HTTP 409 on mismatch. The Render Blueprint no longer includes a billable keepalive cron. No Render Blueprint sync, authenticated live Notion write, or deployment acceptance test has been completed.


## Ledger path preflight hardening — 2026-11-22

Before any Notion schema request or SQLite ledger initialization, the preflight now normalizes the configured absolute path and classifies ephemeral roots using the normalized path. It inspects every parent path component with `lstat` and rejects symlinks or special paths. If the ledger file already exists, it must be a regular single-link file; symlinks, special files, and hard-linked aliases fail closed. The checks do not write to a rejected target and do not create the ledger until the later explicit initialization step.

Regression coverage uses only temporary synthetic paths and mocked Notion HTTP:
- symlinked parent/ancestor is rejected before any Notion request;
- symlinked ledger file is rejected and its target bytes remain unchanged;
- hard-linked ledger file is rejected and the original target remains unchanged;
- dot-segment normalization prevents an ephemeral path from bypassing the storage-root gate;
- a directory at the ledger filename is rejected as non-regular.

These `lstat` checks are defense in depth, not an atomic guarantee against a concurrent path replacement. Keep the ledger parent owner-controlled and non-writable by untrusted principals. They do not prove persistent-disk durability, cross-host SQLite locking, backup/restore, or managed-host ACL correctness.

### Current Free-tier configuration correction

This note supersedes the older free-tier paragraph above that says the blueprint opts into an ephemeral `/tmp` ledger. At the currently inspected staging-branch revision, `render.yaml` configures `RESEARCH_RUN_IDEMPOTENCY_DB=/var/data/research_run_idempotency.sqlite3`, `RESEARCH_RUN_ALLOW_EPHEMERAL_LEDGER=false`, and `RESEARCH_RUN_WRITEBACK_ENABLED=false`. The API startup script runs the read-only preflight only when write-back is explicitly enabled; otherwise it starts with research-run write-back disabled. The Render service metadata reports the staging API as Free, and the blueprint comments that Free does not provide the required persistent disk. Do not infer that the configured `/var/data` path is mounted or durable. Real research write-back remains disabled until a suitable persistent store and restore acceptance are independently verified.


### Parent directory access requirement

The preflight requires the existing ledger parent directory to be both writable and searchable (os.W_OK | os.X_OK) before any Notion schema request. Regression tests cover a symlink in an ancestor component and a parent that fails the combined access check; both must fail before HTTP calls or ledger creation.


### Preflight path revalidation and diagnostic-output minimization

After all nine Notion data-source schemas and the 23 relation edges are checked, the preflight revalidates the configured ledger parent and existing ledger file immediately before opening SQLite. This catches a parent symlink or special-path substitution that occurs during the remote schema requests. It narrows the time-of-check/time-of-use window but is not an atomic directory-handle guarantee; the parent must remain owner-controlled and managed-host ACL/mount acceptance is still required.

Successful preflight output no longer prints the absolute idempotency database path. It reports only that a path was configured and the storage classification. Treat filesystem paths and mount layout as operational metadata; do not put them in shared logs or public diagnostics.

Synthetic regression coverage replaces the ledger parent with a symlink during the ninth mocked schema request and confirms the final revalidation rejects it before SQLite creates a file in either the moved or replacement directory. A separate assertion verifies the successful result contains neither the absolute ledger path nor its parent.


### Synthetic staging smoke-runner failure-path contract

The offline test suite for `scripts/research_run_staging_smoke.py` now exercises both the successful three-call sequence and fail-closed behavior: non-200 initial response, mismatched run ID, non-synthetic classification, retry returning a different page, changed-payload response other than HTTP 409, malformed JSON, request timeout without automatic retry, and the explicit `RESEARCH_RUN_SMOKE_CONFIRM_SYNTHETIC=true` execution gate. Fixtures use an in-memory fake HTTP session; no network request or Notion record is created by these tests.

The focused preflight workflow includes the smoke-runner test module and compiles the runner. This verifies the acceptance harness contract only; it does not substitute for the owner-authorized live synthetic staging acceptance described above.


### Synthetic smoke-runner transport boundary

The staging smoke runner treats its configured API URL as an explicit trust boundary. It requires an absolute HTTPS URL, rejects embedded URL credentials, query strings, fragments and malformed ports, and sends every request with automatic redirects disabled. Any 3xx response fails closed before a second request is made. This prevents the runner's custom `X-API-Key` header from being forwarded by an HTTP client to a redirect destination.

The offline contract tests cover credential-bearing URLs, query/fragment URLs, invalid ports, redirect rejection, and the `allow_redirects=false` request option on the normal three-call synthetic sequence. These tests use a fake session and do not contact staging. They do not prove DNS ownership, TLS certificate policy, network egress restrictions, or the actual deployed API endpoint; those remain part of owner-authorized staging acceptance.

### Service API-key authentication contract

The research-run route uses a dependency-free service API-key verifier. An unset server key fails closed as service-unavailable; a missing or mismatched client key is unauthorized; an exact match is checked with `hmac.compare_digest`. Unsupported string encodings are treated as an invalid key rather than an unhandled comparison error. The FastAPI dependency maps these verifier outcomes to the existing HTTP 503 and 401 responses.

Focused synthetic tests exercise an unconfigured server key, missing/empty client key, wrong key, non-ASCII input, and the constant-time comparison call. They do not require live credentials or call Notion. Host/Origin allowlisting and trusted-proxy forwarded-header policy remain intentionally unconfigured until the owner supplies the approved hostnames and proxy topology; do not infer or trust forwarded headers from a request.

## API route authentication contract — 2026-11-25

The focused safety workflow now has a separate `api-auth-contract` job that installs the dedicated API runtime dependencies from `requirements-api.txt` and runs the actual FastAPI research-run endpoint contract suite. This is separate from the dependency-light verifier tests so route-level HTTP behavior is tested without importing the full API into the minimal preflight job.

The endpoint suite includes explicit negative-path checks for:
- missing `X-API-Key` (HTTP 401);
- incorrect synthetic `X-API-Key` (HTTP 401, and neither the supplied nor configured test key is echoed);
- unconfigured server `PLATFORM_API_KEY` (HTTP 503, and the supplied synthetic key is not echoed).

The tests use synthetic keys and fixture-only configuration. The pytest fixture enables `RESEARCH_RUN_WRITEBACK_ENABLED=true` only to reach the endpoint logic; every test that reaches persistence replaces the adapter/ledger with fakes, while failure-path tests stop before external I/O. No live Notion requests or real credentials are used. They verify the route's FastAPI dependency mapping; they do not verify the deployed proxy/Host policy, live secret configuration, DNS/TLS ownership, or staging authentication. Host/Origin and forwarded-header policy remains blocked until the owner supplies the approved hostnames and proxy topology.


The first API-contract workflow run exposed that the shared test fixture did not set `RESEARCH_RUN_WRITEBACK_ENABLED`, so several pre-existing endpoint tests stopped at the safe-mode gate before exercising their intended validation paths. The fixture now enables that flag only for the isolated test process; persistence-reaching tests use fake adapters/ledgers. This is a test-fixture correction, not a deployment/environment change.


## Credential-bearing HTTP redirect protection — 2026-11-26

A read-only route/client inventory found server-side HTTP calls that attach bearer, API-key, publishable-key, or Supabase service-role headers while leaving Requests' redirect behavior at its default. A redirect can move a credential-bearing request to an unintended endpoint; custom headers such as `apikey` or `X-API-Key` are not guaranteed to be stripped by the HTTP library.

The isolated hardening candidate disables redirects for Notion schema preflight; Notion Analysis Run query/read/create; the research-run API client; Supabase durable platform-job and NEMA repositories; Supabase user-token verification in per-user jobs and shared AI; and the shared-AI Supabase rate-limit RPC. Unexpected 3xx responses fail closed. No redirect target is contacted. Host allowlists, DNS/TLS trust, proxy configuration, credentials, environment values, and provider selection are unchanged.

A new synthetic fake-session regression module covers all eight client paths and asserts `allow_redirects=False`, one request only, and safe rejection of HTTP 302. Tests do not contact Notion, Supabase, AI providers, or deployed services. This is transport-contract evidence only; DNS ownership, TLS validation, egress policy, and live service identity remain separate gates.

The route inventory confirmed: NEMA exposes read-only case GETs; Sovereign Intelligence exposes provider listing and a governed solve POST behind the platform service key; platform-jobs exposes service-owned enqueue/status routes plus an opt-in Supabase-user-scoped API; shared AI exposes bearer-authenticated response/draft routes and uses Redis or a server-side Supabase RPC for rate limiting. The user-scoped API is not mounted unless `USER_JOB_API_ENABLED` is explicitly enabled. Service-key routes are not end-user identity and must remain server-side.


## Raw request-header ambiguity protection — 2026-11-26

The API boundary now rejects repeated raw authentication and idempotency header fields before any protected operation:

- Core research-run, durable service-job, NEMA case, and Sovereign Intelligence service-key guards require exactly one raw `X-API-Key` field. The core research-run guard already enforced this; the shared service-router guards now use the same contract.
- Shared AI and opt-in per-user job routes require exactly one raw `Authorization` field before bearer-token verification.
- Service-owned and per-user job creation require exactly one raw `Idempotency-Key` field. Duplicate values are rejected with HTTP 400 before repository construction; a missing required key retains FastAPI's existing required-header validation behavior.
- Authentication duplicates fail closed with HTTP 401. Header values are never included in error details.

The shared helper reads `Request.headers.getlist()`, so it detects repeated fields that reach the ASGI application. An upstream proxy that combines repeated fields into one value must enforce equivalent duplicate-header rejection at ingress; this code does not prove proxy behavior.

Route-level regression tests use synthetic duplicate fields and fake/disabled external dependencies. They cover the core API, platform jobs, Sovereign Intelligence, NEMA, shared AI, per-user jobs, and both job-creation idempotency boundaries. No real credential, Supabase request, Notion request, AI-provider call, repository write, or research record is used.

This is an application-boundary contract only. It does not establish the owner-approved Host/Origin policy, trusted-proxy configuration, DNS/TLS identity, ingress normalization behavior, or deployed runtime configuration. Keep research-run write-back disabled and Production HOLD.


## Webhook header ambiguity protection — 2026-11-26

A follow-up read-only audit of `api_server.py` found two additional inbound GitHub webhook headers whose repeated raw fields could create ambiguous request interpretation:

- `X-Hub-Signature-256` now requires exactly one raw field and is compared against the parsed FastAPI header before HMAC verification.
- `X-GitHub-Event` may be absent (preserving the existing `unknown` behavior) or appear exactly once. Multiple event fields are rejected with HTTP 400 before payload routing.

Two route-level tests use a synthetic webhook secret and body: duplicate identical valid signature fields must return HTTP 401; duplicate event fields must return HTTP 400. No GitHub webhook, Celery task, RAG ingestion, or external request is executed by these tests.

This is application-side duplicate-field handling only. It does not establish upstream proxy normalization, GitHub delivery authentication in the deployed environment, webhook replay protection, or DNS/TLS/Host policy. Keep production integrations and research-run write-back unchanged.


## WebSocket token query ambiguity protection — 2026-11-26

The remaining API-boundary audit found that chat, collaborative-document, and meeting WebSockets authenticate with a `token` query parameter. FastAPI's scalar parameter can select one value when a URL contains repeated `token` fields.

All three WebSocket routes now inspect `websocket.query_params.getlist("token")` before token verification and close with application code 4401 unless exactly one query value is present and it matches the parsed parameter.

Three route-level TestClient WebSocket cases use repeated identical synthetic tokens and patch token verification to fail if called. They verify that ambiguous tokens are rejected before authentication or any chat/document/meeting backend is touched.

This does not remove the existing query-token design or prevent tokens from appearing in URL/access logs; it only rejects repeated query fields. A future transport review should assess moving WebSocket authentication to a short-lived, single-use handshake ticket or another owner-approved mechanism. No real token or live WebSocket session was used.


## Legacy chat-token issuer query ambiguity — 2026-11-26

The remaining identity-bearing query audit found that the service-key-protected legacy chat-token issuer accepted scalar `email` and `ttl_seconds` query parameters without checking for repeated values. Although the issuer is disabled by default, a controlled environment that explicitly enables it should not rely on ambiguous query selection.

The route now requires exactly one `email` query value and allows at most one `ttl_seconds` value before checking the legacy-issuer enable flag. Duplicate identity/TTL fields return HTTP 400 without invoking token issuance. Two synthetic route-level tests patch `chat_auth.issue_chat_token` to fail if called, proving the rejection occurs first.

This does not change the default disabled state, issue any real token, or prove Host/proxy/ingress behavior. The legacy email issuer still cannot independently establish which human is authenticated; keep it disabled until a separate approved identity migration.



## Batch 166 — dormant legacy API entrypoint inventory and deployment-manifest guard (2026-11-27)

**Status:** implementation committed; static manifest contract must pass exact-head CI. No runtime or deployment claim is made.

### Read-only inventory and findings

The complete Git tree for the feature branch was read, then the active checked-in Render/Docker startup chain and the remaining standalone FastAPI modules were inspected.

- The checked-in Render Streamlit service selects `Dockerfile`, whose command starts `streamlit run app.py`.
- The checked-in Render API service selects `Dockerfile.api` and `scripts/start_research_run_api.sh`; the script starts `uvicorn api_server:app`.
- The API startup script runs the research-run preflight only when `RESEARCH_RUN_WRITEBACK_ENABLED=true`; otherwise it prints that write-back is disabled and starts the API without enabling research-run writes.
- The checked-in Render manifest explicitly sets `RESEARCH_RUN_WRITEBACK_ENABLED=false` and `RESEARCH_RUN_ALLOW_EPHEMERAL_LEDGER=false`.
- The deployed API entrypoint includes the previously audited NEMA, Sovereign Intelligence, platform-jobs, per-user jobs, and shared-AI routers. This inventory does not prove live deployment state.

Two separate legacy ASGI modules are present but are not selected by the checked-in Render/Docker startup configuration:

1. `fastapi_app.py` declares a standalone Multi-Problem Solver FastAPI application. Its task dispatch, task listing/status, agent-run, and RAG index/query routes have no authentication dependency in the inspected source. It also configures wildcard CORS with credentials enabled. If launched independently, those routes require a separate authentication, authorization, CORS, and data-classification review.
2. `api_gateway.py` and the byte-identical `modules/api_gateway.py` expose `/logs` and `/sessions` without an authentication dependency and return local system-log/session records. They are not selected as Render/Docker startup entrypoints in the checked-in manifest.

These are **dormant/unverified legacy entrypoints**, not proven unreachable. The checked-in deployment configuration is not evidence about other manually configured services, local launches, or external hosting. Neither module was modified or launched in this batch.

### Implementation

Added `tests/test_deployment_entrypoint_guard.py` with three static configuration regression tests:

- The Render manifest selects only the reviewed Streamlit and research-run API service entrypoints.
- The Streamlit Docker image starts `app.py`, not either legacy ASGI module.
- The API Docker image uses the guarded startup script, which starts `api_server:app`, and the checked-in write-back/ephemeral-ledger flags remain false.

Updated `.github/workflows/research-run-preflight-safety.yml` to include the new test in the preflight-safety job and to trigger on changes to the deployment manifest, Dockerfiles, startup script, test, and runbook.

This is a **static deployment-manifest guard**. It does not exercise a live Render container, prove that dashboard settings match the manifest, or establish that the legacy modules cannot be launched through another service definition.

### Changed items and source read-back

- `tests/test_deployment_entrypoint_guard.py` — created; initial blob `7b2640d9e661b3d90654dad6dfbddd7a110862ea`
- `.github/workflows/research-run-preflight-safety.yml` — updated to run the guard and watch deployment-entrypoint paths; commit `9ee89a2cccf6c295f6cd33ccbdcbd46dbff9787c`, blob `6c20c7c0f240ec101f1e51045a51951326766fcb`
- `docs/research-run-writeback.md` — this additive audit record

The original source files `fastapi_app.py`, `api_gateway.py`, and `modules/api_gateway.py` were left unchanged. No secrets, environment values, credentials, services, permissions, or deployment settings were changed.

### Functional verification and limits

**Final exact-head CI accepted:** PR run [46001070422](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46001070422), merge commit `2e754a9afc321df4c5b` with head `9273e4b39045e488f1a7835ef57beb94b6a41ad4`: preflight-safety passed 47 tests (including all three new deployment-entrypoint guard tests), API-auth-contract passed 45 tests, both with zero failures/skips and successful compilation. Both job records, steps, and raw logs were inspected. This confirms only the checked-in static deployment configuration; it does not prove live runtime exposure or security.

### Blockers

- Owner decision is required before either legacy API is hardened for a supported deployment or formally retired from use. Do not launch either module in a public environment meanwhile.
- Owner-approved Host/Origin and reverse-proxy topology is still required before ingress trust policy changes.
- Owner-authorized read-only access to the staging runtime is still required for service identity, ACL, mount, persistence, restart, and synthetic restore acceptance.
- Authenticated live Notion synthetic create/read-back/replay, shared outbox, cross-host execution, tenant isolation/RLS, worker leases, HMAC custody, backup ownership/retention, and independent scientific QC/reproducibility/ethics approvals remain outstanding.

### Rollback

On the isolated feature branch, revert the Batch 166 workflow update commit `9ee89a2c` and then the new test-file commit `3ac59348`. The runbook append can be reverted as its own later commit. No production rollback is required; no deployment occurred.

### Next exact action

Obtain an owner decision for the two dormant legacy API entrypoints: either authorize a separately scoped hardening design with explicit authentication/authorization and CORS requirements, or confirm they are not supported deployment targets and authorize a retirement plan. Until that decision, keep them unlaunched. In parallel, obtain owner-approved Host/proxy topology and owner-authorized read-only staging runtime access. Keep research-run write-back disabled and Production HOLD.


## Batch 167 — Ollama private-gateway duplicate Authorization rejection (2026-11-27)

**Status: accepted in exact-head push and PR CI; isolated code only; not deployed.** The gateway is not part of the checked-in Render startup chain.

### Finding
The separate `ollama_gateway.py` FastAPI service already requires a configured bearer secret of at least 32 characters and compares it with `hmac.compare_digest`. Its four proxy routes accepted a scalar parsed `Authorization` header without checking raw header cardinality. Repeated raw fields could therefore be interpreted inconsistently by an intermediary or ASGI stack.

### Implementation
- Reused `modules/http_header_contracts.require_single_raw_header` in the gateway authorization path.
- All four protected routes (`/api/tags`, `/api/chat`, `/api/generate`, `/api/embeddings`) now require exactly one raw `Authorization` field and require it to match the parsed header before token comparison.
- Missing/duplicate/mismatched headers fail with generic HTTP 401; no header value is logged or echoed.
- Existing direct verifier tests remain compatible. The token minimum length and constant-time comparison are unchanged.
- Added route-level synthetic tests for duplicate identical bearer fields on all four endpoints, proving the upstream proxy is not called, plus a single-header success-path test using a fake proxy response.
- Updated the API-auth CI path filters, pytest command and compile step to include the gateway and its test.

### Safety and verification scope
Tests use a synthetic 48-character token and a monkeypatched proxy. They do not contact Ollama, use a real token, change provider configuration, expose the gateway, or alter any service environment. The gateway remains a separate/manual service; the checked-in Render manifest does not select it. This batch does not prove TLS tunnel, DNS, upstream Ollama binding, network policy, or deployed runtime configuration.

### Changed items
- `ollama_gateway.py` — duplicate raw-header guard added to all four protected routes.
- `tests/test_ollama_gateway_auth.py` — four duplicate-header route cases and one single-header fake-proxy success case added.
- `.github/workflows/research-run-preflight-safety.yml` — gateway test added to API-auth job and path filters.
- `docs/research-run-writeback.md` — this audit record.

### Functional verification
**Final exact-head verification:** head `0d1347127346112a91bcab2035bc14a9c3c0905a`. PR run [46002713930](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46002713930) and push run [46002705283](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46002705283) both passed: API-auth-contract 53 tests; preflight-safety 47 tests; zero failures/skips; both compile steps passed. Job records, steps, and raw logs were inspected. The API-auth suite includes the five new gateway route cases and the three existing verifier tests.

### Additional read-only sidecar finding

The separate `webhook_server_example.py` and `modules/webhook_server_example.py` Flask sample is also not selected by the checked-in Render/Docker startup chain. It calls `billing_stripe.handle_webhook_event`, but the inspected `modules/billing_stripe.py` exposes `verify_webhook` and does not define `handle_webhook_event`. Therefore the sample is not functionally verified and would return an error through its broad exception handler if launched as written. It was not launched or modified. Do not use it for payment-state changes until the owner approves a proper webhook design and functional Stripe-signature/event tests.

### Blockers
- The gateway is not selected by the current Render blueprint. Any separate public deployment still needs owner-approved host/proxy topology, TLS tunnel validation, network egress controls, and runtime identity/storage review.
- The legacy `fastapi_app.py` and `api_gateway.py` entrypoints still require an owner decision for scoped hardening versus retirement.
- Actual staging ACLs/mount/persistence, hosted restart, deployed restore, live Notion synthetic acceptance, shared outbox, cross-host execution, tenant/RLS, worker leases, HMAC custody, backup ownership/retention, and independent scientific QC/reproducibility/ethics remain outstanding.

### Rollback
Close PR #118 or revert the Batch 167 documentation follow-ups, workflow commit `ce69c78c`, test-file update commit `c1143fcd`, and gateway implementation commit `0a319a2e` in reverse order. No production rollback is required; no deployment occurred.

### Next exact action
The targeted read-only inventory of API/server/gateway/router candidate modules in the 1,061-Python-file tree is complete for this pass. The remaining identified sidecar is the unverified Stripe webhook sample; the dormant FastAPI apps remain unlaunched. Obtain owner decisions for dormant legacy API hardening versus retirement and for the Stripe webhook sample; obtain owner-approved Host/proxy topology and owner-authorized read-only staging runtime access. Keep research-run write-back disabled and Production HOLD.


## Batch 168 — Pydantic v2 API model compatibility and deprecation gate (2026-11-28)

**Status: implemented; exact-head pull-request CI passed on the synchronized stacked branch; not deployed.**

### Read-first finding

The latest PR #118 candidate added `-W error::pydantic.warnings.PydanticDeprecatedSince20` to the API contract test command. Its exact-head run [46146528453](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46146528453) failed during test collection because `platform_jobs/user_api.py` still declared a Pydantic v1 `@validator("prompt")`. The preflight-safety job passed. The failure was a real compatibility blocker, not a functional endpoint failure.

The existing stacked PR #119 already contained the Pydantic v2 migration and synthetic model-contract suite, but its base was three commits behind the latest PR #118 head. A read-only comparison confirmed the only changes on the newer base were the strict-warning workflow update. The PR #119 workflow includes the same warning gate and the Pydantic contract tests in the main API-auth job.

### Implementation and branch synchronization

- Replaced Pydantic v1 `@validator` with `@field_validator` in `api_server.py`, `platform_jobs/api.py`, and `platform_jobs/user_api.py`.
- Replaced class-based extra-field configuration with `ConfigDict(extra="forbid")` in the per-user job request model.
- Replaced deprecated `BaseModel.dict()` / `parse_obj()` calls with `model_dump()` / `model_validate()`.
- Replaced deprecated list `min_items` / `max_items` constraints with `min_length` / `max_length` in `shared_ai_gateway.py`.
- Declared `pydantic>=2.7,<3` in the dedicated API runtime requirements.
- Added synthetic contract tests for JSON-object validation, legacy empty-value compatibility, blank prompt/routing rejection, forbidden tenant-field injection, default serialization, and list-size boundaries.
- Synchronized stacked PR #119 with the current PR #118 base using a two-parent merge commit on the isolated Pydantic branch only. Merge commit: `fb0b9cdc14836a6eee7832b3dd35ef3a2288a1d7`; parents: previous Pydantic branch head `5a39f0d283f5b808c57767d880ee892dfde13e5d` and current PR #118 head `c9a7ef08c0bd43b4980d8a4eda12efc73c299b6a`. This was a branch synchronization, not a pull-request merge.

### Functional verification

- PR #118 strict-warning failure: [run 46146528453](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46146528453). API-auth contract failed at collection on the remaining Pydantic v1 validator; preflight-safety passed.
- PR #119 push verification before sync: [run 46146526638](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46146526638). API-auth contract and preflight-safety jobs passed; compilation passed.
- Synchronized PR #119 exact-head pull-request verification: [run 46147338863](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46147338863). Both API-auth-contract and preflight-safety jobs passed; both compile steps passed. The strict Pydantic deprecation warning is now an error in the API test command; the final API log contains no PydanticDeprecatedSince20 warning. Existing Starlette/httpx and HTTP status constant deprecation warnings remain visible and are outside this Pydantic v2 batch.
- All seven changed files were fetched back from merge commit `fb0b9cdc14836a6eee7832b3dd35ef3a2288a1d7`; blob IDs are recorded below.

### Changed files and final read-back blobs

- `api_server.py` — `3f8896938197947f268d27ac257c05a076ae5dbc`
- `platform_jobs/api.py` — `9bc00a9047aaf674f98a0b5fea4fe3711916dda8`
- `platform_jobs/user_api.py` — `1e38ed81264ed18f40119fac9124643e6276d5de`
- `shared_ai_gateway.py` — `790f935061b2b0f13b394a95788686f7858acf7f`
- `requirements-api.txt` — `23aed4de56f08eacd2599c475fb9cd6492c9ba34`
- `tests/test_pydantic_v2_contracts.py` — `d8c1acabc0ddaf2cdbb72d4268d924e89ab51472`
- `.github/workflows/research-run-preflight-safety.yml` — `97dd6c85555d35f2e27a2744ba3d7a1cf1ff368a`

### Blockers and residual risks

- PR #119 remains draft/open/unmerged. It is now mergeable and targets isolated PR #118, not the staging auto-deployment branch. No human review is recorded. Do not merge it without owner review.
- PR #118's own head `c9a7ef08` remains at the strict-warning failure; the passing result is on stacked PR #119's synchronized head. PR #119 must be reviewed and integrated into PR #118 before that branch can claim the Pydantic gate is clear.
- The strict warning gate is scoped to `PydanticDeprecatedSince20`; Starlette deprecation warnings remain. This batch does not claim a full FastAPI/Starlette deprecation cleanup.
- No deployed runtime, Notion, Supabase, AI provider, job repository, credential, production database, Render setting, merge to staging, or deployment was touched.

### Rollback

Close PR #119, or revert the Pydantic migration commits on its isolated branch in reverse order; retain the base-sync merge only if the branch is still needed for review. No production rollback is required.

### Next exact action

Obtain human review of PR #119, then integrate it into PR #118 only after approval and rerun the strict-warning API and preflight suites at the resulting PR #118 head. Keep research-run write-back disabled and Production HOLD.


## Batch 169 — Starlette TestClient and HTTP 422 deprecation cleanup (2026-11-29)

**Status: implementation and exact-head push/pull-request CI passed on an isolated stacked PR; not merged or deployed.**

### Read-first finding

Read the current roadmap, engineering build log, editable planner, PRs #118/#119, and the exact PR #119 API job log. Batch 168's successful API contract run still emitted two Starlette compatibility warnings:

- Starlette 1.10.0 fell back to plain `httpx` for `starlette.testclient.TestClient`, warning that `httpx2` should be installed.
- Two research-run error paths referenced deprecated `status.HTTP_422_UNPROCESSABLE_ENTITY`; Starlette directs callers to `HTTP_422_UNPROCESSABLE_CONTENT` (both retain HTTP status 422).

Official reference: [Starlette TestClient](https://www.starlette.io/testclient/) documents that TestClient uses `httpx2` and that plain `httpx` is deprecated. [Starlette status constants](https://github.com/Kludex/starlette/blob/main/starlette/status.py) defines `HTTP_422_UNPROCESSABLE_CONTENT = 422` and marks the old alias deprecated.

### Implementation

- Added test-only `requirements-api-test.txt`, including the existing API runtime requirements, pytest, and `httpx2>=2.0,<3`. The production `requirements-api.txt` was not changed; application outbound `httpx` remains available at runtime.
- Changed the API contract workflow to install the test-only requirements file.
- Added `-W error::starlette.exceptions.StarletteDeprecationWarning` beside the existing Pydantic v2 warning-as-error filter.
- Added `tests/test_starlette_testclient_compat.py`, a functional local FastAPI route test asserting that TestClient returns an `httpx2.Response` with the expected 200 JSON response.
- Replaced both deprecated `HTTP_422_UNPROCESSABLE_ENTITY` references in `api_server.py` with `HTTP_422_UNPROCESSABLE_CONTENT`; existing API contract tests exercise the 422 error paths and preserve the numeric status.
- Added the new test/dependency paths and the stacked branch to the focused workflow filters.

### Functional verification

- Exact-head PR CI [46263818299](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46263818299): `api-auth-contract` and `preflight-safety` jobs completed successfully; the API suite executed 97 tests and preflight executed 47 tests; both compile steps passed.
- Exact-head push CI [46263793054](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46263793054): both jobs completed successfully with the same 97 API and 47 preflight tests; both compile steps passed.
- Both API runs installed `httpx2 2.16.2` and ran Pydantic and Starlette deprecation categories as errors. The API test logs contain no Starlette deprecation warning, no Pydantic v2 deprecation warning, and no use of the old HTTP 422 alias in the executed output. The compatibility test confirms the actual TestClient response is an `httpx2.Response`.
- The workflow still emits a GitHub Actions Node.js 20 deprecation warning from `actions/checkout@v4` and `actions/setup-python@v5`; this is runner/action maintenance debt, not an application warning. It remains separate from this batch.

### Changed files and final source read-back

- `api_server.py` — blob `2c1f50a9051381178a00ecb3d23658de60105073`
- `.github/workflows/research-run-preflight-safety.yml` — blob `5ba79b053425452bd5ba92d7ddbeb7d5651e3358`
- `requirements-api-test.txt` — blob `3f229c893aa20c40b63f172b7fcf8adcc564baf0`
- `tests/test_starlette_testclient_compat.py` — blob `9525bd92d32e68bbaab9aca143ef11e4031890df`

All four files were fetched back at the exact tested head before this documentation append. The runbook append is being recorded on the same isolated branch; no runtime dependency or production image changed.

### Scope, blockers and residual risks

- PR #120 is draft/open/unmerged and stacks on PR #119's isolated branch. PR #119 itself remains draft/open/unmerged and has no human review; PR #118 remains the underlying safety PR. No PR merge or staging deployment occurred.
- The status-code change preserves numeric HTTP 422, but deployed FastAPI/Starlette behavior remains unverified until an approved staging deployment and runtime acceptance.
- The test-only `httpx2` dependency does not prove every downstream consumer or mocking library is compatible with the new response class; current contract tests and the focused response-type test pass.
- Actual managed-host ACL/mount/persistence, hosted restart, deployed backup/restore, authenticated live Notion synthetic create/read-back/replay, shared outbox, cross-host execution, tenant/RLS, worker leases, HMAC custody, backup retention, and scientific QC/reproducibility/ethics approvals remain open.
- No research data, credentials, secrets, Notion/Supabase records, production requirements, Render settings, or deployments changed. Research-run write-back remains disabled; Production HOLD.

### Rollback

Close PR #120 or revert its single implementation commit on the isolated branch. The production API dependency file is unchanged, so no production rollback is required. If the status-code alias must be restored for diagnosis, do so only on the isolated branch and remove the strict Starlette warning gate in the same reviewed change.

### Next exact action

Obtain human review of the stacked PRs #119 and #120; after approval, integrate the Pydantic and Starlette test-compatibility changes into PR #118 and rerun exact-head strict-warning API/preflight CI. Keep research-run write-back disabled and Production HOLD until owner-approved Host/proxy topology and staging runtime acceptance are complete.


## Batch 170 — GitHub Actions Node 24 runtime compatibility (2026-11-29)

**Status: implementation and exact-head push/pull-request CI passed; isolated workflow-only change; not merged or deployed.**

### Read-first finding

After Batch 169 passed, its workflow logs still emitted GitHub's Node.js 20 action deprecation warning for `actions/checkout@v4` and `actions/setup-python@v5`. The Python tests were passing, but the workflow still depended on deprecated action runtimes.

Official release documentation confirms that checkout v7 and setup-python v7 run on Node 24. The workflow uses only `push` and `pull_request` triggers (not `pull_request_target` or `workflow_run`), so checkout's additional unsafe-fork safeguards do not change this workflow's event model. The hosted Ubuntu runner supports the Node 24 action runtime.

References: [actions/checkout releases](https://github.com/actions/checkout/releases) and [actions/setup-python releases](https://github.com/actions/setup-python/releases).

### Implementation

- Updated both `actions/checkout@v4` references to `actions/checkout@v7`.
- Updated both `actions/setup-python@v5` references to `actions/setup-python@v7`.
- No Python version, dependency, test command, permissions, trigger, or application source changed in this batch.

### Functional verification

- Exact-head PR CI [46264157999](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46264157999): API-auth-contract and preflight-safety jobs passed; API suite executed 97 tests, preflight suite 47 tests; both compile steps passed.
- Exact-head push CI [46264152988](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46264152988): both jobs passed with the same 97 API and 47 preflight tests; both compile steps passed.
- Raw job logs show no Node.js 20 action deprecation warning, no Starlette deprecation warning, and no Pydantic v2 deprecation warning. The test suite remains strict for both Pydantic and Starlette deprecation categories.

### Changed file and read-back

- `.github/workflows/research-run-preflight-safety.yml` — blob `e6e118a21aec2e104cf4011fa988e210df53aba7`
- Exact tested head: `c77e9129ec769f54103a746f2d36d9bfbbcd52e2`

The workflow file was fetched back from the exact tested head; both checkout references and both setup-python references are v7, with no v4/v5 references remaining.

### Blockers and residual risks

- PR #120 remains draft/open/unmerged and is stacked on PR #119; PR #119 remains draft/open/unmerged on PR #118. No human review has been submitted on PRs #118, #119, or #120. No merge or deployment occurred.
- The action runtime update only affects this focused workflow; other repository workflows may still use Node 20 actions and require a separate inventory.
- Actual managed-host ACL/mount/persistence, hosted restart, deployed backup/restore, authenticated live Notion synthetic create/read-back/replay, shared outbox, cross-host execution, tenant/RLS, worker leases, HMAC custody, backup retention, and scientific QC/reproducibility/ethics approvals remain open.
- No research data, credentials, secrets, Notion/Supabase records, production dependencies, Render settings, or deployments changed. Research-run write-back remains disabled; Production HOLD.

### Rollback

Close PR #120 or revert the workflow-only commit on its isolated branch. No production rollback is required.

### Next exact action

Obtain human review of the stacked PRs #119 and #120; after approval, integrate the Pydantic v2, Starlette/httpx2 compatibility, and Node 24 workflow changes into PR #118 and rerun exact-head strict-warning API/preflight CI. Keep research-run write-back disabled and Production HOLD.

## Batch 172 — Node 24 migration for remaining feature-branch workflows (2026-11-30)

**Status: workflow configuration and regression guard implemented; exact-head PR/push CI passed. The two migrated workflows were not themselves executed on this branch because their current event filters do not include this stacked branch. No merge or deployment.**

### Read-first finding

The latest roadmap, build log and editable planner identified two remaining feature-branch workflow files still using Node 20-era actions:

- `.github/workflows/shared-ai-security.yml`
- `.github/workflows/user-job-database-integration.yml`

Both were present on the existing PR #120 feature branch. Their current branch/event filters are intentionally narrow: shared AI security listens for PRs to `main` and pushes to `main`, `feat/shared-ai-gateway`, and `feat/shared-ai-gateway-clean`; user-job database integration listens for PRs/pushes to `main` with migration/SQL/workflow path filters. The two existing shared-AI branch refs were found, but their deployment/protection status was not established. They were not modified.

### Implementation

- Updated `actions/checkout@v4` to `actions/checkout@v7` and `actions/setup-python@v5` to `actions/setup-python@v7` in `shared-ai-security.yml`.
- Updated `actions/checkout@v4` to `actions/checkout@v7` in `user-job-database-integration.yml` (the workflow has no setup-python step).
- Preserved both workflows' existing triggers, path filters, concurrency, and `contents: read` permissions.
- Preserved the shared-AI CI-only token marker and `SHARED_AI_GATEWAY_ENABLED: "false"`; no real credential was introduced.
- Preserved the PostgreSQL 16 disposable `app_test` service and its synthetic test-only password; no managed database is targeted.
- Added three regression tests to `tests/test_deployment_entrypoint_guard.py`: all checkout/setup-python action refs in the two files must be v7; shared-AI gateway must remain disabled with a synthetic CI secret and read-only permissions; user-job integration must remain bound to the disposable Postgres test database and existing SQL integration fixture.
- Reused the existing preflight workflow invocation of `tests/test_deployment_entrypoint_guard.py`; no new workflow trigger or deployment behavior was introduced.

### Functional verification

- Exact-head PR CI [46421241047](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46421241047): `api-auth-contract` passed 97 tests; `preflight-safety` passed 50 tests; both compile steps passed.
- Exact-head push CI [46421229083](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46421229083): `api-auth-contract` passed 97 tests; `preflight-safety` passed 50 tests; both compile steps passed.
- Job records and raw logs were inspected. The API job ran with Pydantic and Starlette deprecation categories treated as errors; no such warning was emitted. The preflight log shows 50 passing test progress dots and successful compile.
- The static regression tests executed in both preflight jobs and passed. These tests validate action references and safe workflow configuration; they do not execute the two migrated workflows' own jobs.

### Changed files and exact read-back

- `.github/workflows/shared-ai-security.yml` — blob `c1989617630f55ac218b30d0f2cfff7c36fab72e`
- `.github/workflows/user-job-database-integration.yml` — blob `615d1dbfb96ea062ec84658a5e365b5bf4ae548b`
- `tests/test_deployment_entrypoint_guard.py` — final blob `5d1b5398101252d1dfb9d7a7d9140cf858707c49`
- PR #120 implementation head before this runbook append: `278081a085d0749d6b1d16abafa14c07052d6382`
- Compare against PR #120 base `81c2e7d2`: 8 commits ahead, 0 behind; only the two workflow files and the existing deployment guard test were added for this batch (the comparison also includes prior PR #120 changes).

All three files were fetched back from the updated PR #120 branch. PR #120 remains draft/open/unmerged and stacked on PR #119; no human review is recorded.

### Explicit verification limits and blockers

- The dedicated `shared-ai-security.yml` and `user-job-database-integration.yml` workflows returned no runs for this PR branch because their own branch/event filters do not match it. The successful 97/50 test suites verify the new static regression guard, not those two workflow jobs end-to-end.
- The existing `feat/shared-ai-gateway` and `feat/shared-ai-gateway-clean` branch refs exist, but their protection and deployment impact were not verified; no push was made to them.
- Actual staging runtime identity/ACL/mount/persistence, hosted restart, deployed backup/restore, authenticated live Notion synthetic create/read-back/replay, shared outbox, cross-host execution, tenant/RLS, worker leases, HMAC custody, backup retention, and scientific QC/reproducibility/ethics approvals remain open.
- PRs #118–#121 remain draft/open/unmerged with no human reviews. No production deployment or research-run write-back occurred.

### Rollback

On the isolated PR #120 head branch only, revert the Batch 172 commits in reverse order: `278081a0` (guard correction), `a769aead` (three static tests), `87ec6876` (user-job workflow), then `28db131e` (shared-AI workflow). This leaves the pre-existing PR #120 Starlette changes intact. No production rollback is required.

### Next exact action

Obtain owner/reviewer approval for PRs #119/#120 and #121. Separately verify protection and deployment status for the existing legacy feature branches before selecting a safe way to execute the two migrated workflows on their intended refs. Continue owner-authorized read-only staging inspection and synthetic-only recovery acceptance; keep research-run write-back disabled and Production HOLD.

## Batch 173 — execute remaining feature workflow acceptance on the isolated PR stack (2026-11-30)

**Status: both migrated feature workflows executed successfully on the isolated PR #120 stack. The focused regression suite passed. Shared-AI tests now use the dedicated test requirements and treat Pydantic/Starlette deprecations as errors. No merge or deployment.**

### Read-first and branch safety

After Batch 172, the two workflows were configured to run on a matching isolated PR base branch rather than pushing to existing legacy trigger branches.

Read-only inspection found:
- `feat/shared-ai-gateway` and `feat/shared-ai-gateway-clean` are unprotected; GitHub deployment records for those refs were empty.
- `feat/shared-ai-gateway-clean` is the head of open draft PR #97, which is not mergeable and has no human review.
- PR #111 is the active shared-gateway stack on `feat/shared-ai-gateway-rebase-oct25`, the existing base of PR #118. That branch is unprotected and is treated as a staging auto-deployment base in the roadmap.
- No push was made to any legacy or staging base branch. GitHub deployment records do not establish external Render auto-deploy configuration, so they were not treated as proof that a branch is safe to push.

### Implementation

- Added `feat/pydantic-v2-api-contracts-20261128` to the pull_request branch list only in both migrated workflows. Existing `main` PR trigger and all push branch filters remain unchanged.
- Added a static regression test asserting the isolated PR filter and unchanged push filters.
- Updated the Shared AI security workflow to install `requirements-api-test.txt` (which brings in httpx2) plus the existing numpy/pandas test dependencies.
- Added Pydantic v2 and Starlette deprecation warning-as-error flags to the Shared AI test command.
- Added a static regression test requiring the dedicated test requirements and both strict warning flags.
- Preserved `SHARED_AI_GATEWAY_ENABLED=false`, the synthetic CI-only token, `contents: read`, and the PostgreSQL 16 disposable `app_test` service.

### Functional verification on exact head `130aa58dc3eb3e12942b17b727bad2e71d564158`

- Focused research-run PR workflow [46422355054](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46422355054): API authentication/safety 97 passed; preflight 52 passed; both compile steps passed.
- Shared AI security workflow [46422354522](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46422354522): gateway-security job succeeded; 38 tests passed; installed `httpx2` from `requirements-api-test.txt`; Pydantic and Starlette deprecation categories were configured as errors and no such warnings were emitted in the raw log.
- User Job Database Integration workflow [46422354530](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46422354530): disposable PostgreSQL 16 service started; all three SQL migrations applied; tenant isolation, idempotency, quota, cancellation, late-worker completion fencing and RPC privilege assertions passed; 12 concurrent reservations accepted exactly 3; service container stopped successfully.
- Job records and raw logs for all three workflows were inspected. These were GitHub-hosted disposable CI resources, not managed staging or production databases.
- Intermediate run [46422110631](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46422110631) failed one new static assertion because the test literal was over-escaped. The test was corrected in commit `952dbbfd`, and exact-head run `46422355054` passed.
- Intermediate PostgreSQL run `46422110484` was cancelled while its container was starting because newer commits superseded the run under the workflow concurrency policy. The final exact-head run `46422354530` completed successfully; this was not recorded as a test failure.

### Changed files and exact read-back

- `.github/workflows/shared-ai-security.yml` — final blob `f8b759532e4433084ab336205dbd485dba3c0421`
- `.github/workflows/user-job-database-integration.yml` — final blob `3d515bddd5a26848daf38cd34080fec14ee18d59`
- `tests/test_deployment_entrypoint_guard.py` — final blob `277a79ecd0e9bb0968202def9ed0956e7213080a`
- Final PR #120 head at this checkpoint: `130aa58dc3eb3e12942b17b727bad2e71d564158`

All three files were fetched back from the branch. The dedicated shared-AI and PostgreSQL workflows now have successful exact-head PR runs; no push to legacy branch refs was needed.

### Verification limits

- These are isolated CI tests. They do not prove managed staging storage, real filesystem ACLs, production database durability, live Render networking, or hosted restart/restore.
- The disposable SQL suite uses synthetic tenant/job identifiers and a temporary Postgres service; it does not verify Supabase production RLS configuration or the deployed Supabase project.
- Shared AI tests use synthetic tokens and mocked provider/identity responses; no real Ollama, Supabase, or provider credential was used.
- PR #120 remains open/draft/unmerged and stacked on PR #119. PRs #118–#121 have no human reviews. PR #97 remains an older draft/non-mergeable branch; PR #111 remains the shared-gateway feature stack. No merge or deployment.

### Rollback

On the isolated PR #120 branch only, revert Batch 173 commits in reverse order: `130aa58d` (strict warning test), `b8f7f26e` (strict Shared AI workflow), `952dbbfd` (PR-filter test literal correction), `6fcb2f14` (PR-filter guard), `7a7012b7` (user-job PR filter), `46599c0b` (shared-AI PR filter). This leaves the earlier Batch 172 action-version migration and PR #120 Starlette work intact. No production rollback.

### Next exact action

Update the PR #120 runbook/description with final Batch 173 evidence, rerun the documentation-triggered exact-head CI, then synchronize the Notion roadmap, build log and editable planner. After that, await human review of PRs #119/#120/#121 and continue owner-authorized read-only staging ACL/mount/backup/restore acceptance. Keep research-run write-back disabled and Production HOLD.

## Batch 174 — durable queue RLS, table grants, sequence grants, and RPC search-path acceptance (2026-11-30)

**Status: exact-head disposable PostgreSQL integration passed. Test-only change; no migration or production database modification.**

### Read-first finding

The three existing migrations explicitly enable RLS on `platform_jobs`, `platform_job_events`, and `user_job_quota_reservations`; revoke direct table access from `anon`/`authenticated`; grant table and identity-sequence access to `service_role`; and define privileged RPCs with `SECURITY DEFINER SET search_path = ''`. The existing SQL integration test covered tenant isolation and RPC execution, but did not directly assert all of those catalog-level boundaries.

### Implementation

Extended `tests/sql/user_job_migrations.integration.sql` with read-only catalog assertions inside the existing disposable-test transaction:

- RLS must be enabled on all three service-owned tables.
- No RLS policies may expose those queue tables to client roles.
- `anon` and `authenticated` must have no SELECT/INSERT/UPDATE/DELETE table privileges.
- `service_role` must have the required four table privileges.
- Identity sequences for platform-job events and user-job quota reservations must remain inaccessible to client roles and accessible to `service_role`.
- All five privileged RPCs—claim, finish, fail, reserve quota, and cancel—must be SECURITY DEFINER, pin an empty `search_path`, deny EXECUTE to `anon`/`authenticated`, and allow EXECUTE to `service_role`.

No SQL migration was edited. The new checks only inspect the schema and privilege catalog created in the ephemeral test database.

### Functional verification

- Exact-head PostgreSQL integration [46423086379](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46423086379) completed successfully.
- The job applied all three existing migrations, executed the expanded SQL integration script, completed the existing tenant/idempotency/quota/cancellation/late-completion/RPC checks, and accepted exactly 3 of 12 concurrent quota reservations.
- The PostgreSQL 16 service container and temporary Docker network were stopped/removed successfully.
- The Shared AI security workflow [46422926110](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46422926110) also passed on the immediately preceding code head; Batch 174 changes only the SQL integration test.

### Changed file and read-back

- `tests/sql/user_job_migrations.integration.sql` — final blob `e26650f84343604652291ab491b5ed5f63def9db`
- Exact tested head: `534cbae4b676946dccec704f486a361f008c237a`

The SQL file was fetched back from the branch and its RLS, table privilege, sequence privilege, and search-path assertions were confirmed present.

### Limits and rollback

This proves the declared migrations' grants and RLS metadata on a fresh disposable PostgreSQL 16 instance. It does not prove the managed Supabase project's deployed schema, real project-level RLS configuration, storage policies, production role grants, or hosted backup/restore. No real tenant data, Supabase credentials, research records, or deployed database was used.

Rollback is one isolated test-only commit: revert `534cbae4` on PR #120. No production rollback.

### Next exact action

Update PR #120 and the Notion roadmap/build log/planner with the final Batch 174 evidence and rerun documentation-triggered CI. Keep PR #120 draft/open/unmerged pending human review. Continue owner-authorized read-only staging ACL/mount/backup/restore acceptance; do not enable research-run write-back.

## Batch 175 — NEMA read-only case storage integration in disposable PostgreSQL (2026-11-30)

**Status: exact-head CI passed. Test-only integration; no live Supabase migration or data change.**

### Read-first finding

The connected Supabase project has existing `nema_cases` and `nema_case_audit` tables with RLS enabled and no client-facing policies reported by the security advisor. The repository's NEMA read-only migration was found at `migrations/supabase/001_nema_case_storage_readonly.sql` (blob `b263a1bd0fcc74352fa934e6066021521eb4dfee`). It grants `service_role` SELECT only, denies direct client grants, and installs UPDATE/DELETE rejection triggers on the audit table.

### Implementation

- Added `tests/sql/nema_case_storage.integration.sql` to assert RLS enabled/no policies, anon/authenticated no table privileges, service_role SELECT-only grants, and presence of both append-only audit triggers.
- The SQL test inserts two synthetic-only rows in the disposable database and proves UPDATE and DELETE each raise `NEMA case audit events are append-only`; the enclosing transaction is rolled back.
- Extended `user-job-database-integration.yml` to apply the NEMA read-only migration before the platform queue migrations, execute the new SQL test, and watch `migrations/supabase/**` in both pull-request and main-push path filters.
- Added a static guard verifying the workflow wires the NEMA migration/test and watches the migration path in both event filters.

### Functional verification

Exact PR head `b2dcb4c401c1ea24d61c6e4996619dc576ea4f85`:
- [Disposable PostgreSQL integration 46424380984](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46424380984): NEMA migration applied; NEMA read-only grants and append-only audit assertions passed; platform queue/quota/cancellation migrations and integration assertions passed; exactly 3 of 12 concurrent quota reservations accepted; PostgreSQL container and network removed.
- [Research-run PR CI 46424381118](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46424381118): API 97 passed, preflight 54 passed, compilation passed.
- [Shared AI security 46424381022](https://github.com/Chrishem2003/notion-live-analyzer/actions/runs/46424381022): 38 tests passed with httpx2 and strict Pydantic/Starlette warning filters; no matching warnings in raw logs.
- Job records and raw logs were inspected. The new SQL test ran successfully in the disposable Postgres job; the test uses only synthetic identifiers and rolls back its rows.

### Changed files and read-back

- New `tests/sql/nema_case_storage.integration.sql` — blob `585cd16cdcc66d3da2913108064c0da854ede7ab`
- `.github/workflows/user-job-database-integration.yml` — blob `c05096b031b9dc81b5e2fa1f65e75645f0c43061`
- `tests/test_deployment_entrypoint_guard.py` — blob `8a2a9bde464a5314f97d520969791a949d809c24`
- Existing migration `migrations/supabase/001_nema_case_storage_readonly.sql` — blob `b263a1bd0fcc74352fa934e6066021521eb4dfee`
- Exact tested head: `b2dcb4c401c1ea24d61c6e4996619dc576ea4f85`

All changed files were fetched back from the branch.

### Rollback

Batch 175 is isolated to PR #120: revert in reverse order `b2dcb4c4` (static guard correction), `c6f09d66` (main push path filter), `1f3a87df` (workflow wiring), `eda16d13` (new SQL test file). No Supabase migration was applied; no production rollback.

---

## Batch 176 — read-only Supabase and Render staging inventory (2026-11-30)

**Status: read-only inspection complete; no settings, credentials, branches, services, deployments, or data changed.**

### Supabase — project `Chrishem Project`

- Project ref `tymqdhwomggtnsjskxuk`; project status `ACTIVE_HEALTHY`; PostgreSQL 17.11; region `eu-west-1`.
- Branch listing returned one `main` branch record with status `MIGRATIONS_FAILED` and preview project status `ACTIVE_HEALTHY` (created 2026-11-04). Its relationship to the live default database is not established; do not apply migrations to it automatically.
- Migration history lists seven applied migrations through `20261025122204_platform_job_content_retention`. It does not list `20261025162000_user_job_quota_reservations` or `20261025170000_user_scoped_job_cancellation`, although both passed in disposable PostgreSQL CI. The history also lists `20261022182428_harden_nema_audit_trigger_search_path`; no matching source file was found in the inspected PR #111 tree, so migration provenance/source drift remains unresolved.
- Public table metadata returned zero rows for `nema_cases`, `nema_case_audit`, `platform_jobs`, `platform_job_events`, and `ev_workspace_snapshots`; all five reported RLS enabled. The separate `ev_workspace_snapshots` table was left untouched.
- Security advisor: four INFO findings for RLS enabled/no policy on NEMA and platform queue tables; one WARN finding that leaked-password protection is disabled. Health advisor returned no findings.
- A combined read-only role-grant and historical Postgres-log query timed out. It was not retried; direct grants for NEMA tables and the cause of `MIGRATIONS_FAILED` remain unverified. No project data or credentials were read or changed.

### Render — Chris's workspace

- `notion-live-analyzer-staging` and `notion-live-analyzer-staging-api` are Free web services, both auto-deploying from `feat/shared-ai-gateway-rebase-oct25`. That branch is therefore treated as deployment-sensitive and was not pushed to.
- Both staging services report `0.0.0.0/0` IP allowlist and empty `healthCheckPath`. These are owner-approved network/health configuration decisions; no changes were made.
- Latest live staging deployment for both services is 2026-10-29 17:21 UTC, commit `2cff6aea7811a91e5fe478d16c992257e1afb94f` (“Add safe diagnostics for NEMA staging storage failures”). No newer deployment appeared in the returned deploy history.
- No Render Postgres instances were found. One free Key Value service, `notion-live-analyzer-ai-rate-limit`, is available with `persistenceMode: off`; it is not durable storage.
- A filtered search of staging API app logs for error-level messages containing “storage” from 2026-11-01 through 2026-11-30 returned no matches. This is not proof of storage durability or absence of other errors.
- No environment variable values or credentials were read. The separate Executive Visuals staging project/services were not changed.

### Owner decisions and blockers

- Do not enable leaked-password protection, change IP allowlists/health checks, apply the two unapplied queue migrations, or repair the `MIGRATIONS_FAILED` branch without owner review.
- No Render Postgres or durable persistent store exists in the returned workspace inventory. Provisioning a paid database/storage resource requires exact cost review and explicit approval.
- The current queue CI proves migration behavior on disposable PostgreSQL only; it does not establish deployed Supabase grants, branch migration state, production durability, or hosted restore.
- The RLS no-policy INFO findings may be intentional for service-only tables; direct live grants for NEMA could not be verified because the metadata query timed out.
- Research-run write-back remains disabled. No production deployment or sensitive research publication occurred.

### Next exact action

Obtain owner approval for the Supabase migration drift/failed branch investigation and the leaked-password protection setting; obtain the approved Render ingress allowlist and health-check policy; and decide whether any durable storage can be provisioned within the approved $0 constraint. Until then, keep the staging auto-deploy branch untouched, do not apply the unapplied migrations, keep research-run write-back disabled, and Production HOLD.
