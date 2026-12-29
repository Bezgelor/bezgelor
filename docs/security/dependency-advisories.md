# Dependency advisories

`mix hex.audit` (run it after every `mix deps.get`) lists retired packages and
published advisories. This page records what was found, what was done and what
remains. Last audit: 2026-12-29.

## Fixed by upgrading on 2026-12-29

Only `mix.lock` changed; no constraint in any `mix.exs` did. Fixed versions come from
the osv.dev records. "From" is what release 1.2.12 had.

| Package | From | To | Advisories fixed |
|---|---|---|---|
| plug | 1.20.5 | 1.21.0 | EEF-CVE-2026-155471 (the directory of uploaded files) |
| decimal | 3.2.0 | 3.2.1 | EEF-CVE-2026-137152 |
| postgrex | 0.22.4 | 0.23.1 | EEF-CVE-2026-139965 |
| hpax | 1.1.0 | 1.1.1 | EEF-CVE-2026-129527, -139970, -144493 |
| mint | 1.11.0 | 1.12.2 | EEF-CVE-2026-134902, -140329, -142018, -143856, -144881, -144982, -155482 |
| hackney | 4.10.2 | 4.15.0 | EEF-CVE-2026-141131, -147783, -150083 (only used by swoosh in production) |
| idna | 7.1.0 | 8.0.0 | EEF-CVE-2026-117678 |
| phoenix | 1.8.18 | 1.8.19 | none listed; has the updated JavaScript files that 1.8.18 left out |
| swoosh | 1.29.0 | 1.32.0 | none listed; releases before 1.30 do not accept idna 8 |
| certifi, h2, quic, webtransport | 2.18.0, 0.15.1, 2.6.1, 0.5.5 | 2.20.0, 0.20.0, 3.4.0, 0.5.16 | none listed; hackney 4.15 needs them |

One default changes with plug 1.21. A JSON body, and the part of a multipart body kept in memory,
may be 1 MB instead of 8 MB; the one route that takes more, the client's crash reports
(`BezgelorPortalWeb.Plugs.CrashReport`), reads the body itself with its own limit.

## Fixed by upgrading on 2026-12-28

In release 1.2.12, the lock lines of these three only.

| Package | From | To | Advisories fixed |
|---|---|---|---|
| phoenix | 1.8.17 | 1.8.18 | EEF-CVE-2026-121807 (memory used to decode a socket message) |
| phoenix_live_view | 1.1.33 | 1.1.36 | EEF-CVE-2026-126334 (a join that skips the `on_mount` hooks), -134907, -144442, -144882; CVE-2026-147458 |
| plug | 1.20.4 | 1.20.5 | EEF-CVE-2026-130409 (memory used by nested parameter keys), -135639 |

One default changes with phoenix 1.8.18: decoding one message on a page's socket may take 32 MB of
memory (`:max_parse_heap_size`).

## Fixed by upgrading on 2026-10-12

Upgrades were made with `mix deps.update`; only one constraint changed
(`hackney ~> 1.9` to `~> 4.0` in `apps/bezgelor_portal/mix.exs`). Fixed versions
come from the osv.dev records.

