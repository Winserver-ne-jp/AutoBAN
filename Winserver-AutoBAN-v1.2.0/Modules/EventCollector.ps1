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
        [int]$LookBackHours = 24,

        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    $State =
        Get-State `
            -DataPath $DataPath

    $Events = @()

    #
    # 初回実行
    #
    if (
        $null -eq $State -or
        $State.LastSecurityRecordId -eq 0
    )
    {
        $Events =
            Get-WinEvent `
                -FilterHashtable @{
                    LogName   = 'Security'
                    Id        = 4625
                    StartTime = (
                        Get-Date
                    ).AddHours(
                        -$LookBackHours
                    )
                } `
                -ErrorAction SilentlyContinue
    }
   else
    {
        $StartTime = (Get-Date).AddHours(-$LookBackHours)

        $Events =
            Get-WinEvent `
                -FilterHashtable @{
                    LogName   = 'Security'
                    Id        = 4625
                    StartTime = $StartTime
                } `
                -ErrorAction SilentlyContinue
    }

    return $Events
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
            -LookBackHours $LookBackHours `
            -DataPath $DataPath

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

    $Results =
        New-Object `
        System.Collections.ArrayList

    $SqlRoot =
        "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\Instance Names\SQL"

    if (
        -not (
            Test-Path $SqlRoot
        )
    )
    {
        return $Results
    }

    try {

        $Instances =
            Get-ItemProperty `
                $SqlRoot `
                -ErrorAction Stop

        $Instances.PSObject.Properties |
        Where-Object {
            $_.Name -notmatch '^PS'
        } |
        ForEach-Object {

            $InstanceId =
                $_.Value

            $ParamPath =
                "HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server\$InstanceId\MSSQLServer\Parameters"

            if (
                -not (
                    Test-Path $ParamPath
                )
            )
            {
                return
            }

            $Params =
                Get-ItemProperty `
                    $ParamPath

            if (
                -not $Params.SQLArg1
            )
            {
                return
            }

            $ErrorLog =
                $Params.SQLArg1 `
                -replace '^-e'

            if (
                -not (
                    Test-Path $ErrorLog
                )
            )
            {
                return
            }

            Get-ChildItem `
                (Split-Path $ErrorLog) `
                -Filter "ERRORLOG*" |

            ForEach-Object {

                Select-String `
                    -Path $_.FullName `
                    -Pattern "Login failed for user" |

                ForEach-Object {

                    $Line =
                        $_.Line

                    $ClientIP =
                        $null

                    if (
                        $Line -match
                        '\[CLIENT:\s*([^\]]+)\]'
                    )
                    {
                        $ClientIP =
                            $Matches[1].Trim()
                    }

                    elseif (
                        $Line -match
                        '\[クライアント:\s*([^\]]+)\]'
                    )
                    {
                        $ClientIP =
                            $Matches[1].Trim()
                    }

                    if (
                        [string]::IsNullOrWhiteSpace(
                            $ClientIP
                        )
                    )
                    {
                        return
                    }

                    [void]$Results.Add(

                        [PSCustomObject]@{

                            RecordId = 0

                            IP =
                                $ClientIP

                            Source =
                                "MSSQL"

                            User =
                                ""

                            EventTime =
                                $null
                        }
                    )
                }
            }
        }
    }
    catch {
    }

    return $Results
}

############################################################
# Get-AutoBanEvents
############################################################

function Get-AutoBanEvents {

    param(
        [int]$LookBackHours = 24,

        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    $Results =
        New-Object `
        System.Collections.ArrayList

    foreach (
        $Event in (
            Get-RDPAndNetworkEvents `
                -LookBackHours `
                $LookBackHours `
                -DataPath `
                $DataPath
        )
    )
    {
        [void]$Results.Add(
            $Event
        )
    }

    foreach (
        $Event in (
            Get-MSSQLEvents
        )
    )
    {
        [void]$Results.Add(
            $Event
        )
    }

    return $Results
}

############################################################
# Get-AutoBanSummary
##########################################

function Get-AutoBanSummary {

    param(
        [int]$LookBackHours = 24,

        [string]$DataPath =
            "C:\AutoBAN\Data"
    )

    Get-AutoBanEvents `
        -LookBackHours `
        $LookBackHours `
        -DataPath `
        $DataPath |

    Group-Object `
        Source |

    Select-Object `
        Name,
        Count
}