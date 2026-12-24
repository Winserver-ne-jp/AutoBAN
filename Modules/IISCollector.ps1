############################################################
# IISCollector.ps1
# AutoBAN Agent
# IIS (Web) と IIS FTP のW3Cログから認証失敗を集める
############################################################

# ログオン失敗を表す sc-win32-status
#   1326 ユーザー名かパスワードが違う   1327 アカウント制限
#   1328 時間外   1329 端末制限   1330 パスワード期限切れ
#   1331 無効なアカウント   1385 ログオン権限なし
#   1907 パスワード変更が必要   1909 ロックアウト
#   2148074252 SEC_E_LOGON_DENIED (Windows認証での失敗)
$script:LogonFailureCodes = @(
    '1326', '1327', '1328', '1329', '1330', '1331',
    '1385', '1907', '1909', '2148074252'
)

############################################################
# Test-SourceEnabled
# 閾値があり、Enabled が false でなければ有効
############################################################

function Test-SourceEnabled {

    param(
        $Config,
        [string]$Source
    )

    if ($null -eq $Config -or $null -eq $Config.Thresholds.$Source)
    {
        return $false
    }

    return ($Config.$Source.Enabled -ne $false)
}

############################################################
# Open-SharedLog
# IISやSQL Serverが書き込み中のログも開けるようにする
############################################################

