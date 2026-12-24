# Web 工具迁移与重构报告（目标分支：`Hana-ame/Tools` → `html`）

- **源仓库**：`Hana-ame/Hana-ame`（分支 `proj/react-blog`）
- **目标仓库**：`Hana-ame/Tools`（分支 `html`）
- **零破坏与原生融合**：完全贴合 `Tools/tree/html` 的**零构建纯静态 HTML + PWA** 架构。`Tools/html` 原有的 7 个 Web 工具（`onetab2md/`、`gzip-viewer/`、`md-viewer/`、`json2article/`、`sensenova-image/`、`clipboard-ip-detector/`、`chat/`）以及所有代理脚本、二进制与报告文件**零修改、零删除**；仅在根目录 `index.html` 中追加了新工具入口卡片。
- **语法与规范验证**：所有 15 个新工具的 `index.html` 内联脚本及 `shared/moonchan-utils.js` 均已通过 `node --check` 静态语法校验；每个工具均配有独立 `manifest.json`、`sw.js` 与 4 套 PWA 图标，开箱即可直接托管至 GitHub Pages / 静态服务器。

---

## 一、与 `Tools/tree/html` 既有工具的去重策略

检查 `Tools/tree/html` 后发现以下两类工具已存在更成熟的原版实现，本次迁移**刻意保留原版、不覆盖不冲突**：
1. **`chat/`（AI Chat）**：`Tools/html` 已内置模块化流式对话与思考过程展示，不再重复迁入 `react-blog/src/chat/`。
2. **`md-viewer/`（Markdown 预览器）**：`Tools/html` 已内置基于 `marked` + `highlight.js` 的远程 `.md` 渲染器，不再重复迁入 `react-blog/src/MarkDownParser/`。

---

## 二、架构级重构（从 CRA 彻底改为 `Tools/html` 原生零构建静态 PWA）

| 维度 | 原仓库 (`proj/react-blog`) 痛点 | 新架构 (`Tools/tree/html`) 重构方案 |
| :--- | :--- | :--- |
| **构建方式** | 老旧 CRA (`react-scripts`) + `react-app-rewired`，需安装数百 MB `node_modules` 才能构建 | **零构建纯静态 HTML/CSS/JS**，与 `gzip-viewer/`、`md-viewer/` 等现有工具风格完全一致，直接 push 即可生效 |
| **子模块黑洞** | 依赖空子模块 `src/Tools`（`@/Tools/Proxy/utils`、`../Tools/shijima`、`../Tools/concurrent/concurrent`、`../Tools/localstorage/useLocalStorageStatus`） | 新增 `shared/moonchan-utils.js`，零依赖纯 JS 实现 `getProxyURL`、`fetchWithProxy`、`parseRootDomain`、`encodeBase58`、`runWithConcurrency` |
| **PWA 规范** | 仅顶层挂了一个粗糙的 `/sw.js` | 每个迁入工具目录均配备独立 `manifest.json` + `sw.js`（network-first 导航 + cache-first 静态资源）+ 4 套 PWA 图标 |

---

## 三、已迁移并重构的 15 个独立工具目录清单

