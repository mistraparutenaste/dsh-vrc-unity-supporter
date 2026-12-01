<#
.SYNOPSIS
  Sky-and-hills onboarding GUI wizard for VRChat Avatar (Unity) (dsh-vrc-unity-supporter).
#>
[CmdletBinding()]
param(
    [ValidateSet('', 'ja', 'en')]
    [string]$Language = '',
    [switch]$TestExitAfterLoad,
    [string]$RenderScreenshotsTo = ''
)

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$packageRoot = Split-Path -Parent $scriptDir
$corePath = Join-Path $scriptDir 'setup-core.ps1'
$xamlPath = Join-Path $scriptDir 'setup-ui.xaml'
$localePath = Join-Path $scriptDir 'setup-locale.json'
$logPath = Join-Path $env:TEMP ("dsh-vrc-setup-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + ".log")

function Write-SetupLogFile {
    param([string]$Line)
    try {
        $ts = Get-Date -Format 'HH:mm:ss'
        Add-Content -LiteralPath $logPath -Value "[$ts] $Line" -Encoding UTF8
    } catch { }
}

try {
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    Add-Type -AssemblyName System.Windows.Forms
    . $corePath
} catch {
    $msg = $_.Exception.Message
    Write-SetupLogFile "FATAL startup error: $msg"
    try {
        [System.Windows.MessageBox]::Show(
            "Failed to start Setup GUI:`n$msg`n`nLog: $logPath",
            'VRChat Avatar (Unity) Setup',
            [System.Windows.MessageBoxButton]::OK,
            [System.Windows.MessageBoxImage]::Error
        ) | Out-Null
    } catch { }
    exit 1
}

$pkgInfo = Get-SetupPackageInfo -PackageRoot $packageRoot
$initialLang = if ($Language) { $Language } else { Resolve-SetupDefaultLanguage }
$xamlRaw = Get-Content -LiteralPath $xamlPath -Raw -Encoding UTF8
$window = [Windows.Markup.XamlReader]::Parse($xamlRaw)

function Find-Ui {
    param([string]$Name)
    return $window.FindName($Name)
}

function New-Brush {
    param([string]$Hex)
    $conv = New-Object System.Windows.Media.BrushConverter
    return $conv.ConvertFromString($Hex)
}

$brushes = @{
    BrandBlue   = New-Brush '#2A7AC0'
    MutedGrey   = New-Brush '#A6A6A6'
    NavyText    = New-Brush '#23374D'
    BodyText    = New-Brush '#2D3F52'
    SubtleText  = New-Brush '#476078'
    White       = New-Brush '#FFFFFF'
    Frosted     = New-Brush '#EBFFFFFF'
    BorderBlue  = New-Brush '#C7E3F6'
    DotActive   = New-Brush '#2A7AC0'
    DotInactive = New-Brush '#AAFFFFFF'
    Success     = New-Brush '#15803D'
    SuccessSoft = New-Brush '#DCFCE7'
    Warn        = New-Brush '#B45309'
    WarnSoft    = New-Brush '#FEF3C7'
    Danger      = New-Brush '#B91C1C'
    DangerSoft  = New-Brush '#FEE2E2'
    Info        = New-Brush '#1D4ED8'
    InfoSoft    = New-Brush '#DBEAFE'
}

$slides = @(
    (Find-Ui 'Slide1Welcome'),
    (Find-Ui 'Slide2Env'),
    (Find-Ui 'Slide3Agents'),
    (Find-Ui 'Slide4Project'),
    (Find-Ui 'Slide5Done')
)
$slideTransforms = @(
    (Find-Ui 'Slide1Transform'),
    (Find-Ui 'Slide2Transform'),
    (Find-Ui 'Slide3Transform'),
    (Find-Ui 'Slide4Transform'),
    (Find-Ui 'Slide5Transform')
)
$dots = @(
    (Find-Ui 'Dot0'),
    (Find-Ui 'Dot1'),
    (Find-Ui 'Dot2'),
    (Find-Ui 'Dot3'),
    (Find-Ui 'Dot4')
)

$state = @{
    Lang          = $initialLang
    Locale        = Get-SetupLocale -LocalePath $localePath -Language $initialLang
    CurrentSlide  = 0
    TermsAgreed   = $false
    EnvStatus     = $null
    AgentStatus   = $null
    ProjectStatus = $null
    ProjectPath   = ''
    StarterData   = $null
    Busy          = $false
    LogOpen       = $false
    WorkerPs      = $null
    WorkerHandle  = $null
    WorkerDone    = $null
    LogQueue      = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
}

function Append-Log {
    param([string]$Text)
    if (-not $Text) { return }
    Write-SetupLogFile $Text
    $box = Find-Ui 'TxtLogOutput'
    if ($box) {
        $ts = Get-Date -Format 'HH:mm:ss'
        $box.AppendText("[$ts] $Text`r`n")
        $box.ScrollToEnd()
    }
}

function Open-UrlSafe {
    param([string]$Url)
    if (-not $Url) { return }
    try {
        Start-Process $Url | Out-Null
        Append-Log "Opened URL: $Url"
    } catch {
        Append-Log "Failed to open URL $Url : $($_.Exception.Message)"
    }
}

function Set-BusyState {
    param(
        [bool]$IsBusy,
        [string]$Title = '',
        [string]$Detail = ''
    )
    $state.Busy = $IsBusy
    $overlay = Find-Ui 'BusyOverlay'
    if ($IsBusy) {
        (Find-Ui 'TxtBusyTitle').Text = if ($Title) { $Title } else { $state.Locale.busy.working }
        (Find-Ui 'TxtBusyDetail').Text = if ($Detail) { $Detail } else { $state.Locale.busy.wait }
        $overlay.Visibility = 'Visible'
    } else {
        $overlay.Visibility = 'Collapsed'
    }
    (Find-Ui 'BtnBack').IsEnabled = (-not $IsBusy) -and ($state.CurrentSlide -gt 0)
    (Find-Ui 'BtnNext').IsEnabled = (-not $IsBusy)
    (Find-Ui 'BtnSkip').IsEnabled = (-not $IsBusy)
    (Find-Ui 'BtnWelcomeStart').IsEnabled = (-not $IsBusy) -and $state.TermsAgreed
    foreach ($d in $dots) { $d.IsEnabled = (-not $IsBusy) }
}

function Start-AsyncTask {
    param(
        [string]$Title,
        [string]$Detail,
        [scriptblock]$WorkScript,
        [hashtable]$Params = @{},
        [scriptblock]$OnComplete
    )
    if ($state.Busy) { return }
    Set-BusyState -IsBusy $true -Title $Title -Detail $Detail

    $ps = [powershell]::Create()
    $null = $ps.AddScript({
        param($CoreFile, $WorkCode, $WorkParams, $Queue)
        $ErrorActionPreference = 'Stop'
        . $CoreFile
        $logCb = {
            param($line)
            $Queue.Enqueue([string]$line)
        }
        $WorkParams['LogCallback'] = $logCb
        $sb = [scriptblock]::Create($WorkCode)
        return (& $sb @WorkParams)
    })
    $null = $ps.AddArgument($corePath)
    $null = $ps.AddArgument($WorkScript.ToString())
    $null = $ps.AddArgument($Params)
    $null = $ps.AddArgument($state.LogQueue)

    $state.WorkerPs = $ps
    $state.WorkerDone = $OnComplete
    $state.WorkerHandle = $ps.BeginInvoke()
}

$pollTimer = New-Object System.Windows.Threading.DispatcherTimer
$pollTimer.Interval = [TimeSpan]::FromMilliseconds(100)
$pollTimer.Add_Tick({
    $msg = ''
    while ($state.LogQueue.TryDequeue([ref]$msg)) {
        Append-Log $msg
    }
    if ($state.WorkerHandle -and $state.WorkerHandle.IsCompleted) {
        $ps = $state.WorkerPs
        $handle = $state.WorkerHandle
        $cb = $state.WorkerDone
        $state.WorkerPs = $null
        $state.WorkerHandle = $null
        $state.WorkerDone = $null

        $result = $null
        $err = $null
        try {
            $rawRes = $ps.EndInvoke($handle)
            if ($rawRes -and $rawRes.Count -eq 1) {
                $result = $rawRes[0]
            } elseif ($rawRes -and $rawRes.Count -gt 1) {
                $result = @($rawRes)
            }
            if ($ps.HadErrors -and $ps.Streams.Error.Count -gt 0) {
                $err = ($ps.Streams.Error | ForEach-Object { $_.ToString() }) -join "`n"
            }
        } catch {
            $err = $_.Exception.Message
        } finally {
            try { $ps.Dispose() } catch { }
        }

        while ($state.LogQueue.TryDequeue([ref]$msg)) {
            Append-Log $msg
        }
        Set-BusyState -IsBusy $false
        if ($err) { Append-Log "ERROR: $err" }
        if ($cb) { & $cb $result $err }
    }
})
$pollTimer.Start()

function New-StatusBadge {
    param(
        [string]$Text,
        [string]$Status
    )
    $bg = $brushes.InfoSoft
    $fg = $brushes.Info
    switch ($Status) {
        'PASS' { $bg = $brushes.SuccessSoft; $fg = $brushes.Success }
        'WARN' { $bg = $brushes.WarnSoft;    $fg = $brushes.Warn }
        'FAIL' { $bg = $brushes.DangerSoft;  $fg = $brushes.Danger }
    }
    $border = New-Object System.Windows.Controls.Border
    $border.Background = $bg
    $border.CornerRadius = New-Object System.Windows.CornerRadius(6)
    $border.Padding = New-Object System.Windows.Thickness(8, 3, 8, 3)
    $border.VerticalAlignment = 'Center'
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $Text
    $tb.Foreground = $fg
    $tb.FontSize = 11.5
    $tb.FontWeight = 'SemiBold'
    $border.Child = $tb
    return $border
}

function New-EnvToolRow {
    param($Tool)
    $L = $state.Locale
    $toolLabel = $L.env.tools.($Tool.Id)

    $row = New-Object System.Windows.Controls.Grid
    $row.Margin = New-Object System.Windows.Thickness(0, 0, 0, 12)
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = New-Object System.Windows.GridLength(14)
    $c3 = New-Object System.Windows.Controls.ColumnDefinition; $c3.Width = New-Object System.Windows.GridLength(122)
    $row.ColumnDefinitions.Add($c1)
    $row.ColumnDefinitions.Add($c2)
    $row.ColumnDefinitions.Add($c3)

    # White rounded pill (matching 2.png)
    $pill = New-Object System.Windows.Controls.Border
    $pill.Background = $brushes.White
    $pill.CornerRadius = New-Object System.Windows.CornerRadius(7)
    $pill.Height = 44
    $pill.Padding = New-Object System.Windows.Thickness(16, 0, 14, 0)
    $pill.Effect = $window.FindResource('SoftCardShadow')
    $pill.ToolTip = if ($Tool.Version) { "$toolLabel ($($Tool.Version))`n$($Tool.Detail)" } else { "$toolLabel`n$($Tool.Detail)" }

    $labelTb = New-Object System.Windows.Controls.TextBlock
    $labelTb.Text = $toolLabel
    $labelTb.Foreground = $brushes.BrandBlue
    $labelTb.FontSize = 14.5
    $labelTb.FontWeight = 'Bold'
    $labelTb.VerticalAlignment = 'Center'
    $labelTb.TextTrimming = 'CharacterEllipsis'
    $pill.Child = $labelTb
    [System.Windows.Controls.Grid]::SetColumn($pill, 0)
    $row.Children.Add($pill) | Out-Null

    # Action / Status button (matching 2.png: Blue "インストール" or Grey "導入済")
    $btn = New-Object System.Windows.Controls.Button
    $btn.Height = 44
    $btn.FontSize = 14
    $btn.Padding = New-Object System.Windows.Thickness(8, 0, 8, 0)

    if ($Tool.Status -eq 'PASS') {
        $btn.Content = $L.env.btnInstalled
        $btn.Style = $window.FindResource('MutedButton')
        $btn.IsEnabled = $false
        $btn.ToolTip = $Tool.Detail
    } else {
        $btn.Content = $L.env.btnInstall
        $btn.Style = $window.FindResource('AzureButton')
        $btn.Tag = [pscustomobject]@{
            Id        = $Tool.Id
            Label     = $toolLabel
            WingetId  = $Tool.WingetId
            CanWinget = $Tool.CanWinget
            DocsUrl   = $Tool.DocsUrl
        }
        $btn.Add_Click({
            param($sender, $e)
            $info = $sender.Tag
            $curL = $state.Locale
            if ($info.CanWinget -and $info.WingetId) {
                $ans = [System.Windows.MessageBox]::Show(
                    ($curL.env.confirmWingetBody -f $info.Label, $info.WingetId),
                    $curL.env.confirmWingetTitle,
                    [System.Windows.MessageBoxButton]::YesNo,
                    [System.Windows.MessageBoxImage]::Question
                )
                if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }
                Start-AsyncTask -Title ($curL.env.installingTool -f $info.Label) -Detail "winget install --id $($info.WingetId) -e" -WorkScript {
                    param($WingetId, $LogCallback)
                    Install-SetupToolWithWinget -WingetId $WingetId -LogCallback $LogCallback
                } -Params @{ WingetId = $info.WingetId } -OnComplete {
                    param($res, $err)
                    $afterL = $state.Locale
                    if ($res -and $res.Success) {
                        Append-Log ($afterL.env.installOk -f $info.Label)
                    } else {
                        $code = if ($res) { $res.ExitCode } else { -1 }
                        $failMsg = ($afterL.env.installFail -f $info.Label, $code)
                        Append-Log $failMsg
                        [System.Windows.MessageBox]::Show($failMsg, $afterL.errors.genericTitle, [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
                    }
                    Invoke-EnvScan
                }
            } elseif ($info.DocsUrl) {
                $ans = [System.Windows.MessageBox]::Show(
                    ($curL.env.manualGuideBody -f $info.Label, $info.DocsUrl),
                    ($curL.env.manualGuideTitle -f $info.Label),
                    [System.Windows.MessageBoxButton]::YesNo,
                    [System.Windows.MessageBoxImage]::Information
                )
                if ($ans -eq [System.Windows.MessageBoxResult]::Yes) {
                    Open-UrlSafe $info.DocsUrl
                }
            }
        })
    }

    [System.Windows.Controls.Grid]::SetColumn($btn, 2)
    $row.Children.Add($btn) | Out-Null
    return $row
}

function Render-EnvironmentPanel {
    $L = $state.Locale
    $leftPanel = Find-Ui 'PanelEnvLeft'
    $rightPanel = Find-Ui 'PanelEnvRight'
    $leftPanel.Children.Clear()
    $rightPanel.Children.Clear()

    if (-not $state.EnvStatus) {
        (Find-Ui 'TxtStorageFree').Text = $L.env.storagePending
        (Find-Ui 'TxtStorageRequired').Text = $L.env.storageRequiredPending
        return
    }

    (Find-Ui 'TxtStorageFree').Text = ($L.env.storageFree -f $state.EnvStatus.StorageFreeGb, $state.EnvStatus.StorageDrive)
    (Find-Ui 'TxtStorageRequired').Text = ($L.env.storageRequired -f $state.EnvStatus.EstimatedRequiredGb)

    $tools = @($state.EnvStatus.Tools)
    for ($i = 0; $i -lt $tools.Count; $i++) {
        $row = New-EnvToolRow -Tool $tools[$i]
        if ($i -lt 4) {
            $leftPanel.Children.Add($row) | Out-Null
        } else {
            $rightPanel.Children.Add($row) | Out-Null
        }
    }

    Update-NavigationUi
}

function Invoke-EnvScan {
    $L = $state.Locale
    Start-AsyncTask -Title $L.env.scanning -Detail $L.busy.wait -WorkScript {
        param($Root, $LogCallback)
        $null = Update-SessionPathFromRegistry
        & $LogCallback 'Scanning PC environment and disk capacity...'
        Get-SetupEnvironmentStatus -PackageRoot $Root
    } -Params @{ Root = $packageRoot } -OnComplete {
        param($res, $err)
        if ($res) {
            $state.EnvStatus = $res
            Render-EnvironmentPanel
        }
    }
}

function Render-AgentCards {
    $L = $state.Locale
    $panel = Find-Ui 'PanelAgentCards'
    $panel.Children.Clear()
    if (-not $state.AgentStatus) { return }

    foreach ($agent in $state.AgentStatus) {
        $card = New-Object System.Windows.Controls.Border
        $card.Background = $brushes.White
        $card.BorderBrush = if ($agent.PluginInstalled) { $brushes.Success } else { $brushes.BorderBlue }
        $card.BorderThickness = New-Object System.Windows.Thickness(1)
        $card.CornerRadius = New-Object System.Windows.CornerRadius(9)
        $card.Padding = New-Object System.Windows.Thickness(12, 8, 12, 8)
        $card.Margin = New-Object System.Windows.Thickness(0, 0, 0, 7)

        $grid = New-Object System.Windows.Controls.Grid
        $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = [System.Windows.GridLength]::Auto
        $grid.ColumnDefinitions.Add($c1)
        $grid.ColumnDefinitions.Add($c2)

        $left = New-Object System.Windows.Controls.StackPanel
        $topRow = New-Object System.Windows.Controls.StackPanel
        $topRow.Orientation = 'Horizontal'

        $nameTb = New-Object System.Windows.Controls.TextBlock
        $nameTb.Text = $agent.DisplayName
        $nameTb.FontSize = 13
        $nameTb.FontWeight = 'Bold'
        $nameTb.Foreground = $brushes.NavyText
        $nameTb.VerticalAlignment = 'Center'
        $nameTb.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)
        $topRow.Children.Add($nameTb) | Out-Null

        if ($agent.PluginInstalled) {
            $badgeText = if ($agent.InstalledVersion) { $L.agents.statusInstalled -f $agent.InstalledVersion } else { $L.agents.statusInstalledUnknown }
            $topRow.Children.Add((New-StatusBadge -Text $badgeText -Status 'PASS')) | Out-Null
        } elseif ($agent.AppDetected) {
            $topRow.Children.Add((New-StatusBadge -Text $L.agents.statusNotInstalled -Status 'INFO')) | Out-Null
        } else {
            $topRow.Children.Add((New-StatusBadge -Text $L.agents.statusAppMissing -Status 'WARN')) | Out-Null
        }
        $left.Children.Add($topRow) | Out-Null

        $pathTb = New-Object System.Windows.Controls.TextBlock
        $pathTb.Text = $agent.Detail
        $pathTb.FontSize = 11
        $pathTb.Foreground = $brushes.SubtleText
        $pathTb.Margin = New-Object System.Windows.Thickness(0, 2, 10, 0)
        $pathTb.TextTrimming = 'CharacterEllipsis'
        $left.Children.Add($pathTb) | Out-Null

        [System.Windows.Controls.Grid]::SetColumn($left, 0)
        $grid.Children.Add($left) | Out-Null

        $actions = New-Object System.Windows.Controls.StackPanel
        $actions.Orientation = 'Horizontal'
        $actions.VerticalAlignment = 'Center'

        if ($agent.CanInstall) {
            $btnInst = New-Object System.Windows.Controls.Button
            $btnInst.Content = if ($agent.PluginInstalled) { $L.agents.btnUpdate } else { $L.agents.btnInstall }
            $btnInst.Style = $window.FindResource('AzureButton')
            $btnInst.Padding = New-Object System.Windows.Thickness(12, 5, 12, 5)
            $btnInst.FontSize = 12
            $btnInst.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
            $btnInst.Tag = $agent
            $btnInst.Add_Click({
                param($s, $e)
                $ag = $s.Tag
                $curL = $state.Locale
                $srcMode = if ((Find-Ui 'RadSourceLocal').IsChecked) { 'local' } else { 'github' }
                Start-AsyncTask -Title ($curL.agents.workingInstall -f $ag.DisplayName) -Detail $curL.busy.wait -WorkScript {
                    param($AgentId, $Root, $Mode, $LogCallback)
                    Install-SetupPluginForAgent -AgentId $AgentId -PackageRoot $Root -SourceMode $Mode -LogCallback $LogCallback
                } -Params @{ AgentId = $ag.Id; Root = $packageRoot; Mode = $srcMode } -OnComplete {
                    param($res, $err)
                    if ($res -and $res.Success) {
                        Append-Log "$($ag.DisplayName): $($res.Message)"
                        [System.Windows.MessageBox]::Show($res.Message, $ag.DisplayName, [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
                    } else {
                        $m = if ($res -and $res.Message) { $res.Message } else { $err }
                        Append-Log "ERROR ($($ag.DisplayName)): $m"
                        [System.Windows.MessageBox]::Show($m, $state.Locale.errors.genericTitle, [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
                    }
                    Invoke-AgentScan
                }
            })
            $actions.Children.Add($btnInst) | Out-Null
        }

        if ($agent.CanUninstall) {
            $btnRem = New-Object System.Windows.Controls.Button
            $btnRem.Content = $L.agents.btnUninstall
            $btnRem.Style = $window.FindResource('GlassButton')
            $btnRem.Padding = New-Object System.Windows.Thickness(10, 5, 10, 5)
            $btnRem.FontSize = 12
            $btnRem.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
            $btnRem.Tag = $agent
            $btnRem.Add_Click({
                param($s, $e)
                $ag = $s.Tag
                $curL = $state.Locale
                $ans = [System.Windows.MessageBox]::Show(
                    ($curL.agents.confirmUninstallBody -f $ag.DisplayName),
                    $curL.agents.confirmUninstallTitle,
                    [System.Windows.MessageBoxButton]::YesNo,
                    [System.Windows.MessageBoxImage]::Warning
                )
                if ($ans -ne [System.Windows.MessageBoxResult]::Yes) { return }
                Start-AsyncTask -Title ($curL.agents.workingUninstall -f $ag.DisplayName) -Detail $curL.busy.wait -WorkScript {
                    param($AgentId, $Root, $LogCallback)
                    Uninstall-SetupPluginForAgent -AgentId $AgentId -PackageRoot $Root -LogCallback $LogCallback
                } -Params @{ AgentId = $ag.Id; Root = $packageRoot } -OnComplete {
                    param($res, $err)
                    if ($res -and $res.Success) {
                        Append-Log "$($ag.DisplayName): $($res.Message)"
                    } else {
                        $m = if ($res -and $res.Message) { $res.Message } else { $err }
                        [System.Windows.MessageBox]::Show($m, $state.Locale.errors.genericTitle, [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
                    }
                    Invoke-AgentScan
                }
            })
            $actions.Children.Add($btnRem) | Out-Null
        }

        if (-not $agent.AppDetected -and $agent.DocsUrl) {
            $btnDocs = New-Object System.Windows.Controls.Button
            $btnDocs.Content = $L.agents.btnDocs
            $btnDocs.Style = $window.FindResource('GlassButton')
            $btnDocs.Padding = New-Object System.Windows.Thickness(10, 5, 10, 5)
            $btnDocs.FontSize = 12
            $btnDocs.Tag = $agent.DocsUrl
            $btnDocs.Add_Click({ param($s, $e) Open-UrlSafe $s.Tag })
            $actions.Children.Add($btnDocs) | Out-Null
        }

        [System.Windows.Controls.Grid]::SetColumn($actions, 1)
        $grid.Children.Add($actions) | Out-Null
        $card.Child = $grid
        $panel.Children.Add($card) | Out-Null
    }
}

function Invoke-AgentScan {
    $L = $state.Locale
    Start-AsyncTask -Title $L.busy.working -Detail $L.busy.wait -WorkScript {
        param($Root, $LogCallback)
        $null = Update-SessionPathFromRegistry
        & $LogCallback 'Checking installed AI agent apps...'
        Get-SetupAgentStatus -PackageRoot $Root
    } -Params @{ Root = $packageRoot } -OnComplete {
        param($res, $err)
        if ($res) {
            $state.AgentStatus = @($res)
            Render-AgentCards
        }
    }
}

function Render-ProjectResults {
    $L = $state.Locale
    $panel = Find-Ui 'PanelProjectResults'
    $summary = Find-Ui 'TxtProjectSummary'
    $panel.Children.Clear()

    if (-not $state.ProjectStatus) {
        $summary.Text = $L.project.emptyHint
        $summary.Foreground = $brushes.SubtleText
        return
    }
    if (-not $state.ProjectStatus.ValidProject) {
        $summary.Text = $L.project.invalidProject
        $summary.Foreground = $brushes.Danger
        return
    }

    $summary.Text = ($L.project.summaryFormat -f $state.ProjectStatus.PassCount, $state.ProjectStatus.WarnCount, $state.ProjectStatus.FailCount)
    $summary.Foreground = if ($state.ProjectStatus.FailCount -gt 0) { $brushes.Danger } elseif ($state.ProjectStatus.WarnCount -gt 0) { $brushes.Warn } else { $brushes.Success }

    foreach ($chk in $state.ProjectStatus.Checks) {
        $card = New-Object System.Windows.Controls.Border
        $card.Background = $brushes.Frosted
        $card.BorderBrush = $brushes.BorderBlue
        $card.BorderThickness = New-Object System.Windows.Thickness(1.5)
        $card.CornerRadius = New-Object System.Windows.CornerRadius(9)
        $card.Padding = New-Object System.Windows.Thickness(14, 8, 14, 8)
        $card.Margin = New-Object System.Windows.Thickness(0, 0, 0, 7)

        $grid = New-Object System.Windows.Controls.Grid
        $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = New-Object System.Windows.GridLength(165)
        $c2 = New-Object System.Windows.Controls.ColumnDefinition; $c2.Width = New-Object System.Windows.GridLength(74)
        $c3 = New-Object System.Windows.Controls.ColumnDefinition; $c3.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $grid.ColumnDefinitions.Add($c1)
        $grid.ColumnDefinitions.Add($c2)
        $grid.ColumnDefinitions.Add($c3)

        $label = if ($L.project.checks.PSObject.Properties.Name -contains $chk.Key) { $L.project.checks.($chk.Key) } else { $chk.Key }
        $tbName = New-Object System.Windows.Controls.TextBlock
        $tbName.Text = $label
        $tbName.FontSize = 12.5
        $tbName.FontWeight = 'SemiBold'
        $tbName.Foreground = $brushes.NavyText
        $tbName.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($tbName, 0)
        $grid.Children.Add($tbName) | Out-Null

        $badge = New-StatusBadge -Text $chk.Status -Status $chk.Status
        $badge.HorizontalAlignment = 'Left'
        [System.Windows.Controls.Grid]::SetColumn($badge, 1)
        $grid.Children.Add($badge) | Out-Null

        $tbDet = New-Object System.Windows.Controls.TextBlock
        $tbDet.Text = $chk.Detail
        $tbDet.FontSize = 12
        $tbDet.Foreground = $brushes.BodyText
        $tbDet.TextWrapping = 'Wrap'
        $tbDet.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($tbDet, 2)
        $grid.Children.Add($tbDet) | Out-Null

        $card.Child = $grid
        $panel.Children.Add($card) | Out-Null
    }
}

function Render-DoneSlide {
    $installedIds = @()
    if ($state.AgentStatus) {
        $installedIds = @($state.AgentStatus | Where-Object { $_.PluginInstalled } | ForEach-Object { $_.Id })
    }
    $proj = if ($state.ProjectStatus -and $state.ProjectStatus.ValidProject) { $state.ProjectStatus.ProjectPath } else { '' }
    $data = Get-SetupStarterPrompts -Language $state.Lang -AgentIds $installedIds -ProjectPath $proj
    $state.StarterData = $data

    # Keep Slide 3 AI setup prompt box synchronized with language
    (Find-Ui 'TxtAiSetupPromptBox').Text = $data.AiSetupPrompt

    $stepsPanel = Find-Ui 'PanelDoneSteps'
    $stepsPanel.Children.Clear()
    foreach ($s in $data.Steps) {
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = $s
        $tb.FontSize = 13
        $tb.Foreground = $brushes.BodyText
        $tb.TextWrapping = 'Wrap'
        $tb.Margin = New-Object System.Windows.Thickness(0, 0, 0, 4)
        $stepsPanel.Children.Add($tb) | Out-Null
    }

    $cmb = Find-Ui 'CmbStarterPrompts'
    $prevIdx = if ($cmb.SelectedIndex -ge 0) { $cmb.SelectedIndex } else { 0 }
    $cmb.Items.Clear()
    foreach ($p in $data.Prompts) {
        $cmb.Items.Add($p.Label) | Out-Null
    }
    if ($cmb.Items.Count -gt 0) {
        $cmb.SelectedIndex = [Math]::Min($prevIdx, $cmb.Items.Count - 1)
        (Find-Ui 'TxtStarterPromptPreview').Text = $data.Prompts[$cmb.SelectedIndex].Text
    }

    (Find-Ui 'BtnOpenProjectFolder').Visibility = if ($proj) { 'Visible' } else { 'Collapsed' }
    (Find-Ui 'TxtStarterCopied').Text = ''
}

function Update-NavigationUi {
    $L = $state.Locale
    $idx = $state.CurrentSlide
    $stepNames = @($L.steps.welcome, $L.steps.env, $L.steps.agents, $L.steps.project, $L.steps.done)

    for ($i = 0; $i -lt $dots.Count; $i++) {
        $dot = $dots[$i]
        $dot.ToolTip = $stepNames[$i]
        if ($i -eq $idx) {
            $dot.Width = 26
            $dot.Background = $brushes.DotActive
        } else {
            $dot.Width = 10
            $dot.Background = $brushes.DotInactive
        }
    }

    (Find-Ui 'BtnBack').Visibility = if ($idx -eq 0) { 'Collapsed' } else { 'Visible' }
    (Find-Ui 'BtnBack').IsEnabled = (-not $state.Busy) -and ($idx -gt 0)
    (Find-Ui 'BtnSkip').Visibility = if ($idx -eq 3) { 'Visible' } else { 'Collapsed' }

    $btnNext = Find-Ui 'BtnNext'
    if ($idx -eq 0) {
        $btnNext.Visibility = 'Collapsed'
    } else {
        $btnNext.Visibility = 'Visible'
        $btnNext.Content = if ($idx -eq 4) { $L.nav.finish } else { $L.nav.next }
        # On Slide 2, show muted style when required tools are still missing (still clickable so user is never trapped)
        $hasMissingReq = $false
        if ($idx -eq 1 -and $state.EnvStatus) {
            $hasMissingReq = (@($state.EnvStatus.Tools | Where-Object { $_.Category -eq 'required' -and $_.Status -ne 'PASS' }).Count -gt 0)
        }
        $btnNext.Style = if ($hasMissingReq) { $window.FindResource('MutedButton') } else { $window.FindResource('AzureButton') }
    }
}

function Apply-Localization {
    $L = $state.Locale
    $window.Title = "$($L.appTitle) v$($pkgInfo.Version)"

    $isJa = ($state.Lang -eq 'ja')
    (Find-Ui 'BtnHeaderLangJa').Background = if ($isJa) { $brushes.BrandBlue } else { [System.Windows.Media.Brushes]::Transparent }
    (Find-Ui 'BtnHeaderLangJa').Foreground = if ($isJa) { $brushes.White } else { $brushes.SubtleText }
    (Find-Ui 'BtnHeaderLangEn').Background = if (-not $isJa) { $brushes.BrandBlue } else { [System.Windows.Media.Brushes]::Transparent }
    (Find-Ui 'BtnHeaderLangEn').Foreground = if (-not $isJa) { $brushes.White } else { $brushes.SubtleText }

    # Slide 1
    (Find-Ui 'TxtWelcomeHeading').Text = $L.welcome.heading
    (Find-Ui 'ChkAgreeTerms').Content = $L.welcome.agreeTerms
    (Find-Ui 'BtnViewTerms').Content = $L.welcome.viewTerms
    (Find-Ui 'BtnWelcomeStart').Content = $L.welcome.startButton
    (Find-Ui 'BtnWelcomeStart').IsEnabled = (-not $state.Busy) -and $state.TermsAgreed

    # Slide 2
    (Find-Ui 'TxtEnvHeading').Text = $L.env.heading
    (Find-Ui 'BtnEnvRescan').Content = $L.env.btnCheck

    # Slide 3
    (Find-Ui 'TxtAgentsHeading').Text = $L.agents.heading
    (Find-Ui 'TxtAgentsLead').Text = $L.agents.lead
    (Find-Ui 'TxtAiCopyHint').Text = ''
    (Find-Ui 'BtnCopyAiSetupPrompt').Content = $L.agents.btnCopy
    (Find-Ui 'ExpDirectInstall').Header = $L.agents.directExpander
    (Find-Ui 'TxtAgentsSourceLabel').Text = $L.agents.sourceLabel
    (Find-Ui 'RadSourceGithub').Content = $L.agents.sourceGithub
    (Find-Ui 'RadSourceLocal').Content = $L.agents.sourceLocal
    (Find-Ui 'BtnAgentsRefresh').Content = $L.agents.refresh

    # Slide 4
    (Find-Ui 'TxtProjectHeading').Text = $L.project.heading
    (Find-Ui 'TxtProjectSubtitle').Text = $L.project.subtitle
    (Find-Ui 'BtnBrowseProject').Content = $L.project.btnBrowse
    (Find-Ui 'BtnCheckProject').Content = $L.project.btnCheck

    # Slide 5
    (Find-Ui 'TxtDoneHeading').Text = $L.done.heading
    (Find-Ui 'TxtDoneSubtitle').Text = $L.done.subtitle
    (Find-Ui 'TxtDoneNextTitle').Text = $L.done.nextStepsTitle
    (Find-Ui 'TxtDonePromptsTitle').Text = $L.done.promptsTitle
    (Find-Ui 'BtnCopyStarterPrompt').Content = $L.done.btnCopyPrompt
    (Find-Ui 'BtnOpenProjectFolder').Content = $L.done.btnOpenProject
    (Find-Ui 'BtnOpenGithub').Content = $L.done.btnOpenGithub

    # Footer / Log
    (Find-Ui 'BtnBack').Content = $L.nav.back
    (Find-Ui 'BtnSkip').Content = $L.nav.skip
    (Find-Ui 'BtnOpenLogFile').Content = $L.nav.openLog
    (Find-Ui 'BtnToggleLog').Content = if ($state.LogOpen) { $L.nav.logHide } else { $L.nav.logShow }
    (Find-Ui 'TxtLogPath').Text = $logPath

    Update-NavigationUi
    Render-EnvironmentPanel
    if ($state.AgentStatus) { Render-AgentCards }
    Render-ProjectResults
    Render-DoneSlide
}

function Set-SetupLanguage {
    param([string]$Lang)
    $state.Lang = $Lang
    $state.Locale = Get-SetupLocale -LocalePath $localePath -Language $Lang
    Apply-Localization
}

function Show-Slide {
    param(
        [int]$TargetIndex,
        [bool]$Animate = $true
    )
    if ($TargetIndex -lt 0 -or $TargetIndex -ge $slides.Count) { return }
    $oldIdx = $state.CurrentSlide
    if ($TargetIndex -eq $oldIdx) {
        Update-NavigationUi
        return
    }

    $forward = ($TargetIndex -gt $oldIdx)
    $offset = if ($forward) { 75.0 } else { -75.0 }
    $oldSlide = $slides[$oldIdx]
    $newSlide = $slides[$TargetIndex]
    $newTransform = $slideTransforms[$TargetIndex]
    $state.CurrentSlide = $TargetIndex

    $oldSlide.Visibility = 'Collapsed'
    $newSlide.Visibility = 'Visible'

    if ($Animate) {
        $ease = New-Object System.Windows.Media.Animation.CubicEase
        $ease.EasingMode = [System.Windows.Media.Animation.EasingMode]::EaseOut

        $animX = New-Object System.Windows.Media.Animation.DoubleAnimation
        $animX.From = $offset
        $animX.To = 0.0
        $animX.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(220))
        $animX.EasingFunction = $ease

        $animOp = New-Object System.Windows.Media.Animation.DoubleAnimation
        $animOp.From = 0.0
        $animOp.To = 1.0
        $animOp.Duration = [System.Windows.Duration]::new([TimeSpan]::FromMilliseconds(220))
        $animOp.EasingFunction = $ease

        $newTransform.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $animX)
        $newSlide.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $animOp)
    } else {
        $newTransform.X = 0.0
        $newSlide.Opacity = 1.0
    }

    Update-NavigationUi

    if ($TargetIndex -eq 1 -and -not $state.EnvStatus -and -not $RenderScreenshotsTo) {
        Invoke-EnvScan
    } elseif ($TargetIndex -eq 4) {
        Render-DoneSlide
    }
}

function Save-WindowScreenshot {
    param([string]$OutPath)
    $window.UpdateLayout()
    $w = [int][math]::Ceiling($window.ActualWidth)
    $h = [int][math]::Ceiling($window.ActualHeight)
    if ($w -le 0 -or $h -le 0) { return }
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap($w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($window)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [System.IO.File]::Open($OutPath, [System.IO.FileMode]::Create)
    try { $enc.Save($fs) } finally { $fs.Dispose() }
}

# --- Event Wiring -----------------------------------------------------------
(Find-Ui 'BtnHeaderLangJa').Add_Click({ Set-SetupLanguage 'ja' })
(Find-Ui 'BtnHeaderLangEn').Add_Click({ Set-SetupLanguage 'en' })

$chkAgree = Find-Ui 'ChkAgreeTerms'
$chkAgree.Add_Checked({
    $state.TermsAgreed = $true
    (Find-Ui 'BtnWelcomeStart').IsEnabled = (-not $state.Busy)
})
$chkAgree.Add_Unchecked({
    $state.TermsAgreed = $false
    (Find-Ui 'BtnWelcomeStart').IsEnabled = $false
})

(Find-Ui 'BtnViewTerms').Add_Click({
    $L = $state.Locale
    [System.Windows.MessageBox]::Show(
        $L.welcome.termsBody,
        $L.welcome.termsTitle,
        [System.Windows.MessageBoxButton]::OK,
        [System.Windows.MessageBoxImage]::Information
    ) | Out-Null
})

(Find-Ui 'BtnWelcomeStart').Add_Click({
    if ($state.TermsAgreed) { Show-Slide 1 }
})

(Find-Ui 'BtnBack').Add_Click({
    if ($state.CurrentSlide -gt 0) { Show-Slide ($state.CurrentSlide - 1) }
})
(Find-Ui 'BtnSkip').Add_Click({
    if ($state.CurrentSlide -lt ($slides.Count - 1)) { Show-Slide ($state.CurrentSlide + 1) }
})
(Find-Ui 'BtnNext').Add_Click({
    if ($state.CurrentSlide -eq ($slides.Count - 1)) {
        $window.Close()
    } else {
        Show-Slide ($state.CurrentSlide + 1)
    }
})

for ($i = 0; $i -lt $dots.Count; $i++) {
    $dots[$i].Tag = $i
    $dots[$i].Add_Click({
        param($s, $e)
        $target = [int]$s.Tag
        if ($state.Busy) { return }
        if ($target -gt 0 -and -not $state.TermsAgreed) { return }
        Show-Slide $target
    })
}

(Find-Ui 'BtnEnvRescan').Add_Click({ Invoke-EnvScan })
(Find-Ui 'BtnAgentsRefresh').Add_Click({ Invoke-AgentScan })

(Find-Ui 'ExpDirectInstall').Add_Expanded({
    if (-not $state.AgentStatus) { Invoke-AgentScan }
})

(Find-Ui 'BtnCopyAiSetupPrompt').Add_Click({
    $txt = (Find-Ui 'TxtAiSetupPromptBox').Text
    if ($txt) {
        [System.Windows.Clipboard]::SetText($txt)
        (Find-Ui 'TxtAiCopyHint').Text = $state.Locale.agents.copied
        (Find-Ui 'TxtAiCopyHint').Foreground = $brushes.Success
        Append-Log 'Copied AI self-setup prompt to clipboard.'
    }
})

(Find-Ui 'BtnBrowseProject').Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.ShowNewFolderButton = $false
    if ((Find-Ui 'TxtProjectPath').Text) {
        $dlg.SelectedPath = (Find-Ui 'TxtProjectPath').Text
    }
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        (Find-Ui 'TxtProjectPath').Text = $dlg.SelectedPath
        (Find-Ui 'BtnCheckProject').RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
    }
})

(Find-Ui 'BtnCheckProject').Add_Click({
    $p = (Find-Ui 'TxtProjectPath').Text.Trim()
    if (-not $p) { return }
    $state.ProjectPath = $p
    $L = $state.Locale
    Start-AsyncTask -Title $L.project.checking -Detail $p -WorkScript {
        param($Proj, $Root, $LogCallback)
        & $LogCallback "Inspecting Unity project (read-only): $Proj"
        Get-SetupProjectStatus -ProjectPath $Proj -PackageRoot $Root
    } -Params @{ Proj = $p; Root = $packageRoot } -OnComplete {
        param($res, $err)
        if ($res) {
            $state.ProjectStatus = $res
            Render-ProjectResults
        }
    }
})

(Find-Ui 'CmbStarterPrompts').Add_SelectionChanged({
    $cmb = Find-Ui 'CmbStarterPrompts'
    if ($state.StarterData -and $cmb.SelectedIndex -ge 0 -and $cmb.SelectedIndex -lt $state.StarterData.Prompts.Count) {
        (Find-Ui 'TxtStarterPromptPreview').Text = $state.StarterData.Prompts[$cmb.SelectedIndex].Text
        (Find-Ui 'TxtStarterCopied').Text = ''
    }
})

(Find-Ui 'BtnCopyStarterPrompt').Add_Click({
    $txt = (Find-Ui 'TxtStarterPromptPreview').Text
    if ($txt) {
        [System.Windows.Clipboard]::SetText($txt)
        (Find-Ui 'TxtStarterCopied').Text = $state.Locale.done.copied
        Append-Log 'Copied starter prompt to clipboard.'
    }
})

(Find-Ui 'BtnOpenProjectFolder').Add_Click({
    if ($state.ProjectStatus -and $state.ProjectStatus.ValidProject) {
        Start-Process explorer.exe -ArgumentList $state.ProjectStatus.ProjectPath | Out-Null
    }
})

(Find-Ui 'BtnOpenGithub').Add_Click({
    Open-UrlSafe 'https://github.com/mistraparutenaste/vrc-avatar-ai-supporter'
})

(Find-Ui 'BtnToggleLog').Add_Click({
    $state.LogOpen = -not $state.LogOpen
    (Find-Ui 'LogDrawer').Visibility = if ($state.LogOpen) { 'Visible' } else { 'Collapsed' }
    (Find-Ui 'BtnToggleLog').Content = if ($state.LogOpen) { $state.Locale.nav.logHide } else { $state.Locale.nav.logShow }
})

(Find-Ui 'BtnOpenLogFile').Add_Click({
    if (Test-Path -LiteralPath $logPath -PathType Leaf) {
        Start-Process notepad.exe -ArgumentList $logPath | Out-Null
    }
})

$window.Add_Closed({
    $pollTimer.Stop()
    if ($state.WorkerPs) {
        try { $state.WorkerPs.Stop(); $state.WorkerPs.Dispose() } catch { }
    }
})

# Initialize UI
Apply-Localization
Append-Log "Setup GUI initialized (v$($pkgInfo.Version), lang=$($state.Lang), root=$packageRoot)"

if ($RenderScreenshotsTo) {
    $window.Add_ContentRendered({
        try {
            $null = New-Item -ItemType Directory -Force -Path $RenderScreenshotsTo
            $scrollReport = [ordered]@{}

            # Slide 1 (Welcome, agreed so blue CTA is visible)
            (Find-Ui 'ChkAgreeTerms').IsChecked = $true
            Save-WindowScreenshot (Join-Path $RenderScreenshotsTo 'slide1_welcome.png')

            # Slide 2 (Env with real status)
            $state.EnvStatus = Get-SetupEnvironmentStatus -PackageRoot $packageRoot
            Render-EnvironmentPanel
            Show-Slide -TargetIndex 1 -Animate $false
            Save-WindowScreenshot (Join-Path $RenderScreenshotsTo 'slide2_env.png')
            $scrollReport['Slide2'] = [math]::Round((Find-Ui 'ScrollSlide2').ScrollableHeight, 1)

            # Slide 3 (AI prompt)
            Show-Slide -TargetIndex 2 -Animate $false
            Save-WindowScreenshot (Join-Path $RenderScreenshotsTo 'slide3_agents.png')
            $scrollReport['Slide3'] = [math]::Round((Find-Ui 'ScrollSlide3').ScrollableHeight, 1)

            # Slide 4 (Unity project)
            Show-Slide -TargetIndex 3 -Animate $false
            Save-WindowScreenshot (Join-Path $RenderScreenshotsTo 'slide4_project.png')
            $scrollReport['Slide4'] = [math]::Round((Find-Ui 'ScrollSlide4').ScrollableHeight, 1)

            # Slide 5 (Done)
            Show-Slide -TargetIndex 4 -Animate $false
            Save-WindowScreenshot (Join-Path $RenderScreenshotsTo 'slide5_done.png')
            $scrollReport['Slide5'] = [math]::Round((Find-Ui 'ScrollSlide5').ScrollableHeight, 1)

            $scrollJson = ($scrollReport | ConvertTo-Json -Compress)
            [System.IO.File]::WriteAllText((Join-Path $RenderScreenshotsTo 'scroll_report.json'), $scrollJson, [System.Text.UTF8Encoding]::new($false))
        } finally {
            $window.Close()
        }
    })
} elseif ($TestExitAfterLoad) {
    $window.Add_Loaded({ $window.Close() })
}

$null = $window.ShowDialog()
exit 0
