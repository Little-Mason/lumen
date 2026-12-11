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

## 7. Status (last recorded 2026-12-11, repo `main` @ `5c66eeb`)

W1 ✅ (including container health gate), W2 ✅, W3 ✅, W4 code ✅, CI/CD ✅. 102 unit tests and 12 E2E tests green; CI run `44902056386` and Deploy run `44902397865` both succeeded. Container health was verified on a real pgvector stack: healthy with the DB up, `/api/health` returning 503 and the probe exiting 1 with the DB down, healthy again after recovery.

**Remaining work — all W4 non-code items:**

1. Real production deploy (needs a domain and repo secrets; until then CD only publishes container images — JihuLab project registry, with the GHCR reference path on GitHub).
2. Two technical articles published on Lumen itself (architecture choices, RAG pitfalls).
3. Demo video and screenshots; README link to the live site.
4. Real online metrics in `docs/INTERVIEW.md`.
5. One production failed-healthcheck / rollback drill.

**2026-12-11 increment:** the CI chain was ported from GitHub Actions to JihuLab hosted runners and is fully green (pipeline #5847925, four stages, 28:55); the domestic-mirror strategy is documented in `docs/CI-CD.md` §2. A `publish` stage now promotes the `:sha-<commit>` artifact to `:latest` (build once, promote by tag, no second build). GitHub remains the public mirror plus the `deploy.yml` reference implementation. All five W4 non-code items above are still outstanding.

**Production audit findings (2026-11-22, detailed in `docs/PRODUCTION-DEPLOY-GUIDE.md`):** three code-level blockers must be fixed before going live — `NEXT_PUBLIC_SITE_URL` is inlined at build time and `Dockerfile:19` hardcodes `http://localhost:3000`, so sitemap/RSS/OG point at localhost; `deploy.yml` has no platform deploy step (only commented hints), so the post-deploy health check probes the old version; `SENTRY_DSN` is declared but no `@sentry/*` SDK is installed. CD also runs migrations from a GitHub-hosted runner, so a private database needs a managed Postgres, a one-shot migrate image, or a self-hosted runner — the standalone image contains no Prisma CLI.

Recommended host: a Hong Kong / Singapore 2C4G VPS with Cloudflare, the GHCR image and `docker compose` — no ICP filing, near-zero budget, and the clearest CI/CD story for interviews. Vercel Hobby is non-commercial only, which conflicts with monetised self-media.

> Note: this status section is a snapshot, not a live dashboard. Check the git log and CI runs before relying on it.
