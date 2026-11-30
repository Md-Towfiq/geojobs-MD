<#
.SYNOPSIS
  Zero-Install GitHub Publisher for GeoDispatch (Windows PowerShell 5.1+ / pwsh)
  Uses the official GitHub REST & Git Data API — no Git, no GitHub CLI, no winget required.
  Creates the repo (if needed), uploads all project files in 1 atomic commit, enables GitHub Pages (Actions),
  and opens your live GeoDispatch Job Blog URL.
#>
param(
    [string]$RepoName = "esri-geojobs-blog",
    [switch]$Private,
    [switch]$DryRun,
    [string]$Token = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {}

$RootDir = Split-Path -Parent $PSScriptRoot

# Collect project files to publish (strictly excluding config.json, .git, logs, temp files)
$ExcludeNames = @("config.json", ".DS_Store", "Thumbs.db")
$ExcludeDirs = @(".git", "node_modules")

function Get-PublishFiles {
    param([string]$BaseDir)
    $list = New-Object System.Collections.Generic.List[object]
    $all = Get-ChildItem -Path $BaseDir -Recurse -File -Force
    foreach ($f in $all) {
        $rel = $f.FullName.Substring($BaseDir.Length).TrimStart('\', '/') -replace '\\', '/'
        if (-not $rel) { continue }
        $segments = $rel -split '/'
        $skip = $false
        foreach ($seg in $segments) {
            if ($ExcludeDirs -contains $seg) { $skip = $true; break }
        }
        if ($skip) { continue }
        if ($ExcludeNames -contains $f.Name) { continue }
        if ($f.Extension -eq ".log") { continue }
        $mode = if ($rel -match "^scripts/.*\.ps1$") { "100755" } else { "100644" }
        $list.Add([PSCustomObject]@{
            RelativePath = $rel
            FullPath     = $f.FullName
            Size         = $f.Length
            Mode         = $mode
        })
    }
    return @($list.ToArray() | Sort-Object RelativePath)
}

$Files = Get-PublishFiles -BaseDir $RootDir

if ($DryRun) {
    Write-Host "=== DRY RUN: Files ready to publish to GitHub ($($Files.Count) files) ===" -ForegroundColor Cyan
    $totalBytes = 0
    foreach ($f in $Files) {
        $totalBytes += $f.Size
        Write-Host ("  [{0}] {1} ({2:N0} bytes)" -f $f.Mode, $f.RelativePath, $f.Size)
    }
    Write-Host ("Total payload: {0:N1} KB" -f ($totalBytes / 1024.0)) -ForegroundColor Green
    exit 0
}

Write-Host ""
Write-Host "=======================================================================" -ForegroundColor DarkCyan
Write-Host "  GeoDispatch -> Zero-Install GitHub & GitHub Pages Publisher" -ForegroundColor Cyan
Write-Host "=======================================================================" -ForegroundColor DarkCyan
Write-Host ""
Write-Host "Files staged for upload: $($Files.Count) (config.json is excluded for safety)" -ForegroundColor Gray
Write-Host ""

# Prompt for repo name confirmation
$inputRepo = Read-Host "GitHub repository name [Press Enter for '$RepoName']"
if ($inputRepo -and $inputRepo.Trim()) {
    $RepoName = $inputRepo.Trim()
}

# Prompt for visibility unless -Private passed
$isPrivate = [bool]$Private
if (-not $Private) {
    Write-Host "Note: Free GitHub accounts require a PUBLIC repo for GitHub Pages hosting." -ForegroundColor Yellow
    $visAns = Read-Host "Repository visibility? [P]ublic (recommended) / p[R]ivate [Enter = Public]"
    if ($visAns -match "^(?i)r|private$") { $isPrivate = $true }
}

# Obtain GitHub Personal Access Token safely
if (-not $Token) {
    $Token = [Environment]::GetEnvironmentVariable("GITHUB_TOKEN")
}
if (-not $Token) {
    $TokenUrl = "https://github.com/settings/tokens/new?scopes=repo,workflow&description=GeoDispatch-Publish"
    Write-Host ""
    Write-Host "Need a GitHub Personal Access Token (scopes: repo + workflow)." -ForegroundColor Cyan
    Write-Host "Direct link (pre-checks the exact scopes): $TokenUrl" -ForegroundColor White
    $openAns = Read-Host "Open that GitHub token page in your browser now? [Y/n]"
    if ($openAns -notmatch "^(?i)n") {
        Start-Process $TokenUrl
    }
    Write-Host ""
    Write-Host "Click 'Generate token' on GitHub, copy the token (ghp_...), then paste it below." -ForegroundColor Yellow
    $sec = Read-Host "Paste GitHub Token (hidden while typing)" -AsSecureString
    $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try {
        $Token = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr).Trim()
    } finally {
        [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

if (-not $Token) {
    Write-Host "No token entered. Cancelled." -ForegroundColor Red
    exit 1
}

function Invoke-GitHubApi {
    param(
        [string]$Method,
        [string]$Endpoint,
        $Body = $null,
        [switch]$AllowNotFound
    )
    $url = if ($Endpoint -match "^https?://") { $Endpoint } else { "https://api.github.com$Endpoint" }
    $req = [System.Net.HttpWebRequest]::Create($url)
    $req.Method = $Method
    $req.Timeout = 30000
    $req.UserAgent = "GeoDispatch-Publisher/1.0"
    $req.Accept = "application/vnd.github+json"
    $req.Headers.Add("Authorization", "Bearer $Token")
    $req.Headers.Add("X-GitHub-Api-Version", "2022-11-28")

    if ($null -ne $Body) {
        $json = if ($Body -is [string]) { $Body } else { $Body | ConvertTo-Json -Depth 10 -Compress }
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
        $req.ContentType = "application/json; charset=utf-8"
        $req.ContentLength = $bytes.Length
        $s = $req.GetRequestStream()
        $s.Write($bytes, 0, $bytes.Length)
        $s.Close()
    }

    try {
        $resp = $req.GetResponse()
        try {
            $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            $text = $reader.ReadToEnd()
            $reader.Close()
            if ($text) { return ($text | ConvertFrom-Json) }
            return $null
        } finally {
            $resp.Close()
        }
    } catch [System.Net.WebException] {
        $webResp = $_.Exception.Response
        if ($webResp) {
            $code = [int]$webResp.StatusCode
            $errReader = New-Object System.IO.StreamReader($webResp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            $errBody = $errReader.ReadToEnd()
            $errReader.Close()
            if ($AllowNotFound -and $code -eq 404) { return $null }
            throw "GitHub API $Method $Endpoint failed (HTTP $code): $errBody"
        }
        throw
    }
}

# 1. Verify GitHub Identity
Write-Host ""
Write-Host "[1/5] Verifying GitHub account..." -ForegroundColor Cyan
$user = Invoke-GitHubApi -Method "GET" -Endpoint "/user"
$Owner = $user.login
$PagesUrl = "https://$Owner.github.io/$RepoName/"
$RepoUrl = "https://github.com/$Owner/$RepoName"
Write-Host "      Authenticated as: $Owner" -ForegroundColor Green

# 2. Check or Create Repository
Write-Host "[2/5] Checking repository $Owner/$RepoName..." -ForegroundColor Cyan
$repo = Invoke-GitHubApi -Method "GET" -Endpoint "/repos/$Owner/$RepoName" -AllowNotFound
$DefaultBranch = "main"
if (-not $repo) {
    Write-Host "      Creating new $(if ($isPrivate) {'private'} else {'public'}) repository '$RepoName'..." -ForegroundColor Yellow
    $repo = Invoke-GitHubApi -Method "POST" -Endpoint "/user/repos" -Body @{
        name        = $RepoName
        description = "GeoDispatch — Live Esri ArcGIS Enterprise, Middle East & Remote Geospatial Job Blog (Auto-refreshed daily via GitHub Actions)"
        homepage    = $PagesUrl
        private     = $isPrivate
        auto_init   = $true
    }
    $DefaultBranch = if ($repo.default_branch) { $repo.default_branch } else { "main" }
    Start-Sleep -Seconds 2
    Write-Host "      Created: $RepoUrl" -ForegroundColor Green
} else {
    $DefaultBranch = if ($repo.default_branch) { $repo.default_branch } else { "main" }
    Write-Host "      Found existing repository ($RepoUrl, branch: $DefaultBranch)" -ForegroundColor Green
}

# 3. Get latest branch ref (if repo is completely empty, bootstrap README first via Contents API)
Write-Host "[3/5] Uploading $($Files.Count) files in one atomic commit to '$DefaultBranch'..." -ForegroundColor Cyan
$ref = Invoke-GitHubApi -Method "GET" -Endpoint "/repos/$Owner/$RepoName/git/ref/heads/$DefaultBranch" -AllowNotFound
if (-not $ref) {
    $initBytes = [System.Text.Encoding]::UTF8.GetBytes("# $RepoName`n")
    $null = Invoke-GitHubApi -Method "PUT" -Endpoint "/repos/$Owner/$RepoName/contents/README.md" -Body @{
        message = "chore: initialize repository"
        content = [Convert]::ToBase64String($initBytes)
        branch  = $DefaultBranch
    }
    Start-Sleep -Seconds 1
    $ref = Invoke-GitHubApi -Method "GET" -Endpoint "/repos/$Owner/$RepoName/git/ref/heads/$DefaultBranch"
}

$parentCommitSha = $ref.object.sha
$parentCommit = Invoke-GitHubApi -Method "GET" -Endpoint "/repos/$Owner/$RepoName/git/commits/$parentCommitSha"
$baseTreeSha = $parentCommit.tree.sha

# Create blobs for every file
$treeItems = New-Object System.Collections.Generic.List[object]
$idx = 0
foreach ($f in $Files) {
    $idx++
    Write-Host ("      ({0}/{1}) Uploading {2}..." -f $idx, $Files.Count, $f.RelativePath) -ForegroundColor DarkGray
    $rawBytes = [System.IO.File]::ReadAllBytes($f.FullPath)
    $b64 = [Convert]::ToBase64String($rawBytes)
    # Build blob JSON directly to avoid PS 5.1 ConvertTo-Json 2MB MaxJsonLength cap on large data files
    $blobJson = '{"content":"' + $b64 + '","encoding":"base64"}'
    $blob = Invoke-GitHubApi -Method "POST" -Endpoint "/repos/$Owner/$RepoName/git/blobs" -Body $blobJson
    $treeItems.Add(@{
        path = $f.RelativePath
        mode = $f.Mode
        type = "blob"
        sha  = $blob.sha
    })
}

# Create tree, commit & fast-forward branch ref
$newTree = Invoke-GitHubApi -Method "POST" -Endpoint "/repos/$Owner/$RepoName/git/trees" -Body @{
    base_tree = $baseTreeSha
    tree      = @($treeItems.ToArray())
}

$commitMsg = "feat: publish GeoDispatch Esri & MENA GIS Job Blog ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))"
$newCommit = Invoke-GitHubApi -Method "POST" -Endpoint "/repos/$Owner/$RepoName/git/commits" -Body @{
    message = $commitMsg
    tree    = $newTree.sha
    parents = @($parentCommitSha)
}

$null = Invoke-GitHubApi -Method "PATCH" -Endpoint "/repos/$Owner/$RepoName/git/refs/heads/$DefaultBranch" -Body @{
    sha   = $newCommit.sha
    force = $false
}
Write-Host "      Committed & pushed cleanly! Commit SHA: $($newCommit.sha.Substring(0, 8))" -ForegroundColor Green

# 4. Enable GitHub Pages (GitHub Actions workflow mode)
Write-Host "[4/5] Enabling GitHub Pages (GitHub Actions mode)..." -ForegroundColor Cyan
$pagesEnabled = $false
try {
    $null = Invoke-GitHubApi -Method "POST" -Endpoint "/repos/$Owner/$RepoName/pages" -Body @{
        build_type = "workflow"
    }
    $pagesEnabled = $true
    Write-Host "      GitHub Pages enabled (Source: GitHub Actions)!" -ForegroundColor Green
} catch {
    # If already enabled, update build_type to workflow
    try {
        $null = Invoke-GitHubApi -Method "PUT" -Endpoint "/repos/$Owner/$RepoName/pages" -Body @{
            build_type = "workflow"
        }
        $pagesEnabled = $true
        Write-Host "      GitHub Pages updated (Source: GitHub Actions)!" -ForegroundColor Green
    } catch {
        Write-Host "      Note: Could not auto-enable Pages via API ($($_.Exception.Message))." -ForegroundColor Yellow
        Write-Host "      Enable manually in 1 click at: $RepoUrl/settings/pages -> Source: GitHub Actions" -ForegroundColor Yellow
    }
}

# 5. Trigger initial workflow run (in case push didn't run on non-main default branch)
Write-Host "[5/5] Checking live deployment workflow..." -ForegroundColor Cyan
Start-Sleep -Seconds 2
try {
    $null = Invoke-GitHubApi -Method "POST" -Endpoint "/repos/$Owner/$RepoName/actions/workflows/daily-refresh.yml/dispatches" -Body @{
        ref = $DefaultBranch
    }
    Write-Host "      Triggered 'Daily Live GIS Job Refresh & Pages Deploy' workflow!" -ForegroundColor Green
} catch {
    Write-Host "      Push to '$DefaultBranch' automatically triggers the Pages deploy workflow." -ForegroundColor Gray
}

Write-Host ""
Write-Host "=======================================================================" -ForegroundColor Green
Write-Host "  PUBLISHED SUCCESSFULLY!" -ForegroundColor Green
Write-Host "  Repository : $RepoUrl" -ForegroundColor White
Write-Host "  Actions    : $RepoUrl/actions" -ForegroundColor White
Write-Host "  Live Blog  : $PagesUrl  (live in ~60-90 seconds after Action finishes)" -ForegroundColor Cyan
Write-Host "=======================================================================" -ForegroundColor Green
Write-Host ""
Write-Host "Tip: Your blog auto-refreshes EVERY DAY at 06:00 UTC on GitHub, AND you can click" -ForegroundColor Gray
Write-Host "     'Sync Live Feeds' directly on the live page anytime you open it!" -ForegroundColor Gray
Write-Host ""

Start-Process "$RepoUrl/actions"
if ($pagesEnabled) {
    Write-Host "Opening GitHub Actions tab so you can watch the deploy go green..." -ForegroundColor Cyan
}
