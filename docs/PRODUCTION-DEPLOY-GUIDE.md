# Lumen 生产环境部署教程

> 适用版本：`main` @ `d6bfeaf`（2026-11-22）；项目截止日 2026-12-19。  
> 本文基于仓库真实代码与工作流整理：`package.json`、`next.config.mjs`、`Dockerfile`、`docker-compose.yml`、`src/lib/env.ts`、`.env.example`、`.github/workflows/{ci,deploy}.yml`、`prisma/sql/*.sql`。  
> 与 `docs/DEPLOYMENT.md` 的关系：那份是「本地 + 部署规范速查」，本文是「从 0 到上线的完整决策与执行手册」。定价与免费额度核对于 2026-11-22，**下单前请以官方定价页复核**。
>
> **2026-12-11 说明**：本文走的是 GitHub Actions / GHCR 这条**参考实现**的上线路径。当前 CI 主链路已迁到极狐 GitLab（`.gitlab-ci.yml`，流水线 #5847925 四阶段全绿 28:55，另有 `publish` 阶段把 `:sha-<commit>` 晋级为 `latest`）。若改从极狐 GitLab 容器镜像仓库取镜像，把文中的 `ghcr.io/little-mason/lumen` 换成 `$CI_REGISTRY_IMAGE`，并在 VPS 上用部署令牌登录 `$CI_REGISTRY` 即可；迁移、健康检查与回滚步骤不变。详见 `docs/CI-CD.md`。

---

## 0. 结论先行

**推荐主方案（与项目目标最匹配）**：中国香港 / 新加坡 VPS（2C4G 起）＋ Cloudflare DNS/HTTPS ＋ GHCR 预构建镜像 ＋ `docker compose` ＋ GitHub Actions SSH 发布。  
理由：项目本身就是 `output: 'standalone'` 的容器化 Next.js，CI 已经在推 GHCR 镜像；VPS 路线让「CI → 镜像 → 迁移 → 发布 → 健康检查 → 回滚」这条链路完全可见、可复现，正好是面试里最值得讲的部分；免 ICP 备案，国内访问可用；首年成本可压到百元级。

**上线前有 3 个必须先修的代码问题**（详见 §3），否则线上会出现「页面能开、SEO 全是 localhost、AI 一直是假的」这类静默故障：

1. `NEXT_PUBLIC_SITE_URL` 在**构建期**被内联，`Dockerfile` 里写死 `http://localhost:3000`，运行时改环境变量无效 → sitemap / RSS / OG 全部指向 localhost。
2. `.github/workflows/deploy.yml` **没有真正的平台发布步骤**，目前只推 GHCR 镜像 + 跑迁移 + 探活，线上服务不会自动更新。
3. `AI_PROVIDER` 默认 `mock`，生产不显式切 `openai-compatible`，线上写作助手会一直返回假内容且不报错。

另外：`SENTRY_DSN` 只是声明了变量，**仓库里没有安装任何 Sentry SDK**（`package.json` 无 `@sentry/*`），`docs/DEPLOYMENT.md` 里「Sentry 能收到一条测试错误」这条检查项目前无法完成。

---

## 1. 需要先确认的关键信息

按用户目标（自媒体 + 全栈面试 + 近零预算 + 2026-12-19 交付）逐项核对。未确认时，按「默认假设」列执行，不阻塞后续步骤。

| #   | 需要确认的问题                                                     | 为什么影响选型                                                                                       | 未确认时的默认假设                                                            |
| --- | ----------------------------------------------------------- | --------------------------------------------------------------------------------------------- | -------------------------------------------------------------------- |
| Q1  | 是否已有域名？准备用哪个？主要读者在中国内地还是海外？                                 | 决定服务器地域、是否要 ICP 备案、`NEXT_PUBLIC_SITE_URL` 的值                                                  | 尚无域名，读者主要在国内 → 选香港/新加坡节点，不备案；先用平台子域名跑通，再绑域名                          |
| Q2  | 自媒体是否会有商业化（广告、付费、带货、接单）？                                    | **Vercel Hobby 明确禁止商业用途**，一旦变现必须升级 Pro（$20/席/月）或换平台                                           | 按「可能商业化」处理，不把 Hobby 当作长期生产方案                                         |
| Q3  | 是否有可用的境外支付（Visa/Master/PayPal）？每月可接受多少预算？                   | Vercel / Railway / Fly / Hetzner 均需境外支付；国内云可支付宝/微信                                            | 按「无境外卡 + 预算 ≤ ¥30/月」设计，优先国内云香港节点                                     |
| Q4  | 是否已有云服务器 / 云账号 / 新用户优惠资格？                                   | 国内云新人首单价与续费价差 3–10 倍，直接决定首年成本                                                                 | 按「新用户可买首单优惠」估算                                                       |
| Q5  | 真实 AI 模型密钥是否就绪？DeepSeek chat + OpenAI embedding 是否都能从服务器访问？ | 内地服务器访问 `api.openai.com` 可能不通；改用硅基流动 bge-m3 则 embedding 维度从 1536 变 1024，要改 schema/SQL/索引并重建向量 | 用香港节点 + DeepSeek + `text-embedding-3-small`（1536 维），**第一次发布内容前定死维度** |
| Q6  | 数据库用托管 Postgres 还是 VPS 内自托管？                                | 托管 PG 让 GitHub Actions 能直接跑迁移但免费版无备份；自托管免费且快，但迁移链路和备份要自己搭                                     | 自托管 `pgvector/pgvector:pg16` + 每日 `pg_dump`（§6 给出两种迁移方案）             |
| Q7  | 是否会跑多实例 / Serverless？                                       | 不配 `REDIS_URL` 时限流降级为进程内计数，多实例会各自计数；月度预算仍以 `AiJob` 汇总，跨实例一致                                   | 单实例 → 可先不接 Redis；若上 Vercel 则接 Upstash 免费版                            |
| Q8  | 是否已有 Sentry / 错误监控账号？是否愿意加 SDK？                             | 目前只有变量占位，没有采集端                                                                                | 先靠平台日志 + `/api/health` 探活，后续补 `@sentry/nextjs`                       |
| Q9  | 能否修改 DNS（A / CNAME / 证书）？                                   | 自定义域名 + HTTPS 是交付验收项                                                                          | 可以，用 Cloudflare 托管 DNS                                               |
| Q10 | 12/19 前能留给备案的时间？                                            | 内地节点必须 ICP 备案（约 5–20 工作日）+ 公安备案（ICP 后 30 日内）                                                  | 不留备案时间 → 直接排除内地节点                                                    |

