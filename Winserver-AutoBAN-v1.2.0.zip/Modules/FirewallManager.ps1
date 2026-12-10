############################################################
# FirewallManager.ps1
# AutoBAN Agent
############################################################

$script:DefaultRulePrefix = "AutoBan"

############################################################
# Test-IPv4Address
############################################################

function Test-IPv4Address {

    param(
        [Parameter(Mandatory)]
        [string]$IP
    )

    if (
        $IP -match '^((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)$'
    ) {
        return $true
    }

    return $false
}

############################################################
# Test-IsPrivateIP
############################################################

function Test-IsPrivateIP {

    param(
        [Parameter(Mandatory)]
        [string]$IP
    )

    if (
        $IP -match '^10\.' -or
        $IP -match '^192\.168\.' -or
        $IP -match '^172\.(1[6-9]|2[0-9]|3[0-1])\.'
    ) {
        return $true
    }

    return $false
}

############################################################
# Get-RuleName
############################################################

function Get-RuleName {

    param(
        [string]$IP,
        [string]$RulePrefix = $script:DefaultRulePrefix
    )

    return "$RulePrefix-$IP"
}

############################################################
# Get-BanRule
############################################################

function Get-BanRule {

    param(
        [Parameter(Mandatory)]
        [string]$IP,

        [string]$RulePrefix = $script:DefaultRulePrefix
    )

    $RuleName = Get-RuleName `
        -IP $IP `
        -RulePrefix $RulePrefix

    Get-NetFirewallRule `
        -ErrorAction SilentlyContinue |

    Where-Object {
        $_.DisplayName -eq $RuleName
    }
}

############################################################
# Test-IsBanned
############################################################

function Test-IsBanned {

    param(
        [Parameter(Mandatory)]
        [string]$IP,

        [string]$RulePrefix = $script:DefaultRulePrefix
    )

    $Rule = Get-BanRule `
        -IP $IP `
        -RulePrefix $RulePrefix

    return ($null -ne $Rule)
}

############################################################
# Add-BanRule
############################################################

function Add-BanRule {

    param(
        [Parameter(Mandatory)]
        [string]$IP,

        [string]$RulePrefix = $script:DefaultRulePrefix
    )

    if (-not (Test-IPv4Address $IP)) {

        throw "Invalid IPv4 Address : $IP"
    }

    if (Test-IsPrivateIP $IP) {

        throw "Private Address Not Allowed : $IP"
    }

    if (Test-IsBanned `
            -IP $IP `
            -RulePrefix $RulePrefix)
    {
        return $false
    }

    $RuleName = Get-RuleName `
        -IP $IP `
        -RulePrefix $RulePrefix

    try {

        New-NetFirewallRule `
            -DisplayName $RuleName `
            -Direction Inbound `
            -Action Block `
            -RemoteAddress $IP `
            -Profile Any `
            -Enabled True `
            | Out-Null

        return $true
    }
    catch {

        Write-Warning $_.Exception.Message

        return $false
    }
}

############################################################
# Remove-BanRule
############################################################

function Remove-BanRule {

    param(
        [Parameter(Mandatory)]
        [string]$IP,

        [string]$RulePrefix = $script:DefaultRulePrefix
    )

    $Rule = Get-BanRule `
        -IP $IP `
        -RulePrefix $RulePrefix

    if (-not $Rule) {

        return $true
    }

    try {

        $Rule |
        Remove-NetFirewallRule

        return $true
    }
    catch {

        Write-Warning $_.Exception.Message

        return $false
    }
}

############################################################
# Get-BanList
############################################################

function Get-BanList {

    param(
        [string]$RulePrefix = $script:DefaultRulePrefix
    )

    $Rules = Get-NetFirewallRule `
        -ErrorAction SilentlyContinue |

        Where-Object {
            $_.DisplayName -like "$RulePrefix-*"
        }

    foreach ($Rule in $Rules) {

        try {

            $AddressFilter =
                Get-NetFirewallAddressFilter `
                -AssociatedNetFirewallRule $Rule

            [PSCustomObject]@{

                RuleName  = $Rule.DisplayName
                IP        = $AddressFilter.RemoteAddress
                Enabled   = $Rule.Enabled
                Direction = $Rule.Direction
                Action    = $Rule.Action
                Profile   = $Rule.Profile
            }
        }
        catch {
        }
    }
}

############################################################
# Clear-BanRules
############################################################

function Clear-BanRules {

    param(
        [string]$RulePrefix = $script:DefaultRulePrefix
    )

    $Rules = Get-NetFirewallRule |
        Where-Object {
            $_.DisplayName -like "$RulePrefix-*"
        }

    foreach ($Rule in $Rules) {

        try {

            $Rule |
            Remove-NetFirewallRule

        }
        catch {
        }
    }
}

############################################################
# Get-BanCount
############################################################

function Get-BanCount {

    param(
        [string]$RulePrefix = $script:DefaultRulePrefix
    )

    return (
        Get-BanList `
            -RulePrefix $RulePrefix
    ).Count
}