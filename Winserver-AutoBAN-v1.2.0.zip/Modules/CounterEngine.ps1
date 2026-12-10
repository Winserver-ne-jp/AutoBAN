############################################################
# CounterEngine.ps1
############################################################

# メモリキャッシュ
$script:IPCount  = @{}
$script:IPSource = @{}

############################################################
# Add-IPHit
############################################################

function Add-IPHit {

    param(
        [string]$IP,
        [string]$Source
    )

    if ([string]::IsNullOrWhiteSpace($IP)) {
        return
    }

    # 無効IP除外
    if ($IP -in @(
        "-",
        "127.0.0.1",
        "::1"
    )) {
        return
    }

    # RFC1918除外
    if (
        $IP -match '^10\.' -or
        $IP -match '^192\.168\.' -or
        $IP -match '^172\.(1[6-9]|2[0-9]|3[0-1])\.'
    ) {
        return
    }

    # 初回登録
    if (-not $script:IPCount.ContainsKey($IP)) {

        $script:IPCount[$IP] = 0

        $script:IPSource[$IP] = New-Object System.Collections.ArrayList
    }

    $script:IPCount[$IP]++

    if (-not $script:IPSource[$IP].Contains($Source)) {

        [void]$script:IPSource[$IP].Add($Source)
    }
}

############################################################
# Get-IPHitCount
############################################################

function Get-IPHitCount {

    param(
        [string]$IP
    )

    if ($script:IPCount.ContainsKey($IP)) {

        return $script:IPCount[$IP]
    }

    return 0
}

############################################################
# Get-IPSource
############################################################

function Get-IPSource {

    param(
        [string]$IP
    )

    if ($script:IPSource.ContainsKey($IP)) {

        return ($script:IPSource[$IP] -join "|")
    }

    return ""
}

############################################################
# Get-Offenders
############################################################

function Get-Offenders {

    $Results = foreach ($Entry in $script:IPCount.GetEnumerator()) {

        [PSCustomObject]@{

            IP     = $Entry.Key

            Count  = $Entry.Value

            Source = (
                $script:IPSource[$Entry.Key] -join "|"
            )
        }
    }

    return $Results |
           Sort-Object Count -Descending
}

############################################################
# Clear-Counters
############################################################

function Clear-Counters {

    $script:IPCount.Clear()
    $script:IPSource.Clear()
}

############################################################
# Get-CounterSummary
############################################################

function Get-CounterSummary {

    [PSCustomObject]@{

        UniqueIPs = $script:IPCount.Count

        TotalHits = (
            ($script:IPCount.Values |
            Measure-Object -Sum).Sum
        )
    }
}