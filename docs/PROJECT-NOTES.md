# Project notes — why Lumen exists

> This file is the repo-level copy of the project's durable context. It records goals,
> constraints and decisions that are **not** obvious from the code, so a contributor (or
> a future session) can tell what the project is for and what "finished" actually means.
>
> Source: WorkBuddy workspace memory (`MEMORY.md` plus daily logs), reconciled **2026-11-29**.
> When goals or constraints change, update this file and the workspace memory together.
> Machine-specific details are marked as such and are not architecture rules.

## 1. Founding goals (verbatim, 2026-11-19)

The project was opened with four short-term personal goals:

> 1. 学习英语备考雅思，目标四个月左右冲刺到7.5分，目前6.0
> 2. 每日锻炼和饮食控制减脂
> 3. 打算写一本小说看看能不能赚点外快，目标是过年前写满60章
> 4. 开发一个个人完整的项目，包含完整的前后端和CI/CD流程等，以及AI相关技能的普及和接入，用于做自媒体以及后面面试全栈的经历，计划一个月内完成。

English gloss: (1) IELTS 6.0 → 7.5 in roughly four months; (2) daily exercise and diet control for fat loss; (3) a 60-chapter novel before Chinese New Year (2027-02-06); (4) **a complete personal full-stack project with frontend, backend, CI/CD and AI integration, finished within one month, used both for self-media publishing and as interview evidence for full-stack roles.**

Goals 1–3 are tracked separately in a personal check-in sheet, not in this repository. Goal 4 **is** this project.

The timeline agreed on day one:

| Phase | Window | Focus |
| --- | --- | --- |
| A | 2026-11-19 → 2026-12-19 | Project-first, ~6 h/day |
| B | → 2027-02-06 | Novel-first |
| C | → ~2027-03-20 | IELTS sprint |

**Project deadline: 2026-12-19.** W4 runs 12/10–12/19 and is about shipping and packaging, not new features.

## 2. Lumen's own goal (`ARCHITECTURE.md` §1)

> 一个月内交付可上线、可演示、可讲清楚的个人全栈项目，同时是真实自媒体的发布端。

Constraints: one developer, four weeks, near-zero budget, and every choice must be defensible in an interview. Priority order is **deliverable > scalable > peak performance**. Explicit non-goals: multi-tenant SaaS, realtime collaboration, million-QPS systems, microservices. Two areas where complexity is deliberate and worth explaining: **AI orchestration** and **the engineering pipeline**.

## 3. Definition of done for goal 4

- Full frontend **and** backend, not a mock: writing desk, public site, authentication, AI workbench, RAG, usage and calendar dashboards.
- A real CI → CD chain: lint / typecheck / schema validation / unit tests / build / E2E / image → JihuLab container registry → promotion to `latest` → migration → health check → rollback story.
- AI genuinely integrated: streaming, prompt-injection defence, chunking → embeddings → pgvector retrieval with citations, cost and latency accounting.
- Demonstrable and explainable: a live URL, a README a stranger can run in five minutes, real metrics in `docs/INTERVIEW.md`, and two technical articles published **on Lumen itself**.

**Guiding rule for every next step:** prefer work that produces something a stranger can see or a CI job can verify. If a week produces no external deliverable, the time went into refactoring — course-correct.

## 4. Durable invariants (do not break)

- `src/app/` renders and orchestrates only; business logic lives in `src/server/services/`. UI never touches Prisma directly.
- Every AI call goes through `ai.service` — otherwise caching, rate limiting and `AiJob` accounting leak.
- Server secrets never go into `NEXT_PUBLIC_*`. `AI_PROVIDER=mock` is the default (zero keys, zero tokens); production must use `openai-compatible`.
- `CREATE EXTENSION vector` stays in `prisma/sql/000_extensions.sql`, never inside a migration (it needs superuser). Chain: `000 → migrate deploy → 001`.
- Migrations must stay forward-compatible: schema changes are additive so the app can be rolled back without breaking the database.
- CI/CD platform (decided 2026-12-01): build and deploy run on 极狐 GitLab SaaS (JihuLab.com), not GitHub Actions. GitHub is retained as a public mirror. The `ci.yml` / `deploy.yml` workflows remain the reference implementation until `.gitlab-ci.yml` replaces them.

## 5. Local environment notes (author's machine, not architecture rules)

- CI truth is JihuLab.com hosted runners (`.gitlab-ci.yml`); GitHub Actions is the public-mirror run and the reference implementation for the deploy workflow. Local Windows `npm run build` can hit `.next/trace` EPERM; use `NEXT_DIST_DIR` with a pre-created empty `trace`, then `git restore tsconfig.json`.
- Native PostgreSQL 16 occupies port **5432**; do not `docker compose up -d` for the whole stack. Start Redis only via `docker compose up -d redis`. Dev server runs at `http://localhost:3000`.
- Sandbox bulk-delete guard: never let Next clean `.next` in place. `mv .next /d/workspace/_lumen-stale/next-*`, then restart. Playwright CDN is blocked — use local Chrome via a temporary config and delete it afterwards.
- Repository: `git@github.com:Little-Mason/lumen.git`, branch `main`, SSH over `ssh.github.com:443`.

