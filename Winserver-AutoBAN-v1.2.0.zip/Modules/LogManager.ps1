Get-LogFileGet-Content (Get-LogFile)############################################################
# LogManager.ps1
############################################################

function Get-LogFile {

    param(
        [string]$LogPath =
            "C:\AutoBAN\Logs"
    )

    if (-not (Test-Path $LogPath))
    {
        New-Item `
            -ItemType Directory `
            -Path $LogPath `
            -Force |
            Out-Null
    }

    Join-Path `
        $LogPath `
        ("AutoBAN-{0}.log" -f `
            (Get-Date -Format "yyyyMMdd"))
}

############################################################
# Write-Log
############################################################

function Write-Log {

    param(
        [Parameter(Mandatory)]
        [string]$Message,

        [string]$Level = "INFO",

        [string]$LogPath =
            "C:\AutoBAN\Logs"
    )

    $LogFile =
        Get-LogFile `
            -LogPath $LogPath

    $Line =
        "{0} [{1}] {2}" -f `
        (Get-Date -Format "yyyy-MM-dd HH:mm:ss"),
        $Level,
        $Message

    Add-Content `
        -Path $LogFile `
        -Value $Line
}