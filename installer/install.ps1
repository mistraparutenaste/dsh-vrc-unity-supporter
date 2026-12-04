<#
.SYNOPSIS
  Installs the VRChat avatar preset into DeepSeek Harness.

.DESCRIPTION
  Finds the DeepSeek Harness installation, installs the bundle into one profile with the
  supported `dsh plugin` command, and verifies the result before reporting success.

  It changes only <profile>\package.json, its lockfile and node_modules. It backs those up
  first, restores them when a step fails, and never touches registry, PATH or Unity projects.

.PARAMETER Profile
  Profile to install into. Default: desktop (the profile the Desktop app uses).

.PARAMETER Version
  Exact version to install, for example 0.1.1. Default: the newest published version.

.PARAMETER InstallDir
  DeepSeek Harness installation directory. Default: detected from the uninstall registry key.

.PARAMETER Force
  Continue even when DeepSeek Harness is running. Not recommended: the app owns the profile.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1
#>
[CmdletBinding()]
param(
    [string]$Profile = 'desktop',
    [string]$Version,
    [string]$SourcePath,
    [string]$InstallDir,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch { }
$PackageName = 'dsh-vrc-unity-supporter'
$script:LogPath = Join-Path $env:TEMP ("dsh-vrc-unity-install-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + ".log")

function Say([string]$text, [string]$color = 'Gray') {
    Write-Host $text -ForegroundColor $color
    try { Add-Content -LiteralPath $script:LogPath -Value $text -Encoding UTF8 } catch { }
}

function Fail([string]$text, [string]$hint, [int]$code) {
    Say ''
    Say "失敗: $text" 'Red'
    if ($hint) { Say "対処: $hint" 'Yellow' }
    Say ''
    Say "ログ: $($script:LogPath)" 'DarkGray'
    exit $code
}

function Find-DshInstallDir {
    param([string]$Override)

    if ($Override) {
        if (Test-Path (Join-Path $Override 'resources\runtime\cli\bin\dsh.cmd')) { return $Override }
        return $null
    }

    foreach ($key in @(
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
        foreach ($item in Get-ItemProperty $key -ErrorAction SilentlyContinue) {
            if ($item.DisplayName -like '*DeepSeek Harness*' -and $item.InstallLocation) {
                if (Test-Path (Join-Path $item.InstallLocation 'resources\runtime\cli\bin\dsh.cmd')) {
                    return $item.InstallLocation
                }
            }
        }
    }

    foreach ($candidate in @(
            (Join-Path $env:LOCALAPPDATA 'Programs\DeepSeek Harness'),
            (Join-Path $env:ProgramFiles 'DeepSeek Harness'))) {
        if ($candidate -and (Test-Path (Join-Path $candidate 'resources\runtime\cli\bin\dsh.cmd'))) {
            return $candidate
        }
    }
    return $null
}

function Invoke-Dsh([string]$DshCmd, [string[]]$DshArguments, [string]$OutFile, [string]$ErrFile) {
    $proc = Start-Process -FilePath $DshCmd -ArgumentList $DshArguments -NoNewWindow -Wait -PassThru `
        -RedirectStandardOutput $OutFile -RedirectStandardError $ErrFile
    $stdout = if (Test-Path $OutFile) { Get-Content $OutFile -Raw -Encoding UTF8 } else { '' }
    $stderr = if (Test-Path $ErrFile) { Get-Content $ErrFile -Raw -Encoding UTF8 } else { '' }
    $combined = "$stdout$stderr"
    return [pscustomobject]@{ Code = $proc.ExitCode; Output = $combined.Trim() }
}

function Read-ProfileManifest([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $text = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    return [pscustomobject]@{ Json = ($text | ConvertFrom-Json); HasBom = $hasBom }
}

# ---------------------------------------------------------------- main ------
Say '=== VRChat アバター改変プリセット インストーラ ===' 'Cyan'
Say ''

Say '[1/5] DeepSeek Harness を探しています...'
$root = Find-DshInstallDir -Override $InstallDir
if (-not $root) {
    Fail 'DeepSeek Harness が見つかりませんでした。' 'DeepSeek Harness をインストールしてから実行してください' 1
}
$dshCmd = Join-Path $root 'resources\runtime\cli\bin\dsh.cmd'
$installedVersion = ''
$versionFile = Join-Path $root 'version'
if (Test-Path $versionFile) { $installedVersion = (Get-Content $versionFile -Raw).Trim() }
Say "  $root  (version $installedVersion)" 'DarkGray'

Say '[2/5] 実行中の DeepSeek Harness を確認しています...'
$running = @(Get-Process -Name 'DeepSeek Harness' -ErrorAction SilentlyContinue)
if ($running.Count -gt 0 -and -not $Force) {
    Fail 'DeepSeek Harness が起動中です。' 'アプリを終了してから、もう一度実行してください（-Force で強行できますが推奨しません）' 2
}
if ($running.Count -gt 0) { Say '  起動中ですが -Force が指定されたので続行します。' 'Yellow' }
else { Say '  起動していません。' 'DarkGray' }

$profileRoot = Join-Path (Join-Path $env:USERPROFILE '.dsh') "profiles\$Profile"
$expectedVersion = $Version
if ($SourcePath) {
    if (-not (Test-Path -LiteralPath $SourcePath -PathType Container)) {
        Fail "指定されたソースフォルダが見つかりません: $SourcePath" '正しいフォルダパスを指定して再実行してください' 3
    }
    $resolvedSource = (Resolve-Path -LiteralPath $SourcePath).Path
    $srcPkg = Join-Path $resolvedSource 'package.json'
    if (Test-Path -LiteralPath $srcPkg -PathType Leaf) {
        try { $expectedVersion = [string](Get-Content -LiteralPath $srcPkg -Raw -Encoding UTF8 | ConvertFrom-Json).version } catch { }
    }
    $spec = 'file:' + ($resolvedSource -replace '\\', '/')
} elseif ($Version) {
    $spec = "$PackageName@$Version"
} else {
    $spec = "$PackageName@latest"
}
Say "[3/5] プロファイル '$Profile' に $spec をインストールしています..."

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$manifestPath = Join-Path $profileRoot 'package.json'
$lock = Join-Path $profileRoot 'pnpm-lock.yaml'
$backup = $null
$lockBackup = $null
$previousSpec = ''
if (Test-Path $manifestPath) {
    $backup = Join-Path $profileRoot "package.json.bak-$stamp"
    Copy-Item $manifestPath $backup -Force
    if (Test-Path $lock) {
        $lockBackup = "$lock.bak-$stamp"
        Copy-Item $lock $lockBackup -Force
    }
    try {
        $deps = (Read-ProfileManifest $manifestPath).Json.dependencies
        if ($deps -and ($deps.PSObject.Properties.Name -contains $PackageName)) { $previousSpec = [string]$deps.$PackageName }
    } catch { }
}

$tmp = Join-Path $env:TEMP "dsh-vrc-install-$stamp"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
$script:unlinked = $false

# Puts package.json and the lockfile back. If a development link was removed, adds it again
# so node_modules points at the linked folder as before.
function Restore-Profile {
    if ($backup -and (Test-Path $backup)) { Copy-Item $backup $manifestPath -Force }
    if ($lockBackup -and (Test-Path $lockBackup)) { Copy-Item $lockBackup $lock -Force }
    if ($script:unlinked -and $previousSpec) {
        $relink = Invoke-Dsh $dshCmd @('plugin', '--profile', $Profile, 'add', $previousSpec) (Join-Path $tmp 'out-relink.txt') (Join-Path $tmp 'err-relink.txt')
        foreach ($line in ($relink.Output -split "`n")) { if ($line.Trim()) { Say ("  " + $line.TrimEnd()) 'DarkGray' } }
    }
    Say '  プロファイルを実行前の状態に戻しました。' 'Yellow'
}

# pnpm keeps an existing link: dependency even when add is given another spec
# ("Already up to date"), so remove the link first. Only the link goes; the linked folder stays.
if ($previousSpec -like 'link:*') {
    Say "  開発用のリンク（$previousSpec）を外してから入れ直します。リンク先のフォルダは変更しません。" 'Yellow'
    $unlink = Invoke-Dsh $dshCmd @('plugin', '--profile', $Profile, 'remove', $PackageName) (Join-Path $tmp 'out-unlink.txt') (Join-Path $tmp 'err-unlink.txt')
    foreach ($line in ($unlink.Output -split "`n")) { if ($line.Trim()) { Say ("  " + $line.TrimEnd()) 'DarkGray' } }
    if ($unlink.Code -ne 0) {
        Restore-Profile
        Fail '開発用のリンクを外せませんでした。' 'ログを添えて報告してください' 3
    }
    $script:unlinked = $true
}

$result = Invoke-Dsh $dshCmd @('plugin', '--profile', $Profile, 'add', $spec) (Join-Path $tmp 'out.txt') (Join-Path $tmp 'err.txt')

foreach ($line in ($result.Output -split "`n")) { if ($line.Trim()) { Say ("  " + $line.TrimEnd()) 'DarkGray' } }

if ($result.Code -ne 0) {
    Restore-Profile
    Fail 'インストールに失敗しました。' 'ネットワークと npm レジストリへの到達を確認し、時間をおいて再実行してください' 3
}

Say '[4/5] インストール結果を検証しています...'
$modulesPath = Join-Path $profileRoot "node_modules\$PackageName\package.json"
if (-not (Test-Path $manifestPath)) { Fail 'プロファイルの package.json が見つかりません。' 'ログを添えて報告してください' 4 }

$manifest = Read-ProfileManifest $manifestPath
$declared = @($manifest.Json.dependencies.PSObject.Properties.Name) -contains $PackageName
$onDisk = Test-Path $modulesPath
$bundles = @($manifest.Json.dsh.profile.bundles)
$selected = $bundles -contains $PackageName
$diskVersion = ''
if ($onDisk) { $diskVersion = [string](Get-Content $modulesPath -Raw -Encoding UTF8 | ConvertFrom-Json).version }

if ($SourcePath -and $expectedVersion -and $diskVersion -ne $expectedVersion) {
    Say "  バージョンが一致しないため再適用します（検出: $diskVersion / 期待: $expectedVersion）..." 'Yellow'
    $retry = Invoke-Dsh $dshCmd @('plugin', '--profile', $Profile, 'add', '--force', $spec) (Join-Path $tmp 'out-retry.txt') (Join-Path $tmp 'err-retry.txt')
    foreach ($line in ($retry.Output -split "`n")) { if ($line.Trim()) { Say ("  " + $line.TrimEnd()) 'DarkGray' } }
    $manifest = Read-ProfileManifest $manifestPath
    $declared = @($manifest.Json.dependencies.PSObject.Properties.Name) -contains $PackageName
    $onDisk = Test-Path $modulesPath
    $bundles = @($manifest.Json.dsh.profile.bundles)
    $selected = $bundles -contains $PackageName
    $diskVersion = if ($onDisk) { [string](Get-Content $modulesPath -Raw -Encoding UTF8 | ConvertFrom-Json).version } else { '' }
}

Say ("  dependencies : " + $(if ($declared) { 'OK' } else { 'NG' }))
Say ("  node_modules : " + $(if ($onDisk) { "OK ($diskVersion)" } else { 'NG' }))
Say ("  bundles      : " + $(if ($selected) { 'OK (有効)' } else { 'NG (未選択)' }))
if ($manifest.HasBom) { Say '  警告: package.json に BOM が付いています。' 'Yellow' }

if (-not $declared -or -not $onDisk) {
    Restore-Profile
    Fail 'インストール後の検証に通りませんでした。' 'ログを添えて報告してください' 4
}
if ($SourcePath -and $expectedVersion -and $diskVersion -ne $expectedVersion) {
    Restore-Profile
    Fail "インストール後のバージョンが一致しません（検出: $diskVersion / 期待: $expectedVersion）。" 'DeepSeek Harness を終了した状態で再実行するか、一度アンインストールしてから再導入してください' 4
}
if (-not $selected) {
    Fail 'バンドルが有効化されていません。' 'DSH の Plugins 画面で VRChat Avatar を有効にしてください' 4
}

Say '[5/5] 完了しました。' 'Green'
Say ''
Say '次の手順:' 'White'
Say '  1. DeepSeek Harness を起動する'
Say '  2. 新しいセッションを作る（既存セッションには反映されません）'
Say '  3. プリセットで「VRChat Avatar」を選ぶ'
Say ''
Say "  インストール先 : $profileRoot" 'DarkGray'
Say "  パッケージ     : $PackageName@$diskVersion" 'DarkGray'
if ($backup) { Say "  バックアップ   : $backup" 'DarkGray' }
Say "  ログ           : $($script:LogPath)" 'DarkGray'
Say ''
exit 0
