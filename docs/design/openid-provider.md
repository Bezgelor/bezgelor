# Signing in to another site with a Bezgelor account

The website can be an OpenID Connect provider for one other site: players sign in there with their
Bezgelor account, and that site never sees their password. It is off until its settings are there
([Setup](#setup)).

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
anyone else. Its row (`oidc_subjects`) holds the subject, the account's id and the player's yes, and outlives the account.

## How a sign-in goes

1. The site sends the browser to `/oauth/authorize` with `response_type=code`, `client_id`,
   `redirect_uri`, `scope` (with `openid`), `state`, `nonce`, `code_challenge` and
   `code_challenge_method=S256`. All are required.
2. A wrong client id or redirect address gets an error page and no redirect. Any other mistake goes
   back to the site as `error`.
3. A visitor who is not signed in goes to the normal sign-in page, 2-Step Verification included. The
   checked request waits in their session, encrypted, for 10 minutes; the way back is the fixed
   address `/oauth/continue`, which reads nothing but that request.
4. The first time, a page names what the site receives, with the address in full, and asks. Yes is
   recorded at once, for this site and these scopes, so a sign-in that stops there does not ask again.
   Cancel goes back to the site as `access_denied`. The answer needs a CSRF token, and no site can show
   the page in a frame.
5. The browser goes back to the site with a `code` and the `state`.
6. The site's server posts the code to `/oauth/token` with `grant_type=authorization_code`, `code`,
   `redirect_uri` and `code_verifier`, signed in with HTTP Basic (client id and secret, each
   form-encoded). Parameters count only in the body. The answer holds the `id_token`, signed with RS256.
   The keys are at `/oauth/jwks`, and everything is listed at `/.well-known/openid-configuration`.

A code works once, for 60 seconds, and is stored only as its SHA-256. It is bound to the client, the
redirect address, the account, the nonce and the challenge. A wrong verifier or address uses it up.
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
* 20 codes per 15 minutes for one account, from all addresses together, and 3 mails to confirm its address.
* 20 wrong client passwords per 15 minutes from one address. The right one is never counted or
  refused: all of the site's exchanges come from its one server.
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

Make the client secret. The other site gets the first line; this server gets only the second.

```bash
secret=$(openssl rand -hex 32)
echo "$secret"
printf %s "$secret" | sha256sum | cut -d' ' -f1
```

To replace the key, set a new one and restart the server. Its id (`kid`) changes with it, so the other
site fetches the new public key by itself; a sign-in under way at that moment has to be started again.
Keep `OIDC_ISSUER` and the database's `oidc_subjects` table: the other site knows its accounts by the two
together.

Code: `BezgelorPortalWeb.OidcController`, `BezgelorPortal.Oidc`, `BezgelorDb.Oidc`.
