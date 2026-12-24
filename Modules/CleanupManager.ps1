############################################################
# CleanupManager.ps1
# AutoBAN Agent
############################################################

############################################################
# Get-BanListFile
############################################################

function Get-BanListFile {

    param(
        [string]$DataPath =
            "C:\AutoBan\Data"
    )

    if (-not (Test-Path $DataPath))
    {
        New-Item `
            -ItemType Directory `
            -Path $DataPath `
            -Force |
            Out-Null
    }

    Join-Path `
        $DataPath `
        "BanList.json"
}

############################################################
# Get-BanListData
############################################################

function Get-BanListData {

    param(
        [string]$DataPath =
            "C:\AutoBan\Data"
    )

    $File =
        Get-BanListFile `
            -DataPath $DataPath

    if (-not (Test-Path $File))
    {
        return @()
    }

    $Text =
        Get-Content `
            $File `
            -Raw `
            -Encoding UTF8

    if ([string]::IsNullOrWhiteSpace($Text))
    {
        return @()
    }

    try {

        $Data = $Text | ConvertFrom-Json
    }
    catch {

        # 壊れたファイルを空で上書きすると解除対象が分からなくなるため退避する
        $Backup =
            "$File.broken-{0}" -f (Get-Date -Format "yyyyMMddHHmmss")

        Copy-Item $File $Backup -Force

        Write-Warning "BanList.json を読めません。退避しました : $Backup"
        Write-Log -Level "ERROR" -Message "BanList.json is broken. Backup : $Backup"

        return @()
    }

    return @($Data | Where-Object { $null -ne $_ })
}

############################################################
# ConvertTo-BanDate
############################################################

function ConvertTo-BanDate {

    param(
        $Value
    )

    # v1.3.0以前は日付が { value, DisplayHint, DateTime } の形で保存されている
    if (
        $Value -is [PSCustomObject] -and
        $Value.PSObject.Properties['value']
    )
    {
        $Value = $Value.value
    }

    if ($Value -is [datetime])
    {
        return $Value.ToLocalTime()
    }

    $Parsed = [datetime]::MinValue

    if ([datetime]::TryParse([string]$Value, [ref]$Parsed))
    {
        return $Parsed
    }

    return $null
}

############################################################
# Save-BanListData
############################################################

function Save-BanListData {

    param(
        # 最後の1件を消すと空になるため、空も許可する
        [AllowNull()]
        [AllowEmptyCollection()]
        $Data,

        [string]$DataPath =
            "C:\AutoBan\Data"
    )

    $File =
        Get-BanListFile `
            -DataPath $DataPath

    $List = @($Data | Where-Object { $null -ne $_ })

    # 書き込み途中で止まっても壊れないよう、別名で書いてから置き換える
    ConvertTo-Json `
        -InputObject $List `
        -Depth 5 |
        Set-Content `
            "$File.tmp" `
            -Encoding UTF8

    Move-Item "$File.tmp" $File -Force
}

############################################################
# Add-BanRecord
############################################################

function Add-BanRecord {

    param(
        [Parameter(Mandatory)]
        [string]$IP,

        [string]$Source = "",

        [int]$Hits = 0,

        [string]$DataPath =
            "C:\AutoBan\Data"
    )

    $Data =
        @(Get-BanListData `
            -DataPath $DataPath)

    $Exists =
        $Data |
        Where-Object {
            $_.IP -eq $IP
        }

    if ($Exists)
    {
        return
    }

    $Data += [PSCustomObject]@{

        IP = $IP

        Source = $Source

        Hits = $Hits

        ComputerName =
            $env:COMPUTERNAME

        BanDate =
            (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss")
    }

    Save-BanListData `
        -Data $Data `
        -DataPath $DataPath
}

############################################################
# Remove-BanRecord
############################################################

function Remove-BanRecord {

    param(
        [Parameter(Mandatory)]
        [string]$IP,

        [string]$DataPath =
            "C:\AutoBan\Data"
    )

    $Data =
        @(Get-BanListData `
            -DataPath $DataPath)

    $Data =
        $Data |
        Where-Object {
            $_.IP -ne $IP
        }

    Save-BanListData `
        -Data $Data `
        -DataPath $DataPath
}

############################################################
# Get-ExpiredBanRecords
############################################################

function Get-ExpiredBanRecords {

    param(
        [int]$RetentionDays = 30,

        [string]$DataPath =
            "C:\AutoBan\Data"
    )

    $Limit = (Get-Date).AddDays(-$RetentionDays)

    foreach ($Record in @(Get-BanListData -DataPath $DataPath))
    {
        $BanDate = ConvertTo-BanDate $Record.BanDate

        if ($null -eq $BanDate)
        {
            Write-Warning "BAN日時を読めないため自動解除の対象外 : $($Record.IP)"
            continue
        }

        if ($BanDate -le $Limit)
        {
            $Record
        }
    }
}

############################################################
# Invoke-Cleanup
############################################################

function Invoke-Cleanup {

    param(
        [int]$RetentionDays = 30,

        [string]$DataPath =
            "C:\AutoBan\Data",

        [string]$RulePrefix = "AutoBan"
    )

    $Expired =
        @(Get-ExpiredBanRecords `
            -RetentionDays $RetentionDays `
            -DataPath $DataPath)

    $Removed = 0

    foreach ($Entry in $Expired)
    {
        try {

            # ルールを消せなかったときは記録を残し、次回もう一度試す
            if (
                -not (
                    Remove-BanRule `
                        -IP $Entry.IP `
                        -RulePrefix $RulePrefix
                )
            )
            {
                continue
            }

            Remove-BanRecord `
                -IP $Entry.IP `
                -DataPath $DataPath

            Write-Host `
                "[UNBAN] $($Entry.IP)"

            $Removed++
        }
        catch {

            Write-Warning `
                $_.Exception.Message
        }
    }

    return $Removed
}

############################################################
# Get-BanStatistics
############################################################

function Get-BanStatistics {

    param(
        [string]$DataPath =
            "C:\AutoBan\Data"
    )

    $Data =
        @(Get-BanListData `
            -DataPath $DataPath)

    $Dates =
        @(
            $Data |
            ForEach-Object { ConvertTo-BanDate $_.BanDate } |
            Where-Object { $null -ne $_ } |
            Sort-Object
        )

    [PSCustomObject]@{

        TotalBanned = $Data.Count

        OldestBan = $Dates | Select-Object -First 1

        NewestBan = $Dates | Select-Object -Last 1
    }
}