---

## 2. 项目技术栈与构建形态（决定能部署到哪）

### 2.1 事实清单

| 维度    | 实际值                                                                                                                                   | 部署含义                                                                                  |
| ----- | ------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| 框架    | Next.js 15 App Router、React 19、TS 5.7、Tailwind 3；`engines.node >= 22`                                                                 | Node 22 是硬要求；Serverless 平台需选 Node 22 运行时                                              |
| 构建    | `npm run build` = `prisma generate && next build`；`next.config.mjs` 设 `output: 'standalone'`                                          | 产物是 `.next/standalone/server.js`，**天然适合容器**；Vercel 从源码构建，standalone 对其基本无用            |
| 数据库   | Prisma 6 + PostgreSQL 16 + `pgvector`；`ContentChunk.embedding` 为 `Unsupported("vector(1536)")`，HNSW 索引在 `prisma/sql/001_pgvector.sql` | **必须**是允许 `CREATE EXTENSION vector` 的 Postgres；SQLite / MySQL / 普通 Serverless DB 全部不行 |
| 迁移链   | `000_extensions.sql`（建扩展，需管理员权限）→ `prisma migrate deploy` → `001_pgvector.sql`（HNSW 索引），顺序不可换                                         | 托管 PG 常需在 SQL 编辑器手工建一次扩展；CD 里的这一步可能因权限 42501 失败                                       |
| 认证    | `jose` JWT + httpOnly Cookie；middleware 走 Edge Runtime 只校验签名；Cookie `secure: NODE_ENV === 'production'`                               | 必须 `NODE_ENV=production` + HTTPS，否则 Secure Cookie 不生效                                 |
| AI    | Vercel AI SDK；SSE 流式；`ai.service` 统一入口；mock / openai-compatible 双 provider；`AiJob` 记账；预算熔断                                            | 需要能保持长连接的 Node 进程；Serverless 要确认流式与超时                                                 |
| 缓存/限流 | `ioredis` 可选，未配 `REDIS_URL` 自动降级进程内计数                                                                                                 | 单实例零依赖；多实例必须共享 Redis                                                                  |
| 容器    | 多阶段 `Dockerfile`，非 root `nextjs` 用户，`EXPOSE 3000`，`HEALTHCHECK` 调 `node healthcheck.mjs`                                              | 平台需支持自定义镜像、自定义健康检查路径、注入运行时环境变量                                                        |
| 健康探针  | `GET /api/health` → DB 通 `200 {"status":"ok","db":"up"}`；DB 断 `503 {"status":"degraded"}`                                             | 可直接用作平台 health check / 负载均衡探活 / 回滚判据                                                  |
| CI    | GitHub Actions：quality → build → e2e(pgvector service) → image(main)；102 单测 / 12 E2E                                                  | 主分支全绿才允许发布                                                                            |
| CD    | `workflow_run` 触发；推 `ghcr.io/little-mason/lumen:sha-<sha>` 与 `:latest`；跑迁移；轮询 `${{ vars.APP_URL }}/api/health`                        | **缺平台发布动作**；`DATABASE_URL` / `vars.APP_URL` 为空时只推镜像                                   |
| 安全    | `.dockerignore` 排除 `.env*`；构建期用占位 `AUTH_SECRET`；`src/lib/env.ts` 用 Zod 启动即校验                                                          | 密钥只在运行时注入，不进镜像层；`AUTH_SECRET < 16 位` 会让应用直接启动失败（fail-fast，好事）                         |

### 2.2 部署形态的硬约束

- **不能纯静态托管**：全站 Route Handler 均为 `force-dynamic`，有数据库写入、认证、SSE、RAG。GitHub Pages / Netlify 静态站 / Cloudflare Pages 不适用；Cloudflare Workers 也不适合（Prisma + TCP Postgres + Node 生态）。
- **要么长期进程，要么支持流的 Serverless**：AI 流式输出与 pgvector 查询都更适合常驻 Node 进程。
- **数据库必须持久且有备份**：免费托管 PG 大多「暂停 / 无备份 / 30 天过期」，与「自媒体发布端」定位冲突。
- **构建期与运行期变量要分清**：`NEXT_PUBLIC_*` 构建期内联，其余服务端变量运行时读取（见 §3.1）。

---

## 3. 上线前必须修的 7 个问题

### G1（阻断）`NEXT_PUBLIC_SITE_URL` 被构建期内联

`src/app/layout.tsx:9`、`sitemap.xml/route.ts:26`、`rss.xml/route.ts:24` 直接读 `process.env.NEXT_PUBLIC_SITE_URL`。Next.js 会在 `next build` 时把 `NEXT_PUBLIC_*` 内联进产物，`Dockerfile:19` 又把它写死成 `http://localhost:3000`；`docker-compose.yml:44` 运行时设的 `http://localhost:3100` 同样不会生效。

**修复方案 A（推荐，一劳永逸）**：改用仅服务端、运行时读取的变量 `SITE_URL`。三处替换为：

