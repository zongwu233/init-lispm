# init-lispm.el

在现有 Emacs 配置里接入 **LispM**（Agent / UI / Kernel / Browser / Auth，独立组件版，不需要 LispM Desktop）的个人配置模块。

原本是 `~/.emacs.d/init-v2.org` 里的一段 tangle 代码，现在抽成 `~/.emacs.d/site-lisp/init-lispm/` 下的独立仓库，单独修改、单独提交。

- 不包含任何密钥、模型凭据或机器私有的路径配置；这些都在仓库外的
  `~/.config/emacs/lispm-local.el`。
- 没有安装 LispM 的机器（如原生 Windows Emacs）会自动跳过，不会报错。

## 安装

1. 把本仓库 clone 到 `~/.emacs.d/site-lisp/init-lispm/`（`site-lisp/` 下每个子目录都会被加入 `load-path`）：

   ```elisp
   (let ((site-lisp (locate-user-emacs-file "site-lisp")))
     (when (file-directory-p site-lisp)
       (dolist (dir (directory-files site-lisp t "\\`[^.]"))
         (when (file-directory-p dir)
           (add-to-list 'load-path dir)))))
   ```

2. 在 init 里 `(require 'init-lispm)`（确保排在 `load-path` 设置之后）。
3. 首次加载时用 `~/.config/emacs/lispm-local.el` 放本机私有配置（模型、backend、路径等）：

   ```elisp
   ;; ~/.config/emacs/lispm-local.el
   (setq lispm-directory "~/.lispm/")
   ;; 模型/backend 等
   ```

需要的 LispM 组件位于 `~/.lispm/sys/`（`lispm-ui`、`lispm-kernel`、`lispm-auth`、`lispm-agent`、`lispm-browser`），由本文件加入 `load-path`。不存在 `~/.lispm/sys/lispm-agent/lisp/lispm-agent.el` 时整个模块不生效。

## 功能

- **LispM 组件接入**：加入 `~/.lispm/sys/*` 到 `load-path`，加载 `~/.config/emacs/lispm-local.el`，`require` `lispm-agent` / `lispm-kernel-desktop` / `lispm-kernel-exec`，启用会话与执行模式、mode-line。
- **mode-line token / 上下文读数**：在 LispM 会话 buffer 的 mode-line 显示 `Nk/1.0M`（当前上下文与模型窗口，超过压缩阈值变红）；输入/输出/缓存 token 数、上次上报上下文与压缩阈值放在鼠标悬停 tooltip 里。模型窗口由 `my/lispm-model-context-windows` 提供。
- **chat buffer 的短 mode-line**：在 `lispm-chat-mode` buffer 里，mode-line 的 buffer 名显示为 `✦ <角色>`（如 `✦ assistant`，真实 buffer 名不变，tooltip 给全名）；LispM 的 `λ[...]` 忙碌 agent 段只把当前 chat 自己的 agent 显示为状态点（`●` 工作中、`!` 等待回答），其它忙碌 agent 仍列在 `λ[...]` 里。53 列窗口下渲染宽度约从 118 列降到 70 列。
- **压缩阈值 = 模型窗口的 60%，上限 200k token**：`my/lispm-compact-window-ratio`（默认 0.6）计算窗口比例，再由 `my/lispm-compact-max-tokens`（默认 200000）封顶；1M 窗口 → 200000，未知模型保持原值。
- **空闲压缩提前到阈值的 50%**：`my/lispm-compact-idle`（默认 0.5，LispM 原默认 0.75）——回合结束后只要估算上下文超过阈值的这一比例，Emacs 空闲时就清理旧工具结果并交班压缩，不必等到下次发消息。
- **会话保存去抖动**：LispM 在每个模型步骤和工具结果都会整文件保存会话（普通路径 `lispm-turns-request` / `lispm--dispatch`，kernel 控制平面路径 `lispm-control-plane--apply-step-response` / `lispm-control-plane--apply-tool-result`）；这些保存延后 `my/lispm-save-debounce-delay`（默认 1.5 秒）并合并，流式响应期间不保存半截内容；回合开始/结束、审批、handover、退出、关闭 buffer 仍立即保存。保存不再写入 `*Messages*`（`inhibit-message` 只隐藏 echo area，`save-buffer` / `write-region` 仍会记日志，现用 `save-silently` 与 `message-log-max` 静默）。
- **LispM Browser**：图形界面且有 xwidgets 时加载 `lispm-browser`；WSLg 下自动设 WebKitGTK 的环境变量，避免白屏。
- **会话/对话/Office 视图切换键**：`C-c C-t`（transcript）、`C-c C-o` / `C-c O`（office↔conversation）。
- **欢迎框边框对齐**：把默认字体画不出单格宽的符号（`✢✳✶✻✽✓✗✦`）映射到 `my/lispm-symbol-font`（默认 `DejaVu Sans Mono`）。
- **默认模型 Kimi K3**：`~/.config/emacs/lispm-local.el` 的 `my/lispm-setup-backends` 设 `lispm-backend` 为 `moma-kimi`（模型 `kimi/kimi-k3`，Moma 网关），`lispm-model` 保持 `nil` 以沿用后端自带模型。
- **`/model` 按模型名切换后端**：上游 `lispm-chat-model` 只在 agent 未指定后端时才从 `lispm-model-choices` 推断后端；本机默认后端是 `moma-kimi`，直接 `/model deepseek-v4.1-flash-1214` 会把 DeepSeek 模型名发到 Moma 网关。`my/lispm--chat-model-around` 会先在 `lispm-model-choices` 里按模型名找到所属后端再切换：`/model Deepseek-V4-Flash` 走 `moma-deepseek`、`/model kimi/kimi-k3` 走 `moma-kimi`（都在 Moma 网关），`/model deepseek-v4.1-flash-1214` 走 `bailian-deepseek`。
- **右侧文件活动面板**：替代 LispM 原来的文件预览 stage 窗格（`kind` 为 `code` 的 `lispm-stage-window` 被拦截返回 nil；shell/eval/web stage 不受影响）。回合中每读写一个文件，就在会话帧右侧的普通 side window（slot 1，非 dedicated）打开/更新 `*lispm-files <agent>*` 缓冲区：列出本回合读/改过的文件（最近的在最上，`● 进行中`、`· 已完成`、`✗ 出错`，显示 `reading`/`editing`/`written` 等状态与相对根目录的路径），`RET` 或鼠标点击打开文件，`g` 刷新。
  - 宽度按帧宽 `my/lispm-files-width-ratio`（默认 0.30）计算，夹在 `my/lispm-files-min-width`（24）与 `my/lispm-files-max-width`（60）之间，并给会话窗口保留至少 `my/lispm-files-main-min-width`（72）列。
  - 用户可以用 `q`、`C-x 0`（在会话窗口或面板窗口按都行；只有面板一个兄弟窗口时 `delete-window` 会改为删面板而不是报错）、`C-x 1`（在面板里按会删面板保留会话）、鼠标点击等任何方式关闭；一旦用户关了，本回合不再自动弹出，直到下一个回合才重新允许。
  - 回合一结束（agent 回到 idle）面板自动关闭并清空列表；`C-c f` 在会话里手动开关面板；`my/lispm-files-panel` 设为 nil 可恢复 LispM 原生文件预览窗格。
  - 跟踪的工具：`read_file`、`read_buffer`、`edit_file`、`edit_buffer`、`write_file`、`edit_definition`、`eval_definition`、`xref_definitions`、`xref_references`、`flymake_diagnostics`。
- **stage 分屏限宽**：`my/lispm-stage-width-ratio`（默认 0.4），stage 永远开在右侧、最多占窗口宽度的该比例，会话窗口保留其余宽度。
- **popper 弹窗保持底部**：popper 弹窗（`*Messages*`、`*Compile-Log*`、`*Warnings*`、帮助等）一律用 popper 默认的底部位置，包括在显示 LispM 会话的帧里；LispM 会话帧的右侧只留给文件活动面板和 stage。补全列表 `*Completions*` 不归 popper 管（`init-window.el`），用 Emacs 默认显示。
- **工作目录免审批（记住）**：写入 agent 根目录之外的新目录时，审批框会多出第 3 个选项
  `Yes, and always allow writes under <目录> (remembered)`；选中后该目录加入
  `my/lispm-trusted-directories`（存入 `custom-file`），以后对该目录的写入直接放行。
  - 提议的目录：位于 `my/lispm-project-roots`（`~/project/`、`~/src/` 等）下的，取该项目根的第一层子目录；否则就近找含项目标记（`.git`、`package.json` 等）的目录；再不行用文件所在目录。
  - `~/`、`/`、`/usr/` 等过宽目录永远不会被信任；只放宽「路径是否在根目录内」这一项检查。
  - 可手动添加：`(add-to-list 'my/lispm-trusted-directories "~/some/dir/")`。

## 可配置变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `my/lispm-root-directory` | `~/.lispm` | LispM 安装目录（只读常量） |
| `my/lispm-mode-line-tokens` | `t` | 是否在 mode-line 显示上下文读数（`Nk/1.0M`，细节见 tooltip） |
| `my/lispm-model-context-windows` | deepseek-v4 系列 → 1000000；Deepseek-V4-Flash → 128000（omp 的 Moma 配置）；kimi/kimi-k3 → 200000 | 模型上下文窗口 alist（`(模型名 . token 数)`） |
| `my/lispm-compact-window-ratio` | `0.6` | 压缩阈值占模型窗口的比例；`nil` 关闭 |
| `my/lispm-compact-max-tokens` | `200000` | 压缩阈值的硬上限；`nil` 不封顶 |
| `my/lispm-compact-idle` | `0.5` | 回合结束空闲时，估算上下文超过阈值的这一比例就压缩交班（LispM 默认 0.75；`nil` 只在回合开始压缩） |
| `my/lispm-save-debounce-delay` | `1.5` | 合并每步会话保存（含控制平面）的延迟秒数；`nil` 每次保存 |
| `my/lispm-symbol-font` | `"DejaVu Sans Mono"` | 修正单格宽符号使用的字体；`nil` 不处理 |
| `my/lispm-stage-width-ratio` | `0.4` | stage 窗格最大宽度占比；`nil` 用 LispM 默认规划 |
| `my/lispm-project-roots` | `~/project/` `~/src/` 等 | 「每个子目录一个项目」的根目录列表（用于提议信任哪个目录） |
| `my/lispm-trusted-directories` | `nil` | 免审批的信任目录列表（持久化在 `custom-file`） |
| `my/lispm-files-panel` | `t` | 是否用右侧文件活动面板代替 LispM 原生 code stage 窗格 |
| `my/lispm-files-width-ratio` | `0.30` | 文件面板最大宽度占帧宽的比例 |
| `my/lispm-files-min-width` / `-max-width` | `24` / `60` | 文件面板宽度上下限（列） |
| `my/lispm-files-main-min-width` | `72` | 文件面板打开时给会话窗口保留的最少列数 |

## 文件

- `init-lispm.el` — 全部代码（单个文件，约 1510 行）。

## 备注

- 本仓库是 `~/.emacs.d`（父仓库）的 gitlink 子仓库，父仓库里 `init-v2.org` 只留了一段引用说明，不再内嵌代码，也不再用 org-babel tangle 生成它。
- 代码中通过 `with-eval-after-load` / `advice-add` 与 LispM 的内部函数交互（`lispm-tools--in-root-p`、`lispm-chat--options`、`lispm-chat--answers`、`lispm-chat-answer`、`lispm-chat-model`、`lispm--mode-line`、`doom-modeline-segment--buffer-info`、`lispm-ui-stage-plan-initial-split`、`lispm-stage-window`、`delete-window`、`quit-window`、`delete-other-windows` 等），并挂在 `lispm-tool-call-functions`、`lispm-state-change-functions`、`lispm-session-end-functions` 上；升级 LispM 组件后如发现异常，先看这些接口是否变了。
