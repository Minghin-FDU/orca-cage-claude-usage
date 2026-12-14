# orca-cage-claude-usage

在 **Windows 本机 Orca 原生用量面板**中显示 **Cage** 内运行的 Claude 5 小时 / 7 天用量与重置时间，并让 Orca 本机 PowerShell 终端直接调用 Cage 里的 Claude，无需切换到 SSH 主机。

## 特性与安全边界

- **不复制凭据**：Claude 仅在 Cage 内运行，不将 Cage 的登录令牌、凭据文件或配置目录复制到 Windows。
- **不改安装包**：不修改 Orca 签名安装包（`app.asar`），不直接写 Orca 数据库，不安装额外状态栏插件。
- **零认证泄漏**：启动 Cage 前自动剥离 `ORCA_AGENT_HOOK_*` 环境变量，绝不把 Orca 内部 Hook 认证信息转发给 Cage。
- **严谨的数据校验**：
  - 仅在 Cage 有**唯一**启用且就绪（`enabled && status == "ready"`）账号且 `usage_status == "reported"` 时上报；
  - `0%` 作为有效值正常上报，缺失或已过期窗口省略，不将缺失当作 `0%`；
  - 超过缓存新鲜度阈值（默认 20 分钟）的旧读数默认跳过，不伪装成刚刷新的数据。

## 文件说明

- `report-cage-usage.ps1`：只读读取 Cage 的 5 小时 / 7 天用量与重置时间，通过 Orca 官方本地 `/statusline/claude` 通道上报至原生用量面板。
- `cage-claude-orca.ps1`：Orca 本机终端包装器，在启动/退出会话时自动触发上报，并完整透传参数、标准流与退出码到 Cage。

## 快速开始（Windows）

### 1. 配置环境变量（按你的本机安装路径）

在系统或 PowerShell `$PROFILE` 中设置：

```powershell
$env:CAGE_EXE_PATH = 'C:\path\to\Cage\resources\cage.exe'
# 可选：如果你已有路径转换包装器（如 cage-claude.exe），可指定：
# $env:CAGE_CLAUDE_WRAPPER = 'C:\path\to\cage-claude.exe'
```

### 2. 在 PowerShell `$PROFILE` 中接入本机终端

在 Windows PowerShell 5.1（`~\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1`）和/或 PowerShell 7（`~\Documents\PowerShell\Microsoft.PowerShell_profile.ps1`）中加入：

```powershell
function claude {
    & 'C:\path\to\orca-cage-claude-usage\cage-claude-orca.ps1' @args
}
```

### 3. 防止 Orca 后台刷新覆盖（重要）

在 Orca 的 **AI 账户 → Claude → 设置（滑块图标）** 中，关闭 **Claude OAuth 用量轮询**，避免 Windows 本机无本地凭据的轮询覆盖刚上报的 `live-session` 读数。

### 4. 手动单次同步测试（不发计费消息）

在 Orca 本地 Windows 工作区的终端里运行：

```powershell
.\report-cage-usage.ps1 -Refresh -VerboseStatus
```

正常情况下会输出类似：

```text
REPORTED: HTTP=204 five_hour=3% seven_day=0% checked_age_min=0
```

随后即可在 Orca 底栏原生用量弹窗与 AI 账户中看到对应百分比和重置时间。

## 使用范围与回退

- **适用范围**：基于 Orca 原生 `/statusline/claude` 会话通道实现，属于**“本地会话启动后/会话期间可用”**（无常驻后台服务；重启 Orca 后需在本地终端运行一次 `claude` 或 `report-cage-usage.ps1` 重新同步）。
- **回退**：删除 PowerShell `$PROFILE` 中的 `claude` 函数及本仓库目录即可完全恢复，不影响原有 Windows `claude` 或其他工具。

## License

MIT
