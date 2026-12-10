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

    try {

        $Data =
            Get-Content `
                $File `
                -Raw |
                ConvertFrom-Json

        if ($null -eq $Data)
        {
            return @()
        }

        return @($Data)
    }
    catch {

        return @()
    }
}

############################################################
# Save-BanListData
############################################################

function Save-BanListData {

    param(
        [Parameter(Mandatory)]
        $Data,

        [string]$DataPath =
            "C:\AutoBan\Data"
    )

    $File =
        Get-BanListFile `
            -DataPath $DataPath

    $Data |
        ConvertTo-Json `
            -Depth 5 |
        Set-Content `
            $File `
            -Encoding UTF8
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
            (Get-Date)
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

    $Now = Get-Date

    Get-BanListData `
        -DataPath $DataPath |

    Where-Object {

        $BanDate =
            [datetime]$_.BanDate

        (
            New-TimeSpan `
                -Start $BanDate `
                -End $Now
        ).Days -ge $RetentionDays
    }
}

############################################################
# Invoke-Cleanup
############################################################

function Invoke-Cleanup {

    param(
        [int]$RetentionDays = 30,

        [string]$DataPath =
            "C:\AutoBan\Data"
    )

    $Expired =
        Get-ExpiredBanRecords `
            -RetentionDays $RetentionDays `
            -DataPath $DataPath

    foreach ($Entry in $Expired)
    {
        try {

            Remove-BanRule `
                -IP $Entry.IP

            Remove-BanRecord `
                -IP $Entry.IP `
                -DataPath $DataPath

            Write-Host `
                "[UNBAN] $($Entry.IP)"
        }
        catch {

            Write-Warning `
                $_.Exception.Message
        }
    }

    return $Expired.Count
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

    [PSCustomObject]@{

        TotalBanned =
            $Data.Count

        OldestBan =
            (
                $Data |
                Sort-Object BanDate |
                Select-Object -First 1
            ).BanDate

        NewestBan =
            (
                $Data |
                Sort-Object BanDate -Descending |
                Select-Object -First 1
            ).BanDate
    }
}