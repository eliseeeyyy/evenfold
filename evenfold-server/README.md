# Evenfold server

A Cloudflare Worker. Every 15 minutes it collects the news from the RSS feeds in
`Evenfold/Resources/RSSFeeds.json`, folds the biggest new or changed stories with Claude Haiku,
and from 06:00 UK time picks each country's Daily Fold. The app reads the results from its API.

| File | What it does |
|---|---|
| `src/collect.ts` | Downloads and saves the news (step 1) |
| `src/group.ts` | Groups stories about the same event: shared key words AND similar meaning |
| `src/embed.ts` | Gets each headline's meaning numbers (embedding) from Workers AI, once |
| `src/fold.ts` | Asks Claude for one Fold and checks it |
| `src/check.ts` | The checks (the app's FactChecker rules) |
| `src/claude.ts` | Talks to Claude: one retry, the 400-a-day cap, token logging |
| `src/make.ts` | Decides which groups to fold, saves them, picks the Daily Fold |
| `src/index.ts` | The API and the 15-minute job |

## Secrets

Secrets are never in the code, in `wrangler.jsonc` or in Git.

- **On Cloudflare** (the live server): run each command and paste the value when asked.
  ```
  npx wrangler secret put ANTHROPIC_API_KEY
  npx wrangler secret put APP_KEY
  npx wrangler secret put ADMIN_KEY
  ```
- **On this Mac** (testing): the same names go in `.dev.vars`, which Git ignores.

`APP_KEY` is what the app sends in the `X-Evenfold-Key` header. `ADMIN_KEY` is what you send in
`X-Evenfold-Admin-Key` to run the job by hand. Make each one a long random value, e.g. from
`openssl rand -hex 24`.

## Testing on this Mac

```
npm run db:migrate:local      # create the tables (once, and after adding a migration)
npm run dev                   # start the server at http://localhost:8787
```
Then, in another Terminal window (with your values from `.dev.vars`):
```
curl -X POST -H "X-Evenfold-Admin-Key: <ADMIN_KEY>" http://localhost:8787/v1/admin/run
curl -H "X-Evenfold-Key: <APP_KEY>" "http://localhost:8787/v1/folds?country=gb"
curl -H "X-Evenfold-Key: <APP_KEY>" http://localhost:8787/v1/health
```
`FOLD_COUNTRIES=gb` in `.dev.vars` limits testing to the UK.

## Going live

```
npx wrangler login              # once
npx wrangler d1 create evenfold # once; put the database_id it prints into wrangler.jsonc
npm run db:migrate:remote       # create the tables on Cloudflare
npm run deploy
```