```ts
const siteUrl = (process.env.SITE_URL ?? 'http://localhost:3000').replace(/\/$/, '');
```

`layout.tsx` 用 `metadataBase: new URL(siteUrl)`；`sitemap.xml` / `rss.xml` 用 `siteUrl` 作为 `base`。`src/lib/env.ts` 里同步加 `SITE_URL: z.string().url().default('http://localhost:3000')`，删掉未使用的 `publicEnv`。之后在生产环境注入 `SITE_URL=https://你的域名` 即可，镜像不用重建。

**修复方案 B（最小改动）**：把域名做成构建参数，每个环境重新构建镜像：

```dockerfile
ARG NEXT_PUBLIC_SITE_URL=http://localhost:3000
RUN DATABASE_URL="..." AUTH_SECRET="..." \
    NEXT_PUBLIC_SITE_URL="$NEXT_PUBLIC_SITE_URL" npm run build
```

缺点：换域名要重建镜像，且密钥仍应只在运行时注入。

|   |   |   |
| - | - | - |

> 验收：`curl -s https://域名/sitemap.xml | head` 与 `curl -s https://域名/rss.xml | head` 里的地址必须是正式域名。

### G2（阻断）CD 没有发布动作

`deploy.yml` 第 82–84 行只是注释。`steps.config.outputs.ready` 为 true 时会跑迁移和探活，但**没有任何一步把新镜像部署到平台**，探活探的是旧版本。必须按所选平台补一步（§6.4 给出 VPS 的 SSH 发布示例，§6.5 给出 Vercel / Railway 示例）。

### G3（阻断）`AI_PROVIDER=mock` 静默上线

`src/lib/env.ts:25` 默认 `mock`。生产环境必须显式设 `AI_PROVIDER=openai-compatible`，并配 `AI_BASE_URL` / `AI_API_KEY` / `AI_MODEL` / `EMBEDDING_BASE_URL` / `EMBEDDING_API_KEY` / `EMBEDDING_MODEL`。否则 `/dashboard/ai` 会显示 mock 横幅，但公开站和用量看板看起来「一切正常」。

> 验收：真实发一次 AI 请求后，`/dashboard/usage` 出现非 0 的 cost 与 token，且 `AiJob` 有记录。

### G4 种子账号是公开默认口令

`prisma/seed.ts` 默认 `owner@lumen.local / change-me-123`。**生产库不要跑默认 seed**。正确做法：部署完成后立刻访问 `/register` 注册第一个账号（代码里首个账号自动为 `OWNER` 且无需邀请码），随后设置强随机 `AUTH_INVITE_CODE` 控制后续注册。若必须 seed，用 `SEED_OWNER_EMAIL` / `SEED_OWNER_PASSWORD` 覆盖并立即改密。

### G5 embedding 维度锁定

当前 `vector(1536)` + `EMBEDDING_DIM=1536` + HNSW 索引三者绑定。若因网络原因改用国内 bge-m3（1024 维），需同步改 `schema.prisma` 列类型、`001_pgvector.sql`、`EMBEDDING_DIM`，并清空 `ContentChunk` 全量重建切片。**在第一次发布内容之前决定**，否则要重跑全库索引。

### G6 错误监控只有变量、没有 SDK

`SENTRY_DSN` 在 `env.ts` 声明但代码未使用。二选一：安装 `@sentry/nextjs` 并接入；或明确改用平台日志 / 日志投递（Render Log Drains、VPS 上 `docker logs` + 外部告警），并把 `docs/DEPLOYMENT.md` 的检查单改成「能收到一条测试告警」。Sentry 免费版约 5,000 errors/月，个人站够用。

### G7 迁移链路与数据库可达性

`deploy.yml` 的 `prisma db execute` / `migrate deploy` 在 **GitHub 托管 runner** 上执行，要求生产 `DATABASE_URL` 能从公网访问。若 VPS 上数据库不暴露端口，这一步会超时。三种解法见 §6.3。另外，生产镜像是 standalone 精简产物，**不含 Prisma CLI**，不要在容器里直接 `npx prisma`。

---

## 4. 上线前配置与检查清单

### 4.1 环境变量（按注入时机分）

| 变量                                        | 时机       | 生产取值 / 校验                                                                                     |
| ----------------------------------------- | -------- | --------------------------------------------------------------------------------------------- |
| `DATABASE_URL`                            | 运行时 + CD | 生产 PG 连接串；托管 PG 用带 `?sslmode=require` 的直连串给迁移、池化串给应用（Neon 用 `-pooler` 主机 + `?pgbouncer=true`） |
| `AUTH_SECRET`                             | 运行时      | `openssl rand -base64 32`，≥16 位；**不要复用 CI 占位值**；更换即全员掉线                                       |
| `AUTH_COOKIE_NAME`                        | 运行时      | 默认 `lumen_session`，可不动                                                                        |
| `AUTH_INVITE_CODE`                        | 运行时      | 首个 OWNER 建好后设强随机值；留空 = 只允许一个账号                                                                |
| `AI_PROVIDER`                             | 运行时      | **必须为 `openai-compatible`**                                                                   |
| `AI_BASE_URL` / `AI_API_KEY` / `AI_MODEL` | 运行时      | DeepSeek 路径要带 `/v1`；密钥只放平台 Secret / 服务器 `.env`（chmod 600）                                     |
| `EMBEDDING_*` / `EMBEDDING_DIM`           | 运行时      | 与 `vector(N)` 一致，见 G5                                                                         |
| `AI_RATE_LIMIT_PER_MIN`                   | 运行时      | 默认 20；公开站建议 5–10                                                                              |
| `AI_MONTHLY_BUDGET_CENTS`                 | 运行时      | 默认 `3000` = **$30/月封顶**；按预算改，熔断按 `AiJob.costCents` 月度汇总                                       |
| `REDIS_URL`                               | 运行时      | 多实例必填；单实例可留空                                                                                  |
| `SENTRY_DSN`                              | 运行时      | 装了 SDK 才有意义（G6）                                                                               |
| `SITE_URL` / `NEXT_PUBLIC_SITE_URL`       | **构建期**  | 修复 G1 后改为运行时 `SITE_URL`；值必须是 `https://正式域名`，无尾斜杠                                              |
| `NODE_ENV`                                | 运行时      | `production`（Dockerfile 已设；非容器平台需确认，影响 Secure Cookie）                                         |
| `PORT` / `HOSTNAME`                       | 运行时      | 容器 `3000` / `0.0.0.0`；Cloud Run 会注入 `PORT=8080`，需显式声明容器端口 3000                                |
| GitHub `vars.APP_URL`                     | CD       | 生产域名，供发布后探活                                                                                   |
| GitHub `secrets.*`                        | CD       | `DATABASE_URL`、`AUTH_SECRET`、`AI_API_KEY`、`EMBEDDING_API_KEY`、平台 token 或 SSH 私钥               |

