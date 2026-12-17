# Maintaining sponsor acknowledgements

中文：[双渠道赞助名单维护](sponsors.zh.md)

Afdian remains automatic through its official API. Ko-fi records are provided by the maintainer, normalized by an AI assistant, and deployed through the existing GitHub Actions workflow. Actual payment documents are not committed to the public repository.

## Public display

The app and website provide Afdian and Ko-fi entry points, with Individual and Collective thanks. Version 4 has no current/past division. Individual thanks contains a pinned group followed by a regular group, separated by a rule without a pinned heading, amounts, crowns or ranking numbers.

An earned monthly tier of CNY 200 or above, or cumulative confirmed payments of at least CNY 200, qualifies for pinning. Three successful CNY 80 payments total CNY 240. Stopping renewals does not expire cumulative rights. Each group is ordered by the latest successful payment, newest first, with a stable anonymous identity resolving ties. Reimporting the same data neither advances a date nor adds money again.

Existing individual and bold acknowledgements survive later small contributions. Tier-10 monthly support and one-time payments up to CNY 10 are collective by default; ordinary one-time payments and tier-30 monthly support are individual, and tier-80 monthly support earns bold names. Reaching the cumulative pin threshold also promotes a collective entry to bold individual thanks.

Afdian totals use successful sponsorship orders (`status=2`, `product_type=0`) deduplicated by `out_trade_no`. Zero-value redemptions, failed orders and unidentified orders do not increase totals. Payment timestamps come from payment/order dates and `last_pay_time`, never profile `update_time`. A multi-month prepayment advances the name only when actually paid. Private payment statistics are authenticated with a purpose-bound HMAC.

## AI-maintained Ko-fi document

Use the [JSON Schema](../../.github/data/kofi_sponsors.schema.json) and [empty example](../../.github/data/kofi_sponsors.example.json). Supply the UTF-8 document through the `KOFI_SPONSORS_JSON` Actions secret. An absent secret or an omitted account preserves previously confirmed records rather than removing them.

Each account has a stable internal `id`, a confirmed public `name`, explicit `visible`, acknowledgement and emphasis, first/latest successful payment timestamps, `totalPaidCny`, and `highestMonthlyTierCny`. Dates require ISO-8601 timezones. Amounts are complete cumulative decimal CNY values, not increments. A one-time contributor uses monthly tier `"0"`. CNY conversion values must be confirmed; do not invent an exchange rate or recalculate earned rights from daily FX rates.

Use platform IDs when available; guest records can use a stable digest of a confirmed email as an internal identifier. Never regenerate IDs from nicknames or publish PayPal legal names/emails as nicknames. Only add `afdianUserId` after confirming a cross-platform association. Hidden rows use `visible=false` and `name=null`; restoring visibility requires explicit `restoreVisibility=true`, which should be removed from the next document. An explicit hide always wins for the combined identity.

The document's `updatedAt` records confirmation of this batch, not payment dates. An older document cannot replace a newer confirmed revision. A decreasing cumulative amount requires evidence and a reviewed preview before `allow_removal=true` is used. Keep an explicit hidden row for withdrawals.

## Operator procedure

1. Normalize the user-provided records, deduplicate transactions, remove failed/reversed payments, preserve stable identities and confirmed consent, and check cumulative amounts and original payment dates.
2. Validate against the schema. `sponsor_acknowledgements.parse_kofi_document` can validate locally with a dummy validation secret; never put the real identity key in arguments or logs.
3. Set the secret through standard input, then request a preview:

```powershell
Get-Content -LiteralPath 'private-kofi-document.json' -Raw -Encoding UTF8 |
  gh secret set KOFI_SPONSORS_JSON --repo CyrilPeng/Venera-Next

gh workflow run sponsors.yml --repo CyrilPeng/Venera-Next --ref main -f dry_run=true
```

4. Identify the run and commit using `gh run list --workflow sponsors.yml`, wait for success, and download `sponsor-sync-preview`. Review `sponsors-v4.json`, all five sponsor pages, renames, withdrawals and grouped ordering. The artifact has public presentation data and encrypted state, not the original input.
5. When the user's task authorizes updating and deploying, complete normal publication after reviewing the preview without asking for the same authorization again:

```powershell
gh workflow run sponsors.yml --repo CyrilPeng/Venera-Next --ref main -f dry_run=false
```

6. Wait for deployment and read back the public v4 catalog and sponsor page. Report the result and the Ko-fi document update date.

A single Actions secret is limited to 48 KB. For larger inputs use a maintainer-approved private source; never truncate data or move payment documents into public Git history. This low-frequency process has no import UI, CSV-conversion product, or webhook service.

## Presentation

Individual thanks is displayed directly; collective thanks is a secondary entry. In the app it opens a separate, closable sheet with plain, lazily rendered names. The website uses a collapsed disclosure. Nickname search and counts are available on the website only; search covers both lists and opens matching collective results, restoring the previous disclosure state when cleared.

## Identity state and compatibility

The original `sponsor-sync-state.json` continues to protect Afdian's compatibility view. The new `acknowledgement-sync-state.json` encrypts combined identities, cumulative amounts, payment dates and opt-outs with AES-256-GCM. Purpose-bound keys and authentication distinguish the two files. Unchanged data reuses ciphertext. Failed authentication, inconsistent baselines and invalid inputs stop publication.

Use the existing stable `AFDIAN_IDENTITY_SECRET`, falling back to `AFDIAN_API_TOKEN` only before a dedicated identity secret is configured. Preserve the identity key across API-token rotation. Afdian consent/withdrawal secrets remain unchanged; Ko-fi consent is in the manual document.

Version 3 and legacy sponsor feeds retain their Afdian compatibility structure and strict tiers. Linked-account opt-outs also apply to these public feeds, README thanks and the repository snapshot. Afdian's private state retains only its own visibility choice, allowing a confirmed restoration later. New apps read v4 first; without a v4 cache they may show older feeds with a backup-list hint. Once v4 is cached, a failed refresh preserves it and offers retry instead of downgrading. Existing extra README thanks and repository compatibility snapshots use the compatibility path; the app and website are the complete combined list.

The existing sponsor workflow runs daily at 00:15 Asia/Shanghai and on manual or release-channel requests. `dry_run=true` previews only, and `refresh_compatibility=true` explicitly refreshes the repository snapshot. The new app is tested with GitHub Actions packages built from a commit; a stable release is a separate task.
