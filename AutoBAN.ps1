############################################################
# AutoBAN.ps1
# AutoBAN Agent v1.4
############################################################

$ErrorActionPreference = "Stop"

############################################################
# MODULE LOAD
############################################################

$BasePath   = Split-Path $MyInvocation.MyCommand.Path -Parent
$ModuleRoot = Join-Path $BasePath "Modules"

. "$ModuleRoot\LogManager.ps1"
. "$ModuleRoot\ConfigManager.ps1"
. "$ModuleRoot\CounterEngine.ps1"
. "$ModuleRoot\IISCollector.ps1"
. "$ModuleRoot\EventCollector.ps1"
. "$ModuleRoot\FirewallManager.ps1"
. "$ModuleRoot\ExportManager.ps1"
. "$ModuleRoot\CleanupManager.ps1"
. "$ModuleRoot\StateManager.ps1"
. "$ModuleRoot\WhitelistManager.ps1"

# 前回の実行がまだ終わっていなければ何もしない
$Mutex    = $null
$HasMutex = $false
$ExitCode = 0

try
{
    try
    {
        $Mutex    = New-Object System.Threading.Mutex($false, "Global\AutoBAN-Agent")
        $HasMutex = $Mutex.WaitOne(0)
    }
    catch [System.Threading.AbandonedMutexException] { $HasMutex = $true }
    # 別ユーザー(SYSTEM等)で実行中のときは開くこと自体を拒否される
    catch [System.UnauthorizedAccessException] { $HasMutex = $false }

    if (-not $HasMutex)
    {
        Write-Host "AutoBAN is already running."
        return
    }

    ########################################################
    # CONFIG LOAD
    ########################################################

    $Config = Get-AutoBanConfig -ConfigFile (Join-Path $BasePath "Config.json")

    # パスが空なら AutoBAN.ps1 と同じ場所を使う (どのドライブに置いても動く)
    $script:AutoBanLogPath = Resolve-AutoBanPath $Config.Log.Path    "$BasePath\Logs"
    $ExportPath            = Resolve-AutoBanPath $Config.Export.Path "$BasePath\Export"
    $DataPath              = Resolve-AutoBanPath $Config.Data.Path   "$BasePath\Data"

    $Thresholds    = $Config.Thresholds
    $TestMode      = [bool]$Config.Runtime.TestMode
    $LookBackHours = [int]$Config.Runtime.LookBackHours

    # Validate whitelist before any firewall modification.
    if ($null -eq $Config.Whitelist) { throw 'Config.json Whitelist is missing.' }
    Initialize-AutoBanWhitelist -Entries $Config.Whitelist

    $RulePrefix = [string]$Config.Firewall.RulePrefix
    if ([string]::IsNullOrWhiteSpace($RulePrefix)) { throw 'Firewall.RulePrefix is missing.' }

    # 0以下や数字以外の閾値は、1回の失敗で全員BANになりかねないため止める
    foreach ($Item in $Thresholds.PSObject.Properties)
    {
        if (($Item.Value -as [int]) -lt 1) { throw "Thresholds.$($Item.Name) must be 1 or more." }
    }

    ########################################################
    # HEADER
    ########################################################

    Write-Host ""
    Write-Host "===================================="
    Write-Host "AutoBAN Agent"
    Write-Host "Version : $($Config.Agent.Version)"
    Write-Host "Host    : $env:COMPUTERNAME"
    Write-Host "Data    : $DataPath"
    if ($TestMode) { Write-Host "Mode    : TEST (ファイアウォールは変更しません)" }
    Write-Host "===================================="
    Write-Host ""

    Write-Log -Level "INFO" -Message "Agent Started"

    ########################################################
    # WHITELIST RECONCILIATION (runs even when expiry cleanup is disabled)
    ########################################################

    $WhitelistRemoved =
        Invoke-AutoBanWhitelistReconcile `
            -DataPath $DataPath `
            -RulePrefix $RulePrefix `
            -TestMode $TestMode

    Write-Host "Whitelist Rules Removed : $WhitelistRemoved"

    ########################################################
    # CLEANUP
    ########################################################

    if ($Config.Cleanup.Enabled -and -not $TestMode)
    {
        Write-Host "Cleanup Processing..."

        $Removed =
            Invoke-Cleanup `
                -RetentionDays $Config.Cleanup.RetentionDays `
                -DataPath $DataPath `
                -RulePrefix $RulePrefix

        Write-Host "Expired Rules Removed : $Removed"
        Write-Log -Level "INFO" -Message "Expired Rules Removed : $Removed"
        Write-Host ""
    }

    ########################################################
    # EVENT COLLECTION
    ########################################################

    Clear-Counters

    Write-Host "Collecting Events..."

    $Events =
        @(Get-AutoBanEvents `
            -LookBackHours $LookBackHours `
            -DataPath $DataPath `
            -Config $Config)

    Write-Host "Events Found : $($Events.Count)"
    Write-Log -Level "INFO" -Message "Events Found : $($Events.Count)"

    $Events |
        Group-Object Source |
        Select-Object Name, Count |
        Format-Table |
        Out-Host

    foreach ($Event in $Events)
    {
        Add-IPHit -IP $Event.IP -Source $Event.Source
    }

    $IPv6Skipped = Get-SkippedIPv6Count

    if ($IPv6Skipped -gt 0)
    {
        Write-Warning "IPv6からの失敗が $IPv6Skipped 件あります (IPv6のBANは未対応)"
        Write-Log -Level "WARN" -Message "IPv6 failures skipped : $IPv6Skipped"
    }

    ########################################################
    # OFFENDERS
    ########################################################

    $Offenders = @(Get-Offenders)

    Write-Host "Top Offenders"
    Write-Host "------------------------------------"

    $Offenders |
        Select-Object -First 20 |
        Format-Table |
        Out-Host

    ########################################################
    # FIREWALL PROCESSING
    ########################################################

    Write-Host "Firewall Processing..."
    Write-Host ""

    $Added   = 0
    $Skipped = 0
    $Failed  = 0

    # 1つのIPが複数の検知元に出ても、処理は1回だけ
    $Handled = @{}

    # BAN済み一覧は最初に1回だけ取得する
    $Banned = @{}

    Get-NetFirewallRule -ErrorAction Stop |
        Where-Object { $_.DisplayName -like "$RulePrefix-*" } |
        ForEach-Object { $Banned[$_.DisplayName] = $true }

    foreach ($Entry in $Offenders)
    {
        $IP     = $Entry.IP
        $Count  = $Entry.Count
        $Source = $Entry.Source

        # Configに閾値定義なし
        if ($Thresholds.PSObject.Properties.Name -notcontains $Source) { continue }

        # 閾値未満
        if ($Count -lt [int]$Thresholds.$Source) { continue }

        if ($Handled[$IP]) { continue }
        $Handled[$IP] = $true

        # 1件の失敗で残りのIPを止めない
        try
        {
            # Never ban a whitelisted IP.
            if (Test-AutoBanWhitelisted -IP $IP)
            {
                Write-Host "[WHITELIST SKIP] $IP"
                Write-Log -Level "SKIP" -Message "$IP Whitelisted"
                $Skipped++
                continue
            }

            # 既にBAN済み
            if ($Banned["$RulePrefix-$IP"])
            {
                Write-Host "[SKIP] $IP Already Banned"
                Write-Log -Level "SKIP" -Message "$IP Already Banned"
                $Skipped++
                continue
            }

            # TEST MODE
            if ($TestMode)
            {
                Write-Host "[TEST BAN] $IP ($Source : $Count)"
                continue
            }

            # BAN実行
            if (-not (Add-BanRule -IP $IP -RulePrefix $RulePrefix))
            {
                throw "Firewall rule was not added."
            }

            # BAN管理 (自動解除に必要なのでCSVより先に書く)
            Add-BanRecord `
                -IP $IP `
                -Source $Source `
                -Hits $Count `
                -DataPath $DataPath

            # CSV出力
            Write-BanRecord `
                -IP $IP `
                -Hits $Count `
                -Source $Source `
                -ExportPath $ExportPath

            Write-Host "[BANNED] $IP ($Source : $Count)"
            Write-Log -Level "BAN" -Message "$IP ($Source : $Count)"
            $Added++
        }
        catch
        {
            Write-Warning "$IP : $($_.Exception.Message)"
            Write-Log -Level "ERROR" -Message "$IP : $($_.Exception.Message)"
            $Failed++
        }
    }

    ########################################################
    # SUMMARY
    ########################################################

    $BanStats = Get-BanStatistics -DataPath $DataPath
    $UniqueIP = @($Offenders | Select-Object -ExpandProperty IP -Unique).Count

    Write-Host ""
    Write-Host "===================================="
    Write-Host "Processing Complete"
    Write-Host "===================================="
    Write-Host ""
    Write-Host "Current Ban Count : $($BanStats.TotalBanned)"
    Write-Host "Events  : $($Events.Count)"
    Write-Host "IPs     : $UniqueIP"
    Write-Host "Added   : $Added"
    Write-Host "Skipped : $Skipped"
    Write-Host "Failed  : $Failed"
    Write-Host ""

    if ($Failed -gt 0) { $ExitCode = 1 }
}
catch
{
    # 途中で止まったことがログとタスクスケジューラの両方で分かるようにする
    $ExitCode = 1
    Write-Warning "AutoBAN stopped : $($_.Exception.Message)"
    Write-Warning $_.ScriptStackTrace

    try { Write-Log -Level "ERROR" -Message "Agent Stopped : $($_.Exception.Message)" }
    catch { Write-Warning "Log write failed : $($_.Exception.Message)" }
}
finally
{
    if ($HasMutex) { $Mutex.ReleaseMutex() }
    if ($Mutex) { $Mutex.Dispose() }
}

exit $ExitCode