**禁止**：任何服务端密钥放进 `NEXT_PUBLIC_*`；把 `.env` 提交进仓库或打进镜像；在日志里打印完整连接串。

### 4.2 基础设施检查

- [ ] Postgres 16 + `pgvector`，`CREATE EXTENSION vector` 已成功（`SELECT extname FROM pg_extension;`）
- [ ] 迁移链按 `000 → migrate deploy → 001` 跑完，`\d "ContentChunk"` 能看到 `embedding` 列，`\d content_chunk_embedding_hnsw` 能看到 HNSW 索引
- [ ] 数据库有自动备份（自托管：`pg_dump` cron；托管：确认免费版是否含备份，**Neon Free 只有 6 小时回滚窗口，Supabase Free 无备份**），并做过一次恢复演练
- [ ] 容器/平台健康检查指向 `/api/health`，失败会触发重启或告警，不会「假装健康」
- [ ] 只暴露 80/443；数据库端口不对公网开放（除非为 CD 迁移临时放通并限制来源）
- [ ] HTTPS 证书自动续期；`http → https` 跳转；`Secure; HttpOnly; SameSite=Lax` Cookie 生效
- [ ] 平台内存 ≥ 2 GB（Next standalone + Postgres + Redis 同机建议 4 GB）；`dmesg` 无 OOM
- [ ] 镜像以 `sha-<commit>` 定版，保留上一个可回滚 tag

### 4.3 安全与业务检查

- [ ] 生产 `AUTH_SECRET` 非占位值；首个 OWNER 账号已注册；邀请码已设置
- [ ] AI 限流与预算上限生效（可临时把 `AI_MONTHLY_BUDGET_CENTS` 调小验证 `BUDGET_EXCEEDED`）
- [ ] 日志不含 API Key / 完整数据库 URL；`next.config.mjs` 的安全响应头已生效
- [ ] `sitemap.xml` / `rss.xml` / OG 绝对地址是正式域名（G1 的直接验收）
- [ ] 匿名窗口能读已发布文章，未登录访问 `/dashboard` 会 307 跳登录
- [ ] `/dashboard/ai` 不显示 mock 横幅；RAG 回答只引用库内片段

### 4.4 可观测与回滚

- [ ] `/api/health` 纳入外部拨测（连失败 3 次告警）
- [ ] AI 日成本 / 失败率可在 `/dashboard/usage` 查看；`AiJob` 有真实写入
- [ ] 错误上报或平台日志能收到一条测试事件
- [ ] 有一次「发布失败 → 健康检查失败 → 回滚到上一个 `sha-` tag → 恢复 healthy」的演练记录

---

## 5. 线上托管 / 服务器方案对比

### 5.1 四类可行方案

