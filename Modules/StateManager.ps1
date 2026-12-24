############################################################
# StateManager.ps1
# AutoBAN Agent
############################################################

############################################################
# Get-StateFile
############################################################

function Get-StateFile {

    param(
        [string]$DataPath =
            "C:\AutoBAN\Data"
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
        "State.json"
}

############################################################
# Initialize-State
############################################################

function Initialize-State {

    param(
        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    $StateFile =
        Get-StateFile `
            -DataPath $DataPath

    if (Test-Path $StateFile)
    {
        return
    }

    $State = [PSCustomObject]@{

        LastSecurityRecordId = 0

        LastRun =
            $null
    }

    $State |
        ConvertTo-Json |
        Set-Content `
            -Path $StateFile `
            -Encoding UTF8
}

############################################################
# Get-State
############################################################

function Get-State {

    param(
        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    Initialize-State `
        -DataPath $DataPath

    $StateFile =
        Get-StateFile `
            -DataPath $DataPath

    try {

        Get-Content `
            $StateFile `
            -Raw |
            ConvertFrom-Json
    }
    catch {

        [PSCustomObject]@{

            LastSecurityRecordId = 0

            LastRun =
                $null
        }
    }
}

############################################################
# Save-State
############################################################

function Save-State {

    param(
        [Parameter(Mandatory)]
        [long]$LastSecurityRecordId,

        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    $StateFile =
        Get-StateFile `
            -DataPath $DataPath

    $State = [PSCustomObject]@{

        LastSecurityRecordId =
            $LastSecurityRecordId

        LastRun =
            (Get-Date).ToString("o")
    }

    $State |
        ConvertTo-Json |
        Set-Content `
            -Path $StateFile `
            -Encoding UTF8
}

############################################################
# Reset-State
############################################################

function Reset-State {

    param(
        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    $StateFile =
        Get-StateFile `
            -DataPath $DataPath

    if (Test-Path $StateFile)
    {
        Remove-Item `
            $StateFile `
            -Force
    }

    Initialize-State `
        -DataPath $DataPath
}

############################################################
# Update-StateFromEvents
############################################################

function Update-StateFromEvents {

    param(
        [Parameter(Mandatory)]
        $Events,

        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    if (
        $null -eq $Events
    )
    {
        return
    }

    if (
        $Events.Count -eq 0
    )
    {
        return
    }

    if (
        -not (
            $Events |
            Get-Member `
                RecordId `
                -ErrorAction SilentlyContinue
        )
    )
    {
        return
    }

    $MaxRecord =
        (
            $Events |
            Measure-Object `
                -Property RecordId `
                -Maximum
        ).Maximum

    if ($MaxRecord)
    {
        Save-State `
            -LastSecurityRecordId `
            $MaxRecord `
            -DataPath `
            $DataPath
    }
}

############################################################
# Get-LastRecordId
############################################################

function Get-LastRecordId {

    param(
        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    (
        Get-State `
            -DataPath `
            $DataPath
    ).LastSecurityRecordId
}

############################################################
# Get-StateSummary
############################################################

function Get-StateSummary {

    param(
        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    $State =
        Get-State `
            -DataPath `
            $DataPath

    [PSCustomObject]@{

        LastSecurityRecordId =
            $State.LastSecurityRecordId

        LastRun =
            $State.LastRun
    }
}