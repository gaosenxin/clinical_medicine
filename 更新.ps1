# 将当前笔记推送到 GitHub；Cloudflare Pages 会从 GitHub 自动构建网站。
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$RepoRoot = $PSScriptRoot
$Branch = 'main'
$Remote = 'origin'
$MaxGitHubFileMB = 95

function Invoke-Git {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)

    & git -C $RepoRoot @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Git 命令失败：git $($Arguments -join ' ')"
    }
}

function Stop-Script {
    param([string]$Message)
    Write-Host ""
    Write-Host "❌ $Message" -ForegroundColor Red
    Write-Host "脚本已停止，未报告推送成功。" -ForegroundColor Yellow
    exit 1
}

try {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Stop-Script '找不到 git，请先安装 Git 并重新打开终端。'
    }

    if (-not (Test-Path -LiteralPath (Join-Path $RepoRoot '.git'))) {
        Stop-Script "当前脚本所在目录不是 Git 仓库：$RepoRoot"
    }

    $currentBranch = (& git -C $RepoRoot branch --show-current).Trim()
    if ($LASTEXITCODE -ne 0) { Stop-Script '无法读取当前 Git 分支。' }
    if ($currentBranch -ne $Branch) {
        Stop-Script "当前分支是 '$currentBranch'，脚本只允许从 '$Branch' 推送，以免误传其他分支。"
    }

    $remoteUrl = (& git -C $RepoRoot remote get-url $Remote 2>$null)
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($remoteUrl)) {
        Stop-Script "没有配置远程仓库 '$Remote'。"
    }

    # GitHub 单文件硬上限为 100 MB；留出余量，避免上传到最后才失败。
    $oversized = @(Get-ChildItem -LiteralPath $RepoRoot -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object {
            $_.FullName -notmatch '[\\/]\.git[\\/]' -and
            $_.FullName -notmatch '[\\/]node_modules[\\/]' -and
            $_.FullName -notmatch '[\\/]public[\\/]' -and
            $_.Length -ge ($MaxGitHubFileMB * 1MB)
        })
    if ($oversized.Count -gt 0) {
        $details = ($oversized | ForEach-Object {
            "  - $([math]::Round($_.Length / 1MB, 2)) MB  $($_.FullName.Substring($RepoRoot.Length + 1))"
        }) -join [Environment]::NewLine
        Stop-Script "发现可能被 GitHub 拒绝的大文件（>= $MaxGitHubFileMB MB）：$([Environment]::NewLine)$details`n请把大文件移到仓库外，或使用 Git LFS。"
    }

    Write-Host "→ 检查远端仓库连接..." -ForegroundColor Cyan
    Invoke-Git fetch --prune $Remote

    $aheadBehind = (& git -C $RepoRoot rev-list --left-right --count "$Remote/$Branch...HEAD").Trim()
    if ($LASTEXITCODE -ne 0) { Stop-Script "无法比较本地和 $Remote/$Branch。" }
    $counts = $aheadBehind -split '\s+'
    $remoteAhead = [int]$counts[0]
    $localAhead = [int]$counts[1]

    if ($remoteAhead -gt 0) {
        Stop-Script "GitHub 上的 $Branch 有 $remoteAhead 个本地没有的新提交。`n为避免覆盖或产生错误合并，脚本没有自动拉取。`n请先手动运行：git pull --rebase`n确认无冲突后再重新运行本脚本。"
    }

    Invoke-Git add --all

    $staged = (& git -C $RepoRoot diff --cached --name-only)
    if ($LASTEXITCODE -ne 0) { Stop-Script '无法检查暂存区。' }

    if ([string]::IsNullOrWhiteSpace(($staged -join ''))) {
        Write-Host "→ 没有需要提交的新改动。" -ForegroundColor Cyan
    }
    else {
        $commitMessage = "更新笔记 $(Get-Date -Format 'MM-dd HH:mm')"
        Write-Host "→ 提交本地改动..." -ForegroundColor Cyan
        Invoke-Git commit -m $commitMessage
    }

    Write-Host "→ 推送到 GitHub ($Remote/$Branch)..." -ForegroundColor Cyan
    Invoke-Git push $Remote "$Branch`:$Branch"

    $localHash = (& git -C $RepoRoot rev-parse HEAD).Trim()
    $remoteHash = (& git -C $RepoRoot rev-parse "$Remote/$Branch").Trim()
    if ($localHash -ne $remoteHash) {
        Stop-Script "推送命令已返回，但本地与 $Remote/$Branch 的提交不一致，请检查网络和 GitHub 状态。"
    }

    Write-Host ""
    Write-Host "✅ 推送成功：$localHash" -ForegroundColor Green
    Write-Host "Cloudflare Pages 会从 GitHub 自动更新网站。" -ForegroundColor Green
}
catch {
    Write-Host ""
    Write-Host "❌ 更新失败：$($_.Exception.Message)" -ForegroundColor Red
    Write-Host "请根据上面的 Git 报错处理后重试；本次没有报告推送成功。" -ForegroundColor Yellow
    exit 1
}

Write-Host ""
Read-Host '按 Enter 关闭窗口' | Out-Null