function Open-SharedLog {

    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $Share =
        [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete

    $Stream =
        New-Object IO.FileStream(
            $Path,
            [IO.FileMode]::Open,
            [IO.FileAccess]::Read,
            $Share,
            65536
        )

    New-Object IO.StreamReader($Stream, [Text.Encoding]::UTF8, $true)
}

############################################################
# Get-RecentLogFiles
############################################################

function Get-RecentLogFiles {

    param(
        [string]$Path,
        [string]$Filter,
        [datetime]$Cutoff
    )

    if (-not (Test-Path -LiteralPath $Path))
    {
        return
    }

    $Files =
        @(Get-ChildItem -LiteralPath $Path -Filter $Filter -File)

    # 書き込み中のファイルは更新日時が古いまま見えることがあるため、
    # 一番新しく作られたファイルは必ず読む
    $Newest =
        $Files |
        Sort-Object CreationTime -Descending |
        Select-Object -First 1

    $Files |
        Where-Object {
            $_.LastWriteTime -ge $Cutoff -or
            $_.FullName -eq $Newest.FullName
        }
}

############################################################
# Get-IISConfigFile
# 共有構成 (複数台で設定を共有) のときは共有先の設定を使う
############################################################

function Get-IISConfigFile {

    param(
        [string]$ConfigDir =
            "$env:windir\System32\inetsrv\config"
    )

    $Local    = Join-Path $ConfigDir "applicationHost.config"
    $Redirect = Join-Path $ConfigDir "redirection.config"

    if (-not (Test-Path -LiteralPath $Redirect))
    {
        return $Local
    }

    $Xml = New-Object Xml.XmlDocument
    $Xml.Load($Redirect)

    $Node = $Xml.SelectSingleNode("/configuration/configurationRedirection")

    if (-not $Node -or $Node.GetAttribute("enabled") -ne "true")
    {
        return $Local
    }

    $Shared =
        Join-Path `
            ([Environment]::ExpandEnvironmentVariables($Node.GetAttribute("path"))) `
            "applicationHost.config"

    # 古いローカル設定で動くと見逃しに気付けないため、読めなければ知らせる
    if (-not (Test-Path -LiteralPath $Shared))
    {
        throw "IISの共有構成を読めません : $Shared (実行アカウントの権限を確認するか、Config.json の LogPaths を指定してください)"
    }

    return $Shared
}

############################################################
# Get-IISLogFolders
# applicationHost.config からログの場所を調べる
############################################################

function Get-IISLogFolders {

    param(
        [ValidateSet('FTP', 'IIS')]
        [string]$Kind,

        [string]$ConfigFile = (Get-IISConfigFile)
    )

    if (-not (Test-Path -LiteralPath $ConfigFile))
    {
        # IISが入っていない
        return
    }

    $Xml = New-Object Xml.XmlDocument
    $Xml.Load($ConfigFile)

    $Root = '/configuration/system.applicationHost'

    if ($Kind -eq 'FTP')
    {
        $LogNode     = 'ftpServer/logFile'
        $FolderName  = 'FTPSVC'
        $Protocols   = @('ftp')
        $CentralMode = $Xml.SelectSingleNode('/configuration/system.ftpServer/log')
        $CentralFile = $Xml.SelectSingleNode('/configuration/system.ftpServer/log/centralLogFile')
        $CentralName = 'Central'
    }
    else
    {
        $LogNode     = 'logFile'
        $FolderName  = 'W3SVC'
        $Protocols   = @('http', 'https')
        $CentralMode = $Xml.SelectSingleNode("$Root/log")
        $CentralFile = $Xml.SelectSingleNode("$Root/log/centralW3CLogFile")
        $CentralName = 'CentralW3C'
    }

    $BuiltIn = '%SystemDrive%\inetpub\logs\LogFiles'

    # 全サイト分を1か所にまとめる設定
    if ($CentralMode -and $CentralMode.GetAttribute('centralLogFileMode') -eq $CentralName)
    {
        $Dir = if ($CentralFile) { $CentralFile.GetAttribute('directory') }
        if (-not $Dir) { $Dir = $BuiltIn }

        return Join-Path ([Environment]::ExpandEnvironmentVariables($Dir)) $FolderName
    }

    $Default = $Xml.SelectSingleNode("$Root/sites/siteDefaults/$LogNode")

    foreach ($Site in $Xml.SelectNodes("$Root/sites/site"))
    {
        $Used =
            @($Site.SelectNodes('bindings/binding') |
                Where-Object { $_.GetAttribute('protocol') -in $Protocols })

        if ($Used.Count -eq 0) { continue }

        $Own = $Site.SelectSingleNode($LogNode)

        # サイト個別の設定 → 既定値 の順に見る
        $Setting = @{}

        foreach ($Name in 'directory', 'enabled', 'logFormat')
        {
            foreach ($Node in $Own, $Default)
            {
                if ($Node -and -not $Setting[$Name])
                {
                    $Setting[$Name] = $Node.GetAttribute($Name)
                }
            }
        }

        $SiteName = $Site.GetAttribute('name')

        if ($Setting.enabled -eq 'false')
        {
            Write-Warning "$Kind サイト '$SiteName' はログ出力が無効なため検知できません"
            continue
        }

        if ($Kind -eq 'IIS' -and $Setting.logFormat -and $Setting.logFormat -ne 'W3C')
        {
            Write-Warning "IIS サイト '$SiteName' のログ形式が W3C ではないため検知できません"
            continue
        }

        $Dir = $Setting.directory
        if (-not $Dir) { $Dir = $BuiltIn }

        Join-Path `
            ([Environment]::ExpandEnvironmentVariables($Dir)) `
            ($FolderName + $Site.GetAttribute('id'))
    }
}

############################################################
# Read-W3CAuthFailures
############################################################

function Read-W3CAuthFailures {

    param(
        [string]$Path,

        [ValidateSet('FTP', 'IIS')]
        [string]$Kind,

        # W3Cログの日時はUTC
        [datetime]$CutoffUtc,

        [System.Collections.ArrayList]$Results
    )

    if ($Kind -eq 'FTP')
    {
        $Mark     = 'PASS'
        $Required = 'date', 'time', 'c-ip', 'cs-method', 'sc-status'
    }
    else
    {
        $Mark     = ' 401'
        $Required = 'date', 'time', 'c-ip', 'sc-status', 'sc-substatus', 'sc-win32-status'
    }

    $Culture = [Globalization.CultureInfo]::InvariantCulture
    $Style   = [Globalization.DateTimeStyles]'AssumeUniversal, AdjustToUniversal'

    # 列の並びはサーバーの設定次第なので、#Fields 行から毎回求める
    $Col    = $null
    $Reader = Open-SharedLog -Path $Path

    try {

        while ($null -ne ($Line = $Reader.ReadLine()))
        {
            if ($Line.StartsWith('#'))
            {
                if ($Line.StartsWith('#Fields:'))
                {
                    $Names = $Line.Substring(8).Trim().Split(' ')
                    $Col   = @{}

                    for ($i = 0; $i -lt $Names.Count; $i++)
                    {
                        $Col[$Names[$i]] = $i
                    }

                    $Missing = @($Required | Where-Object { -not $Col.ContainsKey($_) })

                    if ($Missing.Count -gt 0)
                    {
                        Write-Warning "$Kind ログに必要な項目がありません ($($Missing -join ', ')) : $Path"
                        $Col = $null
                    }
                }
                continue
            }

            # 関係ない行はここで捨てる (大きいログ向けの高速化)
            if ($null -eq $Col -or $Line.IndexOf($Mark, [StringComparison]::Ordinal) -lt 0)
            {
                continue
            }

            $F = $Line.Split(' ')

            # 書きかけの行
            if ($F.Count -lt $Col.Count) { continue }

            if ($Kind -eq 'FTP')
            {
                # PASS に対する 530 = ログイン失敗
                if ($F[$Col['cs-method']] -ne 'PASS' -or $F[$Col['sc-status']] -ne '530')
                {
                    continue
                }
            }
            else
            {
                # 401 は正常なWindows認証の途中でも必ず出るため、
                # 401.1 かつ「ログオン失敗」のコードだけを数える
                if (
                    $F[$Col['sc-status']] -ne '401' -or
                    $F[$Col['sc-substatus']] -ne '1' -or
                    $F[$Col['sc-win32-status']] -notin $script:LogonFailureCodes
                )
                {
                    continue
                }
            }

            $Time = [datetime]::MinValue

            if (
                -not [datetime]::TryParseExact(
                    $F[$Col['date']] + ' ' + $F[$Col['time']],
                    'yyyy-MM-dd HH:mm:ss',
                    $Culture,
                    $Style,
                    [ref]$Time
                ) -or
                $Time -lt $CutoffUtc
            )
            {
                continue
            }

            $User =
                if ($Col.ContainsKey('cs-username')) { $F[$Col['cs-username']] }
                else { '' }

            [void]$Results.Add(
                [PSCustomObject]@{
                    RecordId  = 0
                    IP        = $F[$Col['c-ip']]
                    Source    = $Kind
                    User      = $User
                    EventTime = $Time.ToLocalTime()
                }
            )
        }
    }
    finally {
        $Reader.Dispose()
    }
}

############################################################
# Get-W3CAuthEvents
############################################################

function Get-W3CAuthEvents {

    param(
        [ValidateSet('FTP', 'IIS')]
        [string]$Kind,

        [int]$LookBackHours = 24,

        # 空なら applicationHost.config から自動で探す
        [string[]]$LogPaths = @()
    )

    $Results = New-Object System.Collections.ArrayList
    $Cutoff  = (Get-Date).AddHours(-$LookBackHours)

    try {

        $Folders =
            if ($LogPaths.Count -gt 0) { $LogPaths }
            else { Get-IISLogFolders -Kind $Kind }

        foreach ($Folder in @($Folders | Where-Object { $_ } | Sort-Object -Unique))
        {
            if (-not (Test-Path -LiteralPath $Folder))
            {
                # まだ一度もアクセスがないサイトにはフォルダもない
                Write-Host "$Kind Log Folder Not Found : $Folder"
                continue
            }

            foreach ($File in @(Get-RecentLogFiles -Path $Folder -Filter '*.log' -Cutoff $Cutoff))
            {
                # 1ファイル読めなくても他は続ける
                try {
                    Read-W3CAuthFailures `
                        -Path $File.FullName `
                        -Kind $Kind `
                        -CutoffUtc $Cutoff.ToUniversalTime() `
                        -Results $Results
                }
                catch {
                    Write-Warning "$Kind ログを読めません : $($File.FullName) : $($_.Exception.Message)"
                    Write-Log -Level "ERROR" -Message "$Kind log read failed : $($File.FullName) : $($_.Exception.Message)"
                }
            }
        }
    }
    catch {
        Write-Warning "$Kind の検知に失敗しました : $($_.Exception.Message)"
        Write-Log -Level "ERROR" -Message "$Kind collection failed : $($_.Exception.Message)"
    }

    return $Results
}
