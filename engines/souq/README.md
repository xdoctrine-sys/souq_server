# SOUQ engine

## Server configuration

Read once by the engine initializer at boot, without any database write:

| Variable                    | Default | Validation                                                                      |
| --------------------------- | ------- | ------------------------------------------------------------------------------- |
| `SOUQ_COUNTRY_CODE`         | `QA`    | Two uppercase ASCII letters (ISO alpha-2 format)                                |
| `SOUQ_DEFAULT_CURRENCY`     | `QAR`   | Must belong to the allowed list                                                 |
| `SOUQ_ALLOWED_CURRENCIES`   | `QAR`   | Nonempty comma-separated supported codes, whitespace trimmed                    |
| `SOUQ_SOCIAL_FEED_ENABLED`  | `true`  | `true` or `false`                                                               |
| `SOUQ_FEDERATION_ENABLED`   | `true`  | `true` or `false` (F1/F2)                                                       |
| `SOUQ_FEDERATION_NAMESPACE` | unset   | https URL ending with `#` or `/`; unset means `https://<LOCAL_DOMAIN>/ns/souq#` |
| `SOUQ_LISTING_TTL_DAYS`     | `60`    | Whole number of days between 1 and 3650                                         |

A listing is on sale for `SOUQ_LISTING_TTL_DAYS` days. No job expires it: past
`expires_at`, an `active` or `reserved` listing reads as `expired` and leaves
the search. Its seller renews it with `POST /api/v1/souq/listings/:id/renew`
and reads all their listings, `expired` and `hidden` included, with
`GET /api/v1/souq/accounts/:id/listings?state[]=...`.

Supported currency exponents: QAR, SAR, AED = 2; KWD, BHD, OMR = 3.
Unknown currencies, empty entries and invalid configuration abort boot.
`Souq.configuration` is immutable; changing environment variables after boot
does not change it. Restart the process to apply configuration changes.
No Railway variable is added by T9.

`Souq::Money.to_minor("12.50", currency: "QAR")` returns 1250.
`Souq::Money.to_decimal(1250, currency: "KWD")` returns `"1.250"`.
Only positive decimal strings and positive bigint integers are accepted.
Excess decimal places are rejected, never rounded, even trailing zeroes.
Conversion supports all six currencies; listing validation additionally
restricts currency to the configured server list.

## Federation between country servers (F1/F2)

- **Output (F1)**: the ActivityPub `Note` of a status with a local listing
  carries it under the `souqListing` term (`souq:listing` in the SUQ
  namespace): category code, title, price, location with the country,
  attributes `{code, value}`, state, expiry and taxonomy version. A
  listing-only change (price, state, moderation) is sent as an `Update`.
  The namespace must be the same on every SUQ server (Q7, ben 2026-12-11:
  the domain of the current Qatar server); set `SOUQ_FEDERATION_NAMESPACE`
  to that value on every future server.
- **Input (F2)**: `souq_peers` lists the SUQ servers to read (semi-static,
  `souq:peers:list|add|disable|refetch` tasks). A public or unlisted status
  from an active peer, and every Update of it, enqueues
  `Souq::Federation::FetchRemoteListingWorker`, which fetches the Note from
  its origin with a signed GET and stores a remote listing (`local = false`,
  `peer_id`, `remote_location`). A code unknown here keeps the listing as a
  social post (no card); a Note gone at the origin hides it.
- **Search**: `GET /api/v1/souq/listings` stays local by default;
  `scope=gulf` adds the listings of active peers, `country=KW` narrows it,
  and price filters accept the currency of any supported country.
- Listings reach a server only if their statuses do: the servers follow each
  other through an ActivityPub relay (Mastodon admin, Relays).

## Data and development

`db/data/qa_locations.proposed.yml` is a bilingual proposal for ben's validation,
not an official or complete geographic dataset. No code loads this file.
Import belongs to T3. No data is loaded at boot or through migrations.
The explicit `souq:dev:demo_seed` task creates demo taxonomy and two demo
locations idempotently, and refuses production before database access.

## T9 scope

Listing attributes must remain `{}` until the attribute validator is delivered.
The listing model only accepts local non-reblog public/unlisted statuses owned
by its account. Creation flow and serializers are not implemented in T9.
Foreign keys handle physical status/account deletion by cascade; category and
location references restrict deletion. Category and location tree SQL is
installed both by migrations and after schema loading.