| 类别                        | 代表                                                                | 免费额度                                                                                                                                                                                                    | 付费起步                                                                                                                               | 最适合的场景                            | 主要限制                                                                                                                   | 对 Lumen 的注意事项                                                                                                                                                |
| ------------------------- | ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------- | --------------------------------- | ---------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| **A. Serverless Next 原生** | Vercel + Neon/Supabase PG + Upstash                               | Vercel Hobby $0：100 GB 出向、1M 函数调用、4 CPU-h、300s 函数上限、100 次部署/天；Neon Free 约 0.5–1 GB / 100 CU-h、5 分钟空闲缩容到 0；Supabase Free 500 MB、2 项目、7 天无活动暂停                                                            | Vercel Pro $20/席/月；Neon Launch 约 $19/月；Supabase Pro 约 $25/月                                                                        | 海外读者、需要 PR 预览、想最快拿到可分享链接、纯个人非商业演示 | **Hobby 明确禁止商业用途**；无内置 DB；Neon Free 只有 6 小时恢复窗口、Supabase Free 无备份；Serverless 需连接池；默认 `*.vercel.app` 在国内访问不稳定（需实测）      | 需在 Neon/Supabase SQL 编辑器先手工 `CREATE EXTENSION vector`；Prisma 用池化连接串并加 `?pgbouncer=true`；SSE 用 Node Runtime；`output:'standalone'` 对 Vercel 无意义，首次构建需验证是否干扰    |
| **B. 容器 PaaS**            | Railway / Render / Fly.io / Cloud Run                             | Railway Free $0（每月 $1 额度）+ 新用户 30 天 $5 试用；Render Free Web 512MB/0.1CPU（15 分钟空闲休眠、约 1 分钟冷启、750 实例小时/月）；Cloud Run 常免 200 万请求/月；**Fly.io 新组织无免费额度**                                                        | Railway Hobby $5/月（含 $5 额度，实际常 $10–20）；Render Web $7/月起、PG 约 $6–19/月；Fly shared-cpu-1x 约 $2/月起但托管 PG 约 $38/月；Cloud SQL PG 约 $10+/月 | 想「镜像即产物」、和本地 Docker 完全一致、链路好讲     | Render **免费 PG 创建 30 天后过期**（再 14 天宽限后删除）、无备份、免费实例无持久化磁盘/SSH；Railway 免费额度不够常驻；Fly 托管 PG 偏贵；Cloud Run 无免费托管 PG、配置复杂      | 直接引用 GHCR 镜像最顺；必须确认该平台 PG 允许 `CREATE EXTENSION vector`（不允许就外接 Neon/Supabase）；Cloud Run 需显式声明 3000 端口；Render 免费档不要放真实数据                                       |
| **C. 单台 VPS / 云服务器**（推荐）  | 腾讯云/阿里云轻量（香港、新加坡）；Hetzner CX23；Oracle Cloud Always Free           | 国内云**无长期免费**，但有新用户首单优惠：2C2G 约 ¥38–99/年、2C4G 约 ¥99–199/年（首单，续费涨价）；境外轻量约 ¥99/年（活动）；Hetzner 无免费；**Oracle Cloud Always Free 有永久免费 ARM VM**（公开资料对配额说法不一：4 OCPU/24GB 或 2 OCPU/12GB，200 GB 块存储、10 TB 出向/月，需核实） | 国内云约 ¥8–90/月；Hetzner CX23 约 €5.49/月（2C4G/40GB/20TB）；Oracle $0                                                                      | 国内读者、要免备案、近零预算、想完全掌控并把 CI→CD 讲清楚  | 自己管备份、证书、监控、安全加固；**内地节点必须 ICP 备案（5–20 工作日）+ 公安备案（ICP 后 30 日内）**；香港/新加坡免备案但国内延迟略高；Oracle 需信用卡验证、ARM 架构、常报容量不足、闲置实例可能被回收 | 2 GB 内存跑 Next+PG+Redis 偏紧，建议 2C4G；用 `docker compose` 起 `pgvector/pgvector:pg16` + 可选 Redis + app；Caddy 自动 HTTPS；GHCR 拉镜像（私有包需在服务器 `docker login ghcr.io` 一次） |
| **D. 不推荐**                | Cloudflare Pages / Netlify 静态 / GitHub Pages / Cloudflare Workers | 有免费静态托管                                                                                                                                                                                                 | —                                                                                                                                  | 纯静态站                              | 无 Node 常驻进程、无法连 TCP Postgres、不支持 Prisma/pgvector/SSE                                                                   | **直接排除**                                                                                                                                                     |


配套免费组件：Cloudflare DNS + CDN + 自动 HTTPS（免费）；Upstash Redis 免费档约 250 MB / 50 万命令每月（Serverless 限流用）；Sentry 免费档约 5,000 errors/月；GitHub Actions 公开仓库免费、私有仓库约 2,000 分钟/月；GHCR 公共镜像免费。**模型 API 费用与托管无关，往往是最大变量**，用 `AI_MONTHLY_BUDGET_CENTS` 卡死。

### 5.2 关键限制速记

- **Vercel Hobby 非商业**：自媒体一旦变现就得升 Pro。这条比带宽数字更重要。
- **Render 免费 PG 会消失**：30 天到期 + 14 天宽限期后删除，且无备份。只能做演示库。
- **Neon / Supabase 免费版没有真正的备份**：Neon 只有 6 小时即时恢复；Supabase 建议自己用 CLI 定期导出。自媒体文章丢了是不可接受的。
- **Serverless 冷启动**：Neon 空闲 5 分钟缩容，首次查询约 500 ms；Supabase 7 天不活跃会暂停需手动恢复。
- **国内合规**：域名指向**中国内地**服务器并对外提供网页服务 → 必须 ICP 备案；指向香港/海外节点 → 不需要备案。备案主体、域名实名信息需一致。
- **网络可达性**：内地节点访问 `api.openai.com` 等境外模型 API 可能不通；用香港节点或换国内可直连的 embedding 服务（注意维度变化，见 G5）。
- **Oracle 免费不是 SLA**：无备份承诺、可能回收闲置实例，不适合作为唯一生产环境。

### 5.3 决策树

```text
读者主要在国内 + 不想备案 + 预算近零
   └─→ C：香港/新加坡 VPS（2C4G）+ Cloudflare + GHCR + compose   ★ 推荐
读者主要在海外 / 要 PR 预览 / 有境外卡 / 项目确定不商业化
   └─→ A：Vercel Hobby（非商业）或 Pro + Neon + Upstash
想让「CI 推镜像 → 平台拉镜像」最直观、能接受 $10–25/月
   └─→ B：Railway（或 Render 付费档）+ 外部 Neon PG
愿意折腾 Linux、追求 $0 永久
   └─→ C 变体：Oracle Cloud Always Free ARM + compose（务必自建异地备份）
```

---

## 6. 从准备、部署到验证上线的步骤

以下以**推荐主方案 C（香港 VPS + GHCR 镜像 + compose）**为主线；§6.6 给出 A / B 的差异步骤。

### 阶段 0 · 决策与采购（约 0.5 天）

1. 回答 §1 的 Q1/Q2/Q3/Q5/Q10。
2. 买域名（`.com` 约 ¥60–100/年），托管到 Cloudflare。
3. 买香港/新加坡轻量服务器，**2 核 4 GB 起**（2 GB 容易在 Next 构建或 PG 建 HNSW 索引时 OOM），镜像选 Ubuntu 22.04 + Docker 预装。
4. 安全组只放 22（限自己的 IP）、80、443；创建 SSH 密钥对，私钥留给 GitHub Secrets。

### 阶段 1 · 修代码（约 0.5 天，必须做）

