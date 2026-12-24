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
        -Raw `
        -Encoding UTF8 |
        ConvertFrom-Json
}

############################################################
# Resolve-AutoBanPath
############################################################

function Resolve-AutoBanPath {

    param(
        [string]$Path,
        [string]$Default
    )

    if ([string]::IsNullOrWhiteSpace($Path))
    {
        return $Default
    }

    return [Environment]::ExpandEnvironmentVariables($Path.Trim())
}
