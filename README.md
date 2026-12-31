# MATI (মাটি)

Profit-sharing platform for village enterprises, built from the working paper *MATI: A Digital Profit-Sharing Platform* (Mollick, December 2026). One platform, one solopreneur per union, and separate dashboards for investors, entrepreneurs, solopreneurs, union boards and the super admin.

| Folder | What it is |
| --- | --- |
| `web/` | The app (Bangla/English PWA, no build step). With empty `config.js` it runs as an on-device preview. |
| `db/migrations/` | Database: tables, all money rules, 4,537 unions, daily job |
| `supabase/functions/` | `account` (code by SMS or e-mail), `pay` (EPS through MindMax Pay, optional SSLCommerz, customer bills), `receipt` (Collector SMS matching), `search` (pgvector), `passkey`, `push` (Web Push), `assist` (মাটি AI, OpenAI), `scan` (reads a challan photo with the Claude API; returns a draft only) (fingerprint/face) |
| `db/tests/` | Money tests on plain PostgreSQL: `db/tests/run.sh` |
| `.github/workflows/` | Tests, server deploy, web deploy, Android test APK |

Setup steps in Bangla: [SETUP_BN.md](SETUP_BN.md)

## Shared Supabase project
MATI lives in ChakriBD's project but apart from it: schemas `mati` and `mati_private`, functions/buckets/jobs `mati-…`, secrets `MATI_…`, and its own sign-in addresses. Deploy only with `deploy/deploy.mjs` (Actions → Deploy server). Never run `supabase db push` or `supabase config push` from here.

## Rules worth knowing
- Money is stored in poisha. Every movement is double entry and hash-chained per union; the ledger cannot be edited or deleted.
- Browsers cannot read or write any table. They can only call the `m_*` functions; `s_*` functions need the service key.
- Profit is worked out per batch, after all goods are sold and the money has been collected. If shares are changed, running batches keep their old shares.
- Cash sales count as owed by the shopkeeper until handed in.
- A loss is never settled by code: the solopreneur gives a view and the board (or super admin) decides.
- Checks in "যাচাই" are fixed statistical rules, not machine learning.

Third-party: Anek Bangla (OFL 1.1), qrcode-generator (MIT), union list from nuhil/bangladesh-geocode (MIT).

## Second round (31 Dec 2026)
- Sign-up by mobile **or** e-mail. An investor's money is only set aside until the solopreneur finalises it; a shopkeeper's cash-out waits for the solopreneur (`payout_check`).
- Shop dashboard: automatic MATI score (0–100, published rules in `private.score`), stock in/out, daily profit, each investor's share per batch.
- All shop payments land inside MATI. Bills: `/?bill=…`, counter QR: `/?s=<shop>`, union board: `/?u=<union>` or `/?u=all`.
- Anchors (big suppliers): orders paid from balance, credit or investors' money; money is held until the shop confirms the goods.
- Chat, files (private Storage bucket) and WebRTC calls. Receipts are read from the ledger, not stored twice.
- `transfer_open` (person-to-person balance transfer) and `money_open` are shut by default.
- Calls use STUN only. Some mobile networks need a TURN server: add it to the `ice` setting.
- KYC photos stay in the private `kyc` bucket; decide a retention period and delete old ones.
- Realtime, Storage policies and pg_cron can only be checked on a real Supabase project.

## Third round
- Only goods bought with investors' money must be entered. Voice (`hearGoods` in `web/app.js`), challan photo or typing all end in one draft the shopkeeper checks. A challan is one approval and one payment.
- End of day: the shopkeeper enters what is left; the difference is written as a cash sale.
- `home_union_only`: people invest in their own union only. Investors, or a helper they name, report what they saw (`m_audit`); a shortage raises a flag.
- `payout_check` = `"all"`: every cash-out waits for the solopreneur; after 3 days the super admin can answer it. The working paper let investors withdraw profit at any time; set it to `"shops"` for that.
- Cash sales that nobody reports are caught by counting goods, not prevented by the software.

## Fourth round
- Bottom left: install button (`beforeinstallprompt`, with steps for browsers that lack it). Bottom right: মাটি AI. Ready answers (`web/help.js`) are free; typed questions go to `assist` (`gpt-6-luna` by default, `CHAT_MODEL` to change). It can only talk. It receives totals and goods, never names, numbers or NID. Conversations are not stored in the database.
- `m_khata`/`m_debt`: customers' dues, a notebook only. `m_auto`: idle wallet money asks for the pool nightly, still approved by the solopreneur. `m_statement`: wallet statement from the ledger. `m_nominee`: a contact, not an heir. `m_stats`: public numbers including losses and late batches. `m_question*`: public questions on funding requests; the shop cannot hide them. `m_group*`: savings groups; totals only from three members up.

## Fifth round
- `goods_news`: one row per event (bought, arrived, 25/50/75%, below cost, back in profit, slow, sold out, daily total). Each reader's own share is computed on reading, so 20,000 investors cost one row. Push groups what is due per person (`s_push_take`), hourly/daily/quiet hours per `news_prefs`.
- Shop KYC: photos, licence, GPS; the solopreneur's phone must be near the shop to approve. Papers live under `k<shop>/` in the `shop` bucket, officials only.
- Auditors: any investor or a person he names; tags, text and voice (`r<shop>/<user>-…`). Bad reports raise a flag.
- Witnesses and guarantors: consent text is stored; a guarantor is told only when the board finds misuse, never after an honest loss. The app does not collect the money.
- Central board: `central` role; `central_quorum` votes pause new money into a union, never selling or cash-outs.
- `m_bill_wallet`: pay a shop from the wallet, shut by default (`shop_with_wallet`).
- Map: Leaflet 1.9.4 (BSD-2) with OpenStreetMap tiles.

## Sixth round
- `person_info` and the `faces` bucket: picture and optional details. Name and picture are visible to signed-in people; the rest to the person, his solopreneur and the super admin.
- `seals` + function `seal`: hourly job makes one text per Dhaka day with the head hash of every union's chain, sends its SHA-256 to an OpenTimestamps calendar and later swaps the pending promise for the Bitcoin attestation. Text and `.ots` can be checked by anyone at opentimestamps.org. A seal proves nothing was changed afterwards, not that the entry was true.
- মাটি AI returns a `mood`; worry, anger or grief gets acknowledged and offers a person to talk to, and never a push to invest. Signs of suicide are answered on the device at once (`CRISIS` in `web/app.js`). Moods are not stored.
- Exact place of a shop with live distance and direction (`A.place`); the viewer's own position stays on the phone.