| # | 工具名称 | 原路径 (`react-blog/src/`) | 新目录 (`Tools/html/`) | 核心“脑溢血”修复与重构亮点 |
| :-: | :--- | :--- | :--- | :--- |
| 1 | **数制转换 & 位域提取** | `calc/` | `number-converter/` | 删掉连续重复的 **5 个 `<BaseSelector />`**；修复空输入导致 `BigInt("0x")` 崩溃；补齐位域越界校验与点击即复制 |
| 2 | **Bilibili 封面提取** | `bilicover/` | `bili-cover/` | 合并重复的 `BV.js`/`B23.js`/`Live.js` 为统一解析流程；修复每次渲染重复绑定 `paste` 监听的泄漏；去除子模块依赖 |
| 3 | **Proxy URL 生成器** | `getProxyURL/` | `proxy-url/` | 废弃 V1；用 `shared/moonchan-utils.js` 内纯 JS Base58 解决 `b58` vs `bs58` 依赖错配；自动识别 `sinaimg.cn` 填微博 Referer |
| 4 | **文件上传中心** | `upload/` | `file-upload/` | 修复分片上传 `'Content-Length': (start - end)` **传负数**且触发浏览器禁止头告警的 Bug；合并分片 / WSL 直传 / Chat 嵌入页三合一 |
| 5 | **OCR & 图像翻译** | `ocr/` | `ocr/` | 清理 1478 行废弃的 `OCRApp.tsx` / `V2`；修复 `isImageUrl` 恒为 `true` 的 Bug；新增交互式复选框开关并兼容 URL 参数 |
| 6 | **LaTeX 转换 & 预览** | `latex/` | `latex-editor/` | 合并原 `Latex.js` 与跑不通的 `MathJax.js`；支持 `$`/`$$`/`\[...\]` 三种定界符互转 + MathJax 3 实时渲染 |
| 7 | **快捷记账板** | `bill/` | `bill-tracker/` | **推倒重写**：移除 `react-native-web` 与 23 个重复 `id: 'A'` 占位按钮；改用纯 Web + `localStorage` + 自定义预设 + CSV 导出 |
| 8 | **RocketMan HTTP 调试器** | `browser/` | `http-client/` | 修复 `headers.map` 副作用与吞异常问题；新增状态码、耗时、JSON 格式化、Header 删除与 `proxy.moonchan.xyz` 绕过 CORS |
| 9 | **Kuuki Mouse 远程键鼠** | `kuuki-mouse/` | `kuuki-mouse/` | 完整保留与 `websocket/server.py` 兼容的 JSON 协议（鼠标 / 按键 / 文本 / 陀螺仪），补齐连接断开清理与地址管理 |
| 10 | **Mastodon 跨站发帖器** | `wxw/` | `wxw-poster/` | **安全清理**：移除原 `Wxw.tsx` 注释里硬编码的 `mstdn.jp` Access Token；保留剪贴板粘贴传图、媒体管理与 CW/可见性配置 |
| 11 | **HLS (M3U8) 播放器** | `Player/` | `hls-player/` | 移除未声明依赖 `react-hls-player`，直接使用 `hls.js` CDN 并在切换源时显式 `hls.destroy()` 防止内存泄漏 |
| 12 | **倒计时跳转页** | `redirect/` | `redirect/` | 修复 `new URLSearchParams(window.location.href)` 错误；增加 `http:`/`https:` 白名单防御 `javascript:` XSS；无参数时展示链接生成器 |
| 13 | **Ex 镜像连续阅读器** | `exhentai/` | `ex-viewer/` | 清理 3 个重复版本与已弃用的不安全 `Torrents.js`；修复 `setInterval` 泄漏与 `maxRetries = 3000` 死循环风险，收敛为最多 5 次重试 |
| 14 | **3D 推箱子** | `threeCanvas/` | `sokoban-3d/` | Three.js CDN 正交视角重构，支持 WASD/方向键/屏幕按键、步数统计、撤销与重置 |
| 15 | **3D 平面放置编辑器** | `three/boxes/` | `plane-editor-3d/` | Three.js 正交相机点击式平面放置与透明图层管理，完善 Geometry/Material 显式 `dispose()` 回收 |

---

## 四、刻意排除未迁移的内容

- **博客本体**：`blog/`、`markdown/`、`Home.js`、`card/`、`Test.js`
- **已由 `Tools/html` 原生覆盖**：`chat/`（已有更强版本）、`MarkDownParser/`（已有 `md-viewer/`）
- **废弃与实验半成品**：`@Deprecated/`、`sign/`、`avd/`、`pics/`、`phaser/`、`three/example-*`、`components/Notification*`

---

## 五、合入 `Hana-ame/Tools` (`html` 分支) 命令

```bash
git checkout html
unzip Tools-html-migrated.zip -d /tmp/tools-html-migrated

# 仅复制新增目录、共享库、首页入口与报告（原有工具零触碰）
cp -r /tmp/tools-html-migrated/{shared,number-converter,bili-cover,proxy-url,file-upload,ocr,latex-editor,bill-tracker,http-client,kuuki-mouse,wxw-poster,hls-player,redirect,ex-viewer,sokoban-3d,plane-editor-3d} ./
cp /tmp/tools-html-migrated/index.html ./
cp /tmp/tools-html-migrated/MIGRATION_REPORT.md ./

git status
git add .
git commit -m "feat: migrate and refactor 15 web tools from react-blog into html branch"
git push origin html
```
