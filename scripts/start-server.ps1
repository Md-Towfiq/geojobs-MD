<#
.SYNOPSIS
  GeoDispatch Local Web Server (Zero-Dependency Windows PowerShell HttpListener)
  Serves the Esri & Middle East Remote GIS Job Blog + live refresh & config APIs.
#>
param(
    [int]$Port = 8787,
    [switch]$NoBrowser,
    [switch]$RefreshOnStart
)

$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
$FetchScript = Join-Path $PSScriptRoot "fetch-jobs.ps1"
$DataJson = Join-Path (Join-Path $RootDir "data") "jobs.json"
$ConfigPath = Join-Path $RootDir "config.json"
$ExampleConfigPath = Join-Path $RootDir "config.example.json"
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# Initial fetch if data/jobs.json does not exist or -RefreshOnStart was passed
if ($RefreshOnStart -or -not (Test-Path $DataJson)) {
    Write-Host "[GeoDispatch] Fetching fresh live Esri, Middle East & Remote GIS jobs..." -ForegroundColor Cyan
    & $FetchScript -RootDir $RootDir
}

# Find available localhost port
$Listener = $null
$BoundPort = $Port
for ($p = $Port; $p -le ($Port + 10); $p++) {
    $tryListener = New-Object System.Net.HttpListener
    $tryListener.Prefixes.Add("http://127.0.0.1:$p/")
    try {
        $tryListener.Start()
        $Listener = $tryListener
        $BoundPort = $p
        break
    } catch {
        try { $tryListener.Close() } catch {}
    }
}

if (-not $Listener) {
    Write-Error "Could not bind any localhost port in range $Port..$($Port+10)."
    exit 1
}

$BaseUrl = "http://127.0.0.1:$BoundPort/"
Write-Host ""
Write-Host "=================================================================" -ForegroundColor DarkCyan
Write-Host "  GeoDispatch · Esri & Middle East Remote GIS Job Blog & Tool" -ForegroundColor Cyan
Write-Host "  Running at: $BaseUrl" -ForegroundColor Green
Write-Host "  Press Ctrl+C in this window to stop the local server." -ForegroundColor Gray
Write-Host "=================================================================" -ForegroundColor DarkCyan
Write-Host ""

if (-not $NoBrowser) {
    Start-Process $BaseUrl
}

$MimeTypes = @{
    ".html" = "text/html; charset=utf-8"
    ".css"  = "text/css; charset=utf-8"
    ".js"   = "application/javascript; charset=utf-8"
    ".json" = "application/json; charset=utf-8"
    ".svg"  = "image/svg+xml"
    ".png"  = "image/png"
    ".ico"  = "image/x-icon"
    ".md"   = "text/markdown; charset=utf-8"
}

function Send-Bytes {
    param($Resp, [byte[]]$Bytes, [string]$ContentType, [int]$StatusCode = 200)
    $Resp.StatusCode = $StatusCode
    $Resp.ContentType = $ContentType
    $Resp.Headers.Add("Cache-Control", "no-store")
    $Resp.ContentLength64 = $Bytes.Length
    $Resp.OutputStream.Write($Bytes, 0, $Bytes.Length)
    $Resp.OutputStream.Close()
}

function Send-Json {
    param($Resp, [string]$JsonString, [int]$StatusCode = 200)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($JsonString)
    Send-Bytes -Resp $Resp -Bytes $bytes -ContentType "application/json; charset=utf-8" -StatusCode $StatusCode
}

function Get-ConfigObject {
    if (Test-Path $ConfigPath) {
        return (Get-Content -Path $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json)
    } elseif (Test-Path $ExampleConfigPath) {
        return (Get-Content -Path $ExampleConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json)
    }
    return [PSCustomObject]@{ apiKeys = [PSCustomObject]@{}; sources = [PSCustomObject]@{}; profile = [PSCustomObject]@{} }
}