| Package | From | To | Advisories fixed |
|---|---|---|---|
| bandit | 1.8.0 | 1.12.5 | EEF-CVE-2026-39803, -39804, -39805, -39806, -39807, -42786, -42788, -74836, -75484 |
| cowboy | 2.14.2 | 2.20.0 | EEF-CVE-2026-8466 (multipart buffer), GHSA-w4f7-4cxr-rv3c (response splitting, cowboy part), EEF-CVE-2026-65624 (max_headers bypass) |
| plug | 1.19.1 | 1.20.3 | EEF-CVE-2026-54892, -8468, -56813, -56814 |
| plug_cowboy | 2.7.5 | 2.9.0 | EEF-CVE-2026-32688 (HTTP/2 :scheme atom exhaustion) |
| phoenix | 1.8.3 | 1.8.15 | EEF-CVE-2026-56811, -32689, -56812 |
| phoenix_live_view | 1.1.18 | 1.1.33 | EEF-CVE-2026-64941 (open redirect) |
| hpax | 1.0.3 | 1.1.0 | EEF-CVE-2026-58226 |
| cowlib | 2.16.0 | 2.21.0 | EEF-CVE-2026-43971, -43969, -43968, -7790, -43970, -59248 (EEF-CVE-2026-43966 was fixed later by 2.22.0) |
| decimal | 2.3.0 | 3.2.0 | EEF-CVE-2026-32686, -97853 (pulled in by ecto 3.14) |
| ecto / ecto_sql | 3.13.5 | 3.14.2 | needed for decimal 3 |
| postgrex | 0.21.1 | 0.22.4 | EEF-CVE-2026-32687, -58225, -66838 |
| swoosh | 1.19.9 | 1.29.0 | EEF-CVE-2026-54893 |
| lazy_html | 0.1.8 | 0.1.13 | EEF-CVE-2026-92106 |
| hackney | 1.25.0 | 4.8.5 | EEF-CVE-2026-47069, -47071, -47075, -47076 (only used by swoosh API adapters; dev and test use the Local mailer) |

`gun` is not a dependency. No breaking changes were hit. The portal (296 tests),
api (15), auth (28) and protocol (912 tests, 10 properties) suites pass, and the
portal and api tests start their endpoints (Bandit and Plug.Cowboy).

## Not fixable by upgrading (no fixed release exists)

| Package | Advisory | Status |
|---|---|---|
| earmark 1.4.49 | EEF-CVE-2026-48591: stored XSS via unescaped HTML attribute values. The package is also deprecated (unmaintained; the suggested replacement is MDEx). | No fixed version. Mitigated, below. |
| cloak 1.1.4 | EEF-CVE-2026-95105: the AES-CTR cipher has no ciphertext authentication (bit flipping). | No fixed version. Not exposed: the vault uses `Cloak.Ciphers.AES.GCM` (authenticated), never AES.CTR. Do not add a CTR cipher. |
| cloak_ecto 1.3.0 | EEF-CVE-2026-94206 | No fixed version. Same cipher issue; not exposed for the same reason. |

### Earmark mitigation

Earmark only renders `docs/community` Markdown, at compile time, in
`BezgelorPortalWeb.CommunityDocs.Markdown`. **The input is trusted repository
files only**: the allowlisted paths are fixed at compile time and no user input
reaches Earmark. Even so, the AST is sanitised before `Earmark.Transform`:

- tags are allowlisted; raw HTML elements (including `script`, `style`,
  `iframe`, `form`) are removed, keeping only their text;
- attributes are allowlisted per tag (`href`, `src`, `alt`, `title`, a numeric
  `start`, a simple `class` on `code`, `text-align` on table cells);
- `href` and `src` accept relative URLs and `http`, `https`, `mailto` only;
- every attribute value is HTML-escaped by us, so a value cannot close the
  attribute.

Tests: `apps/bezgelor_portal/test/bezgelor_portal_web/community_docs/markdown_test.exs`.
Moving to a maintained renderer (MDEx or similar) would remove the need.

## Retired packages

`mix hex.audit` lists one: `earmark 1.4.49` (deprecated, see above).

## Confirmed not applicable (checked 2026-10-12, again 2026-12-29)

- **cloak EEF-CVE-2026-95105 (HIGH):** affects `Cloak.Ciphers.AES.CTR` (no MAC). Our vault (`BezgelorDb.Vault`, `config/config.exs`) uses only `Cloak.Ciphers.AES.GCM`, which authenticates its ciphertext.
- **cloak_ecto EEF-CVE-2026-94206 (MEDIUM):** affects the `Cloak.Ecto.PBKDF2` field type, which ignores its iteration count. We don't use it: `grep` finds no `Cloak.Ecto.PBKDF2` or `Cloak.Fields` in the code. Our TOTP backup-code hashes use our own PBKDF2-HMAC-SHA256 with the configured iteration count (`BezgelorCrypto.Totp`).

Re-check both if a field type or cipher changes.