- 按 §3 修 G1（`SITE_URL`）、G2（补发布步骤）、G3（生产 env 切真模型）、G4（不跑默认 seed）、G6（装 Sentry 或改检查单）。
- 本地跑完整门禁后提交：

```bash
npm run lint && npm run typecheck && npm run db:validate && npm test
npm run build
npm run test:e2e          # 需要本地 pgvector + Redis
git push origin main      # 等 CI 四个 job 全绿
```

- 确认 GHCR 已产出 `ghcr.io/little-mason/lumen:sha-<commit>`；若包是私有的，在服务器执行一次 `docker login ghcr.io -u <GitHub用户名> -p <read:packages PAT>`，或在 GitHub 把 package 设为 public。

### 阶段 2 · 配置生产环境（约 0.5 天）

在服务器建 `/opt/lumen`，写入**只含运行时变量**的 `.env`（`chmod 600`，绝不提交）：

```bash
sudo mkdir -p /opt/lumen && cd /opt/lumen
# 生成密钥
openssl rand -base64 32        # → AUTH_SECRET
openssl rand -hex 16           # → AUTH_INVITE_CODE / POSTGRES_PASSWORD
```

`.env` 示例（值换成真实值）：

```dotenv
POSTGRES_PASSWORD=<强随机密码>
DATABASE_URL=postgresql://lumen:<强随机密码>@db:5432/lumen?schema=public
REDIS_URL=redis://redis:6379
AUTH_SECRET=<openssl rand -base64 32>
AUTH_COOKIE_NAME=lumen_session
AUTH_INVITE_CODE=<留空，等首个 OWNER 注册后再填>
AI_PROVIDER=openai-compatible
AI_BASE_URL=https://api.deepseek.com/v1
AI_API_KEY=<key>
AI_MODEL=deepseek-chat
EMBEDDING_BASE_URL=https://api.openai.com/v1
EMBEDDING_API_KEY=<key>
EMBEDDING_MODEL=text-embedding-3-small
EMBEDDING_DIM=1536
AI_RATE_LIMIT_PER_MIN=10
AI_MONTHLY_BUDGET_CENTS=3000
SITE_URL=https://example.com
LUMEN_IMAGE=ghcr.io/little-mason/lumen:latest
```

新建 `/opt/lumen/docker-compose.prod.yml`（**数据库不映射宿主端口**）：

```yaml
services:
  db:
    image: pgvector/pgvector:pg16
    restart: unless-stopped
    environment:
      POSTGRES_USER: lumen
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
      POSTGRES_DB: lumen
    volumes:
      - pgdata:/var/lib/postgresql/data
    healthcheck:
      test: ['CMD-SHELL', 'pg_isready -U lumen -d lumen']
      interval: 5s
      timeout: 3s
      retries: 10

  redis:
    image: redis:7-alpine
    restart: unless-stopped
    command: ['redis-server', '--appendonly', 'yes']
    volumes:
      - redisdata:/data

  app:
    image: ${LUMEN_IMAGE:-ghcr.io/little-mason/lumen:latest}
    restart: unless-stopped
    env_file: .env
    environment:
      NODE_ENV: production
      PORT: '3000'
      HOSTNAME: '0.0.0.0'
    ports:
      - '127.0.0.1:3000:3000'
    depends_on:
      db:
        condition: service_healthy
      redis:
        condition: service_started
    healthcheck:
      test: ['CMD', 'node', 'healthcheck.mjs']
      interval: 30s
      timeout: 5s
      start_period: 30s
      retries: 3

volumes:
  pgdata:
  redisdata:
```

Caddy 反代（`/opt/lumen/Caddyfile`，自动申请并续期证书）：

```caddyfile
example.com {
    encode zstd gzip
    reverse_proxy 127.0.0.1:3000
}
```

> SSE 流式输出若出现缓冲/卡顿，把 `reverse_proxy` 改成 `reverse_proxy 127.0.0.1:3000 { flush_interval -1 }`。

Cloudflare DNS：A 记录 `example.com → 服务器 IP`，代理状态先设 **DNS only** 等证书签发成功，再按需开启橙云代理。

### 阶段 3 · 迁移链路（三选一）

当前 `deploy.yml` 在 GitHub runner 上跑 `000_extensions.sql → migrate deploy → 001_pgvector.sql`，所以生产库必须能被 GitHub 访问。

- **方案 1（改代码最少）**：数据库用托管 Neon/Supabase（外网可达 + `sslmode=require`），CD 原样可用。代价：免费版无备份、有冷启动。托管 PG 若因权限报 `42501`，先在平台 SQL 编辑器手工执行一次 `CREATE EXTENSION IF NOT EXISTS vector;`，再从 CD 移除 `000` 步骤。
- **方案 2（推荐，数据库不出内网）**：把迁移做成一次性容器，compose 里加 `migrate` 服务，`app` 依赖它 `service_completed_successfully`：

```dockerfile
# prisma/Dockerfile.migrate（新增文件，CI 里一并构建推送）
FROM node:22-alpine
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY prisma ./prisma
CMD ["sh", "-c", "npx prisma db execute --file prisma/sql/000_extensions.sql --schema prisma/schema.prisma && npx prisma migrate deploy && npx prisma db execute --file prisma/sql/001_pgvector.sql --schema prisma/schema.prisma"]
```

```yaml
  migrate:
    image: ${MIGRATE_IMAGE:-ghcr.io/little-mason/lumen-migrate:latest}
    env_file: .env
    depends_on:
      db:
        condition: service_healthy
    restart: 'no'
```

  然后把 `deploy.yml` 里的三段迁移步骤删掉（或改为「仅当使用托管 PG 时执行」）。
- **方案 3**：在 VPS 上装 self-hosted GitHub Actions runner，迁移 job 指定 `runs-on: self-hosted`，数据库完全内网。

无论哪种，**顺序必须是 000 → migrate deploy → 001**，且生产镜像里没有 Prisma CLI，别在 app 容器里跑迁移。

