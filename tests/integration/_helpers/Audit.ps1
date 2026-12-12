# Shared helpers for integration tests that assert on server-side audit
# output read from SPE.log via docker exec. Parsing works for both
# Spe.LogFormat values.

function Get-SpeAuditTail {
    # Returns every line of the most recently written SPE.log.*.txt inside the
    # spe-cm-1 container. Caller filters to the audit lines they care about.
    docker exec spe-cm-1 powershell -NoProfile -Command "Get-ChildItem C:/inetpub/wwwroot/App_Data/logs/SPE.log.*.txt | Sort-Object LastWriteTime -Descending | Select-Object -First 1 | ForEach-Object { Get-Content `$_.FullName }"
}

function ConvertFrom-AuditLine {
    # Parses one SPE.log line into a hashtable of fields, or $null when the line
    # is not a structured system event (an action= line at any level, audit
    # included; script-authored [Script] lines never count). Handles both
    # Spe.LogFormat values:
    #   keyvalue: ... INFO  AUDIT (user) [Remoting] action=X key=val key="quoted"
    #             ... WARN  [Remoting] action=X key=val
    #   json:     ... {"type":"Remoting","action":"X",...,"level":"audit"}
    # Quoted key=value values come back without their quotes. _raw holds the line.
    param([Parameter(Mandatory, Position = 0)] [AllowEmptyString()] [string] $Line)

    $fields = @{}
    $jsonStart = $Line.IndexOf('{"')
    if ($jsonStart -ge 0 -and $Line.TrimEnd().EndsWith('}')) {
        try { $obj = $Line.Substring($jsonStart) | ConvertFrom-Json -ErrorAction Stop } catch { return $null }
        foreach ($prop in $obj.PSObject.Properties) { $fields[$prop.Name] = [string]$prop.Value }
    }
    else {
        $m = [regex]::Match($Line, '\b(?:DEBUG|INFO|WARN|ERROR|FATAL)\s+(?:\[SPE\] )?(?:AUDIT \((?<user>[^)]*)\) )?\[(?<type>[^\]]+)\]\s*(?<rest>.*)$')
        if (-not $m.Success) { return $null }
        $fields['type'] = $m.Groups['type'].Value
        # Same field rules as the server's LogFieldParser, which writes the json format.
        foreach ($kv in [regex]::Matches($m.Groups['rest'].Value, '(\w+)=(?:"(?<quoted>[^"]*)"(?=\s|$)|(?<plain>\S+))')) {
            $key = $kv.Groups[1].Value
            if (-not $fields.ContainsKey($key)) { $fields[$key] = $(if ($kv.Groups['quoted'].Success) { $kv.Groups['quoted'].Value } else { $kv.Groups['plain'].Value }) }
        }
        if ($m.Groups['user'].Success -and -not $fields.ContainsKey('user')) { $fields['user'] = $m.Groups['user'].Value }
    }
    if ($fields['type'] -eq 'Script' -or -not $fields['action']) { return $null }

    $fields['_raw'] = $Line
    return $fields
}

function Get-AuditRecord {
    # Parsed audit records in $Lines, optionally narrowed to any of the $Action
    # names, to lines containing the $Correlator substring, and to records
    # whose fields equal every entry in $Where.
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [AllowEmptyString()] [AllowNull()] [string[]] $Lines,
        [string[]] $Action,
        [string] $Correlator,
        [hashtable] $Where
    )
    foreach ($line in $Lines) {
        if (-not $line -or -not $line.Contains('action')) { continue }
        if ($Correlator -and -not $line.Contains($Correlator)) { continue }
        $rec = ConvertFrom-AuditLine $line
        if (-not $rec) { continue }
        if ($Action -and $Action -notcontains $rec['action']) { continue }
        if ($Where -and @($Where.Keys | Where-Object { $rec[$_] -cne [string]$Where[$_] }).Count) { continue }
        $rec
    }
}

function Find-AuditLine {
    # First audit record matching the Get-AuditRecord filters, or $null.
    param(
        [Parameter(Mandatory)] [AllowEmptyCollection()] [AllowEmptyString()] [AllowNull()] [string[]] $Lines,
        [Parameter(Mandatory)] [string[]] $Action,
        [string] $Correlator,
        [hashtable] $Where
    )
    Get-AuditRecord @PSBoundParameters | Select-Object -First 1
}

function Assert-AuditFieldSanitized {
    # Asserts that the named field of an audit record carries the URL-encoded
    # form of an injected payload: the field value must contain %20, %3D or
    # %0A, and the raw attacker substring must not appear anywhere in the line.
    param(
        [Parameter(Mandatory)] [AllowNull()] [hashtable] $Record,
        [Parameter(Mandatory)] [string] $Field,
        [Parameter(Mandatory)] [string] $RawAttackSubstring,
        [Parameter(Mandatory)] [string] $TestName
    )
    if (-not $Record) {
        Assert-True $false "${TestName}: audit line not found"
        return
    }

    # After SanitizeValue every space and = is URL-encoded, so a raw substring
    # such as " action=loginSuccess" cannot survive.
    Assert-True ($Record._raw -notmatch [regex]::Escape($RawAttackSubstring)) `
        "${TestName}: raw attacker substring '$RawAttackSubstring' is NOT present in audit line"

    Assert-True ([string]$Record[$Field] -match '%(20|3D|0A)') `
        "${TestName}: $Field carries URL-encoded sanitized payload (%20 / %3D / %0A)"
}
