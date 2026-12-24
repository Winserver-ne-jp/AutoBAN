############################################################
# CounterEngine.ps1
############################################################

# 「IP + 検知元」ごとの件数
# (検知元をまとめて数えると "RDP|NetworkAuth" のようになり、
#  Config.json の閾値と一致せずBANされないため分けて数える)
$script:HitCount    = @{}
$script:IPv6Skipped = 0

############################################################
# ConvertTo-CountableIP
# BAN対象にできるIPv4だけを返す。それ以外は $null
############################################################

function ConvertTo-CountableIP {

    param(
        [string]$IP
    )

    if ([string]::IsNullOrWhiteSpace($IP)) {
        return $null
    }

    $IP = $IP.Trim()

    # IPv4射影IPv6 (::ffff:203.0.113.1) はIPv4として扱う
    if ($IP -match '^::ffff:(\d+\.\d+\.\d+\.\d+)$') {
        $IP = $Matches[1]
    }

    if (-not (Test-IPv4Address $IP)) {

        if ($IP -like '*:*' -and $IP -ne '::1') {
            $script:IPv6Skipped++
        }

        # "-" や "<local machine>" などもここで除外
        return $null
    }

    if (
        (Test-IsPrivateIP $IP) -or
        $IP -match '^(0|127)\.' -or
        $IP -match '^169\.254\.'
    ) {
        return $null
    }

    return $IP
}

############################################################
# Add-IPHit
############################################################

function Add-IPHit {

    param(
        [string]$IP,
        [string]$Source
    )

    $Target = ConvertTo-CountableIP $IP

    if ($null -eq $Target) {
        return
    }

    $script:HitCount["$Target|$Source"]++
}

############################################################
# Get-Offenders
############################################################

function Get-Offenders {

    $Results = foreach ($Entry in $script:HitCount.GetEnumerator()) {

        $Parts = $Entry.Key.Split('|')

        [PSCustomObject]@{
            IP     = $Parts[0]
            Count  = $Entry.Value
            Source = $Parts[1]
        }
    }

    return $Results |
           Sort-Object Count -Descending
}

############################################################
# Get-SkippedIPv6Count
############################################################

function Get-SkippedIPv6Count {

    return $script:IPv6Skipped
}

############################################################
# Clear-Counters
############################################################

function Clear-Counters {

    $script:HitCount.Clear()
    $script:IPv6Skipped = 0
}