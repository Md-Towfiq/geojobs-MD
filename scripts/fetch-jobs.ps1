<#
.SYNOPSIS
  GeoDispatch Live Job Aggregator & ArcGIS Enterprise Match Scorer
  Zero-dependency fetcher compatible with Windows PowerShell 5.1 AND PowerShell 7 (pwsh / GitHub Actions).
#>
param(
    [string]$RootDir = "",
    [switch]$Quiet
)

$ErrorActionPreference = "Continue"
$ProgressPreference = "SilentlyContinue"

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls11 -bor [Net.SecurityProtocolType]::Tls
} catch {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch {}
}

if (-not $RootDir) {
    $RootDir = Split-Path -Parent $PSScriptRoot
}
$DataDir = Join-Path $RootDir "data"
if (-not (Test-Path $DataDir)) {
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
}

function Write-Log {
    param([string]$Msg, [string]$Level = "INFO")
    if (-not $Quiet) {
        $ts = (Get-Date).ToString("HH:mm:ss")
        Write-Host "[$ts][$Level] $Msg"
    }
}

# Load config.json (fallback to config.example.json) + environment overrides
$ConfigPath = Join-Path $RootDir "config.json"
$ExampleConfigPath = Join-Path $RootDir "config.example.json"
$Config = $null
if (Test-Path $ConfigPath) {
    try { $Config = Get-Content -Path $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
}
if (-not $Config -and (Test-Path $ExampleConfigPath)) {
    try { $Config = Get-Content -Path $ExampleConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
}

function Get-ConfigKey {
    param([string]$EnvName, [string]$ConfigProp)
    $envVal = [Environment]::GetEnvironmentVariable($EnvName)
    if ($envVal) { return $envVal.Trim() }
    if ($Config -and $Config.apiKeys -and $Config.apiKeys.PSObject.Properties[$ConfigProp]) {
        $v = [string]$Config.apiKeys.$ConfigProp
        if ($v) { return $v.Trim() }
    }
    return ""
}

function Invoke-Utf8Get {
    param(
        [string]$Url,
        [int]$TimeoutSec = 15,
        [hashtable]$Headers = @{}
    )
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.Method = "GET"
    $req.Timeout = $TimeoutSec * 1000
    $req.ReadWriteTimeout = $TimeoutSec * 1000
    $req.UserAgent = "Mozilla/5.0 (compatible; GeoDispatch/1.0; +https://github.com)"
    $req.Accept = "application/json, application/xml, text/xml, */*"
    $req.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
    foreach ($k in $Headers.Keys) {
        $req.Headers.Add($k, [string]$Headers[$k])
    }
    $resp = $req.GetResponse()
    try {
        $stream = $resp.GetResponseStream()
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
        $text = $reader.ReadToEnd()
        $reader.Close()
        return $text
    } finally {
        $resp.Close()
    }
}

function Invoke-Utf8PostJson {
    param(
        [string]$Url,
        [string]$JsonBody,
        [int]$TimeoutSec = 15,
        [hashtable]$Headers = @{}
    )
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.Method = "POST"
    $req.Timeout = $TimeoutSec * 1000
    $req.ContentType = "application/json; charset=utf-8"
    $req.UserAgent = "Mozilla/5.0 (compatible; GeoDispatch/1.0)"
    $req.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
    foreach ($k in $Headers.Keys) {
        $req.Headers.Add($k, [string]$Headers[$k])
    }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($JsonBody)
    $req.ContentLength = $bytes.Length
    $reqStream = $req.GetRequestStream()
    $reqStream.Write($bytes, 0, $bytes.Length)
    $reqStream.Close()
    $resp = $req.GetResponse()
    try {
        $reader = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
        $text = $reader.ReadToEnd()
        $reader.Close()
        return $text
    } finally {
        $resp.Close()
    }
}

function Clean-Html {
    param([string]$Html, [int]$MaxLen = 2200)
    if (-not $Html) { return "" }
    $t = [System.Net.WebUtility]::HtmlDecode($Html)
    # Decode double-encoded HTML from Greenhouse
    if ($t -match "&lt;|&gt;|&amp;") {
        $t = [System.Net.WebUtility]::HtmlDecode($t)
    }
    $t = [regex]::Replace($t, "(?is)<(script|style)[^>]*>.*?</\1>", " ")
    $t = [regex]::Replace($t, "(?i)<(br|p|div|li|h[1-6]|tr)[^>]*>", "`n")
    $t = [regex]::Replace($t, "<[^>]+>", " ")
    $t = [regex]::Replace($t, "[ \t\r]+", " ")
    $t = [regex]::Replace($t, "(\n\s*){3,}", "`n`n")
    $t = $t.Trim()
    if ($t.Length -gt $MaxLen) {
        return $t.Substring(0, $MaxLen).Trim() + "..."
    }
    return $t
}

function Make-Excerpt {
    param([string]$PlainText, [int]$MaxLen = 230)
    if (-not $PlainText) { return "" }
    $flat = ([regex]::Replace($PlainText, "\s+", " ")).Trim()
    if ($flat.Length -le $MaxLen) { return $flat }
    $cut = $flat.Substring(0, $MaxLen)
    $lastSpace = $cut.LastIndexOf(" ")
    if ($lastSpace -gt 120) { $cut = $cut.Substring(0, $lastSpace) }
    return $cut.Trim() + "..."
}

function Convert-ToIsoDate {
    param($Val)
    if ($null -eq $Val -or "$Val" -eq "") { return (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ") }
    # Unix timestamp (seconds or milliseconds)
    if ($Val -is [int] -or $Val -is [long] -or $Val -is [double] -or ("$Val" -match "^\d{9,13}$")) {
        try {
            $num = [double]$Val
            if ($num -gt 9999999999) { $num = $num / 1000.0 }
            $epoch = New-Object DateTime(1970, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
            return $epoch.AddSeconds($num).ToString("yyyy-MM-ddTHH:mm:ssZ")
        } catch {}
    }
    try {
        $dt = [DateTimeOffset]::Parse([string]$Val)
        return $dt.UtcDateTime.ToString("yyyy-MM-ddTHH:mm:ssZ")
    } catch {
        return (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    }
}

# Strict Geospatial / Esri Relevance Patterns (blocks false positives like "logistics", "strategist")
$script:StrictGisRegex = "(?i)(\barcgis\b|\besri\b|\bgis\b|\bgeospatial\b|\bgeomatics\b|\bcartograph\w*|\bgeodatabase\b|\barcpy\b|\bqgis\b|\bpostgis\b|\bgeoserver\b|\bgeoparquet\b|\bremote\s+sensing\b|\bphotogrammetr\w*|\blidar\b|\bsar\s+imagery|\bearth\s+observation\b|\bsatellite\s+imagery|\bfme\s+(server|desktop|flow|form)|\bspatial\s+(data|analyst|engineer|database|sql)|\butility\s+network\b|\bparcel\s+fabric\b|\bweb\s*gis\b|\bexperience\s+builder\b|\bfield\s+maps\b|\bsurvey123\b|\bmapbox\b|\bleaflet\b|\bopenlayers\b|\bshapefile|\bgeotiff|\bgdal\b|\bbim[\s/]+gis\b)"
$script:EsriTechRegex = "(?i)(\barcgis\b|\besri\b|\bportal\s+for\s+arcgis|\barcgis\s+enterprise|\barcgis\s+server|\barcgis\s+pro|\barcgis\s+online|\bagol\b|\barcpy\b|\bweb\s+adaptor|\barcgis\s+data\s+store|\barcgis\s+monitor|\bexperience\s+builder|\bfield\s+maps|\bsurvey123|\bstorymaps|\butility\s+network|\bparcel\s+fabric|\bgeoevent|\barcgis\s+hub|\bmodelbuilder|\benterprise\s+geodatabase|\bsde\b)"
$script:EnterpriseRegex = "(?i)(arcgis\s+enterprise|portal\s+for\s+arcgis|arcgis\s+server|arcgis\s+data\s+store|web\s+adaptor|arcgis\s+monitor|enterprise\s+geodatabase|\bsde\b|arcgis\s+notebook|geoevent|image\s+server|cloud\s+builder|enterprise\s+gis|kubernetes.*arcgis|arcgis.*kubernetes|federat(ed|ion).*portal|high\s+availability.*gis)"
$script:MiddleEastRegex = "(?i)(\buae\b|united\s+arab\s+emirates|\bdubai\b|abu\s+dhabi|\bsharjah\b|saudi\s+arabia|\bksa\b|\briyadh\b|\bjeddah\b|\bdammam\b|\bneom\b|al-?ula|\bqatar\b|\bdoha\b|\boman\b|\bmuscat\b|\bkuwait\b|\bbahrain\b|\bmanama\b|\bjordan\b|\bamman\b|\begypt\b|\bcairo\b|middle\s+east|\bmena\b|\bgcc\b|\barabia\b)"
$script:WorldwideRegex = "(?i)(\bworldwide\b|\banywhere\b|work\s+from\s+anywhere|\bglobal\b|remote\s*[-–—(]?\s*global|international\s+remote|\bemea\b|no\s+location\s+restriction|all\s+locations)"
$script:RegionalRestrictRegex = "(?i)(\bunited\s+states\b|\busa\b|\bu\.s\.|\bremote\s+eligible,\s*us\b|\bcanada\b|\bunited\s+kingdom\b|\buk\s+only|\baustralia\b|\bgermany\b|\bfrance\b|\bnetherlands\b|\bbelgium\b|\bireland\b|\bspain\b|\bitaly\b|\bswitzerland\b|\bpoland\b|\bportugal\b|\bsweden\b|\bnorway\b|\bindia\b|\bsingapore\b|\bjapan\b|\bbrazil\b|\bmexico\b|\bnew\s+zealand\b|ts/sci|security\s+clearance|us\s+citizen)"

function Get-DetectedTags {
    param([string]$Text)
    $tags = New-Object System.Collections.Generic.List[string]
    $map = @(
        @{ label = "ArcGIS Enterprise"; pat = "(?i)arcgis\s+enterprise|enterprise\s+gis" },
        @{ label = "Portal / Server"; pat = "(?i)portal\s+for\s+arcgis|arcgis\s+server|web\s+adaptor|data\s+store" },
        @{ label = "Enterprise GeoDB / SDE"; pat = "(?i)enterprise\s+geodatabase|\bsde\b|geodatabase|versioning" },
        @{ label = "ArcGIS Pro / AGOL"; pat = "(?i)arcgis\s+pro|arcgis\s+online|\bagol\b" },
        @{ label = "ArcPy / Python"; pat = "(?i)\barcpy\b|arcgis\s+api\s+for\s+python|\bpython\b" },
        @{ label = "Esri Web & Field Apps"; pat = "(?i)experience\s+builder|field\s+maps|survey123|dashboards|storymaps|arcgis\s+hub|webapp\s+builder" },
        @{ label = "Utility Network / Parcel"; pat = "(?i)utility\s+network|parcel\s+fabric" },
        @{ label = "Kubernetes / Cloud"; pat = "(?i)\bkubernetes\b|\bk8s\b|\baws\b|\bazure\b|\bgcp\b|\bdocker\b|\bterraform\b|\bdevops\b" },
        @{ label = "FME"; pat = "(?i)\bfme\b" },
        @{ label = "QGIS / Open Source"; pat = "(?i)\bqgis\b|\bgeoserver\b|\bgdal\b|\bleaflet\b|\bopenlayers\b|\bmapbox\b" },
        @{ label = "PostGIS / Spatial SQL"; pat = "(?i)\bpostgis\b|postgresql|sql\s+server|oracle\s+spatial|spatial\s+sql" },
        @{ label = "Imagery / Remote Sensing"; pat = "(?i)remote\s+sensing|\blidar\b|photogrammetry|\bdrone\b|satellite\s+imagery|earth\s+observation|sar\b" },
        @{ label = "BIM / GIS"; pat = "(?i)\bbim\b|autocad|\bcad\b|revit|digital\s+twin" },
        @{ label = "ArcGIS JS / Web GIS"; pat = "(?i)javascript|maps\s+sdk|arcgis\s+js|\bweb\s*gis\b|\brest\s+api\b" }
    )
    foreach ($item in $map) {
        if ($Text -match $item.pat) {
            if (-not $tags.Contains($item.label)) {
                $tags.Add($item.label)
            }
        }
        if ($tags.Count -ge 7) { break }
    }
    return @($tags.ToArray())
}

function Build-ScoredJob {
    param(
        [string]$Id,
        [string]$Title,
        [string]$Company,
        [string]$Location,
        [string]$Url,
        [string]$SourceId,
        [string]$SourceName,
        [string]$PostedAt,
        [string]$EmploymentRaw,
        [string]$SalaryText,
        [string]$DescriptionRaw,
        [bool]$IsRemoteHint = $false,
        [bool]$IsFreelanceSource = $false,
        [string]$CompanyLogo = "",
        [string[]]$ExtraTags = @()
    )

    $cleanTitle = ([regex]::Replace((Clean-Html -Html $Title -MaxLen 220), "\s+", " ")).Trim()
    $cleanCompany = ([regex]::Replace((Clean-Html -Html $Company -MaxLen 120), "\s+", " ")).Trim()
    $cleanLoc = ([regex]::Replace((Clean-Html -Html $Location -MaxLen 140), "\s+", " ")).Trim()
    if (-not $cleanLoc) { $cleanLoc = if ($IsFreelanceSource) { "Worldwide (Freelance)" } elseif ($IsRemoteHint) { "Remote - Worldwide" } else { "Global / Unspecified" } }
    $plainDesc = Clean-Html -Html $DescriptionRaw -MaxLen 2600
    $excerpt = Make-Excerpt -PlainText $plainDesc -MaxLen 230
    $combined = "$cleanTitle `n $cleanCompany `n $cleanLoc `n $EmploymentRaw `n $plainDesc `n $($ExtraTags -join ' ')"
    $titleLoc = "$cleanTitle $cleanLoc"
    # Exclude "Remote Sensing" before testing for remote-work keywords!
    $titleLocNoRS = [regex]::Replace($titleLoc, "(?i)remote\s+sensing", "")

    $isEsriDirect = ($SourceId -eq "esri_greenhouse") -or ($cleanCompany -match "(?i)^esri(\s|$)")
    $isEsriStack = $isEsriDirect -or ($combined -match $script:EsriTechRegex)
    $isEnterprise = ($combined -match $script:EnterpriseRegex)
    # Match Middle East strictly on Location or Title (avoid false positives when London/US jobs merely mention Dubai in body copy)
    $isMiddleEast = ($cleanLoc -match $script:MiddleEastRegex) -or ($cleanTitle -match $script:MiddleEastRegex)

    # Classify Employment / Engagement Type
    $empCheck = "$EmploymentRaw $cleanTitle"
    $workType = "full_time"
    if ($IsFreelanceSource -or ($empCheck -match "(?i)\bfreelance\b|\bproject\b|\bgig\b|\bhourly\b|\bfixed\b")) {
        $workType = "freelance"
    } elseif ($empCheck -match "(?i)part[\s-]*time") {
        $workType = "part_time"
    } elseif ($empCheck -match "(?i)\bcontract(or|ing)?\b|\btemporary\b|\bconsultan(t|cy)\s*contract") {
        $workType = "contract"
    }

    # Classify Remote Scope & Region Category accurately
    $mentionsRemote = $IsRemoteHint -or $IsFreelanceSource -or ($titleLocNoRS -match "(?i)\bremote\b|work\s+from\s+(home|anywhere)|\bwfh\b|\bwfa\b|\bworldwide\b|\banywhere\b")
    $mentionsHybrid = ($titleLocNoRS -match "(?i)\bhybrid\b")
    $mentionsWorldwide = $IsFreelanceSource -or ($cleanLoc -match $script:WorldwideRegex) -or ($cleanLoc -match "(?i)^remote(\s*[-–—(]?\s*(global|worldwide|anywhere))?\)?$")
    # Any "Remote (Specific Country)" where the parenthetical isn't Worldwide/Anywhere/Global/EMEA is region-restricted
    $hasSpecificRemoteCountry = ($cleanLoc -match "(?i)^remote\s*\((.+)\)$") -and ($cleanLoc -notmatch $script:WorldwideRegex)
    $mentionsRegionalRestrict = (-not $IsFreelanceSource) -and ($hasSpecificRemoteCountry -or ($cleanLoc -match $script:RegionalRestrictRegex))

    $remoteScope = "onsite"
    if ($IsFreelanceSource -or ($mentionsRemote -and ($mentionsWorldwide -or -not $mentionsRegionalRestrict))) {
        $remoteScope = "anywhere"
    } elseif ($mentionsRemote) {
        $remoteScope = "regional"
    } elseif ($mentionsHybrid) {
        $remoteScope = "hybrid"
    }

    $regionCategory = "global_onsite"
    if ($isMiddleEast) {
        $regionCategory = "middle_east"
    } elseif ($remoteScope -eq "anywhere") {
        $regionCategory = "remote_anywhere"
    } elseif ($remoteScope -eq "regional") {
        $regionCategory = "remote_regional"
    }

    # === ArcGIS Enterprise 3+ Yr Admin Profile Match Scoring (0 - 100) ===
    $score = 0
    $reasons = New-Object System.Collections.Generic.List[string]

    # 1. Esri & ArcGIS Enterprise Stack (max 42 pts)
    if ($isEnterprise) {
        $score += 40
        $reasons.Add("ArcGIS Enterprise Core (+40)")
    } elseif ($isEsriStack) {
        $score += 31
        $reasons.Add("Esri / ArcGIS Stack (+31)")
    } elseif ($combined -match $script:StrictGisRegex) {
        $score += 20
        $reasons.Add("Geospatial / GIS Stack (+20)")
    }

    # Extra E2E Admin workflow bonuses (max +12 pts)
    $workflowHits = 0
    if ($combined -match "(?i)\b(upgrade|migration|federat|high\s+availability|disaster\s+recovery|patch|ssl|sso|saml|iis|reverse\s+proxy|monitor|backup)\b") { $workflowHits += 1 }
    if ($combined -match "(?i)\b(arcpy|arcgis\s+api\s+for\s+python|python|automation|scripting|fme|etl)\b") { $workflowHits += 1 }
    if ($combined -match "(?i)\b(geodatabase|sde|postgresql|postgis|sql\s+server|oracle\s+spatial)\b") { $workflowHits += 1 }
    if ($combined -match "(?i)\b(kubernetes|docker|aws|azure|cloud|devops)\b") { $workflowHits += 1 }
    if ($combined -match "(?i)\b(experience\s+builder|field\s+maps|survey123|dashboards|utility\s+network|parcel\s+fabric)\b") { $workflowHits += 1 }
    $wfBonus = [Math]::Min(12, $workflowHits * 3)
    if ($wfBonus -gt 0) {
        $score += $wfBonus
        $reasons.Add("E2E Admin Workflows (+$wfBonus)")
    }

    # 2. Role & Seniority Fit for 3+ yr GIS Admin (max 20 pts)
    if ($cleanTitle -match "(?i)(arcgis|gis)\s*(enterprise\s*)?(admin|administrator|system\s*engineer|systems\s*engineer|architect|platform|infrastructure|devops|solutions\s*engineer)|devops.*arcgis|arcgis\s+enterprise") {
        $score += 20
        $reasons.Add("GIS Admin / Enterprise Title (+20)")
    } elseif ($cleanTitle -match "(?i)(arcgis|esri|gis|geospatial|bim/gis)\s*(specialist|engineer|consultant|developer|analyst|coordinator|manager|lead|product\s+engineer|support|technician)|product\s+engineer|solutions\s+architect") {
        $score += 15
        $reasons.Add("GIS Technical Role (+15)")
    } elseif ($cleanTitle -match "(?i)\b(gis|arcgis|esri|geospatial|spatial|mapping|cartograph|imagery|remote\s+sensing)\b") {
        $score += 11
        $reasons.Add("Geospatial Title (+11)")
    } elseif ($isEsriDirect) {
        $score += 9
        $reasons.Add("Esri Direct Opening (+9)")
    }

    # Experience & US clearance calibration (3+ years sweet spot; down-rank US TS/SCI classified roles)
    if ($combined -match "(?i)\b(2\+|3\+|2-5|3-5|3-6|3\s+years|three\s+years|mid-?level)\b") {
        $score += 4
        $reasons.Add("3+ Yr Experience Match (+4)")
    } elseif ($cleanTitle -match "(?i)\b(intern|internship|vp|vice\s+president|chief|director)\b") {
        $score -= 6
    }
    if ($cleanTitle -match "(?i)ts/sci|top\s+secret|security\s+clearance" -or $cleanLoc -match "(?i)ts/sci") {
        $score -= 14
        $reasons.Add("US Clearance Restricted (-14)")
    }

    # 3. Geography & Work-From-Anywhere Flexibility (max 24 pts)
    if ($isMiddleEast -and ($remoteScope -eq "anywhere" -or $remoteScope -eq "regional")) {
        $score += 24
        $reasons.Add("Middle East + Remote (+24)")
    } elseif ($isMiddleEast) {
        $score += 23
        $reasons.Add("Middle East / GCC (+23)")
    } elseif ($remoteScope -eq "anywhere") {
        $score += 23
        $reasons.Add("Work From Anywhere (+23)")
    } elseif ($remoteScope -eq "regional") {
        $score += 13
        $reasons.Add("Remote (Region-Specific) (+13)")
    } elseif ($isEsriDirect) {
        $score += 8
        $reasons.Add("Esri Direct Ecosystem (+8)")
    }

    # 4. Freelance / Part-Time / Flexible Engagement Bonus (max 7 pts)
    if ($workType -eq "freelance") {
        $score += 7
        $reasons.Add("Freelance Gig (+7)")
    } elseif ($workType -eq "part_time" -or $workType -eq "contract") {
        $score += 6
        $reasons.Add("Contract / Part-Time (+6)")
    } else {
        $score += 3
    }

    # 5. Freshness adjustment
    $isoDate = Convert-ToIsoDate $PostedAt
    try {
        $ageDays = ([DateTime]::UtcNow - [DateTimeOffset]::Parse($isoDate).UtcDateTime).TotalDays
        if ($ageDays -le 7) {
            $score += 4
            $reasons.Add("Fresh (<7d) (+4)")
        } elseif ($ageDays -gt 45) {
            $score -= 5
        }
    } catch {}

    # Clamp 5..99
    if ($score -gt 99) { $score = 99 }
    if ($score -lt 10) { $score = 10 }

    $tier = if ($score -ge 78) { "top" } elseif ($score -ge 60) { "strong" } elseif ($score -ge 42) { "good" } else { "related" }

    $tags = Get-DetectedTags -Text $combined
    if ($ExtraTags -and $ExtraTags.Count -gt 0) {
        $tagList = New-Object System.Collections.Generic.List[string]
        foreach ($t in $tags) { $tagList.Add($t) }
        foreach ($et in $ExtraTags) {
            if ($et -and $tagList.Count -lt 8 -and -not $tagList.Contains($et)) {
                $tagList.Add($et)
            }
        }
        $tags = @($tagList.ToArray())
    }

    return [PSCustomObject]@{
        id                 = $Id
        title              = $cleanTitle
        company            = $cleanCompany
        companyLogo        = $CompanyLogo
        location           = $cleanLoc
        url                = $Url
        sourceId           = $SourceId
        sourceName         = $SourceName
        postedAt           = $isoDate
        workType           = $workType
        remoteScope        = $remoteScope
        regionCategory     = $regionCategory
        isEsriDirect       = $isEsriDirect
        isEsriStack        = $isEsriStack
        isArcGISEnterprise = $isEnterprise
        isMiddleEast       = $isMiddleEast
        salary             = $SalaryText
        tags               = @($tags)
        excerpt            = $excerpt
        description        = $plainDesc
        matchScore         = [int]$score
        matchTier          = $tier
        matchReasons       = @($reasons.ToArray())
    }
}

$AllJobs = New-Object System.Collections.Generic.List[object]
$SeenUrls = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
$SeenTitleCoMap = @{}
$SourceStats = New-Object System.Collections.Generic.List[object]

function Add-JobIfUnique {
    param($Job)
    if (-not $Job -or -not $Job.title -or -not $Job.url) { return $false }
    $normUrl = ($Job.url -replace "\?.*$", "").TrimEnd("/")
    if ($SeenUrls.Contains($normUrl)) { return $false }
    $null = $SeenUrls.Add($normUrl)

    # Consolidate multi-location clones of the exact same (company + title) from remote boards
    $coTitleKey = "$($Job.company.ToLower().Trim())|$($Job.title.ToLower().Trim())"
    if ($SeenTitleCoMap.ContainsKey($coTitleKey)) {
        $existing = $SeenTitleCoMap[$coTitleKey]
        if ($Job.isMiddleEast -and -not $existing.isMiddleEast) {
            # Prefer keeping Middle East location visible
            $existing.isMiddleEast = $true
            $existing.regionCategory = "middle_east"
            $existing.location = "$($Job.location) / $($existing.location)"
        } elseif ($existing.location -notmatch [regex]::Escape($Job.location) -and $existing.location.Length -lt 110) {
            $locClean = ($Job.location -replace "(?i)^remote\s*\((.+)\)$", '$1').Trim()
            if ($existing.location -match "\)$") {
                $existing.location = $existing.location -replace "\)$", ", $locClean)"
            } else {
                $existing.location = "$($existing.location) / $locClean"
            }
        }
        return $false
    }
    $SeenTitleCoMap[$coTitleKey] = $Job
    $AllJobs.Add($Job)
    return $true
}

function Record-SourceStat {
    param([string]$Id, [string]$Name, [string]$Status, [int]$Count, [string]$Note = "")
    $SourceStats.Add([PSCustomObject]@{
        id     = $Id
        name   = $Name
        status = $Status
        count  = $Count
        note   = $Note
    })
}

# ============================================================================
# SOURCE 1: Esri Official Careers (Greenhouse Public Board)
# ============================================================================
Write-Log "Fetching Esri Official Careers (Greenhouse)..."
try {
    $raw = Invoke-Utf8Get -Url "https://boards-api.greenhouse.io/v1/boards/esri/jobs?content=true" -TimeoutSec 25
    $data = $raw | ConvertFrom-Json
    $added = 0
    $esriFilter = "(?i)(arcgis|enterprise|gis\b|geospatial|kubernetes|devops|cloud|portal|server|database|geodatabase|sde|python|arcpy|imagery|remote\s+sensing|solutions|product\s+engineer|support|consultant|architect|administrator|system|security|middle\s+east|saudi|riyadh|dubai|uae|qatar|remote\s+eligible|web\s+developer|javascript|data\s+engineer)"
    foreach ($j in $data.jobs) {
        $locName = if ($j.location) { [string]$j.location.name } else { "" }
        $deptNames = if ($j.departments) { ($j.departments | ForEach-Object { $_.name }) -join ", " } else { "" }
        $checkText = "$($j.title) $locName $deptNames"
        if ($checkText -notmatch $esriFilter) { continue }
        # Skip pure accounting/finance/HR/facilities unless in Middle East
        if (($j.title -match "(?i)^(accountant|accounting|payroll|receptionist|facilities|custodian|cook|barista|benefits|compensation|paralegal|legal\s+counsel)") -and ($locName -notmatch $script:MiddleEastRegex)) { continue }

        $esriTitleNoRS = [regex]::Replace([string]$j.title, "(?i)remote\s+sensing", "")
        $isRem = ($locName -match "(?i)\bremote\b") -or ($esriTitleNoRS -match "(?i)\bremote\b")
        $jobObj = Build-ScoredJob `
            -Id "esri_$($j.id)" `
            -Title $j.title `
            -Company "Esri" `
            -Location $locName `
            -Url $j.absolute_url `
            -SourceId "esri_greenhouse" `
            -SourceName "Esri Official" `
            -PostedAt $j.updated_at `
            -EmploymentRaw "Full Time" `
            -SalaryText "" `
            -DescriptionRaw ([string]$j.content) `
            -IsRemoteHint $isRem `
            -ExtraTags @("Esri Direct")
        if (Add-JobIfUnique $jobObj) { $added++ }
    }
    Record-SourceStat -Id "esri_greenhouse" -Name "Esri Official Careers" -Status "ok" -Count $added -Note "$($data.jobs.Count) total on board"
    Write-Log "Esri Official: added $added relevant technical/MENA/remote roles (out of $($data.jobs.Count))"
} catch {
    Record-SourceStat -Id "esri_greenhouse" -Name "Esri Official Careers" -Status "error" -Count 0 -Note $_.Exception.Message
    Write-Log "Esri Official failed: $($_.Exception.Message)" "WARN"
}

# ============================================================================
# SOURCE 2: Himalayas Remote Jobs Search API (ArcGIS Enterprise, Esri, GIS, Geospatial, QGIS, FME)
# ============================================================================
Write-Log "Fetching Himalayas Remote GIS & ArcGIS feeds..."
try {
    $himQueries = @("ArcGIS+Enterprise", "ArcGIS", "Esri", "ArcGIS+Remote", "GIS", "geospatial", "FME", "PostGIS", "QGIS", "GIS+Saudi")
    $added = 0
    foreach ($q in $himQueries) {
        try {
            $raw = Invoke-Utf8Get -Url "https://himalayas.app/jobs/api/search?q=$q&limit=25" -TimeoutSec 15
            $res = $raw | ConvertFrom-Json
            foreach ($j in $res.jobs) {
                $desc = if ($j.description) { [string]$j.description } else { [string]$j.excerpt }
                $checkAll = "$($j.title) $($j.companyName) $desc"
                if ($checkAll -notmatch $script:StrictGisRegex) { continue }

                $locStr = if ($j.locationRestrictions -and $j.locationRestrictions.Count -gt 0) {
                    "Remote (" + ($j.locationRestrictions -join ", ") + ")"
                } else {
                    "Remote - Worldwide / Anywhere"
                }
                $sal = ""
                if ($j.minSalary -or $j.maxSalary) {
                    $cur = if ($j.currency) { $j.currency } else { "USD" }
                    if ($j.minSalary -and $j.maxSalary) { $sal = "$cur $($j.minSalary) - $($j.maxSalary)" }
                    elseif ($j.minSalary) { $sal = "$cur $($j.minSalary)+" }
                    elseif ($j.maxSalary) { $sal = "Up to $cur $($j.maxSalary)" }
                }
                $url = if ($j.applicationLink) { [string]$j.applicationLink } else { [string]$j.guid }
                $jobObj = Build-ScoredJob `
                    -Id ("him_" + [Math]::Abs($url.GetHashCode())) `
                    -Title $j.title `
                    -Company $j.companyName `
                    -Location $locStr `
                    -Url $url `
                    -SourceId "himalayas" `
                    -SourceName "Himalayas Remote" `
                    -PostedAt $j.pubDate `
                    -EmploymentRaw ([string]$j.employmentType) `
                    -SalaryText $sal `
                    -DescriptionRaw $desc `
                    -IsRemoteHint $true `
                    -CompanyLogo ([string]$j.companyLogo)
                if (Add-JobIfUnique $jobObj) { $added++ }
            }
        } catch {
            Write-Log "Himalayas query '$q' skipped: $($_.Exception.Message)" "WARN"
        }
    }
    Record-SourceStat -Id "himalayas" -Name "Himalayas Remote GIS" -Status "ok" -Count $added -Note "10 targeted GIS/Esri queries"
    Write-Log "Himalayas Remote: added $added live remote GIS/ArcGIS roles"
} catch {
    Record-SourceStat -Id "himalayas" -Name "Himalayas Remote GIS" -Status "error" -Count 0 -Note $_.Exception.Message
}

# ============================================================================
# SOURCE 3: SmartRecruiters Middle East & Global AEC Giants (AECOM, Egis)
# ============================================================================
Write-Log "Fetching SmartRecruiters AEC & Middle East GIS roles (AECOM, Egis)..."
$srTargets = @(
    @{ slug = "AECOM2"; label = "AECOM"; queries = @("GIS", "ArcGIS", "Geospatial"); menaCountries = @("ae", "sa", "qa", "om", "kw", "bh", "eg", "jo") },
    @{ slug = "EgisGroup"; label = "Egis"; queries = @("GIS", "ArcGIS"); menaCountries = @("ae", "sa", "qa", "kw", "om") }
)
if ($Config -and $Config.sources -and $Config.sources.extraSmartRecruitersCompanies) {
    foreach ($extraSr in $Config.sources.extraSmartRecruitersCompanies) {
        if ($extraSr) { $srTargets += @{ slug = [string]$extraSr; label = [string]$extraSr; queries = @("GIS", "ArcGIS"); menaCountries = @("ae", "sa", "qa") } }
    }
}

$srAddedTotal = 0
foreach ($t in $srTargets) {
    $coAdded = 0
    $coSeen = New-Object 'System.Collections.Generic.HashSet[string]'
    $endpoints = New-Object System.Collections.Generic.List[string]
    foreach ($q in $t.queries) {
        $endpoints.Add("https://api.smartrecruiters.com/v1/companies/$($t.slug)/postings?q=$q&limit=40")
    }
    foreach ($cc in $t.menaCountries) {
        $endpoints.Add("https://api.smartrecruiters.com/v1/companies/$($t.slug)/postings?q=GIS&country=$cc&limit=20")
        $endpoints.Add("https://api.smartrecruiters.com/v1/companies/$($t.slug)/postings?q=ArcGIS&country=$cc&limit=20")
    }
    foreach ($ep in $endpoints) {
        try {
            $raw = Invoke-Utf8Get -Url $ep -TimeoutSec 12
            $res = $raw | ConvertFrom-Json
            foreach ($p in $res.content) {
                if ($coSeen.Contains([string]$p.id)) { continue }
                $null = $coSeen.Add([string]$p.id)

                $city = if ($p.location -and $p.location.city) { [string]$p.location.city } else { "" }
                $countryCode = if ($p.location -and $p.location.country) { ([string]$p.location.country).ToUpper() } else { "" }
                $countryMap = @{
                    "AE" = "United Arab Emirates"; "SA" = "Saudi Arabia"; "QA" = "Qatar"; "OM" = "Oman";
                    "KW" = "Kuwait"; "BH" = "Bahrain"; "JO" = "Jordan"; "EG" = "Egypt";
                    "US" = "United States"; "GB" = "United Kingdom"; "CA" = "Canada"; "AU" = "Australia";
                    "FR" = "France"; "DE" = "Germany"; "NL" = "Netherlands"; "IN" = "India"; "PL" = "Poland"; "ES" = "Spain"
                }
                $countryName = if ($countryMap.ContainsKey($countryCode)) { $countryMap[$countryCode] } else { $countryCode }
                $locStr = if ($city -and $countryName) { "$city, $countryName" } elseif ($countryName) { $countryName } else { "Global" }
                $isRem = $false
                if ($p.location -and $p.location.remote -eq $true) {
                    $isRem = $true
                    $locStr = "$locStr (Remote)"
                }

                $dept = if ($p.department -and $p.department.label) { [string]$p.department.label } else { "" }
                $func = if ($p.function -and $p.function.label) { [string]$p.function.label } else { "" }
                $empType = if ($p.typeOfEmployment -and $p.typeOfEmployment.label) { [string]$p.typeOfEmployment.label } else { "Full-time" }
                $titleCheck = "$($p.name) $dept $func"

                # Keep strictly GIS/ArcGIS/Geospatial/BIM-GIS titles (or Digital Solutions in MENA)
                $isMenaCountry = $countryCode -in @("AE","SA","QA","OM","KW","BH","JO","EG")
                if ($titleCheck -notmatch "(?i)(\bgis\b|arcgis|esri|geospatial|spatial|cartograph|photogrammetr|lidar|remote\s+sensing|geomatics|mapping|bim/gis)") {
                    if (-not ($isMenaCountry -and $titleCheck -match "(?i)(digital\s+delivery|digital\s+solutions|urbanism|smart\s+cit)")) {
                        continue
                    }
                }

                $postUrl = "https://jobs.smartrecruiters.com/$($t.slug)/$($p.id)"
                $summary = "Live $($t.label) engineering & geospatial opening in $locStr ($empType). Department: $dept."
                # Fetch real posting details for kept GIS/MENA roles so ArcGIS/Esri skills score accurately!
                if ($p.ref) {
                    try {
                        $detRaw = Invoke-Utf8Get -Url ([string]$p.ref) -TimeoutSec 8
                        $det = $detRaw | ConvertFrom-Json
                        if ($det.postingUrl) { $postUrl = [string]$det.postingUrl }
                        $secParts = New-Object System.Collections.Generic.List[string]
                        if ($det.jobAd -and $det.jobAd.sections) {
                            foreach ($secName in @("jobDescription","qualifications","additionalInformation")) {
                                $sec = $det.jobAd.sections.$secName
                                if ($sec -and $sec.text) { $secParts.Add([string]$sec.text) }
                            }
                        }
                        if ($secParts.Count -gt 0) { $summary = $secParts -join "`n`n" }
                    } catch {}
                }
                $jobObj = Build-ScoredJob `
                    -Id "sr_$($t.slug)_$($p.id)" `
                    -Title $p.name `
                    -Company $t.label `
                    -Location $locStr `
                    -Url $postUrl `
                    -SourceId "smartrecruiters_$($t.slug.ToLower())" `
                    -SourceName "$($t.label) Careers" `
                    -PostedAt $p.releasedDate `
                    -EmploymentRaw $empType `
                    -SalaryText "" `
                    -DescriptionRaw $summary `
                    -IsRemoteHint $isRem
                if (Add-JobIfUnique $jobObj) { $coAdded++; $srAddedTotal++ }
            }
        } catch {}
    }
    Record-SourceStat -Id "sr_$($t.slug.ToLower())" -Name "$($t.label) (SmartRecruiters)" -Status "ok" -Count $coAdded -Note "Global & Middle East GIS"
    Write-Log "$($t.label) SmartRecruiters: added $coAdded GIS roles"
}

# ============================================================================
# SOURCE 4: Freelancer.com Live Active Projects API (Freelance ArcGIS/GIS/Esri Gigs!)
# ============================================================================
Write-Log "Fetching Freelancer.com live ArcGIS / GIS / Esri freelance gigs..."
try {
    $flQueries = @("ArcGIS", "GIS", "Esri", "Geospatial", "QGIS", "Cartography")
    $flAdded = 0
    foreach ($q in $flQueries) {
        try {
            $u = "https://www.freelancer.com/api/projects/0.1/projects/active/?query=$q&limit=15&full_description=true&job_details=true"
            $raw = Invoke-Utf8Get -Url $u -TimeoutSec 12
            $res = $raw | ConvertFrom-Json
            if ($res.status -ne "success" -or -not $res.result.projects) { continue }
            foreach ($p in $res.result.projects) {
                $skills = if ($p.jobs) { @($p.jobs | ForEach-Object { $_.name }) } else { @() }
                $desc = if ($p.description) { [string]$p.description } else { [string]$p.preview_description }
                $checkAll = "$($p.title) $desc $($skills -join ' ')"
                if ($checkAll -notmatch $script:StrictGisRegex) { continue }

                $cur = if ($p.currency -and $p.currency.code) { $p.currency.code } else { "USD" }
                $bMin = if ($p.budget) { $p.budget.minimum } else { "" }
                $bMax = if ($p.budget) { $p.budget.maximum } else { "" }
                $rateKind = if ($p.type -eq "hourly") { "/hr" } else { " fixed" }
                $budgetTxt = if ($bMin -or $bMax) { "$cur $bMin - $bMax$rateKind" } else { "Open Bid" }
                $seo = if ($p.seo_url) { $p.seo_url } else { "projects/$($p.id)" }
                $projUrl = "https://www.freelancer.com/projects/$seo"

                $jobObj = Build-ScoredJob `
                    -Id "fl_$($p.id)" `
                    -Title $p.title `
                    -Company "Freelancer.com Client" `
                    -Location "Worldwide (Remote Freelance)" `
                    -Url $projUrl `
                    -SourceId "freelancer" `
                    -SourceName "Freelancer.com" `
                    -PostedAt $p.time_submitted `
                    -EmploymentRaw ("Freelance " + $p.type) `
                    -SalaryText $budgetTxt `
                    -DescriptionRaw $desc `
                    -IsRemoteHint $true `
                    -IsFreelanceSource $true `
                    -ExtraTags ($skills | Select-Object -First 4)
                if (Add-JobIfUnique $jobObj) { $flAdded++ }
            }
        } catch {}
    }
    Record-SourceStat -Id "freelancer" -Name "Freelancer.com Live Gigs" -Status "ok" -Count $flAdded -Note "Fixed & hourly GIS bids"
    Write-Log "Freelancer.com: added $flAdded live GIS/ArcGIS freelance projects"
} catch {
    Record-SourceStat -Id "freelancer" -Name "Freelancer.com Live Gigs" -Status "error" -Count 0 -Note $_.Exception.Message
}

# ============================================================================
# SOURCE 5: Geospatial & Earth Observation Companies (Greenhouse Boards)
# ============================================================================
Write-Log "Fetching Earth Observation & Geospatial Greenhouse boards..."
$geoBoards = @(
    @{ slug = "planetlabs"; name = "Planet Labs" },
    @{ slug = "blacksky"; name = "BlackSky" },
    @{ slug = "capellaspace"; name = "Capella Space" },
    @{ slug = "spire"; name = "Spire Global" },
    @{ slug = "hawkeye360"; name = "HawkEye 360" },
    @{ slug = "geotab"; name = "Geotab" },
    @{ slug = "careem"; name = "Careem" },
    @{ slug = "databricks"; name = "Databricks" }
)
if ($Config -and $Config.sources -and $Config.sources.extraGreenhouseBoards) {
    foreach ($eb in $Config.sources.extraGreenhouseBoards) {
        if ($eb) { $geoBoards += @{ slug = [string]$eb; name = [string]$eb } }
    }
}

$geoAdded = 0
foreach ($gb in $geoBoards) {
    try {
        $raw = Invoke-Utf8Get -Url "https://boards-api.greenhouse.io/v1/boards/$($gb.slug)/jobs" -TimeoutSec 12
        $res = $raw | ConvertFrom-Json
        foreach ($j in $res.jobs) {
            $locName = if ($j.location) { [string]$j.location.name } else { "" }
            $titleLoc = "$($j.title) $locName"
            # For dedicated EO/Geospatial companies, accept GIS/Geospatial/Imagery/Remote/MENA/Solutions/Cloud; for general tech (Careem/Databricks/Geotab) require strict GIS/Geospatial/Mapping/Spatial
            $isPureGeoCo = $gb.slug -in @("planetlabs","blacksky","capellaspace","spire","hawkeye360")
            if ($isPureGeoCo) {
                if ($titleLoc -notmatch "(?i)(gis|arcgis|esri|geospatial|spatial|imagery|remote\s+sensing|earth\s+observation|sar\b|solutions|cloud|devops|kubernetes|data\s+engineer|mapping|middle\s+east|dubai|riyadh|uae|saudi|remote)") { continue }
            } else {
                if ($titleLoc -notmatch "(?i)(\bgis\b|arcgis|esri|geospatial|spatial|mapping|cartograph|location\s+intelligence|maps\b)") { continue }
            }

            $esriTitleNoRS = [regex]::Replace([string]$j.title, "(?i)remote\s+sensing", "")
        $isRem = ($locName -match "(?i)\bremote\b") -or ($esriTitleNoRS -match "(?i)\bremote\b")
            $summary = "Live opening at $($gb.name) in $locName. Geospatial / Earth Observation & Spatial Infrastructure ecosystem."
            $jobObj = Build-ScoredJob `
                -Id "gh_$($gb.slug)_$($j.id)" `
                -Title $j.title `
                -Company $gb.name `
                -Location $locName `
                -Url $j.absolute_url `
                -SourceId "greenhouse_geo" `
                -SourceName "$($gb.name) Careers" `
                -PostedAt $j.updated_at `
                -EmploymentRaw "Full Time" `
                -SalaryText "" `
                -DescriptionRaw $summary `
                -IsRemoteHint $isRem
            if (Add-JobIfUnique $jobObj) { $geoAdded++ }
        }
    } catch {}
}
Record-SourceStat -Id "greenhouse_geo" -Name "Geospatial & EO Boards" -Status "ok" -Count $geoAdded -Note "Planet, BlackSky, Capella, Spire, HawkEye360, Geotab"
Write-Log "Geospatial Greenhouse boards: added $geoAdded roles"

# ============================================================================
# SOURCE 6: Global Remote Boards (RemoteOK, Remotive, WorkingNomads, Arbeitnow, WeWorkRemotely RSS)
# ============================================================================
Write-Log "Scanning global remote job boards for strict GIS/Esri roles..."
$remBoardAdded = 0

# 6a. RemoteOK
try {
    $raw = Invoke-Utf8Get -Url "https://remoteok.com/api" -TimeoutSec 12
    $items = $raw | ConvertFrom-Json
    foreach ($it in $items) {
        if (-not $it.position) { continue }
        $tagsJoined = if ($it.tags) { $it.tags -join " " } else { "" }
        $check = "$($it.position) $($it.company) $tagsJoined $($it.description)"
        if ($check -notmatch $script:StrictGisRegex) { continue }
        $sal = if ($it.salary_min -and $it.salary_max) { "USD $($it.salary_min) - $($it.salary_max)" } else { "" }
        $loc = if ($it.location) { "Remote ($($it.location))" } else { "Remote - Worldwide" }
        $jobObj = Build-ScoredJob `
            -Id "rok_$($it.id)" `
            -Title $it.position `
            -Company $it.company `
            -Location $loc `
            -Url $it.url `
            -SourceId "remoteok" `
            -SourceName "RemoteOK" `
            -PostedAt $it.date `
            -EmploymentRaw "Full Time" `
            -SalaryText $sal `
            -DescriptionRaw ([string]$it.description) `
            -IsRemoteHint $true
        if (Add-JobIfUnique $jobObj) { $remBoardAdded++ }
    }
} catch { Write-Log "RemoteOK skipped: $($_.Exception.Message)" "WARN" }

# 6b. Remotive
foreach ($rq in @("ArcGIS", "geospatial", "GIS")) {
    try {
        $raw = Invoke-Utf8Get -Url "https://remotive.com/api/remote-jobs?search=$rq" -TimeoutSec 12
        $res = $raw | ConvertFrom-Json
        foreach ($j in $res.jobs) {
            $check = "$($j.title) $($j.company_name) $($j.description)"
            if ($check -notmatch $script:StrictGisRegex) { continue }
            $loc = if ($j.candidate_required_location) { "Remote ($($j.candidate_required_location))" } else { "Remote - Worldwide" }
            $jobObj = Build-ScoredJob `
                -Id "rem_$($j.id)" `
                -Title $j.title `
                -Company $j.company_name `
                -Location $loc `
                -Url $j.url `
                -SourceId "remotive" `
                -SourceName "Remotive" `
                -PostedAt $j.publication_date `
                -EmploymentRaw ([string]$j.job_type) `
                -SalaryText ([string]$j.salary) `
                -DescriptionRaw ([string]$j.description) `
                -IsRemoteHint $true
            if (Add-JobIfUnique $jobObj) { $remBoardAdded++ }
        }
    } catch {}
}

# 6c. WorkingNomads
try {
    $raw = Invoke-Utf8Get -Url "https://www.workingnomads.com/api/exposed_jobs/" -TimeoutSec 12
    $items = $raw | ConvertFrom-Json
    foreach ($j in $items) {
        $check = "$($j.title) $($j.company_name) $($j.tags) $($j.description)"
        if ($check -notmatch $script:StrictGisRegex) { continue }
        $loc = if ($j.location) { "Remote ($($j.location))" } else { "Remote - Worldwide" }
        $jobObj = Build-ScoredJob `
            -Id ("wn_" + [Math]::Abs(([string]$j.url).GetHashCode())) `
            -Title $j.title `
            -Company $j.company_name `
            -Location $loc `
            -Url $j.url `
            -SourceId "workingnomads" `
            -SourceName "WorkingNomads" `
            -PostedAt $j.pub_date `
            -EmploymentRaw "Full Time" `
            -SalaryText "" `
            -DescriptionRaw ([string]$j.description) `
            -IsRemoteHint $true
        if (Add-JobIfUnique $jobObj) { $remBoardAdded++ }
    }
} catch {}

# 6d. WeWorkRemotely RSS
try {
    $raw = Invoke-Utf8Get -Url "https://weworkremotely.com/remote-jobs.rss" -TimeoutSec 15
    [xml]$xml = $raw
    foreach ($it in $xml.rss.channel.item) {
        $t = [string]$it.title
        $d = [string]$it.description
        if ("$t $d" -notmatch $script:StrictGisRegex) { continue }
        $parts = $t -split ":", 2
        $co = if ($parts.Count -eq 2) { $parts[0].Trim() } else { "WeWorkRemotely Employer" }
        $role = if ($parts.Count -eq 2) { $parts[1].Trim() } else { $t }
        $region = if ($it.region) { "Remote ($($it.region))" } else { "Remote - Worldwide" }
        $jobObj = Build-ScoredJob `
            -Id ("wwr_" + [Math]::Abs(([string]$it.link).GetHashCode())) `
            -Title $role `
            -Company $co `
            -Location $region `
            -Url ([string]$it.link) `
            -SourceId "weworkremotely" `
            -SourceName "WeWorkRemotely" `
            -PostedAt ([string]$it.pubDate) `
            -EmploymentRaw ([string]$it.type) `
            -SalaryText "" `
            -DescriptionRaw $d `
            -IsRemoteHint $true
        if (Add-JobIfUnique $jobObj) { $remBoardAdded++ }
    }
} catch {}

# 6e. Arbeitnow
try {
    $raw = Invoke-Utf8Get -Url "https://www.arbeitnow.com/api/job-board-api" -TimeoutSec 12
    $res = $raw | ConvertFrom-Json
    foreach ($j in $res.data) {
        $check = "$($j.title) $($j.company_name) $($j.description)"
        if ($check -notmatch $script:StrictGisRegex) { continue }
        $loc = if ($j.remote) { "Remote ($($j.location))" } else { [string]$j.location }
        $jobObj = Build-ScoredJob `
            -Id "arb_$($j.slug)" `
            -Title $j.title `
            -Company $j.company_name `
            -Location $loc `
            -Url $j.url `
            -SourceId "arbeitnow" `
            -SourceName "Arbeitnow" `
            -PostedAt $j.created_at `
            -EmploymentRaw (($j.job_types) -join ", ") `
            -SalaryText "" `
            -DescriptionRaw ([string]$j.description) `
            -IsRemoteHint ([bool]$j.remote)
        if (Add-JobIfUnique $jobObj) { $remBoardAdded++ }
    }
} catch {}

Record-SourceStat -Id "remote_boards" -Name "Global Remote Boards" -Status "ok" -Count $remBoardAdded -Note "RemoteOK, Remotive, WWR, WorkingNomads, Arbeitnow"
Write-Log "Global Remote Boards: added $remBoardAdded strictly matched GIS roles"

# ============================================================================
# SOURCE 7 (OPTIONAL FREE API KEY): RapidAPI JSearch (LinkedIn, Indeed, Glassdoor, GulfTalent, Bayt!)
# ============================================================================
$jsearchKey = Get-ConfigKey -EnvName "JSEARCH_RAPIDAPI_KEY" -ConfigProp "jsearchRapidApiKey"
if ($jsearchKey) {
    Write-Log "Fetching RapidAPI JSearch (LinkedIn/Indeed/MENA/Remote GIS)..."
    $jsAdded = 0
    $jsQueries = @("ArcGIS Enterprise Middle East", "Esri ArcGIS UAE OR Saudi Arabia OR Qatar", "ArcGIS Administrator Remote", "GIS Freelance Remote")
    if ($Config -and $Config.apiKeys -and $Config.apiKeys.jsearchQueries -and $Config.apiKeys.jsearchQueries.Count -gt 0) {
        $jsQueries = @($Config.apiKeys.jsearchQueries)
    }
    foreach ($q in $jsQueries) {
        try {
            $encQ = [System.Uri]::EscapeDataString([string]$q)
            $u = "https://jsearch.p.rapidapi.com/search?query=$encQ&page=1&num_pages=1&date_posted=month"
            $raw = Invoke-Utf8Get -Url $u -TimeoutSec 15 -Headers @{
                "X-RapidAPI-Key"  = $jsearchKey
                "X-RapidAPI-Host" = "jsearch.p.rapidapi.com"
            }
            $res = $raw | ConvertFrom-Json
            foreach ($j in $res.data) {
                $locParts = @($j.job_city, $j.job_state, $j.job_country) | Where-Object { $_ }
                $locStr = $locParts -join ", "
                if ($j.job_is_remote) { $locStr = if ($locStr) { "Remote ($locStr)" } else { "Remote - Worldwide" } }
                $sal = ""
                if ($j.job_min_salary -or $j.job_max_salary) {
                    $sal = "$($j.job_salary_currency) $($j.job_min_salary)-$($j.job_max_salary) $($j.job_salary_period)"
                }
                $applyUrl = if ($j.job_apply_link) { [string]$j.job_apply_link } else { [string]$j.job_google_link }
                $pub = if ($j.job_publisher) { "JSearch ($($j.job_publisher))" } else { "JSearch" }
                $jobObj = Build-ScoredJob `
                    -Id "js_$($j.job_id)" `
                    -Title $j.job_title `
                    -Company $j.employer_name `
                    -Location $locStr `
                    -Url $applyUrl `
                    -SourceId "jsearch" `
                    -SourceName $pub `
                    -PostedAt $j.job_posted_at_datetime_utc `
                    -EmploymentRaw ([string]$j.job_employment_type) `
                    -SalaryText $sal `
                    -DescriptionRaw ([string]$j.job_description) `
                    -IsRemoteHint ([bool]$j.job_is_remote) `
                    -CompanyLogo ([string]$j.employer_logo)
                if (Add-JobIfUnique $jobObj) { $jsAdded++ }
            }
        } catch {
            Write-Log "JSearch query '$q' error: $($_.Exception.Message)" "WARN"
        }
    }
    Record-SourceStat -Id "jsearch" -Name "JSearch (LinkedIn/Indeed/MENA)" -Status "ok" -Count $jsAdded -Note "API Key Active"
    Write-Log "JSearch: added $jsAdded jobs"
} else {
    Record-SourceStat -Id "jsearch" -Name "JSearch (LinkedIn/Indeed/MENA)" -Status "optional" -Count 0 -Note "Add free RapidAPI key in Settings to unlock"
}

# ============================================================================
# SOURCE 8 (OPTIONAL FREE API KEY): Adzuna
# ============================================================================
$adzId = Get-ConfigKey -EnvName "ADZUNA_APP_ID" -ConfigProp "adzunaAppId"
$adzKey = Get-ConfigKey -EnvName "ADZUNA_APP_KEY" -ConfigProp "adzunaAppKey"
if ($adzId -and $adzKey) {
    Write-Log "Fetching Adzuna ArcGIS / GIS feeds..."
    $adzAdded = 0
    $countries = @("gb", "us", "au", "ca")
    if ($Config -and $Config.apiKeys -and $Config.apiKeys.adzunaCountries) { $countries = @($Config.apiKeys.adzunaCountries) }
    foreach ($cc in $countries) {
        try {
            $u = "https://api.adzuna.com/v1/api/jobs/$cc/search/1?app_id=$adzId&app_key=$adzKey&results_per_page=20&what=ArcGIS&content-type=application/json"
            $raw = Invoke-Utf8Get -Url $u -TimeoutSec 12
            $res = $raw | ConvertFrom-Json
            foreach ($j in $res.results) {
                $loc = if ($j.location -and $j.location.display_name) { [string]$j.location.display_name } else { $cc.ToUpper() }
                $sal = if ($j.salary_min -or $j.salary_max) { "$($j.salary_min) - $($j.salary_max)" } else { "" }
                $jobObj = Build-ScoredJob `
                    -Id "adz_$($cc)_$($j.id)" `
                    -Title $j.title `
                    -Company $(if ($j.company) { $j.company.display_name } else { "Employer" }) `
                    -Location $loc `
                    -Url $j.redirect_url `
                    -SourceId "adzuna" `
                    -SourceName "Adzuna ($($cc.ToUpper()))" `
                    -PostedAt $j.created `
                    -EmploymentRaw ([string]$j.contract_time) `
                    -SalaryText $sal `
                    -DescriptionRaw ([string]$j.description) `
                    -IsRemoteHint ($loc -match "(?i)remote" -or $j.title -match "(?i)remote")
                if (Add-JobIfUnique $jobObj) { $adzAdded++ }
            }
        } catch {}
    }
    Record-SourceStat -Id "adzuna" -Name "Adzuna Global" -Status "ok" -Count $adzAdded -Note "API Key Active"
} else {
    Record-SourceStat -Id "adzuna" -Name "Adzuna Global" -Status "optional" -Count 0 -Note "Add free Adzuna App ID/Key in Settings to unlock"
}

# ============================================================================
# SOURCE 9 (OPTIONAL FREE API KEY): Jooble
# ============================================================================
$joobleKey = Get-ConfigKey -EnvName "JOOBLE_API_KEY" -ConfigProp "joobleApiKey"
if ($joobleKey) {
    Write-Log "Fetching Jooble Middle East & Remote ArcGIS feeds..."
    $jooAdded = 0
    $jooSearches = @(
        @{ keywords = "ArcGIS Enterprise"; location = "Dubai" },
        @{ keywords = "ArcGIS"; location = "Saudi Arabia" },
        @{ keywords = "ArcGIS Remote"; location = "" }
    )
    foreach ($s in $jooSearches) {
        try {
            $body = @{ keywords = $s.keywords; location = $s.location; page = 1 } | ConvertTo-Json -Compress
            $raw = Invoke-Utf8PostJson -Url "https://jooble.org/api/$joobleKey" -JsonBody $body -TimeoutSec 12
            $res = $raw | ConvertFrom-Json
            foreach ($j in $res.jobs) {
                $jobObj = Build-ScoredJob `
                    -Id ("joo_" + [Math]::Abs(([string]$j.link).GetHashCode())) `
                    -Title $j.title `
                    -Company $j.company `
                    -Location $j.location `
                    -Url $j.link `
                    -SourceId "jooble" `
                    -SourceName "Jooble" `
                    -PostedAt $j.updated `
                    -EmploymentRaw ([string]$j.type) `
                    -SalaryText ([string]$j.salary) `
                    -DescriptionRaw ([string]$j.snippet) `
                    -IsRemoteHint (([string]$j.location) -match "(?i)remote" -or ([string]$j.title) -match "(?i)remote")
                if (Add-JobIfUnique $jobObj) { $jooAdded++ }
            }
        } catch {}
    }
    Record-SourceStat -Id "jooble" -Name "Jooble MENA & Global" -Status "ok" -Count $jooAdded -Note "API Key Active"
} else {
    Record-SourceStat -Id "jooble" -Name "Jooble MENA & Global" -Status "optional" -Count 0 -Note "Add free Jooble API key in Settings to unlock"
}

# Sort all jobs by Match Score DESC, then PostedAt DESC
$SortedJobs = @($AllJobs | Sort-Object -Property @{Expression="matchScore"; Descending=$true}, @{Expression="postedAt"; Descending=$true})

# Compute aggregate stats
$stats = [PSCustomObject]@{
    totalJobs        = $SortedJobs.Count
    esriStackCount   = (@($SortedJobs | Where-Object { $_.isEsriStack })).Count
    enterpriseCount  = (@($SortedJobs | Where-Object { $_.isArcGISEnterprise })).Count
    middleEastCount  = (@($SortedJobs | Where-Object { $_.isMiddleEast })).Count
    remoteAnywhere   = (@($SortedJobs | Where-Object { $_.remoteScope -eq "anywhere" })).Count
    freelancePart    = (@($SortedJobs | Where-Object { $_.workType -in @("freelance","part_time","contract") })).Count
    topMatchCount    = (@($SortedJobs | Where-Object { $_.matchScore -ge 75 })).Count
}

$Payload = [PSCustomObject]@{
    schemaVersion = 1
    generatedAt   = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    profile       = [PSCustomObject]@{
        roleTitle       = "Esri ArcGIS Enterprise Administrator"
        yearsExperience = 3
        focus           = "ArcGIS Enterprise E2E Workflows · Middle East · Remote Anywhere · FT/PT/Freelance"
    }
    stats         = $stats
    sources       = @($SourceStats.ToArray())
    jobs          = $SortedJobs
}

$JsonOut = $Payload | ConvertTo-Json -Depth 6 -Compress:$false
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$JsonFile = Join-Path $DataDir "jobs.json"
[System.IO.File]::WriteAllText($JsonFile, $JsonOut, $Utf8NoBom)

# Also emit JS preload wrapper so double-clicking index.html via file:// works without CORS errors!
$JsFile = Join-Path $DataDir "jobs-data.js"
[System.IO.File]::WriteAllText($JsFile, "window.__PRELOADED_JOBS__ = " + $JsonOut + ";`n", $Utf8NoBom)

Write-Log "DONE! Saved $($SortedJobs.Count) live jobs to data/jobs.json & data/jobs-data.js"
Write-Log "Breakdown -> Esri/ArcGIS: $($stats.esriStackCount) | Enterprise: $($stats.enterpriseCount) | Middle East: $($stats.middleEastCount) | Remote Anywhere: $($stats.remoteAnywhere) | Freelance/Contract/PT: $($stats.freelancePart) | Top Match (75+): $($stats.topMatchCount)"