## 6. Closed side quests — not part of the current goal

Do not spend active context on these again unless the user reopens them: Docker Desktop / WSL2 / CBS `pending.xml` / HypervisorPlatform / registry-mirror repair (done, engine healthy); VS Code installation; `daily-checkin.html` (done, a separate personal-planning tool); IELTS / fat-loss / novel tracking (goals 1–3, tracked in the check-in sheet).

## 7. Status (last recorded 2026-12-15, repo `main` @ `46692ff`)

W1 ✅, W2 ✅, W3 ✅, W4 code ✅, CI/CD ✅. 102 unit tests green; 12 E2E tests retained and passing in the last full run, but the CI job is now parked behind `RUN_E2E=true` to avoid the 15+ min Playwright dependency install. Container health was verified on a real pgvector stack (healthy with DB up, 503 + probe exit 1 with DB down, healthy again after recovery).

**Live site:** `http://47.107.176.75:8080` on an Aliyun ECS (2 vCPU / 2 GiB). `/api/health` returns `200 {"status":"ok","db":"up","version":"0.1.0"}`. Runtime: `SITE_URL=http://47.107.176.75:8080`, `COOKIE_SECURE=false`, `AI_PROVIDER=mock`, HTTP only (no domain/HTTPS). Deployed build `hhLKorHxLN2jDxmnLjwZt` — source-identical to current `main` (all later commits touched only tests / CI / docs). Full topology, paths, commands and credential retrieval: `docs/SHARED-ENV.md`.

**2026-12-15 increments:**
- CI default is four stages — `quality → build → image → publish`; `e2e` only runs when the pipeline variable `RUN_E2E=true` is set. Green on `46692ff`; historical full runs #5847925 (four stages, 28:55) and #5868357 (five stages, 34:30).
- The `e2e` failure introduced by the password-visibility toggle (`2fce7dc`) was fixed at `39fd1a9` (`getByLabel('密码', { exact: true })` in four specs).
- Daily PostgreSQL backup installed on the VPS: `/usr/local/sbin/lumen-backup.sh` + `lumen-backup.timer` at 03:30, custom-format dump with 14-day retention to `/var/backups/lumen`; restore drill passed (pgvector 0.8.7, all table counts matched). Not yet offsite.
- Deployment is **manual**: scp source to `/opt/lumen` + on-server `npm run build` per `docs/SHARED-ENV.md` §6.2. A green pipeline publishes an image but does not update the VPS.

**Completed after the above snapshot:**
- Two technical articles published on the live site (`docs/articles/` sources): architecture decisions and RAG pitfalls. Create + publish went through the real API, so `safeReindex` cut 37 chunks (21 + 16) and RAG now answers with citations from them. Demo video + 10 screenshots in `docs/demo/`, recorded 2026-12-15 against the live site.

**Auto-deploy done (2026-12-15):** `.gitlab-ci.yml` has a `deploy-vps` stage after `publish`; it syncs a source tarball over SSH, rebuilds on the VPS with a `.next` snapshot rollback, restarts systemd and polls `/api/health`. The CI-only deploy key is authorized on the VPS; skip-safe on missing variables. Full recipe and the three CI variables are in `docs/SHARED-ENV.md` §6.4; verified end-to-end from this machine (BUILD_ID `TC5S7ja_GZba97XJ5USH3`).

**Remaining work:**
1. Domain + HTTPS — **deferred by user on 2026-12-15 (budget); do not spend effort here yet.**
2. Real AI provider (API keys in `/opt/lumen/.env`; production is still `mock`).
3. Real online metrics in `docs/INTERVIEW.md` (needs real visits/LCP; no access logs or RUM yet — don't fabricate).
4. Sentry SDK (DSN declared, no `@sentry/*` installed); offsite backup copy.

> Website login password was reset on 2026-12-15 via `docs/SHARED-ENV.md` §7.1; the plaintext is held by the owner and never written to the repo.

**Historical audit note (2026-11-22):** `deploy.yml` still has no platform deploy step, and `SENTRY_DSN` has no SDK; the standalone image has no Prisma CLI, so migrations run as a one-off step. The build-time `NEXT_PUBLIC_SITE_URL` blocker was resolved at `62e1cc4` via runtime `src/lib/site-url.ts`. Details in `docs/PRODUCTION-DEPLOY-GUIDE.md`.

> Note: this status section is a snapshot, not a live dashboard. Check the git log and CI runs before relying on it.
