############################################################
# LogManager.ps1
############################################################

# Config.json の Log.Path があれば AutoBAN.ps1 が上書きする
$script:AutoBanLogPath = "C:\AutoBAN\Logs"

function Get-LogFile {

    param(
        [string]$LogPath =
            $script:AutoBanLogPath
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
            $script:AutoBanLogPath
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