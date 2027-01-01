# Signing in to another site with a Bezgelor account

The website can be an OpenID Connect provider for other sites: players sign in there with their
Bezgelor account, and those sites never see their password. It is off until its settings are there
([Setup](#setup)). Each site is registered by the operator, with its own id, name, secret and callback
address ([Several sites](#several-sites)).

## What the other site gets

An ID token, valid for 5 minutes, with these claims and no others:

| Claim | What |
|---|---|
| `iss`, `aud`, `iat`, `exp`, `nonce` | The standard's: who issued it, for whom, when, until when, and the site's own value back |
| `sub` | The account's subject: 24 random bytes, made at its first sign-in and the same ever after |
| `email`, `email_verified` | The account's address, with the scope `email`. Always verified: an account with an unverified address is refused, and one whose address nobody confirmed is asked to first (below) |

There is no `name`: an account has no public one. Characters, roles and the Discord link are not
handed over. There is no userinfo endpoint and no refresh token; the access token in the answer is
there because the standard asks for one, and nothing accepts it.

The subject is the account's identity on the other site, so it never changes and never passes to
anyone else. Its row (`oidc_subjects`) holds the subject and the account's id, and outlives the account.
All sites get the same subject (`subject_types_supported` is `public`), so two sites that compare their
lists can tell that an account is the same one.

## How a sign-in goes

1. The site sends the browser to `/oauth/authorize` with `response_type=code`, `client_id`,
   `redirect_uri`, `scope` (with `openid`), `state`, `nonce`, `code_challenge` and
   `code_challenge_method=S256`. All are required.
2. A wrong client id, or an address that is not that client's own, gets an error page and no redirect. Any other mistake goes
   back to the site as `error`.
3. A visitor who is not signed in goes to the normal sign-in page, 2-Step Verification included. The
   checked request waits in their session, encrypted, for 10 minutes; the way back is the fixed
   address `/oauth/continue`, which reads nothing but that request.
4. The first time on each site, a page names what the site receives, with the address in full, and asks. Yes is
   recorded at once, for this site and these scopes (`oidc_consents`), so a sign-in that stops there does
   not ask again. A site that later asks for more asks again. Cancel goes back to the site as
   `access_denied` and changes no earlier yes, neither this site's nor another's. The answer needs a CSRF token, and no site can show
   the page in a frame.
5. The browser goes back to the site with a `code` and the `state`.
6. The site's server posts the code to `/oauth/token` with `grant_type=authorization_code`, `code`,
   `redirect_uri` and `code_verifier`, signed in with HTTP Basic (client id and secret, each
   form-encoded). Parameters count only in the body. The answer holds the `id_token`, signed with RS256.
   The keys are at `/oauth/jwks`, and everything is listed at `/.well-known/openid-configuration`.

A code works once, for 60 seconds, and is stored only as its SHA-256. It is bound to the client, the
redirect address, the account, the nonce and the challenge. A wrong verifier or address, or another
site's credentials, uses it up.
A code nobody used is deleted when the next one is issued, or within about an hour by the hourly
housekeeping (`Bezgelor.Events.Maintenance`).

A banned, suspended or closed account, a bot's account and an unverified email are refused, when the
code is issued and again when it is exchanged. A password reset in between voids the code.

Not supported, and answered with an error: PKCE `plain`, `prompt` other than `none` (which answers `login_required` or `consent_required` instead of a page), `max_age`, request
objects, and the client secret in the body.

## Addresses nobody confirmed

When signing in began to need a verified address, a migration
(`20261129090000_grandfather_email_verification`) marked every account of that day verified, without a
mail. Those accounts sign in to this website and the game as before. Another site is not told that such an
address is verified: before the first sign-in there, when the site asks for the address, a page offers to
send the verification mail, and its link confirms the address for good. With `prompt=none` the site gets
`interaction_required`.

`Accounts.email_confirmed?/1` recognises them without a list or a fixed date: the account is older than the
migration, and its date falls in the migration's run as this database noted it in `schema_migrations` (from
10 minutes before to 1 minute after). The verification link, a password reset by mail and a change of address
each set a new date, so they count as confirmed. An account that happened to confirm in those minutes is asked
once more. An address that staff marked verified, or an account made by an operator's script, counts as
confirmed.

## Limits and logs

* 60 sign-in requests per 15 minutes from one visitor's address.
* 20 codes per 15 minutes for one account, from all addresses and for all sites together, and 3 mails to confirm its address.
* 20 wrong client passwords per 15 minutes from one address. The right one is never counted or
  refused: all of a site's exchanges come from its one server.
* Each code issued is an `oidc.sign_in` entry in the staff audit log, with the account and the client id.
* A yes is an `oidc.consent` entry there, once for each site and set of scopes.
* The server log names the reason of a refusal and never a code, verifier, secret, token or address.

## Setup

All six settings go in the instance's environment file, or none. Some without the others, or an
issuer with a final slash, stop the server at start. With none, with a hash or key that cannot be
read, or with an issuer or redirect address that is not `https://` (`http://` works for `localhost` only), every
endpoint answers 404; the log says why at start.

| Variable | What |
|---|---|
| `OIDC_ISSUER` | This website's address, `https://<PHX_HOST>`, without a final slash. The other site compares it letter by letter |
| `OIDC_CLIENT_ID` | The other site's name here, for example `dred` |
| `OIDC_CLIENT_NAME` | The other site's name as players see it, for example `DRED` |
| `OIDC_REDIRECT_URI` | The one address the browser may be sent back to, exactly as the site sends it |
| `OIDC_CLIENT_SECRET_SHA256` | The SHA-256 of the client secret, 64 hexadecimal digits |
| `OIDC_SIGNING_KEY` | An RSA private key of at least 2048 bits: its PEM text in Base64, on one line |

Make the signing key on the server. It is a secret of its own: it is not `SECRET_KEY_BASE`, and whoever
has it can sign in to the other site as anyone.

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 | base64 -w0
```

Make the client secret, one for each site. The other site gets the first line; this server gets only the second.

```bash
secret=$(openssl rand -hex 32)
echo "$secret"
printf %s "$secret" | sha256sum | cut -d' ' -f1
```

### Several sites

The six variables name the first site. Each further site has four of its own, with a number, under the same
issuer and signing key. Any number will do, and numbers may be left out; all four are set or none.

| Variable | What |
|---|---|
| `OIDC_CLIENT_2_ID` | The site's client id. No two sites have the same |
| `OIDC_CLIENT_2_NAME` | Its name as players see it |
| `OIDC_CLIENT_2_REDIRECT_URI` | Its callback address |
| `OIDC_CLIENT_2_SECRET_SHA256` | The SHA-256 of its own client secret |
| `OIDC_CLIENT_2_DISABLED` | `true` turns this site off. `OIDC_CLIENT_DISABLED` does it for the first site |

DRED and a second site:

```bash
OIDC_ISSUER=https://portal.example.com
OIDC_SIGNING_KEY=<the key>

OIDC_CLIENT_ID=dred
OIDC_CLIENT_NAME=DRED
OIDC_REDIRECT_URI=https://dred.example.com/auth/callback
OIDC_CLIENT_SECRET_SHA256=<the hash of DRED's secret>

OIDC_CLIENT_2_ID=guildbook
OIDC_CLIENT_2_NAME=Guildbook
OIDC_CLIENT_2_REDIRECT_URI=https://guildbook.example.com/signin
OIDC_CLIENT_2_SECRET_SHA256=<the hash of Guildbook's secret>
```

Every change counts after a restart.

* **Turn one site off:** set its `DISABLED`. Its sign-ins get the error page, its server gets
  `invalid_client`, and the codes it holds are worth nothing. The other sites go on. The players' answers
  stay, so nobody is asked again when it comes back.
* **Change one site's secret:** make a new one as above, give it to that site, and replace that site's hash.
* **Settings that cannot be used** (a hash that is none, an address that is not `https://`) turn off that site
  only. The log says so at start, with the site's place in the list.
* Two sites with the same client id stop the server at start.

### From one site to several

1. Update the server and run its migrations as usual. `20261231140000_create_oidc_consents` adds the table
   `oidc_consents` and copies the answers players have given. It renames and drops nothing, so the older
   release can go on running meanwhile, and its answers count as well.
2. Keep the six `OIDC_*` variables as they are. The first site keeps its client id, its players' subjects and
   their answers; nobody is asked again.
3. Add the four variables of the second site and restart the server.

A player's answer belongs to the client id, not to the place in the list. Keep a site's client id when its
settings move to another number.

### The signing key

To replace the key, set a new one and restart the server. Its id (`kid`) changes with it, so the other
sites fetch the new public key by themselves; a sign-in under way at that moment has to be started again.
Keep `OIDC_ISSUER` and the database's `oidc_subjects` table: a site knows its accounts by the two
together.

Code: `BezgelorPortalWeb.OidcController`, `BezgelorPortal.Oidc`, `BezgelorDb.Oidc`.
