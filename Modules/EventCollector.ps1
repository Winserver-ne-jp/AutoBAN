############################################################
# EventCollector.ps1
# AutoBAN Agent
# StateManager対応版
############################################################

############################################################
# Get-SecurityEvents
############################################################

function Get-SecurityEvents {

    param(
        [int]$LookBackHours = 24
    )

    try {

        Get-WinEvent `
            -FilterHashtable @{
                LogName   = 'Security'
                Id        = 4625
                StartTime = (Get-Date).AddHours(-$LookBackHours)
            } `
            -ErrorAction Stop
    }
    catch {

        # 0件もエラー扱いで返るため、本当の失敗だけ知らせる
        if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*')
        {
            Write-Warning "セキュリティログを読めません : $($_.Exception.Message)"
            Write-Log -Level "ERROR" -Message "Security log read failed : $($_.Exception.Message)"
        }
    }
}

############################################################
# Get-RDPAndNetworkEvents
############################################################

function Get-RDPAndNetworkEvents {

    param(
        [int]$LookBackHours = 24,

        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    $Results =
        New-Object `
        System.Collections.ArrayList

    $RawEvents =
        Get-SecurityEvents `
            -LookBackHours $LookBackHours

    foreach ($Event in $RawEvents)
    {
        try {

            [xml]$Xml =
                $Event.ToXml()

            $IP = (
                $Xml.Event.EventData.Data |
                Where-Object {
                    $_.Name -eq 'IpAddress'
                }
            ).'#text'

            $LogonType = (
                $Xml.Event.EventData.Data |
                Where-Object {
                    $_.Name -eq 'LogonType'
                }
            ).'#text'

            $User = (
                $Xml.Event.EventData.Data |
                Where-Object {
                    $_.Name -eq 'TargetUserName'
                }
            ).'#text'

            if (
                [string]::IsNullOrWhiteSpace(
                    $IP
                )
            )
            {
                continue
            }

            $Source =
                switch ($LogonType)
                {
                    "10" {
                        "RDP"
                    }

                    "3" {
                        "NetworkAuth"
                    }

                    default {
                        "WindowsAuth"
                    }
                }

            [void]$Results.Add(

                [PSCustomObject]@{

                    RecordId =
                        $Event.RecordId

                    IP =
                        $IP

                    Source =
                        $Source

                    User =
                        $User

                    EventTime =
                        $Event.TimeCreated
                }
            )
        }
        catch {
        }
    }

    #
    # 最新RecordId保存
    #
    Update-StateFromEvents `
        -Events $Results `
        -DataPath $DataPath

    return $Results
}

############################################################
# Get-MSSQLEvents
############################################################

function Get-MSSQLEvents {

    param(
        [int]$LookBackHours = 24
    )

    $Results =
        New-Object `
        System.Collections.ArrayList

    $SqlRoot =
        "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\SQL"

    if (-not (Test-Path $SqlRoot))
    {
        return $Results
    }

    $Cutoff = (Get-Date).AddHours(-$LookBackHours)

    $Instances =
        (Get-ItemProperty $SqlRoot).PSObject.Properties |
        Where-Object { $_.Name -notmatch '^PS' }

    foreach ($Instance in $Instances)
    {
        try {

            $ParamPath =
                "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\$($Instance.Value)\MSSQLServer\Parameters"

            if (-not (Test-Path $ParamPath)) { continue }

            # -e がエラーログの場所 (SQLArg1とは限らない)
            $ErrorLog =
                (Get-ItemProperty $ParamPath).PSObject.Properties |
                Where-Object { $_.Name -like 'SQLArg*' -and $_.Value -like '-e*' } |
                Select-Object -First 1 |
                ForEach-Object { $_.Value.Substring(2).Trim() }

            if (-not $ErrorLog) { continue }

            foreach ($File in @(Get-RecentLogFiles -Path (Split-Path $ErrorLog) -Filter 'ERRORLOG*' -Cutoff $Cutoff))
            {
                Read-MSSQLErrorLog -Path $File.FullName -Cutoff $Cutoff -Results $Results
            }
        }
        catch {

            Write-Warning "MSSQLログを読めません ($($Instance.Name)) : $($_.Exception.Message)"
            Write-Log -Level "ERROR" -Message "MSSQL log read failed ($($Instance.Name)) : $($_.Exception.Message)"
        }
    }

    return $Results
}

############################################################
# Read-MSSQLErrorLog
############################################################

function Read-MSSQLErrorLog {

    param(
        [string]$Path,
        [datetime]$Cutoff,
        [System.Collections.ArrayList]$Results
    )

    $Reader = Open-SharedLog -Path $Path

    try {

        while ($null -ne ($Line = $Reader.ReadLine()))
        {
            if (
                -not $Line.Contains('Login failed for user') -and
                -not $Line.Contains('ログインできませんでした')
            )
            {
                continue
            }

            # 行末のタグだけを見る。
            # 途中も見るとユーザー名に "[CLIENT: x.x.x.x]" と入れるだけで
            # 他人のIPをBANさせられるため
            if ($Line -notmatch '\[(?:CLIENT|クライアント):\s*([^\[\]]+)\]\s*$')
            {
                continue
            }

            $ClientIP = $Matches[1].Trim()

            # 日時を読めない行、期間外の行は数えない
            $Time = [datetime]::MinValue

            if (
                $Line.Length -lt 19 -or
                -not [datetime]::TryParse($Line.Substring(0, 19), [ref]$Time) -or
                $Time -lt $Cutoff
            )
            {
                continue
            }

            [void]$Results.Add(
                [PSCustomObject]@{
                    RecordId  = 0
                    IP        = $ClientIP
                    Source    = "MSSQL"
                    User      = ""
                    EventTime = $Time
                }
            )
        }
    }
    finally {
        $Reader.Dispose()
    }
}

############################################################
# Get-AutoBanEvents
############################################################

function Get-AutoBanEvents {

    param(
        [int]$LookBackHours = 24,

        [string]$DataPath =
            "C:\AutoBAN\Data",

        # Config.json 全体 (FTP / IIS の設定を見る)
        $Config = $null
    )

    Get-RDPAndNetworkEvents `
        -LookBackHours $LookBackHours `
        -DataPath $DataPath

    Get-MSSQLEvents `
        -LookBackHours $LookBackHours

    foreach ($Kind in 'FTP', 'IIS')
    {
        if (Test-SourceEnabled -Config $Config -Source $Kind)
        {
            Get-W3CAuthEvents `
                -Kind $Kind `
                -LookBackHours $LookBackHours `
                -LogPaths @($Config.$Kind.LogPaths | Where-Object { $_ })
        }
    }
}
