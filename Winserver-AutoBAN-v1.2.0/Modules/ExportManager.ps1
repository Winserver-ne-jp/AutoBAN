############################################################
# ExportManager.ps1
# AutoBAN Agent
############################################################

############################################################
# Initialize-Export
############################################################

function Initialize-Export {

    param(
        [string]$ExportPath = "C:\ProgramData\AutoBAN\Export"
    )

    if (-not (Test-Path $ExportPath))
    {
        New-Item `
            -ItemType Directory `
            -Path $ExportPath `
            -Force |
            Out-Null
    }

    $CsvFile =
        Join-Path `
            $ExportPath `
            "AutoBAN.csv"

    if (-not (Test-Path $CsvFile))
    {
        "Date,ComputerName,IP,Hits,Source" |
            Out-File `
                $CsvFile `
                -Encoding UTF8
    }

    return $CsvFile
}

############################################################
# Write-BanRecord
############################################################

function Write-BanRecord {

    param(

        [Parameter(Mandatory)]
        [string]$IP,

        [Parameter(Mandatory)]
        [int]$Hits,

        [Parameter(Mandatory)]
        [string]$Source,

        [string]$ExportPath =
            "C:\ProgramData\AutoBAN\Export"
    )

    $CsvFile =
        Initialize-Export `
            -ExportPath $ExportPath

    $Line =
        "{0},{1},{2},{3},{4}" -f `
        (Get-Date -Format "yyyy-MM-dd HH:mm:ss"),
        $env:COMPUTERNAME,
        $IP,
        $Hits,
        $Source

    Add-Content `
        -Path $CsvFile `
        -Value $Line
}

############################################################
# Get-ExportFile
############################################################

function Get-ExportFile {

    param(
        [string]$ExportPath =
            "C:\ProgramData\AutoBAN\Export"
    )

    Join-Path `
        $ExportPath `
        "AutoBAN.csv"
}

############################################################
# Get-BanHistory
############################################################

function Get-BanHistory {

    param(
        [string]$ExportPath =
            "C:\ProgramData\AutoBAN\Export"
    )

    $CsvFile =
        Get-ExportFile `
            -ExportPath $ExportPath

    if (-not (Test-Path $CsvFile))
    {
        return @()
    }

    Import-Csv $CsvFile
}

############################################################
# Rotate-ExportFile
############################################################

function Rotate-ExportFile {

    param(
        [string]$ExportPath =
            "C:\ProgramData\AutoBAN\Export"
    )

    $CsvFile =
        Get-ExportFile `
            -ExportPath $ExportPath

    if (-not (Test-Path $CsvFile))
    {
        return
    }

    $ArchiveName =
        "AutoBAN-{0}.csv" -f `
        (Get-Date -Format "yyyyMMdd-HHmmss")

    $ArchivePath =
        Join-Path `
        $ExportPath `
        $ArchiveName

    Move-Item `
        $CsvFile `
        $ArchivePath `
        -Force

    Initialize-Export `
        -ExportPath $ExportPath |
        Out-Null
}
