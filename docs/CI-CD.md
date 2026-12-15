# CI/CD 设计

> **2026-12-11 更新**：CI 主链路已迁到极狐 GitLab（JihuLab.com）托管 Runner，配置文件是 `.gitlab-ci.yml`；`.github/workflows/ci.yml` 与 `deploy.yml` 保留为公开镜像仓的参考实现。已验证流水线 **#5847925 四阶段全绿，耗时 28:55**；第五阶段 `publish` 随本次提交加入。
>
> **2026-12-15 更新**：`e2e` 作业默认**暂停**（见下表），流水线默认只跑 `quality → build → image → publish → deploy-vps`（最后一步是自动部署到阿里云 VPS）。测试代码全部保留，需要跑完整 E2E 时在 Run pipeline 页面加变量 `RUN_E2E=true` 即可重新启用。

## 1. 分支策略

`main` 为保护分支；功能分支 `feat/*`、`fix/*` 通过合并请求合入，**合并请求必须 CI 全绿**。`workflow.rules` 在有开放合并请求时跳过分支流水线，避免重复触发。预览环境（Vercel Preview 或平台临时实例）尚未接入，属于后续增强。

## 2. CI（`.gitlab-ci.yml`）

| Stage     | 触发                     | 内容                                                                                                                   |
| --------- | ------------------------ | ---------------------------------------------------------------------------------------------------------------------- |
| `quality` | 所有分支                 | `npm ci` → `prisma generate` → lint → typecheck → `npm run db:validate` → Vitest                                       |
| `build`   | quality 通过             | `npm run build`（注入占位 env，验证构建期不依赖真实密钥）                                                              |
| `e2e`     | **默认跳过**；流水线变量 `RUN_E2E=true` 时触发 | `pgvector/pgvector:pg16` service → `000_extensions.sql` → `migrate deploy` → `001_pgvector.sql` → seed → Playwright Chromium → `test:e2e` |
| `image`   | 仅 main                  | dind + 国内镜像源完成多阶段 Docker 构建，推送不可变的 `:sha-<commit>` 到项目容器镜像仓库                             |
| `publish` | 仅 main 且启用镜像仓库   | 拉回 `:sha-<commit>` 校验制品可检索，晋级为 `:latest` 并推送；**不重复构建**                                          |
| `deploy-vps` | 仅 main 且配齐 SSH 变量 | scp 源码包 → 服务器快照 `.next` → `npm ci`（按需）→ `npm run build` → `restart` → 轮询 `/api/health`；失败自动回滚 |

设计要点：构建期只用占位 env，真实密钥只在运行时注入，避免密钥进入镜像层；`interruptible: true` 让同一分支的旧流水线可被取消。

**AI 相关门禁**：全局设 `AI_PROVIDER=mock`、`AI_MOCK_LATENCY_MS=0`，E2E 的 AI 生成与 RAG 问答走确定性 mock provider，不申请任何密钥、不消耗真实 token，断言可复现。`e2e` 里 `001_pgvector.sql` 建的 HNSW 索引会被「发布 → 自动切片 → 检索」用例真实走到，因此扩展与索引 SQL 的顺序不能调整。

**国内网络适配（2026-12-08 / 12-11）**，这是流水线能从 GitHub Actions 迁到极狐 GitLab 的关键：

- apt：`before_script` 把 `deb.debian.org` / `security.debian.org` 改写为 `mirrors.aliyun.com`，同时兼容 deb822 与经典 sources 布局。
- Playwright：`PLAYWRIGHT_DOWNLOAD_HOST` 指向 `registry.npmmirror.com`。
- Docker 基础镜像：dind service 传三个 `--registry-mirror`（`docker.m.daocloud.io`、`docker.1ms.run`、`docker.1panel.live`），脚本按序尝试 `library/node:22-alpine`。
- **BuildKit 不读 daemon 的 `registry-mirrors`**（moby/buildkit#606），`FROM` 的 metadata 请求仍会直连 `registry-1.docker.io` 并超时。因此设 `DOCKER_BUILDKIT=0`：脚本先把镜像预拉下来 `docker tag` 成 Dockerfile 里的 `node:22-alpine`，再 `docker build --pull=false`，经典构建器从本地镜像库解析 `FROM`，完全不碰 Docker Hub。
- 托管 Runner 默认 1h 脚本超时，`e2e` 与 `image` 显式 `timeout: 2h`；Postgres 就绪检查用 Node TCP 探针，不依赖 bash 的 `/dev/tcp`。

## 3. CD（`publish` → `deploy-vps` 阶段与参考实现 `deploy.yml`）