### 阶段 4 · 打通 CD（约 0.5 天）

GitHub 仓库 `Settings → Secrets and variables → Actions`：

- Secrets：`DATABASE_URL`（若保留 CD 迁移）、`AUTH_SECRET`、`AI_API_KEY`、`EMBEDDING_API_KEY`、`SSH_HOST`、`SSH_USER`、`SSH_KEY`、`GHCR_TOKEN`（如包私有）
- Variables：`APP_URL = https://example.com`（`deploy.yml` 用它探活）

在 `deploy.yml` 的镜像推送之后、健康检查之前补发布步骤（G2）：

```yaml
      - name: Deploy to VPS
        if: steps.config.outputs.ready == 'true'
        uses: appleboy/ssh-action@v1
        with:
          host: ${{ secrets.SSH_HOST }}
          username: ${{ secrets.SSH_USER }}
          key: ${{ secrets.SSH_KEY }}
          script: |
            set -e
            cd /opt/lumen
            sed -i "s|^LUMEN_IMAGE=.*|LUMEN_IMAGE=ghcr.io/little-mason/lumen:sha-${{ github.sha }}|" .env
            docker compose -f docker-compose.prod.yml pull app
            docker compose -f docker-compose.prod.yml up -d --no-deps app
            docker image prune -f
```

`deploy.yml` 自带的健康检查会轮询 `${{ vars.APP_URL }}/api/health` 最多 20 × 10s；失败即退出非零并提示回滚到上一个 `sha-` tag。建议同时在 GitHub `environment: production` 上开人工审批。

### 阶段 5 · 首次部署与域名

```bash
# 服务器上（首次）
cd /opt/lumen
docker compose -f docker-compose.prod.yml up -d db redis
# 若用方案 2：docker compose -f docker-compose.prod.yml up migrate
docker compose -f docker-compose.prod.yml up -d app
docker compose -f docker-compose.prod.yml ps
docker inspect --format '{{.State.Health.Status}}' lumen-app   # 期望 healthy
curl -s http://127.0.0.1:3000/api/health                       # 期望 200 db:up
```

Caddy 起好后：

```bash
curl -I https://example.com            # 200 / 301→https
curl -s https://example.com/api/health # {"status":"ok","db":"up",...}
```

随后立刻访问 `https://example.com/register` 注册第一个 OWNER，回服务器把 `AUTH_INVITE_CODE` 填进 `.env` 并 `docker compose -f docker-compose.prod.yml up -d --no-deps app` 使其生效。

### 阶段 6 · 验证上线（逐条打勾，见 §7）

跑完 §7 的验收清单，再补两件 W4 收尾：**把线上链接写进 README**、**做一次失败健康检查 + 回滚演练**（§8），并收集 `/dashboard/usage` 的真实指标填进 `docs/INTERVIEW.md`。

### 6.6 换成 A / B 方案时的差异步骤

**A · Vercel**（从源码构建，不用 Dockerfile）：
1. Import Git Repository → Framework 自动识别 Next.js，Runtime 选 Node 22。
2. 环境变量按 §4.1 全量填入（Production / Preview 分开）；`SITE_URL` 用修复 G1 后的运行时变量，或构建期 `NEXT_PUBLIC_SITE_URL`。
3. Neon/Supabase 控制台 SQL 编辑器执行 `CREATE EXTENSION IF NOT EXISTS vector;`；把 **直连串**放进 `secrets.DATABASE_URL` 供 CD 迁移，把 **池化串**放进 Vercel 应用环境变量。
4. CD 里把发布步骤换成 `npx vercel --prod --token=${{ secrets.VERCEL_TOKEN }}`；若 `output: 'standalone'` 干扰构建，改成条件式：`output: process.env.BUILD_TARGET === 'docker' ? 'standalone' : undefined`。
5. 绑自定义域名；**若未商业化才可用 Hobby，商业化升 Pro**。

**B · Railway / Render**（用 GHCR 镜像）：
1. 新建 Service → Deploy from image → `ghcr.io/little-mason/lumen:sha-<sha>`；端口 3000，Health Check Path `/api/health`。
2. 注入 §4.1 环境变量（不提交 `.env`）。
3. Postgres 用同平台实例（先确认支持 `vector` 扩展）或外接 Neon；多实例时加 Redis / Upstash。
4. CD 发布步骤换成 `railway up --service lumen` 或 Render Deploy Hook（`curl -X POST ${{ secrets.RENDER_DEPLOY_HOOK }}`），注意 Deploy Hook 是异步的，发布后探活要留足轮询时间。
5. **Render 免费 PG 不要用于真实数据**；付费档开启备份与 PITR。

---

## 7. 上线验收清单

