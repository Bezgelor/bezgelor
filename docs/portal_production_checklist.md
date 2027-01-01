# Bezgelor Portal - Production Deployment Checklist

The production deployment (server provisioning, the release, deploys, rollback, backups) is described in
[deploy/README.md](deploy/README.md); [deploy/env.example](../deploy/env.example) lists every variable the
release reads. This page keeps the portal-specific checks.

## Environment Variables

### Required

```bash
# Database (config/runtime.exs; the POSTGRES_* variables are for development only)
DATABASE_URL=ecto://bezgelor:<password>@127.0.0.1:5432/bezgelor

# Phoenix
SECRET_KEY_BASE=<generate with: mix phx.gen.secret>
PHX_HOST=bezgelor.com
PORT=4000

# Encryption (TOTP secrets)
CLOAK_KEY=<generate with: :crypto.strong_rand_bytes(32) |> Base.encode64()>

# Email (Resend)
RESEND_API_KEY=<from Resend's dashboard>

# The game servers' public IPv4 address, handed to clients by the realm server
WORLD_PUBLIC_ADDRESS=<server IPv4>
```

### Discord invite link

```bash
# The community's Discord invite. Invites expire, so set it just before release and whenever it
# changes. Unset or empty: the website hides every Discord link and points to GitHub issues and
# the in-game !bug command for support.
DISCORD_INVITE_URL=https://discord.gg/<invite code>
```

### Optional - Discord account linking (#24, #2048)

```bash
# The community bot's existing Discord application (the tester sync and status bot run under it),
# from its OAuth2 page in the Discord Developer Portal. The website never gets the bot token.
DISCORD_CLIENT_ID=<the application's client id>
DISCORD_CLIENT_SECRET=<the application's OAuth2 client secret>
```

On the same OAuth2 page, add `https://<PHX_HOST>/settings/discord/callback` under Redirects. Both
unset: the settings page has no Discord section. One without the other stops the server at start.
See [design/discord-link.md](design/discord-link.md).

### Optional - Signing in to another site

`OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_NAME`, `OIDC_REDIRECT_URI`, `OIDC_CLIENT_SECRET_SHA256` and
`OIDC_SIGNING_KEY`, all or none; `OIDC_CLIENT_2_*` for a further site. [design/openid-provider.md](design/openid-provider.md) says what they are and how to make them.

### Email (#25)

Production mail goes through Resend (`Swoosh.Adapters.Resend`, config/prod.exs) with `RESEND_API_KEY`
(required, above). Mail is sent from `noreply@bezgelor.com`, so the domain must be verified in Resend with
the DNS records its dashboard shows (deploy/README.md, DNS).

### Optional - OpenTelemetry (#25)

```bash
OTEL_EXPORTER_OTLP_ENDPOINT=http://jaeger:4317
OTEL_SERVICE_NAME=bezgelor_portal
```

---

## Pre-Deployment Checklist

### Database
- [ ] Run migrations: `bin/bezgelor eval "BezgelorDb.Release.migrate()"` (each deploy does it)
- [ ] Seed permissions, roles and the realm: `bin/bezgelor eval "BezgelorDb.Release.seed()"` (each deploy
      does it)
- [ ] Make the first administrator after they sign up:
      `bin/bezgelor eval 'BezgelorDb.Release.grant_role("you@example.com", "Super Admin")'`

### Security
- [ ] Generate a new production `SECRET_KEY_BASE` for every new deployment. Never reuse a value from an
      earlier server, and never the dev or test value in `config/` (those are public).
- [ ] Generate a new production `CLOAK_KEY` the same way.
- [ ] When restoring a database from an earlier server, rotate its Cloak key rather than reusing it: add the
      new key as the default cipher, keep the old one as a second cipher only to read, re-encrypt the
      2-Step Verification secrets (`Cloak.Ecto` migrator), then remove the old key. A new
      `SECRET_KEY_BASE` signs everyone out, which is intended.
- [ ] Ensure HTTPS is configured (reverse proxy or direct)
- [ ] Review CORS settings if API is cross-origin

- [ ] Admin commands: `gm_commands_for_all` must not be set (it makes every account an administrator). The
      world server refuses to start with it on outside dev and test; `BEZGELOR_ALLOW_GM_FOR_ALL=1`
      overrides that for a private test server only, so make sure it is not in the env file.

### Phoenix
- [ ] Set `PHX_HOST` to production domain
- [ ] Disable `dev_routes` (automatic in prod)
- [ ] Build assets and the release: `deploy/build-release.sh` (runs `mix assets.deploy` and
      `MIX_ENV=prod mix release`)

---

## Development URLs

When running locally (`mix phx.server`):

| URL | Purpose |
|-----|---------|
| http://localhost:4001 | Portal home |
| http://localhost:4001/dashboard | User dashboard |
| http://localhost:4001/admin | Admin panel |
| http://localhost:4001/dev/mailbox | Email preview (dev only) |
| http://localhost:4001/dev/tracing | Orion tracing UI (dev only) |

---

## Related Issues

- #24 - Discord OAuth integration
- #25 - Phase 6 production integrations (OpenTelemetry, Email)
