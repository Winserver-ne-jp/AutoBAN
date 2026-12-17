############################################################
# AutoBAN.ps1
# AutoBAN Agent v1.3
############################################################

$ErrorActionPreference = "Stop"

############################################################
# MODULE LOAD
############################################################

$BasePath =
    Split-Path `
        $MyInvocation.MyCommand.Path `
        -Parent

$ModuleRoot =
    Join-Path `
        $BasePath `
        "Modules"

. "$ModuleRoot\ConfigManager.ps1"
. "$ModuleRoot\CounterEngine.ps1"
. "$ModuleRoot\EventCollector.ps1"
. "$ModuleRoot\FirewallManager.ps1"
. "$ModuleRoot\ExportManager.ps1"
. "$ModuleRoot\CleanupManager.ps1"
. "$ModuleRoot\LogManager.ps1"
. "$ModuleRoot\StateManager.ps1"
. "$ModuleRoot\WhitelistManager.ps1"

############################################################
# CONFIG LOAD
############################################################

$Config =
    Get-AutoBanConfig `
        -ConfigFile (
            Join-Path `
                $BasePath `
                "Config.json"
        )

$Thresholds =
    $Config.Thresholds

$TestMode =
    [bool]$Config.Runtime.TestMode

$LookBackHours =
    [int]$Config.Runtime.LookBackHours

$ExportPath =
    $Config.Export.Path

$DataPath =
    $Config.Data.Path

# Validate whitelist before any firewall modification.
if ($null -eq $Config.Whitelist) { throw 'Config.json Whitelist is missing.' }
Initialize-AutoBanWhitelist -Entries $Config.Whitelist
$RulePrefix = [string]$Config.Firewall.RulePrefix
if ([string]::IsNullOrWhiteSpace($RulePrefix)) { throw 'Firewall.RulePrefix is missing.' }


############################################################
# HEADER
############################################################

Write-Host ""
Write-Host "===================================="
Write-Host "AutoBAN Agent"
Write-Host "Version : $($Config.Agent.Version)"
Write-Host "Host    : $env:COMPUTERNAME"
Write-Host "===================================="
Write-Host ""

Write-Log `
    -Level "INFO" `
    -Message "Agent Started"

############################################################
# WHITELIST RECONCILIATION (runs even when expiry cleanup is disabled)
############################################################
$WhitelistRemoved = Invoke-AutoBanWhitelistReconcile -DataPath $DataPath -RulePrefix $RulePrefix -TestMode $TestMode
Write-Host "Whitelist Rules Removed : $WhitelistRemoved"

############################################################
# CLEANUP
############################################################

if ($Config.Cleanup.Enabled -and -not $TestMode)
{
    Write-Host "Cleanup Processing..."

    $Removed =
        Invoke-Cleanup `
            -RetentionDays `
            $Config.Cleanup.RetentionDays

    Write-Host "Expired Rules Removed : $Removed"

    Write-Log `
        -Level "INFO" `
        -Message "Expired Rules Removed : $Removed"

    Write-Host ""
}

############################################################
# RESET COUNTERS
############################################################

Clear-Counters

############################################################
# EVENT COLLECTION
############################################################

Write-Host "Collecting Events..."

$Events =
    Get-AutoBanEvents `
        -LookBackHours `
            $LookBackHours `
        -DataPath `
            $DataPath

Write-Host "Events Found : $($Events.Count)"
Write-Host ""

Write-Log `
    -Level "INFO" `
    -Message "Events Found : $($Events.Count)"

############################################################
# EVENT SUMMARY
############################################################

Get-AutoBanSummary `
    -LookBackHours $LookBackHours |
    Format-Table

Write-Host ""

############################################################
# COUNT EVENTS
############################################################

foreach ($Event in $Events)
{
    Add-IPHit `
        -IP $Event.IP `
        -Source $Event.Source
}

############################################################
# OFFENDERS
############################################################

$Offenders =
    Get-Offenders

Write-Host ""
Write-Host "Top Offenders"
Write-Host "------------------------------------"

$Offenders |
    Select-Object -First 20 |
    Format-Table

############################################################
# FIREWALL PROCESSING
############################################################

Write-Host ""
Write-Host "Firewall Processing..."
Write-Host ""

$Added   = 0
$Skipped = 0

foreach ($Entry in $Offenders)
{
    $IP     = $Entry.IP
    $Count  = $Entry.Count
    $Source = $Entry.Source

    #
    # Configに閾値定義なし
    #
    if (
        -not (
            $Thresholds.PSObject.Properties.Name `
                -contains $Source
        )
    )
    {
        continue
    }

    $Threshold =
        [int]$Thresholds.$Source

    #
    # 閾値未満
    #
    if ($Count -lt $Threshold)
    {
        continue
    }

    # Never ban a whitelisted IP.
    if (Test-AutoBanWhitelisted -IP $IP) {
        Write-Host "[WHITELIST SKIP] $IP"
        Write-Log -Level 'SKIP' -Message "$IP Whitelisted"
        $Skipped++
        continue
    }

    #
    # 既にBAN済み
    #
    if (
        Test-IsBanned `
            -IP $IP `
            -RulePrefix $RulePrefix
    )
    {
        Write-Host `
            "[SKIP] $IP Already Banned"

        Write-Log `
        -Level "SKIP" `
        -Message "$IP Already Banned"

        $Skipped++

        continue
    }

    #
    # TEST MODE
    #
    if ($TestMode)
    {
        Write-Host `
            "[TEST BAN] $IP ($Source : $Count)"

        continue
    }

    #
    # BAN実行
    #
    if (
        Add-BanRule `
            -IP $IP `
            -RulePrefix $RulePrefix
    )
    {
        #
        # CSV出力
        #
        Write-BanRecord `
            -IP $IP `
            -Hits $Count `
            -Source $Source `
            -ExportPath $ExportPath

        #
        # BAN管理
        #
        Add-BanRecord `
            -IP $IP `
            -Source $Source `
            -Hits $Count

        Write-Host `
            "[BANNED] $IP ($Source : $Count)"

        $Added++
    }
}

############################################################
# STATISTICS
############################################################

Write-Host ""

$BanStats =
    Get-BanStatistics

Write-Host "Current Ban Count : $($BanStats.TotalBanned)"

############################################################
# SUMMARY
############################################################

Write-Host ""
Write-Host "===================================="
Write-Host "Processing Complete"
Write-Host "===================================="
Write-Host ""

Write-Host "Events  : $($Events.Count)"
Write-Host "IPs     : $($Offenders.Count)"
Write-Host "Added   : $Added"
Write-Host "Skipped : $Skipped"

Write-Host ""