---
title: 一个人四周做完整栈 AI 项目，我做的六个架构取舍
slug: architecture-decisions
type: ARTICLE
excerpt: 单体、同库向量、契约先行、provider 可插拔——每个选择背后的代价与补法，而不是只有优点。
tags: 架构,Next.js,pgvector,工程实践
---

# 一个人四周做完整栈 AI 项目，我做的六个架构取舍

这个项目叫 Lumen，是一个 AI 内容中枢：技术文章、小说连载、学习笔记进同一套内容模型，前台做自媒体发布站，后台做 AI 写作台，底层把内容切片向量化做成可提问的知识库。一个人、约四周、每天六小时。这篇文章不复述功能清单，只讲六个架构决定，以及每个决定我付出了什么代价、怎么补。

## 一、为什么是单体，不是微服务

Next.js 15 App Router 一套代码覆盖前台、后台写作台和 REST API。服务层（`src/server/services/`）按 content / ai / rag / index-sync 拆开，但跑在同一个进程里。

取舍很直接：单人四周，部署和联调成本比"架构 purity"重要得多。微服务带来的独立部署、独立扩容我现在用不上，但边界隔离、接口契约我并不想放弃——所以把隔离放在**代码层**而不是**进程层**。服务层之间只通过 DTO 契约通信，将来真要拆，沿着 `services/` 的缝切出去即可，不用重写业务逻辑。

代价：所有模块共享一个部署单元，任何一处构建失败整站都上不去；AI 长任务跑在请求进程里，没有独立队列。补法写在 `docs/ROADMAP.md` 里——流量起来了再把 AI 长任务移到队列，读写分离，热点文章走 ISR + CDN。

## 二、为什么向量和关系数据放同一个库

`Content` 表存文章主体，`ContentChunk` 表存切片和 `vector(1536)` 列，都在 PostgreSQL 16 + pgvector 里。没有引入独立的向量数据库。

理由有三条：事务一致（发布文章和重建切片可以在同一个事务语境里 reasoning）、零额外组件（一个人维护一台 VPS，少一個中间件就少一类故障）、规模够用（HNSW cosine 索引在十万切片以内完全够）。检索接口封装在 `rag.service`，换成 Qdrant 只改实现不改调用方。

代价：向量检索和关系查询共用连接池与内存，2G 内存的 VPS 上 HNSW 索引构建会吃紧——部署时构建必须带 `NODE_OPTIONS=--max-old-space-size=1024`，且不能并发构建。超过百万级切片、需要分布式召回时，这套就要拆。

## 三、契约先行：先定 schema 和接口，再写页面

我把 `prisma/schema.prisma`、`src/types/` 的 DTO、`docs/API.md` 放在实现之前定稿。状态流转用 `canTransition()` 白名单，参数校验统一 Zod，环境变量也在启动前过一遍 Zod。

这样做的收益在后期集中爆发：写页面时不用边写边改数据结构，单测可以只针对纯函数（`src/lib/usage/metrics.ts`、`src/lib/calendar/grid.ts` 不依赖 Prisma 和环境变量），P95、补零日序列、跨年翻页、连更计算都能直接测。

代价是前期慢——第一周几乎没出可见功能。但四周下来返工很少，这比"第一周看起来很快"更重要。

## 四、AI provider 可插拔，但聊天和 embedding 必须分开配

业务代码只依赖 `chatModel()` 和 `embeddingModel()`，`AI_PROVIDER=mock | openai-compatible` 切换，不改业务代码。一个真实的坑：DeepSeek 只有 chat 接口、没有 embedding 接口，所以两套 `BASE_URL / API_KEY / MODEL` 必须分开配。默认组合是 DeepSeek chat + `text-embedding-3-small`（1536 维），全国内链路可以换硅基流动的 `BAAI/bge-m3`（1024 维）。

这里有个必须写进文档的限制：**切维度要同步改三处**——`schema.prisma` 的 `vector(N)`、`001_pgvector.sql` 的 HNSW 索引、`.env` 的 `EMBEDDING_DIM`，然后重建整张切片表。`embedTexts()` 在维度不等于 1536 时会主动抛 `DIM_MISMATCH`，就是为了避免写到数据库时才发现类型不匹配。

代价：抽象层多了一层，mock 实现要维护。收益是 CI 里完全不消耗真实 token——`AI_PROVIDER=mock` 下 embedding 是哈希词袋、输出是模板化的，断言可复现。

## 五、每次 AI 调用都落库记账

`AiJob` 表记录 promptTokens / completionTokens / costCents / latencyMs / status / error，成功、失败、重试、缓存命中全留痕。月度预算 `AI_MONTHLY_BUDGET_CENTS` 按当月汇总熔断，超限返回 429，但工作台仍可手动写作；同 `contentId + 正文 hash + kind` 的非流式结果缓存 24h。

把成本做成一等公民，是因为"模型调通"只是开始。能按天看调用量、失败率和 P95，能说清一次问答大概多少钱，这个作品才从"接了个 API"变成"可运维的系统"。

代价是每次调用多一次写库，成本估算（`estimateCostCents`）只是口径不是账单，界面必须标注"非账单"。

## 六、CI/CD 迁到国内 GitLab，构建器绕开 Docker Hub

CI 主链路在极狐 GitLab（JihuLab.com）托管 Runner。迁过去的原因很现实：托管 Runner 能直连国内镜像源，GitHub Actions 在境外拉 `node:22-alpine` 会超时。

两个关键细节：dind service 传三个 `--registry-mirror`；但 BuildKit 不读 daemon 的镜像源（`moby/buildkit#606`），`FROM` 的 metadata 请求仍直连 `registry-1.docker.io`。所以设 `DOCKER_BUILDKIT=0`，先把基础镜像预拉下来 `docker tag` 成 Dockerfile 里的名字，再 `docker build --pull=false`——经典构建器从本地镜像库解析 `FROM`，完全不碰 Docker Hub。镜像按 `:sha-<commit>` 推送再晋级 `:latest`，回滚切回上一个 sha tag。

代价：放弃 BuildKit 的并发构建优化，冷构建慢一些；默认流水线把 E2E 暂停（`RUN_E2E=true` 才启用），因为 Playwright 的系统依赖安装在托管机上一跑十几分钟。

## 写在最后

这六个取舍的共同逻辑是：**单人短周期项目，把"能完整交付、能被验证"排在"架构完美"前面**。服务层隔离了但没拆进程，向量同库但接口封装了，AI 抽象了但明说维度限制，成本记账了但标注估算口径——每个决定都写清楚代价和补法，而不是只讲优点。

这也是我理解的工程判断力：不是知道所有最佳实践，而是知道在什么约束下该放弃哪一条，并且知道将来怎么补回来。
