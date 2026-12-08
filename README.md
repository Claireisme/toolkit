# 工具箱

一个静态网站：选择服务器所在地区等条件，复制一条命令，装好服务器软件。网站同时是各工具发布文件的镜像站，所有安装命令都只访问本站，大陆服务器无需访问 GitHub。

## 目前收录

| 工具 | 短链接 | 源码 |
| --- | --- | --- |
| frp-auth 家庭内网穿透 | `/frp` | [Claireisme/frp-auth](https://github.com/Claireisme/frp-auth) |
| 3x-ui 面板 | 无（直接用官方脚本，仅境外服务器） | [MHSanaei/3x-ui](https://github.com/MHSanaei/3x-ui) |
| 阿里云探针清理 | `/scripts/clean-aliyun.sh` | 本仓库脚本 |

## 结构

```text
site/                 网站（纯静态，无构建步骤）
  index.html
  assets/app.js       目录页与安装向导
  assets/style.css    浅色 / 深色跟随系统
  tools/index.json    工具目录（显示顺序）
  tools/<id>.json     每个工具的介绍与安装向导
mirror.list           需要镜像的工具：<短名> <GitHub 仓库>
deploy/setup.sh       在服务器上一次性部署
deploy/sync.sh        定时同步（网站内容 + 各工具最新 Release）
deploy/toolkit.caddy.tmpl  Caddy 站点配置模板
```

## 新增一个工具

上游脚本写死了从 GitHub 下载（如 3x-ui）的工具不做镜像，只需第 3 步，命令直接用上游脚本，并在说明中注明大陆服务器无法使用。

1. 工具仓库的 GitHub Release 中要有 `install.sh`（建议同时提供 `SHA256SUMS`，同步时会校验）。
2. 在 `mirror.list` 加一行：`<短名> <owner/repo>`。短名就是网址：`https://本站/<短名>` 返回最新版本的 `install.sh`，其他文件在 `/dl/<短名>/latest/`。
3. 新建 `site/tools/<短名>.json`，并把短名加进 `site/tools/index.json`。

改了 `site/assets/` 下的文件时，把 `site/index.html` 中引用它的 `?v=` 版本号加 1：宝塔等面板的 nginx 默认让浏览器缓存 js / css 12 小时。

`tools/<id>.json` 的字段：

| 字段 | 说明 |
| --- | --- |
| `name` / `tagline` / `tags` / `features` / `repo` | 卡片与详情页的介绍 |
| `icon` | 可选：项目图标，放在 `site/assets/icons/`（不直接引用 GitHub 上的图片，大陆打不开），写相对路径如 `assets/icons/<id>.png` |
| `script` | 可选：“想先看看脚本”的链接。未镜像、直接用上游脚本的工具填上游地址，默认是本站短链接 |
| `steps` | 向导问题，按顺序显示，前一个答完才显示下一个；`when` 决定是否出现 |
| `fields` | 可选的输入项（如域名），填写后作为 `flag 值` 追加到命令；只允许字母、数字和 `. _ @ + -` |
| `results` | 按 `when` 匹配回答，第一个匹配的结果生效：`command`（`{origin}` 换成本站地址）、`status`（`ready` 可用 / `soon` 开发中）、`before` / `after` 安装前后的说明、`yesFlag`（全部字段都填写时追加，跳过询问） |

`when` 的写法：`{"region": "cn"}` 表示回答等于 `cn`；`{"access": "!ip"}` 表示不等于 `ip`（未回答也算不等于）。

## 部署

先把域名解析到服务器，再在服务器上用 root 执行下面的命令。HTTPS 证书由 Caddy 自动申请，脚本会自动选择部署方式：

- 本机已安装 frp-auth：复用 frp-auth 自带的 Caddy，不另占 80/443 端口。
- 本机没有 frp-auth：从系统软件源安装 Caddy（Debian / Ubuntu），需要 80/443 端口空闲。
- 已有网站服务器（如宝塔面板的 nginx）：加 `--www <目录>`，脚本只把文件同步到该目录，并打印需要加入的 nginx 规则（模板见 `deploy/nginx.conf.tmpl`）。网站根目录指向 `<目录>/site`，HTTPS 由现有服务器负责。

```bash
curl -fsSL https://raw.githubusercontent.com/Claireisme/toolkit/main/deploy/setup.sh | sh -s -- --domain tools.example.com
```

之后每 10 分钟自动同步一次：推送到本仓库 `main` 的改动、各工具新发布的版本都会自动上线。手动同步：`systemctl start toolkit-sync`，日志：`journalctl -u toolkit-sync`。

## 本地预览

```bash
python3 -m http.server 8790 --directory site
```

打开 http://127.0.0.1:8790 。本地预览时短链接（如 `/frp`）不可用，它由服务器上的 Caddy 提供。

## 许可证

[MIT](LICENSE)
