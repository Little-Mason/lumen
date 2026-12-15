# 共享环境与跨设备协作手册

> **这份文件是跨设备 / 多人接手本项目的事实来源（source of truth）。** 它随仓库 git 同步；换机器、换人、换 WorkBuddy 会话时，先读完本文再动手。
>
> - **更新约定**：任何环境变更（IP、端口、路径、密钥、服务、账号、部署方式、坑）都必须同步修改本文并提交推送，否则其他设备拿到的就是过期信息。
> - **安全约定**：私钥、明文密码、Token、AUTH_SECRET **绝不写进本文件或任何 git 文件**。它们只存在于服务器本机，获取/重置方式见 [第 7 节](#7-凭据获取不落-git)。本文件可以安全提交。
> - 记录时间：2026-12-15；基于本机与 VPS 双侧实测核对，非记忆推测。

---

## 0. 新设备接手清单（按顺序做）

```bash
# 1) 拿到仓库（以 JihuLab 为准，GitHub 已落后，见第 6 节）
git clone git@jihulab.com:golden-group/lumen.git
#    若此前没配过 JihuLab 密钥，见第 2.2 节

# 2) 配好 VPS SSH 密钥（私钥无法随仓库同步，需一次性人工授权，见第 2.1 节）
ssh -i ~/.ssh/lumen_vps_ed25519 -o IdentitiesOnly=yes admin@47.107.176.75 'hostname; whoami'

# 3) 验证线上活着
curl -sS http://47.107.176.75:8080/api/health     # 期望 {"status":"ok","db":"up",...}

# 4) 需要凭据时，按第 7 节从服务器读取，不要找人要明文密码
```

完成后，让这台机器上的 WorkBuddy 先读 `docs/SHARED-ENV.md`（或工作区记忆 `.workbuddy/memory/MEMORY.md` 的指针），即可获得与之前会话相同的操作能力。

---

## 1. 环境总览

| 项 | 值 |
|---|---|
| 生产站点 | `http://47.107.176.75:8080` |
| 登录页 | `http://47.107.176.75:8080/login` |
| 健康检查 | `http://47.107.176.75:8080/api/health` |
| 服务器 | 阿里云 ECS，公网 IP `47.107.176.75` |
| 系统 | Alibaba Cloud Linux 4（x86_64），2 vCPU / 1.8 GiB 内存 / 40 GiB 磁盘 |
| Swap | `/swapfile` 2 GiB，`swappiness=10`（2 GB 内存必须保留） |
| SSH | `admin@47.107.176.75`，端口 `22` |
| 主账号邮箱 | `owner@lumen.local`（角色 OWNER）；密码不落盘，见第 7 节 |
| 代码远端 | JihuLab `git@jihulab.com:golden-group/lumen.git`（**以此为准**） |
| AI 模式 | `mock`（无需 API Key；生产若启用真实模型需改 `AI_PROVIDER` 等变量） |
| 域名 / HTTPS | 暂无域名，HTTP-only；切 HTTPS 见第 8 节 |

---

## 2. SSH 与新设备授权

### 2.1 VPS 密钥（最重要：私钥不能进仓库）

当前生效密钥：

| 项 | 值 |
|---|---|
| 私钥（仅本机持有，**绝不能提交**） | `~/.ssh/lumen_vps_ed25519` |
| 公钥（可以公开、可写入文档） | `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEDkfFaXsAsoxBKSESI26qA//hySAb06UEJP1IiNMjVb lumen-vps-deploy` |
| SHA256 指纹 | `SHA256:ZxwG5Fh0FwiCIKgBPSa7MsCQa7cC2LJMiP7eIjJcN7Q` |
| MD5 指纹 | `71:cd:3a:60:99:8f:f4:77:61:ab:a2:02:d8:cc:a1` |
| 服务器侧 | 已追加到 `admin` 用户的 `~/.ssh/authorized_keys` |

**当前已授权设备**（服务器上 `ssh-keygen -lf ~/.ssh/authorized_keys` 可核对）：

| 设备 / 用途 | 公钥注释 | SHA256 指纹 | 状态 |
|---|---|---|---|
| 阿里云控制台密钥对 | `swas-imported-key`（ECDSA） | `SHA256:gY4jH5DoQioh519oFA01Yh7m4mLPuR7vASA0L4xlX8w` | 已授权 |
| Mac 主工作机 | `lumen-vps-deploy`（ED25519） | `SHA256:ZxwG5Fh0FwiCIKgBPSa7MsCQa7cC2LJMiP7eIjJcN7Q` | 已授权 |
| Windows 协作机（2026-12-15） | `lumen-vps-windows-40770`（ED25519） | `SHA256:59M1cw/lF+TkUjfx3FiZTUZGhSj0yUZ2n0ONURZDtpY` | 已授权 |

> 新设备授权后请把它的公钥注释和指纹补进上表，方便日后审计和回收。服务器已禁用密码登录（`PasswordAuthentication no`），只接受公钥。

**新设备授权步骤**（一次性人工操作，无法纯 git 自动完成——这是 SSH 的设计）：

1. 新设备生成自己的密钥：
   ```bash
   ssh-keygen -t ed25519 -f ~/.ssh/lumen_vps_ed25519 -C "lumen-vps-$(whoami)" -N ""
   cat ~/.ssh/lumen_vps_ed25519.pub      # 复制整行公钥
   ```
2. 把这行公钥交给已有访问权限的人，在服务器上执行（需已能登录 `admin`）：
   ```bash
   echo '<粘贴新设备的公钥整行>' >> ~/.ssh/authorized_keys
   chmod 600 ~/.ssh/authorized_keys
   ```
3. 新设备验证：
   ```bash
   ssh -i ~/.ssh/lumen_vps_ed25519 -o IdentitiesOnly=yes admin@47.107.176.75 'hostname; whoami'
   ```
4. 可选，写进 `~/.ssh/config` 以后直接 `ssh lumen-vps`：
   ```
   Host lumen-vps
     HostName 47.107.176.75
     User admin
     IdentityFile ~/.ssh/lumen_vps_ed25519
     IdentitiesOnly yes
   ```

> `admin` 有免密 sudo。安全组当前 22 端口对 `0.0.0.0/0` 开放，建议各设备固定公网 IP 后收紧为 `你的IP/32`。

### 2.2 JihuLab 代码推送密钥

| 项 | 值 |
|---|---|
| 私钥 | `~/.ssh/lumen_jihulab_ed25519`（**不提交**） |
| 公钥 | `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKeMskd/eGuVO3I1QesR2tr/KO6sXkgnNh4Zt881nZ2V lumen-jihulab-deploy` |
| SHA256 指纹 | `SHA256:GwNzSuMbo3oa+lveTZzaEbwZSeOsr6bWbOvBYLc0edk` |
| 已添加至 | JihuLab 账号 `@13528456331` → User Settings → SSH keys |

新设备同样生成新密钥并把公钥加到 JihuLab，然后在 `~/.ssh/config` **追加**（不要覆盖已有内容）：

```
Host jihulab.com
  HostName jihulab.com
  User git
  IdentityFile ~/.ssh/lumen_jihulab_ed25519
  IdentitiesOnly yes
```

---

## 3. 网络与端口

| 端口 | 绑定 | 用途 | 公网可达 | 备注 |
|---:|---|---|---|---|
| 22 | `0.0.0.0` | SSH | ✅ | 安全组已放行；建议按 IP 收紧 |
| 80 | `*` | 现有 `deepseek-harness` 站点（Caddy） | ✅ | **不要动**，不是 Lumen |
| 8080 | `*` | **Lumen 正式入口**（Caddy 反代） | ✅ | 安全组已放行 TCP 8080 |
| 3000 | `127.0.0.1` | Next.js 生产进程 | ❌ | 只接受 Caddy 转发 |
| 5432 | `127.0.0.1` / `::1` | PostgreSQL | ❌ | 仅本机 |
| 6379 | `127.0.0.1` | Redis | ❌ | 仅本机 |

443 预留 HTTPS，当前未启用；服务器上的 Caddy 是 HTTP-only 变体，HTTPS 需要域名后由 ACME 申请证书。

Caddy 中 Lumen 的配置块（`sudo cat /etc/caddy/Caddyfile`，改动前先备份）：

```
http://47.107.176.75:8080 {
    encode zstd gzip
    reverse_proxy 127.0.0.1:3000 {
        header_up Host {host}
        header_up X-Real-IP {remote_host}
        header_up X-Forwarded-Proto {scheme}
        header_up X-Forwarded-Host {host}
    }
}
```

改完校验再重载：`sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile && sudo systemctl reload caddy`

---

## 4. 服务器部署布局

| 路径 | 内容 | 权限 / 属主 |
|---|---|---|
| `/opt/lumen` | 应用源码 + `node_modules` + `.next` | `lumen:lumen` |
| `/opt/lumen/.env` | 生产环境变量（`DATABASE_URL`、`SITE_URL`、`COOKIE_SECURE` 等） | `600 lumen:lumen` |
| `/etc/lumen/db-password` | 数据库密码（明文，仅 root 可读） | `600 root:root` |
| `/etc/lumen/invite-code` | 注册邀请码（明文，仅 root 可读） | `600 root:root` |
| `/etc/systemd/system/lumen.service` | 进程守护单元 | root |
| `/etc/caddy/Caddyfile` | Web 入口；备份为 `Caddyfile.bak-lumen-*` | root |
| `/var/lib/pgsql/data` | PostgreSQL 数据目录；`conf.d/lumen.conf` 为调优配置 | postgres |
| `/etc/redis/conf.d/lumen.conf` | Redis 调优（仅监听本机、`maxmemory 128mb`、AOF） | root |
| `/swapfile` | 2 GiB 交换文件 | `600 root:root` |
| `/home/admin/deepseek-harness` | 既有项目，**与 Lumen 无关，勿动** | admin |

服务单元要点（以文件为准，此处摘要）：

```ini
[Service]
User=lumen
WorkingDirectory=/opt/lumen
Environment=NODE_ENV=production
Environment=NODE_OPTIONS=--max-old-space-size=512
ExecStart=/usr/local/bin/node /opt/lumen/node_modules/next/dist/bin/next start -H 127.0.0.1 -p 3000
Restart=always
MemoryMax=512M
```

版本：PostgreSQL 15.20 + pgvector 0.8.7、Redis 7.2.14、Node 24.22.1、Next.js 15.5.29。

---

## 5. 服务管理与常用命令

```bash
# 四个服务状态 / 开机自启（都应 active + enabled）
sudo systemctl status lumen postgresql redis caddy --no-pager
systemctl is-enabled lumen postgresql redis caddy

# 重启应用（改代码或 .env 后）
sudo systemctl restart lumen
sudo journalctl -u lumen -n 100 --no-pager      # 看日志

# 健康检查：本机直连 / 经公网
curl -fsS http://127.0.0.1:3000/api/health
curl -fsS http://47.107.176.75:8080/api/health

# 数据库
sudo -u postgres psql -d lumen -Atc "SELECT extversion FROM pg_extension WHERE extname='vector';"

# Caddy
sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
sudo systemctl reload caddy

# 资源
free -h; swapon --show; df -h /
```

> 服务器上的 `/opt/lumen` 属主是 `lumen`。以 `admin` 直接跑 git 会报 **"dubious ownership"**；需要时用 `sudo -u lumen git -C /opt/lumen ...`。当前部署流程是 scp 同步，不依赖服务器 git pull（见第 6 节）。

### 5.1 备份与恢复（2026-12-15 新增）

| 项 | 值 |
|---|---|
| 定时器 | `lumen-backup.timer`，每天 03:30（`Persistent=true`，关机错过会补跑） |
| 服务 | `lumen-backup.service` → `/usr/local/sbin/lumen-backup.sh`（root 执行） |
| 备份目录 | `/var/backups/lumen/`（`700 root:root`，文件 `600`） |
| 产物 | `lumen-YYYYMMDD-HHMMSS.dump`（`pg_dump -Fc`，`pg_restore` 可恢复）+ `lumen-env-YYYYMMDD-HHMMSS.bak`（`/opt/lumen/.env` 的副本） |
| 保留 | 14 天（`find -mtime +14 -delete`） |
| 异地副本 | ❌ 尚未配置（只在本机磁盘；需要时手动 `scp` 拉走，或接阿里云 OSS） |

```bash
# 手动触发一次备份并看结果
sudo systemctl start lumen-backup.service
sudo journalctl -u lumen-backup.service -n 5 --no-pager
sudo ls -la /var/backups/lumen

# 查看下次触发时间
systemctl list-timers lumen-backup.timer --no-pager

# 恢复演练（2026-12-15 已实测：TOC 50 项、vector 0.8.7、四张表计数与生产一致）
sudo -u postgres createdb lumen_restore_drill
sudo bash -c "runuser -u postgres -- pg_restore --dbname=lumen_restore_drill --no-owner --exit-on-error < /var/backups/lumen/lumen-<时间戳>.dump"
sudo -u postgres psql -d lumen_restore_drill -Atc 'SELECT count(*) FROM "Content";'
sudo -u postgres dropdb lumen_restore_drill
```

> 注意：备份目录是 `700 root`，`postgres` 用户不能直接往里写文件；脚本用 root 重定向 `pg_dump` 的 stdout 落盘（不要改回 `--file=`）。

---

## 6. 代码同步与发布流程

### 6.1 远端分工

| 远端 | 地址 | 状态 |
|---|---|---|
| `gitlab` | `git@jihulab.com:golden-group/lumen.git` | ✅ **权威远端**，所有改动推这里 |
| `origin` | `https://github.com/Little-Mason/lumen.git` | ⚠️ 缺少推送凭据，已落后多个提交，不作为依据 |

> 远端**别名**在不同机器上可能叫 `gitlab` 也可能叫 `jihulab`（指向同一个地址），以 `git remote -v` 实际显示的为准；下文命令用 `gitlab`，若本机叫 `jihulab` 请替换。

```bash
git remote -v
git push gitlab main   # 若本机远端名是 jihulab，则 git push jihulab main
```

### 6.2 发布到生产（当前实际采用 scp，不是服务器 git pull）

```bash
# 本机：先验证
cd <repo>
npm run lint && npm run typecheck && npm test

# 本机：提交并推送
git add -A && git commit -m "..." && git push gitlab main

# 本机：把改动的文件传到服务器并就地重建
scp -i ~/.ssh/lumen_vps_ed25519 <改动文件> admin@47.107.176.75:/tmp/
ssh -i ~/.ssh/lumen_vps_ed25519 admin@47.107.176.75 \
  'sudo install -o lumen -g lumen -m 644 /tmp/<文件> /opt/lumen/<目标路径> && \
   cd /opt/lumen && sudo -u lumen env NODE_OPTIONS=--max-old-space-size=1024 npm run build && \
   sudo systemctl restart lumen && sleep 5 && sudo systemctl is-active lumen && \
   curl -fsS http://127.0.0.1:3000/api/health'
```

2 GB 内存下构建必须带 `NODE_OPTIONS=--max-old-space-size=1024`，并且不要并发跑多个构建。

### 6.3 当前基线（2026-12-15）

- 应用代码基线：`7b07d00`（含两篇技术文章 + 演示素材，均为 `docs/`，不改变运行代码）；登录修复仍来自 `f6175d2`
- 本地 `main`、JihuLab `main`、GitHub `main` 三者一致；以 `git log --oneline -3` 实际输出的最新一条为准
- VPS 构建产物 `BUILD_ID`：`TC5S7ja_GZba97XJ5USH3`（2026-12-15 用自动部署脚本实测重建）
- 已验证部署的登录 chunk `page-64ecf68c44772e7e.js` 含 `location.assign`、不含 `refresh()`

### 6.4 自动部署到 VPS（CI `deploy-vps` job）

从 2026-12-15 起，`.gitlab-ci.yml` 在 `publish` 之后多一个 `deploy` 阶段：push 到 `main` 且质量/构建/镜像/发布全绿后，自动把源码同步到 VPS、重建并探活。它**沿用本节 scp 配方，不依赖服务器 Docker，也不碰 Caddy / 域名 / HTTPS**（域名因预算暂缓）。

**工作原理**（详见 `scripts/deploy-vps.sh`）：CI 打源码包（排除 `.git`/`node_modules`/`.next`/`.env`/`docs/demo`）→ scp 到 VPS `/tmp` → 服务器脚本把当前 `.next` 改名为 `.next.rollback` → 以 `lumen` 用户解包 → 仅当 `package-lock.json` 变化才 `npm ci`（同样有 `node_modules.rollback`）→ `NODE_OPTIONS=--max-old-space-size=1024 npm run build` → `systemctl restart lumen` → 轮询 `/api/health`；任何一步失败都会恢复旧 `.next` 并重启，写 `ERROR` 到 `/var/log/lumen-deploy.log`。成功后记录 sha 到 `/opt/lumen/.deployed-sha`。

**CI 变量**（JihuLab → Settings → CI/CD → Variables；`SSH_PRIVATE_KEY` 勾 Masked）：

| 变量 | 值 |
|---|---|
| `SSH_HOST` | `47.107.176.75` |
| `SSH_USER` | `admin` |
| `SSH_PRIVATE_KEY` | CI 专用 deploy 私钥（下面这对，**只放 CI 变量，绝不进 git**） |

CI 专用密钥（2026-12-15 生成，已加入 VPS `admin` 的 `authorized_keys`）：

| 项 | 值 |
|---|---|
| 公钥（可公开） | `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHmW8balLJP3pDp83xNKs+hNltMi59McfjZJnxgZRRJa lumen-jihulab-ci-deploy` |
| SHA256 指纹 | `SHA256:t14sAcbvLArOuGhLSrYYq2p/aJJ5mmzHs0VzLSjuklQ` |
| 私钥 | 仅在生成它的那台机器上（`~/.ssh/lumen_ci_deploy_ed25519`），需复制到 CI 变量的机器从该机读取 |

> `deploy-vps` 作业带 skip-safe 规则：三个变量没配齐时该作业**不会被创建**，流水线仍能全绿，不会因缺变量变红。CI job 固定 VPS host key，防止中间人。回滚：失败脚本自动恢复；手动回滚用 `sudo -u lumen mv /opt/lumen/.next.rollback /opt/lumen/.next && sudo systemctl restart lumen`（仅在仍保留 rollback 目录时可用）。

---

## 7. 凭据获取（不落 git）

**原则：本仓库不保存任何明文凭据。** SSH 通了以后按下面取用。

| 凭据 | 获取方式 |
|---|---|
| 数据库密码 | `sudo cat /etc/lumen/db-password` |
| 注册邀请码 | `sudo cat /etc/lumen/invite-code` |
| `AUTH_SECRET` 等全部环境变量 | `sudo cat /opt/lumen/.env`（`600`，仅 lumen/root 可读） |
| 网站登录密码 | **没有明文存档**（数据库里是 bcrypt 哈希，不可逆），见下方重置命令 |

### 7.1 重置网站登录密码（推荐，不必找人要旧密码）

```bash
ssh -i ~/.ssh/lumen_vps_ed25519 admin@47.107.176.75 'bash -s' <<'REMOTE'
set -euo pipefail
cd /opt/lumen
DB_URL=$(sudo grep '^DATABASE_URL=' .env | cut -d= -f2- | tr -d '"')
sudo -u lumen env DATABASE_URL="$DB_URL" NEW_PASSWORD='这里写新密码' node <<'NODE'
const bcrypt = require('bcryptjs');
const { PrismaClient } = require('@prisma/client');
const prisma = new PrismaClient();
(async () => {
  await prisma.user.update({
    where: { email: 'owner@lumen.local' },
    data: { passwordHash: await bcrypt.hash(process.env.NEW_PASSWORD, 12) },
  });
  console.log('PASSWORD_UPDATED');
})().finally(() => prisma.$disconnect());
NODE
REMOTE
```

验证：`curl -sS -o /dev/null -w '%{http_code}\n' -H 'Content-Type: application/json' -d '{"email":"owner@lumen.local","password":"新密码"}' http://47.107.176.75:8080/api/auth/login`（期望 200）。

### 7.2 从本地用 SSH 隧道连数据库

```bash
ssh -i ~/.ssh/lumen_vps_ed25519 -N -L 5433:127.0.0.1:5432 admin@47.107.176.75
# 保持窗口不关，然后用 DBeaver / TablePlus / DataGrip 连：
#   主机 127.0.0.1  端口 5433  数据库 lumen  用户 lumen
#   密码 = sudo cat /etc/lumen/db-password 的输出
```

---

## 8. 已知问题与排错记录（血泪史，避免重复踩）

| 现象 | 根因 | 处理 / 现状 |
|---|---|---|
| 登录后跳到 `localhost:3000` | `middleware.ts` 用 `request.nextUrl.clone()`，反代后 host 丢失 | 新增 `src/lib/site-url.ts`，运行时读 `SITE_URL`；middleware/layout/sitemap/rss 统一用 `siteUrl`。VPS `.env` 设 `SITE_URL="http://47.107.176.75:8080"` |
| 登录态存不住、被踢回登录页 | `NODE_ENV=production` 使 Cookie 带 `Secure`，但站点走 HTTP，浏览器丢弃 | `session.ts` 改为读 `COOKIE_SECURE`；VPS 设 `COOKIE_SECURE="false"`。**切 HTTPS 时改回 `true` 并把 `SITE_URL` 改成 `https://域名`** |
| 点登录后按钮永远「处理中…」 | `router.push(next)` + `router.refresh()` 同事件连用，App Router 卡在 pending | 改成 `window.location.assign(next)` 整页跳转；fetch 加 15s 超时。`f6175d2` 已上线 |
| `prisma migrate deploy` 连不上库 | `pg_hba.conf` 本地规则是 `ident` | 改为 `scram-sha-256` 并 reload |
| 编译 pgvector 找不到头文件 | 装的是客户端 `postgresql-devel` | 改装 `postgresql-server-devel`，必要时 `dnf --allowerasing` |
| npm ci 跳过关键脚本 | npm 11 默认拦截安装脚本 | 已 approve `@prisma/client`、`@prisma/engines`、`esbuild`、`prisma` |
| 登录后跳 localhost（本机误判） | 本机 `localhost:3000` 是独立开发库，与 VPS 数据不共享 | 本机开发服务**已全部停止**；数据保留在本机 `lumen-data`，正式环境只认带 IP 的地址 |
| 本机 5432 被 `bun.exe` 占用、连接即断 | 残留僵尸监听进程 | 已清理；本机端口 3000/5432/6379 均已释放 |
| `next start` 提示 standalone 警告 | 构建配置是 `output: 'standalone'` 但用 `next start` 启动 | 警告无害，服务正常，暂不改动 |

排错顺序建议：先看 `curl /api/health` → `systemctl status lumen postgresql redis caddy` → `journalctl -u lumen` → `free -h` / `swapon --show` → 再动代码。

---

## 9. 切 HTTPS 的注意事项（未来）

1. 准备域名并解析到 `47.107.176.75`，安全组放行 443。
2. 当前 Caddy 是 HTTP-only 变体，需换成支持 ACME 的版本，并新增 HTTPS 站点块（保留 8080 或改 80→443 跳转）。
3. VPS `.env`：`SITE_URL` 改成 `https://你的域名`，`COOKIE_SECURE` 改成 `"true"`，重启 `lumen`。
4. **切换后不要再用 `http://47.107.176.75:8080` 测登录** —— Secure Cookie 在 HTTP 下仍会被丢弃，看起来像 bug 复发。必须用 `https://域名` 访问。
5. 同步更新本文件第 1 节的地址表。