try {
    while ($Listener.IsListening) {
        $ctx = $Listener.GetContext()
        $req = $ctx.Request
        $resp = $ctx.Response
        $path = $req.Url.AbsolutePath

        try {
            if ($path -eq "/api/health") {
                $payload = @{
                    ok        = $true
                    mode      = "local-powershell"
                    port      = $BoundPort
                    timestamp = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                } | ConvertTo-Json -Compress
                Send-Json -Resp $resp -JsonString $payload
                continue
            }

            if ($path -eq "/api/jobs") {
                if (Test-Path $DataJson) {
                    $jsonText = [System.IO.File]::ReadAllText($DataJson, [System.Text.Encoding]::UTF8)
                    Send-Json -Resp $resp -JsonString $jsonText
                } else {
                    Send-Json -Resp $resp -JsonString '{"jobs":[],"sources":[],"stats":{}}'
                }
                continue
            }

            if ($path -eq "/api/refresh" -and $req.HttpMethod -eq "POST") {
                Write-Host "[$(Get-Date -Format 'HH:mm:ss')] Refresh requested from UI..." -ForegroundColor Yellow
                & $FetchScript -RootDir $RootDir
                $jsonText = [System.IO.File]::ReadAllText($DataJson, [System.Text.Encoding]::UTF8)
                Send-Json -Resp $resp -JsonString $jsonText
                continue
            }

            if ($path -eq "/api/config") {
                if ($req.HttpMethod -eq "GET") {
                    $cfg = Get-ConfigObject
                    $safe = [PSCustomObject]@{
                        hasJsearchKey = [bool]($cfg.apiKeys -and $cfg.apiKeys.jsearchRapidApiKey)
                        hasAdzunaKey  = [bool]($cfg.apiKeys -and $cfg.apiKeys.adzunaAppId -and $cfg.apiKeys.adzunaAppKey)
                        hasJoobleKey  = [bool]($cfg.apiKeys -and $cfg.apiKeys.joobleApiKey)
                        jsearchQueries = if ($cfg.apiKeys -and $cfg.apiKeys.jsearchQueries) { @($cfg.apiKeys.jsearchQueries) } else { @() }
                        extraGreenhouseBoards = if ($cfg.sources -and $cfg.sources.extraGreenhouseBoards) { @($cfg.sources.extraGreenhouseBoards) } else { @() }
                        extraSmartRecruitersCompanies = if ($cfg.sources -and $cfg.sources.extraSmartRecruitersCompanies) { @($cfg.sources.extraSmartRecruitersCompanies) } else { @() }
                    }
                    Send-Json -Resp $resp -JsonString ($safe | ConvertTo-Json -Depth 4)
                    continue
                }
                if ($req.HttpMethod -eq "POST") {
                    $reader = New-Object System.IO.StreamReader($req.InputStream, [System.Text.Encoding]::UTF8)
                    $body = $reader.ReadToEnd()
                    $reader.Close()
                    $incoming = $body | ConvertFrom-Json
                    $cfg = Get-ConfigObject

                    if (-not $cfg.apiKeys) { $cfg | Add-Member -NotePropertyName apiKeys -NotePropertyValue ([PSCustomObject]@{}) -Force }
                    if (-not $cfg.sources) { $cfg | Add-Member -NotePropertyName sources -NotePropertyValue ([PSCustomObject]@{}) -Force }

                    if ($null -ne $incoming.jsearchRapidApiKey -and "$($incoming.jsearchRapidApiKey)" -ne "__KEEP__") {
                        $cfg.apiKeys | Add-Member -NotePropertyName jsearchRapidApiKey -NotePropertyValue ([string]$incoming.jsearchRapidApiKey).Trim() -Force
                    }
                    if ($null -ne $incoming.adzunaAppId -and "$($incoming.adzunaAppId)" -ne "__KEEP__") {
                        $cfg.apiKeys | Add-Member -NotePropertyName adzunaAppId -NotePropertyValue ([string]$incoming.adzunaAppId).Trim() -Force
                    }
                    if ($null -ne $incoming.adzunaAppKey -and "$($incoming.adzunaAppKey)" -ne "__KEEP__") {
                        $cfg.apiKeys | Add-Member -NotePropertyName adzunaAppKey -NotePropertyValue ([string]$incoming.adzunaAppKey).Trim() -Force
                    }
                    if ($null -ne $incoming.joobleApiKey -and "$($incoming.joobleApiKey)" -ne "__KEEP__") {
                        $cfg.apiKeys | Add-Member -NotePropertyName joobleApiKey -NotePropertyValue ([string]$incoming.joobleApiKey).Trim() -Force
                    }
                    if ($null -ne $incoming.extraGreenhouseBoards) {
                        $cfg.sources | Add-Member -NotePropertyName extraGreenhouseBoards -NotePropertyValue @($incoming.extraGreenhouseBoards) -Force
                    }
                    if ($null -ne $incoming.extraSmartRecruitersCompanies) {
                        $cfg.sources | Add-Member -NotePropertyName extraSmartRecruitersCompanies -NotePropertyValue @($incoming.extraSmartRecruitersCompanies) -Force
                    }

                    $outJson = $cfg | ConvertTo-Json -Depth 6
                    [System.IO.File]::WriteAllText($ConfigPath, $outJson, $Utf8NoBom)
                    Send-Json -Resp $resp -JsonString '{"ok":true,"saved":true}'
                    continue
                }
            }

            # Static file serving
            $relPath = if ($path -eq "/" -or $path -eq "") { "index.html" } else { $path.TrimStart("/") -replace "/", "\" }
            if ($relPath -match "\.\." -or $relPath -match "(?i)^config\.json$") {
                Send-Json -Resp $resp -JsonString '{"error":"Forbidden"}' -StatusCode 403
                continue
            }
            $fullPath = Join-Path $RootDir $relPath
            if (-not (Test-Path $fullPath -PathType Leaf)) {
                Send-Json -Resp $resp -JsonString '{"error":"Not found"}' -StatusCode 404
                continue
            }
            $ext = [System.IO.Path]::GetExtension($fullPath).ToLower()
            $ctype = if ($MimeTypes.ContainsKey($ext)) { $MimeTypes[$ext] } else { "application/octet-stream" }
            $bytes = [System.IO.File]::ReadAllBytes($fullPath)
            Send-Bytes -Resp $resp -Bytes $bytes -ContentType $ctype -StatusCode 200
        } catch {
            Write-Host "[ERROR] $path -> $($_.Exception.Message)" -ForegroundColor Red
            try {
                $errJson = (@{ error = $_.Exception.Message } | ConvertTo-Json -Compress)
                Send-Json -Resp $resp -JsonString $errJson -StatusCode 500
            } catch {}
        }
    }
} finally {
    if ($Listener) {
        $Listener.Stop()
        $Listener.Close()
    }
}