| # | 检查 | 命令 / 方式 | 期望结果 |
| --- | --- | --- | --- |
| 1 | 健康探针 | `curl -s https://域名/api/health` | `200`，`{"status":"ok","db":"up"}` |
| 2 | 容器健康 | `docker inspect --format '{{.State.Health.Status}}' lumen-app` | `healthy` |
| 3 | HTTPS | `curl -I http://域名` / `curl -I https://域名` | 跳 HTTPS；证书有效；`X-Content-Type-Options: nosniff` 等安全头存在 |
| 4 | SEO 绝对地址 | `curl -s https://域名/sitemap.xml \| head`；`curl -s https://域名/rss.xml \| head` | 全部是 `https://域名/...`，**不出现 localhost**（G1 验收） |
| 5 | 认证闭环 | 浏览器注册 → 登录 → 访问 `/dashboard` → 退出 → 再访问 | 登录写 `Secure; HttpOnly` Cookie；退出后 307 跳 `/login` |
| 6 | 内容闭环 | 后台写一篇文章 → 发布 → 匿名窗口打开详情 | 可见，`view-source` 的 meta description 正确 |
| 7 | 真实 AI | `/dashboard/ai` 生成一次摘要 + 一次流式润色 | 不出现 mock 横幅；返回真实内容；SSE 不中断 |
| 8 | RAG | 对已发布文章提问 | 回答带库内出处引用；`AiJob` 有 token / cost / latency |
| 9 | 用量看板 | `/dashboard/usage`、`/dashboard/calendar` | 有当天数据，P95 / 成本非 0 |
| 10 | 限流与预算 | 连续调用超 `AI_RATE_LIMIT_PER_MIN`；临时把 `AI_MONTHLY_BUDGET_CENTS` 调小 | 分别返回 `RATE_LIMITED` / `BUDGET_EXCEEDED`，不击穿模型账单 |
| 11 | 数据库结构 | `SELECT extname FROM pg_extension;` + `\d "ContentChunk"` | `vector` 存在；`embedding` 列与 HNSW 索引存在 |
| 12 | 备份恢复 | `pg_dump` → 恢复到临时库 → 校验文章数 | 能完整还原 |
| 13 | CI → CD 全自动 | push 一个无关文案改动到 main | CI 全绿 → 镜像带新 sha → 自动发布 → 探活 200 → 无人工干预 |
| 14 | 回滚演练 | 见 §8 | 能回到上一个 `sha-` tag 且恢复 healthy |
| 15 | 交付物 | README / `docs/INTERVIEW.md` | 有线上链接、截图、真实指标 |

---

## 8. 回滚与日常运维

**回滚（镜像按 commit 定版，迁移只做加法）**：

```bash
cd /opt/lumen
sed -i "s|^LUMEN_IMAGE=.*|LUMEN_IMAGE=ghcr.io/little-mason/lumen:sha-<上一个可用 commit>|" .env
docker compose -f docker-compose.prod.yml up -d --no-deps app
curl -s https://域名/api/health
```

**失败健康检查演练**：临时把 `.env` 的 `DATABASE_URL` 指向不存在的库并重启 app → `/api/health` 返回 503、容器 `unhealthy`、CD 探活步骤退出 1 → 改回并回滚到上一个 tag → 恢复 `healthy`。把过程截图写进 `docs/INTERVIEW.md`，这是 W4 剩余验收项之一。

**每日 / 每周**：

```bash
# 每日备份（crontab，保留 7 天，另存一份到对象存储）
0 3 * * * cd /opt/lumen && docker compose -f docker-compose.prod.yml exec -T db \
  pg_dump -U lumen lumen | gzip > /var/backups/lumen-$(date +\%F).sql.gz

# 巡检
docker compose -f docker-compose.prod.yml ps
docker compose -f docker-compose.prod.yml logs --tail=100 app
df -h && free -m
```

监控三件事：可用性（`/api/health`）、AI 成本（`AiJob` 日聚合 / 看板）、错误率（Sentry 或平台日志）。告警阈值建议：健康检查连续 3 次失败、日 AI 成本超预算 20%、AI 失败率 > 5%。

---

## 9. 成本速查（2026-11-22 核对，仅供估算）

| 组合 | 首年/月度成本 | 说明 |
| --- | --- | --- |
| **C 推荐**：香港轻量 2C4G 首单 + Cloudflare + 自托管 PG + 域名 | 约 ¥100–300 / 首年（后续按续费价，约 ¥30–90/月） | 免备案、国内可访问、全链路可控；不含模型 API 费用 |
| C 变体：Oracle Cloud Always Free + 域名 | ¥0 + 域名约 ¥60–100/年 | 无 SLA、ARM、容量与回收风险，必须自建异地备份 |
| A：Vercel Hobby + Neon Free + Upstash Free + 域名 | $0 + 域名 | 仅限**非商业**；免费 DB 无真正备份；商业化后 Vercel Pro $20/月起 |
| A 生产：Vercel Pro + Neon Launch + Sentry Free | 约 $40/月 + 域名 | 海外体验最好、PR 预览、自动扩缩 |
| B：Railway Hobby + 小 PG | 约 $10–25/月 | 容器链路最直观；注意额度消耗 |
| B：Render 付费 Web + 付费 PG | 约 $13–30/月 | 免费 PG 会过期，勿用于生产数据 |
| 模型 API | 按量，独立于托管费 | 用 `AI_MONTHLY_BUDGET_CENTS` 兜底（默认 3000 = $30/月） |

---

## 10. 数据来源与说明

- 仓库内事实：`D:\workspace\lumen` 当前 `main`（`d6bfeaf`），逐文件核对，未做任何代码修改（本文只新增文档与检查结论）。
- Vercel Hobby 额度与「非商业用途」限制：官方 <https://vercel.com/docs/plans/hobby>（页面标注 2026-11-12 更新）。第三方文章对函数超时有 60s / 300s 两种说法，**以官方 300s 为准**。
- Render 免费档（15 分钟休眠、750 实例小时、免费 PG 30 天过期、$7/月付费起步）：Render 官方定价页与官方博客。
- Railway（Free $1/月额度 + $5 试用、Hobby $5/月）、Fly.io（新组织无免费额度、约 $2/月起、托管 PG 约 $38/月）、Cloud Run（常免 200 万请求/月）、Neon / Supabase 免费档与 pgvector 支持、Upstash（250 MB / 50 万命令每月）、Sentry（5,000 errors/月）：各厂商定价页及 2026 年第三方核对文章。
- 国内云轻量新用户价格与 ICP 备案要求：腾讯云开发者社区 2026 年活动汇总、工信部备案相关说明。备案时长约 5–20 工作日，公安备案需在 ICP 后 30 日内完成。
- **所有免费额度、首单优惠与续费价都会变动，下单前务必以官方定价页复核；本文数字是选型参考，不是报价。**
