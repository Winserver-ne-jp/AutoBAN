# AutoBAN WhitelistManager v1.2 patch
function ConvertTo-WhitelistIPv4Number {
    param([Parameter(Mandatory)][string]$Address)
    $parsed = $null
    if (-not [System.Net.IPAddress]::TryParse($Address, [ref]$parsed) -or
        $parsed.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork -or
        $Address -notmatch '^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$') {
        throw "Invalid IPv4 address: $Address"
    }
    $octets = $Address.Split('.')
    foreach ($octet in $octets) { if ([int]$octet -gt 255) { throw "Invalid IPv4 address: $Address" } }
    $b = $parsed.GetAddressBytes()
    return (([uint64]$b[0] -shl 24) -bor ([uint64]$b[1] -shl 16) -bor ([uint64]$b[2] -shl 8) -bor [uint64]$b[3])
}
function Initialize-AutoBanWhitelist {
    param([Parameter(Mandatory)]$Entries)
    if ($Entries -is [string]) { throw 'Whitelist must be a JSON array.' }
    $script:AutoBanWhitelistRanges = @()
    foreach ($item in @($Entries)) {
        if ($null -eq $item -or $item -isnot [string] -or [string]::IsNullOrWhiteSpace($item)) { throw 'Whitelist contains an invalid entry.' }
        $entry = $item.Trim()
        $parts = $entry.Split('/')
        if ($parts.Count -gt 2) { throw "Invalid whitelist CIDR: $entry" }
        $number = ConvertTo-WhitelistIPv4Number -Address $parts[0]
        $bits = 32
        if ($parts.Count -eq 2) {
            if ($parts[1] -notmatch '^(0|[1-9]|[12][0-9]|3[0-2])$') { throw "Invalid whitelist prefix: $entry" }
            $bits = [int]$parts[1]
        }
        $size = [uint64][math]::Pow(2, 32 - $bits)
        $start = [uint64]([math]::Floor($number / $size) * $size)
        $script:AutoBanWhitelistRanges += [pscustomobject]@{ Start = $start; End = $start + $size - 1; Entry = $entry }
    }
}
function Test-AutoBanWhitelisted {
    param([Parameter(Mandatory)][string]$IP)
    $number = ConvertTo-WhitelistIPv4Number -Address $IP
    foreach ($range in $script:AutoBanWhitelistRanges) {
        if ($number -ge $range.Start -and $number -le $range.End) { return $true }
    }
    return $false
}
function Invoke-AutoBanWhitelistReconcile {
    param([Parameter(Mandatory)][string]$DataPath, [string]$RulePrefix = 'AutoBan', [bool]$TestMode = $false)
    $removed = 0
    # Inspect both actual firewall rules and saved records; either may be stale.
    $rules = @(Get-NetFirewallRule -ErrorAction Stop | Where-Object { $_.DisplayName -like "$RulePrefix-*" })
    $records = @(Get-BanListData -DataPath $DataPath)
    $ips = @($records | ForEach-Object { $_.IP }) + @($rules | ForEach-Object { $_.DisplayName.Substring(($RulePrefix + '-').Length) })
    foreach ($ip in @($ips | Where-Object { $_ } | Sort-Object -Unique)) {
        try { $whitelisted = Test-AutoBanWhitelisted -IP $ip }
        catch {
            # "AutoBan-Office" のような手動ルールは対象外として触らない
            Write-Warning "IPではない名前のため対象外 : $RulePrefix-$ip"
            continue
        }
        if (-not $whitelisted) { continue }
        $matchingRules = @($rules | Where-Object { $_.DisplayName -eq "$RulePrefix-$ip" })
        foreach ($rule in $matchingRules) {
            $filter = Get-NetFirewallAddressFilter -AssociatedNetFirewallRule $rule -ErrorAction Stop
            $remote = @($filter.RemoteAddress)
            if ($rule.Direction -ne 'Inbound' -or $rule.Action -ne 'Block' -or $remote.Count -ne 1 -or $remote[0] -ne $ip) {
                throw "Refusing to remove unexpected firewall rule: $($rule.DisplayName)"
            }
        }
        if ($TestMode) {
            Write-Host "[TEST UNBAN] $ip (whitelist)"
            continue
        }
        foreach ($rule in $matchingRules) {
            $rule | Remove-NetFirewallRule -ErrorAction Stop
        }
        # Confirm deletion before touching persisted BAN records.
        $remaining = @(Get-NetFirewallRule -ErrorAction Stop | Where-Object { $_.DisplayName -eq "$RulePrefix-$ip" })
        if ($remaining.Count -gt 0) { throw "Firewall rule still present for $ip" }
        if (@($records | Where-Object { $_.IP -eq $ip }).Count -gt 0) {
            Remove-BanRecord -IP $ip -DataPath $DataPath
        }
        Write-Host "[UNBAN WHITELIST] $ip"
        Write-Log -Level 'INFO' -Message "Whitelist UNBAN: $ip"
        $removed++
    }
    return $removed
}
