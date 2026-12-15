# Lumen 演示素材

本项目 `docs/demo/` 下的素材于 2026-12-15 录制，来自真实运行中的线上站点：`http://47.107.176.75:8080`。无需本地起服务即可查看。

## 演示视频

- `lumen-demo.webm`（约 2.4 MB，1440×900）：完整走一遍公开站 → 登录 → 内容列表 → AI 生成大纲 → 知识库问答（带真实引用）→ 调用记录 → 用量看板 → 发布日历。
- 浏览器可用任意支持 WebM 的播放器打开；无配音，靠画面与页面文字说明。

## 截图

| 文件 | 内容 |
| --- | --- |
| `screenshots/01-home.png` | 首页，含最新发布的三篇文章 |
| `screenshots/02-posts-list.png` | 公开文章列表 |
| `screenshots/03-login.png` | 登录页 |
| `screenshots/04-dashboard.png` | 登录后工作台 |
| `screenshots/05-content-list.png` | 后台内容列表 |
| `screenshots/06-ai-outline.png` | AI 写作助手生成的大纲（含 job 记账信息） |
| `screenshots/07-rag-answer.png` | 知识库问答，答案带 5 条可点击引用 |
| `screenshots/08-ai-jobs.png` | 调用记录（token / 成本 / 延迟 / 状态） |
| `screenshots/09-usage.png` | 用量看板（按天聚合、P95、失败率） |
| `screenshots/10-calendar.png` | 发布日历 |

## 真实性说明

- 知识库问答的真实性与引用来自 `docs/articles/` 两篇文章发布后自动切出的 37 个向量切片，检索由 pgvector HNSW + cosine 完成。
- AI 生成走确定性 mock provider（`AI_PROVIDER=mock`），因此输出可复现、零 token 消耗；界面已明确标注。这演示的是链路完整性，不是真实模型质量。
