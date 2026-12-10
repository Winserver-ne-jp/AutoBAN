############################################################
# ConfigManager.ps1
############################################################

function Get-AutoBanConfig {

    param(
        [string]$ConfigFile
    )

    if (-not (Test-Path $ConfigFile))
    {
        throw "Config Not Found : $ConfigFile"
    }

    Get-Content `
        $ConfigFile `
        -Raw |
        ConvertFrom-Json
}