1. **构建一次**：`image` 阶段用 `CI_JOB_TOKEN` 登录 `$CI_REGISTRY`，把同一个镜像打成 `:sha-<commit>` 推送（不可变、可回溯）。
2. **晋级**：`publish` 阶段把 `:sha-<commit>` 拉回来并 `docker image inspect`，确认制品真的入库，再打 `:latest` 推送。`latest` 只是可移动的晋级指针，回滚时切回上一个 sha tag 即可。
3. **部署到 VPS**：`deploy-vps` 阶段（2026-12-15 加入，默认四/五阶段之后再多一步）用 SSH 把源码包送到阿里云 VPS，服务器脚本快照当前 `.next`、解包、`npm ci`（仅锁文件变化时）、`npm run build`、`systemctl restart lumen`，再轮询 `/api/health`；失败自动恢复旧构建。需要 `SSH_HOST` / `SSH_USER` / `SSH_PRIVATE_KEY` 三个 CI 变量，缺任一个则该作业不创建、流水线仍绿（skip-safe）。它走 `docs/SHARED-ENV.md` §6.4 的源码同步配方，**不依赖服务器 Docker、不碰 Caddy / HTTPS**。2026-12-15 已用 CI 密钥实测整条链路成功（BUILD_ID `TC5S7ja_GZba97XJ5USH3`）。
4. **参考实现**：`.github/workflows/deploy.yml` 由 `workflow_run` 在 main 的 CI 成功后（或手动 `workflow_dispatch`）触发，构建并推 GHCR 的 `:sha-<commit>` 与 `:latest`；配好生产配置后先改库（`000` → `migrate deploy` → `001`，迁移必须向前兼容、先加列后改代码），再轮询 `/api/health` 20 次 × 10s，失败即退出非零并提示回滚。未配 `DATABASE_URL` / `vars.APP_URL` 时只推镜像、跳过迁移与探活。
5. **当前限制（诚实说明，2026-12-15 更新）**：极狐 GitLab 侧现在完成了「制品入库 + 晋级 + 自动部署到 VPS」，push 到 `main` 会真实更新线上站点。`NEXT_PUBLIC_SITE_URL` 构建期固化已由 `62e1cc4` 的运行时 `SITE_URL` 修复；仍缺域名 + HTTPS（用户因预算暂缓）、Sentry SDK、真实模型密钥（生产仍为 `mock`）。数据库迁移未在部署脚本中自动执行（schema 自 init 未变，属有意为之）。

## 4. 变量与 Secrets

极狐 GitLab 侧**不需要手工配置密钥**：项目容器镜像仓库启用后，CI 预定义变量 `CI_REGISTRY`、`CI_REGISTRY_IMAGE`、`CI_REGISTRY_USER`、`CI_REGISTRY_PASSWORD` 自动可用；其中 `CI_REGISTRY_PASSWORD` 就是短命的 `CI_JOB_TOKEN`，作业结束即失效。`before_script` 用 `--password-stdin` 登录，避免口令进日志。

GitHub 侧参考实现需要的 Secrets：

| Secret                             | 用途                         |
| ---------------------------------- | ---------------------------- |
| `DATABASE_URL`                     | 生产 Postgres（含 pgvector） |
| `AUTH_SECRET`                      | JWT 签名，≥32 字节随机       |
| `AI_API_KEY` / `EMBEDDING_API_KEY` | 模型调用                     |
| `VERCEL_TOKEN` 或 `RAILWAY_TOKEN`  | 平台部署（尚未接入）         |
| `GITHUB_TOKEN`                     | GHCR 推送（workflow 自带）   |

`vars.APP_URL` 为生产域名，供健康检查使用。**任何密钥都不写进 `.env` 提交、不打进日志、不进 `NEXT_PUBLIC_*`。**

## 5. 质量门禁与回滚

- 门禁：lint / typecheck / 单测 / 构建全绿才合入；E2E 用例保留在仓库中，默认不随每次流水线执行（`RUN_E2E=true` 时启用）。
- 回滚：镜像按 commit sha 定版，平台切回上一个 tag；DB 迁移只做加法，回滚应用不破坏数据结构。
- 演练：容器探针已验证「DB 停掉 → `/api/health` 503 → healthcheck 退出 1」；生产环境仍需手动触发一次失败健康检查，验证告警与回滚流程真的可用（W4 剩余验收项）。

## 6. 后续增强

- 真实平台部署 + 迁移 + 健康检查 + 一次失败回滚演练（W4 剩余项）。
- 单测覆盖率阈值（coverage ≥ 70% 才可合入）。
- 依赖安全扫描（Dependabot + `npm audit`）、镜像扫描（Trivy）。
- 语义化版本与 CHANGELOG 自动生成、发布通知。
