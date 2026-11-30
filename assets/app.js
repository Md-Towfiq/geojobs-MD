/* ==========================================================================
   GeoDispatch — Esri ArcGIS Enterprise, Middle East & Remote GIS Job Engine
   Supports: Local PowerShell Server Mode, Static Hosted Mode, & Direct file://
   ========================================================================== */
(function () {
  "use strict";

  const STORAGE_KEYS = {
    theme: "geodispatch_theme_v1",
    tracker: "geodispatch_tracker_v1",
    customSkills: "geodispatch_skills_v1",
    hideFeatured: "geodispatch_hide_featured_v1"
  };

  const state = {
    runtimeMode: "static", // "local" | "static" | "file"
    rawJobs: [],
    jobs: [],
    filteredJobs: [],
    sources: [],
    generatedAt: null,
    preset: "all",
    search: "",
    workType: "all",
    remoteScope: "all",
    sourceFilter: "all",
    sortBy: "match",
    viewMode: "blog", // "blog" | "list"
    pageSize: 24,
    shownCount: 24,
    activeJobId: null,
    digestFormat: "markdown",
    tracker: {}, // { [jobId]: { saved: bool, status: string, notes: string, updatedAt: string } }
    customSkills: [],
    isSyncing: false
  };

  const STRICT_GIS_RE = /\b(arcgis|esri|gis|geospatial|geomatics|cartograph\w*|geodatabase|arcpy|qgis|postgis|geoserver|geoparquet|remote\s+sensing|photogrammetr\w*|lidar|earth\s+observation|satellite\s+imagery|utility\s+network|parcel\s+fabric|web\s*gis|experience\s+builder|field\s+maps|survey123|mapbox|leaflet|openlayers|shapefile|geotiff|gdal)\b|bim[\s/]+gis/i;
  const ESRI_TECH_RE = /\b(arcgis|esri|portal\s+for\s+arcgis|arcgis\s+enterprise|arcgis\s+server|arcgis\s+pro|arcgis\s+online|agol|arcpy|web\s+adaptor|arcgis\s+data\s+store|arcgis\s+monitor|experience\s+builder|field\s+maps|survey123|storymaps|utility\s+network|parcel\s+fabric|geoevent|arcgis\s+hub|modelbuilder|enterprise\s+geodatabase|sde)\b/i;
  const ENTERPRISE_RE = /(arcgis\s+enterprise|portal\s+for\s+arcgis|arcgis\s+server|arcgis\s+data\s+store|web\s+adaptor|arcgis\s+monitor|enterprise\s+geodatabase|\bsde\b|arcgis\s+notebook|geoevent|image\s+server|cloud\s+builder|enterprise\s+gis|kubernetes.*arcgis|arcgis.*kubernetes)/i;
  const MIDDLE_EAST_RE = /(\buae\b|united\s+arab\s+emirates|\bdubai\b|abu\s+dhabi|\bsharjah\b|saudi\s+arabia|\bksa\b|\briyadh\b|\bjeddah\b|\bdammam\b|\bneom\b|al-?ula|\bqatar\b|\bdoha\b|\boman\b|\bmuscat\b|\bkuwait\b|\bbahrain\b|\bmanama\b|\bjordan\b|\bamman\b|\begypt\b|\bcairo\b|middle\s+east|\bmena\b|\bgcc\b|\barabia\b)/i;
  const WORLDWIDE_RE = /(\bworldwide\b|\banywhere\b|work\s+from\s+anywhere|\bglobal\b|international\s+remote|\bemea\b|no\s+location\s+restriction|all\s+locations)/i;
  const REGIONAL_RESTRICT_RE = /(\bunited\s+states\b|\busa\b|\bu\.s\.|\bremote\s+eligible,\s*us\b|\bcanada\b|\bunited\s+kingdom\b|\buk\s+only|\baustralia\b|\bgermany\b|\bfrance\b|\bnetherlands\b|\bbelgium\b|\bireland\b|\bspain\b|\bitaly\b|\bswitzerland\b|\bpoland\b|\bportugal\b|\bsweden\b|\bnorway\b|\bindia\b|\bsingapore\b|\bjapan\b|\bbrazil\b|\bmexico\b|\bnew\s+zealand\b|ts\/sci|security\s+clearance|us\s+citizen)/i;

  const $ = (id) => document.getElementById(id);

  function escapeHtml(str) {
    return String(str || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function cleanHtml(html, maxLen = 2400) {
    if (!html) return "";
    const tmp = document.createElement("div");
    tmp.innerHTML = String(html);
    let text = tmp.textContent || tmp.innerText || "";
    if (/&lt;|&gt;|&amp;/.test(text)) {
      tmp.innerHTML = text;
      text = tmp.textContent || tmp.innerText || "";
    }
    text = text.replace(/[ \t\r]+/g, " ").replace(/\n{3,}/g, "\n\n").trim();
    return text.length > maxLen ? text.slice(0, maxLen).trim() + "..." : text;
  }

  function makeExcerpt(plain, maxLen = 225) {
    const flat = String(plain || "").replace(/\s+/g, " ").trim();
    if (flat.length <= maxLen) return flat;
    const cut = flat.slice(0, maxLen);
    const idx = cut.lastIndexOf(" ");
    return (idx > 110 ? cut.slice(0, idx) : cut).trim() + "...";
  }

  function relativeDate(iso) {
    if (!iso) return "Recently";
    const dt = new Date(iso);
    if (Number.isNaN(dt.getTime())) return "Recently";
    const diffMs = Date.now() - dt.getTime();
    const diffH = Math.floor(diffMs / 3600000);
    if (diffH < 1) return "Just now";
    if (diffH < 24) return `${diffH}h ago`;
    const diffD = Math.floor(diffH / 24);
    if (diffD === 1) return "1d ago";
    if (diffD < 30) return `${diffD}d ago`;
    return dt.toLocaleDateString(undefined, { month: "short", day: "numeric", year: "numeric" });
  }

  function showToast(msg) {
    const el = $("toast");
    el.textContent = msg;
    el.classList.remove("hidden");
    clearTimeout(showToast._timer);
    showToast._timer = setTimeout(() => el.classList.add("hidden"), 3400);
  }

  function loadLocalStorage() {
    try {
      const savedTheme = localStorage.getItem(STORAGE_KEYS.theme);
      if (savedTheme === "dark" || savedTheme === "light") {
        applyTheme(savedTheme);
      }
      const tr = localStorage.getItem(STORAGE_KEYS.tracker);
      if (tr) state.tracker = JSON.parse(tr);
      const sk = localStorage.getItem(STORAGE_KEYS.customSkills);
      if (sk) {
        state.customSkills = JSON.parse(sk);
      } else {
        state.customSkills = [];
      }
      if (localStorage.getItem(STORAGE_KEYS.hideFeatured) === "1") {
        $("featuredGrid").classList.add("hidden");
        $("btnToggleFeatured").textContent = "Show spotlight";
      }
    } catch {}
  }

  function persistTracker() {
    try { localStorage.setItem(STORAGE_KEYS.tracker, JSON.stringify(state.tracker)); } catch {}
  }

  function persistCustomSkills() {
    try { localStorage.setItem(STORAGE_KEYS.customSkills, JSON.stringify(state.customSkills)); } catch {}
  }

  function applyTheme(theme) {
    document.documentElement.setAttribute("data-theme", theme);
    $("icoSun").classList.toggle("hidden", theme === "dark");
    $("icoMoon").classList.toggle("hidden", theme !== "dark");
    try { localStorage.setItem(STORAGE_KEYS.theme, theme); } catch {}
  }

  // ========================================================================
  // Client-Side Tagging & Match Scoring (mirrors PowerShell + Custom Skills)
  // ========================================================================
  function detectTags(text) {
    const rules = [
      ["ArcGIS Enterprise", /arcgis\s+enterprise|enterprise\s+gis/i],
      ["Portal / Server", /portal\s+for\s+arcgis|arcgis\s+server|web\s+adaptor|data\s+store/i],
      ["Enterprise GeoDB / SDE", /enterprise\s+geodatabase|\bsde\b|geodatabase|versioning/i],
      ["ArcGIS Pro / AGOL", /arcgis\s+pro|arcgis\s+online|\bagol\b/i],
      ["ArcPy / Python", /\barcpy\b|arcgis\s+api\s+for\s+python|\bpython\b/i],
      ["Esri Web & Field Apps", /experience\s+builder|field\s+maps|survey123|dashboards|storymaps|arcgis\s+hub/i],
      ["Utility Network / Parcel", /utility\s+network|parcel\s+fabric/i],
      ["Kubernetes / Cloud", /\bkubernetes\b|\bk8s\b|\baws\b|\bazure\b|\bgcp\b|\bdocker\b|\bdevops\b/i],
      ["FME", /\bfme\b/i],
      ["QGIS / Open Source", /\bqgis\b|\bgeoserver\b|\bgdal\b|\bleaflet\b|\bopenlayers\b|\bmapbox\b/i],
      ["PostGIS / Spatial SQL", /\bpostgis\b|postgresql|sql\s+server|oracle\s+spatial|spatial\s+sql/i],
      ["Imagery / Remote Sensing", /remote\s+sensing|\blidar\b|photogrammetry|\bdrone\b|satellite\s+imagery|earth\s+observation/i],
      ["BIM / GIS", /\bbim\b|autocad|\bcad\b|revit|digital\s+twin/i],
      ["ArcGIS JS / Web GIS", /javascript|maps\s+sdk|arcgis\s+js|\bweb\s*gis\b|\brest\s+api\b/i]
    ];
    const out = [];
    for (const [label, rx] of rules) {
      if (rx.test(text)) out.push(label);
      if (out.length >= 7) break;
    }
    return out;
  }

  function applyCustomSkillBoosts(job) {
    const baseScore = Number(job._baseMatchScore ?? job.matchScore ?? 50);
    const baseReasons = Array.isArray(job._baseMatchReasons)
      ? [...job._baseMatchReasons]
      : [...(job.matchReasons || [])];

    const haystack = `${job.title} ${job.company} ${job.location} ${(job.tags || []).join(" ")} ${job.description || job.excerpt || ""}`.toLowerCase();
    let boost = 0;
    const matchedSkills = [];
    for (const sk of state.customSkills) {
      const clean = String(sk || "").trim();
      if (!clean) continue;
      if (haystack.includes(clean.toLowerCase())) {
        // Avoid double-counting default core terms aggressively; cap custom bonus at +12
        matchedSkills.push(clean);
        boost += 4;
      }
    }
    boost = Math.min(12, boost);
    const finalScore = Math.max(10, Math.min(99, baseScore + boost));
    const reasons = [...baseReasons];
    if (matchedSkills.length > 0 && boost > 0) {
      reasons.push(`Profile Skills: ${matchedSkills.slice(0, 3).join(", ")} (+${boost})`);
    }
    const tier = finalScore >= 78 ? "top" : finalScore >= 60 ? "strong" : finalScore >= 42 ? "good" : "related";
    return {
      ...job,
      _baseMatchScore: baseScore,
      _baseMatchReasons: baseReasons,
      matchScore: finalScore,
      matchTier: tier,
      matchReasons: reasons
    };
  }

  function scoreBrowserJob(raw) {
    const title = cleanHtml(raw.title, 220).replace(/\s+/g, " ").trim();
    const company = cleanHtml(raw.company, 120).replace(/\s+/g, " ").trim();
    const location = (cleanHtml(raw.location, 140).replace(/\s+/g, " ").trim()) || (raw.isFreelance ? "Worldwide (Freelance)" : raw.isRemote ? "Remote - Worldwide" : "Global");
    const description = cleanHtml(raw.description, 2400);
    const excerpt = makeExcerpt(description, 225);
    const combined = `${title}\n${company}\n${location}\n${raw.employmentRaw || ""}\n${description}\n${(raw.extraTags || []).join(" ")}`;
    const titleLoc = `${title} ${location}`;
    const titleLocNoRS = titleLoc.replace(/remote\s+sensing/gi, "");

    const isEsriDirect = raw.sourceId === "esri_greenhouse" || /^esri(\s|$)/i.test(company);
    const isEsriStack = isEsriDirect || ESRI_TECH_RE.test(combined);
    const isArcGISEnterprise = ENTERPRISE_RE.test(combined);
    const isMiddleEast = MIDDLE_EAST_RE.test(location) || MIDDLE_EAST_RE.test(title);

    const empCheck = `${raw.employmentRaw || ""} ${title}`;
    let workType = "full_time";
    if (raw.isFreelance || /\b(freelance|project|gig|hourly|fixed)\b/i.test(empCheck)) workType = "freelance";
    else if (/part[\s-]*time/i.test(empCheck)) workType = "part_time";
    else if (/\b(contract(or|ing)?|temporary)\b/i.test(empCheck)) workType = "contract";

    const mentionsRemote = Boolean(raw.isRemote || raw.isFreelance || /\bremote\b|work\s+from\s+(home|anywhere)|\bwfh\b|\bwfa\b|\bworldwide\b|\banywhere\b/i.test(titleLocNoRS));
    const mentionsHybrid = /\bhybrid\b/i.test(titleLocNoRS);
    const mentionsWorldwide = Boolean(raw.isFreelance || WORLDWIDE_RE.test(location) || /^remote(\s*[-–—(]?\s*(global|worldwide|anywhere))?\)?$/i.test(location));
    const hasSpecificRemoteCountry = /^remote\s*\((.+)\)$/i.test(location) && !WORLDWIDE_RE.test(location);
    const mentionsRegional = !raw.isFreelance && (hasSpecificRemoteCountry || REGIONAL_RESTRICT_RE.test(location));

    let remoteScope = "onsite";
    if (raw.isFreelance || (mentionsRemote && (mentionsWorldwide || !mentionsRegional))) remoteScope = "anywhere";
    else if (mentionsRemote) remoteScope = "regional";
    else if (mentionsHybrid) remoteScope = "hybrid";

    let regionCategory = "global_onsite";
    if (isMiddleEast) regionCategory = "middle_east";
    else if (remoteScope === "anywhere") regionCategory = "remote_anywhere";
    else if (remoteScope === "regional") regionCategory = "remote_regional";

    let score = 0;
    const reasons = [];
    if (isArcGISEnterprise) { score += 40; reasons.push("ArcGIS Enterprise Core (+40)"); }
    else if (isEsriStack) { score += 31; reasons.push("Esri / ArcGIS Stack (+31)"); }
    else if (STRICT_GIS_RE.test(combined)) { score += 20; reasons.push("Geospatial / GIS Stack (+20)"); }

    let wfHits = 0;
    if (/\b(upgrade|migration|federat|high\s+availability|patch|ssl|sso|saml|iis|monitor|backup)\b/i.test(combined)) wfHits++;
    if (/\b(arcpy|arcgis\s+api\s+for\s+python|python|automation|fme|etl)\b/i.test(combined)) wfHits++;
    if (/\b(geodatabase|sde|postgresql|postgis|sql\s+server|oracle\s+spatial)\b/i.test(combined)) wfHits++;
    if (/\b(kubernetes|docker|aws|azure|cloud|devops)\b/i.test(combined)) wfHits++;
    if (/\b(experience\s+builder|field\s+maps|survey123|dashboards|utility\s+network)\b/i.test(combined)) wfHits++;
    const wfBonus = Math.min(12, wfHits * 3);
    if (wfBonus > 0) { score += wfBonus; reasons.push(`E2E Admin Workflows (+${wfBonus})`); }

    if (/(arcgis|gis)\s*(enterprise\s*)?(admin|administrator|system\s*engineer|systems\s*engineer|architect|platform|infrastructure|devops|solutions\s*engineer)|devops.*arcgis|arcgis\s+enterprise/i.test(title)) {
      score += 20; reasons.push("GIS Admin / Enterprise Title (+20)");
    } else if (/(arcgis|esri|gis|geospatial|bim\/gis)\s*(specialist|engineer|consultant|developer|analyst|coordinator|manager|lead|product\s+engineer|support|technician)|product\s+engineer|solutions\s+architect/i.test(title)) {
      score += 15; reasons.push("GIS Technical Role (+15)");
    } else if (/\b(gis|arcgis|esri|geospatial|spatial|mapping|cartograph|imagery|remote\s+sensing)\b/i.test(title)) {
      score += 11; reasons.push("Geospatial Title (+11)");
    } else if (isEsriDirect) {
      score += 9; reasons.push("Esri Direct Opening (+9)");
    }

    if (/\b(2\+|3\+|2-5|3-5|3-6|3\s+years|three\s+years|mid-?level)\b/i.test(combined)) {
      score += 4; reasons.push("3+ Yr Experience Match (+4)");
    } else if (/\b(intern|internship|vp|vice\s+president|chief|director)\b/i.test(title)) {
      score -= 6;
    }
    if (/ts\/sci|top\s+secret|security\s+clearance/i.test(title)) {
      score -= 14; reasons.push("US Clearance Restricted (-14)");
    }

    if (isMiddleEast && (remoteScope === "anywhere" || remoteScope === "regional")) { score += 24; reasons.push("Middle East + Remote (+24)"); }
    else if (isMiddleEast) { score += 23; reasons.push("Middle East / GCC (+23)"); }
    else if (remoteScope === "anywhere") { score += 23; reasons.push("Work From Anywhere (+23)"); }
    else if (remoteScope === "regional") { score += 13; reasons.push("Remote (Region-Specific) (+13)"); }
    else if (isEsriDirect) { score += 8; reasons.push("Esri Direct Ecosystem (+8)"); }

    if (workType === "freelance") { score += 7; reasons.push("Freelance Gig (+7)"); }
    else if (workType === "part_time" || workType === "contract") { score += 6; reasons.push("Contract / Part-Time (+6)"); }
    else { score += 3; }

    const postedIso = raw.postedAt ? new Date(raw.postedAt).toISOString() : new Date().toISOString();
    const ageDays = (Date.now() - new Date(postedIso).getTime()) / 86400000;
    if (ageDays <= 7) { score += 4; reasons.push("Fresh (<7d) (+4)"); }
    else if (ageDays > 45) { score -= 5; }

    score = Math.max(10, Math.min(99, score));
    const tags = detectTags(combined);
    (raw.extraTags || []).forEach((t) => {
      if (t && tags.length < 8 && !tags.includes(t)) tags.push(t);
    });

    return applyCustomSkillBoosts({
      id: raw.id,
      title,
      company,
      companyLogo: raw.companyLogo || "",
      location,
      url: raw.url,
      sourceId: raw.sourceId,
      sourceName: raw.sourceName,
      postedAt: postedIso,
      workType,
      remoteScope,
      regionCategory,
      isEsriDirect,
      isEsriStack,
      isArcGISEnterprise,
      isMiddleEast,
      salary: raw.salary || "",
      tags,
      excerpt,
      description,
      matchScore: score,
      _baseMatchScore: score,
      _baseMatchReasons: reasons,
      matchTier: score >= 78 ? "top" : score >= 60 ? "strong" : score >= 42 ? "good" : "related",
      matchReasons: reasons
    });
  }

  // ========================================================================
  // Data Loading (Local PowerShell API -> Static JSON -> file:// Preload)
  // ========================================================================
  async function initData() {
    let payload = null;
    const isFileProto = window.location.protocol === "file:";

    if (!isFileProto) {
      // Check if running on our Local PowerShell Server
      try {
        const hResp = await fetch("/api/health", { cache: "no-store" });
        if (hResp.ok) {
          const h = await hResp.json();
          if (h && h.ok) {
            state.runtimeMode = "local";
            const jResp = await fetch("/api/jobs", { cache: "no-store" });
            if (jResp.ok) payload = await jResp.json();
          }
        }
      } catch {}

      // Fallback to static hosted data/jobs.json
      if (!payload) {
        state.runtimeMode = "static";
        try {
          const r = await fetch("./data/jobs.json", { cache: "no-store" });
          if (r.ok) payload = await r.json();
        } catch {}
      }
    } else {
      state.runtimeMode = "file";
    }

    // Fallback to window.__PRELOADED_JOBS__ (works cleanly for file:// and offline)
    if (!payload && window.__PRELOADED_JOBS__) {
      payload = window.__PRELOADED_JOBS__;
    }

    updateRuntimeBadge();

    if (payload && Array.isArray(payload.jobs) && payload.jobs.length > 0) {
      ingestPayload(payload);
    } else {
      // No preloaded dataset yet -> run immediate browser live CORS fetch!
      await runBrowserCorsSync(true);
    }
  }

  function updateRuntimeBadge() {
    const badge = $("runtimeModeBadge");
    const txt = $("runtimeModeText");
    if (state.runtimeMode === "local") {
      badge.classList.remove("static");
      txt.textContent = "Local Engine Active";
      $("btnRefreshLabel").textContent = "Refresh All Feeds";
      $("apiSaveModeHint").innerHTML = "Local PowerShell server active — keys save securely to <code>config.json</code> (git-ignored) and run on Refresh.";
    } else if (state.runtimeMode === "static") {
      badge.classList.add("static");
      txt.textContent = "Static Blog · Live CORS";
      $("btnRefreshLabel").textContent = "Sync Live Feeds";
      $("apiSaveModeHint").innerHTML = "Running in Static Blog mode. For non-CORS feeds &amp; JSearch/Adzuna/Jooble keys, run <code>Start-GeoJobsBlog.bat</code> locally or set GitHub Actions Secrets.";
    } else {
      badge.classList.add("static");
      txt.textContent = "Offline / Direct HTML";
      $("btnRefreshLabel").textContent = "Sync Live CORS Feeds";
      $("apiSaveModeHint").innerHTML = "Opened directly via <code>file://</code>. Run <code>Start-GeoJobsBlog.bat</code> for full multi-source PowerShell syncing &amp; API key storage.";
    }
  }

  function ingestPayload(payload) {
    state.generatedAt = payload.generatedAt || new Date().toISOString();
    state.sources = Array.isArray(payload.sources) ? payload.sources : [];
    state.rawJobs = Array.isArray(payload.jobs) ? payload.jobs : [];
    recomputeAllScores();
    populateSourceFilter();
    renderAll();
  }

  function recomputeAllScores() {
    state.jobs = state.rawJobs.map((j) => applyCustomSkillBoosts(j));
    state.jobs.sort((a, b) => (b.matchScore - a.matchScore) || (new Date(b.postedAt) - new Date(a.postedAt)));
  }

  // ========================================================================
  // Live Refresh (Local PowerShell Server OR In-Browser CORS Live Fetch)
  // ========================================================================
  async function handleRefresh() {
    if (state.isSyncing) return;
    if (state.runtimeMode === "local") {
      state.isSyncing = true;
      setSyncUi(true, "Fetching 15+ feeds...");
      try {
        const resp = await fetch("/api/refresh", { method: "POST" });
        if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
        const payload = await resp.json();
        ingestPayload(payload);
        showToast(`Synced ${payload.jobs.length} live GIS & Esri jobs from PowerShell engine!`);
      } catch (err) {
        showToast("Local refresh failed — falling back to browser CORS sync...");
        await runBrowserCorsSync(false);
      } finally {
        state.isSyncing = false;
        setSyncUi(false);
      }
    } else {
      await runBrowserCorsSync(false);
    }
  }

  function setSyncUi(busy, label) {
    const btn = $("btnRefresh");
    btn.disabled = busy;
    const svg = btn.querySelector("svg");
    if (svg) svg.classList.toggle("spin", busy);
    if (label) $("btnRefreshLabel").textContent = label;
    else updateRuntimeBadge();
  }

  async function runBrowserCorsSync(silent) {
    state.isSyncing = true;
    setSyncUi(true, "Syncing live APIs...");
    const fresh = [];
    const liveSources = [];

    // 1. Esri Official Greenhouse (CORS *)
    try {
      const r = await fetch("https://boards-api.greenhouse.io/v1/boards/esri/jobs?content=true");
      if (r.ok) {
        const data = await r.json();
        const keepRx = /(arcgis|enterprise|gis\b|geospatial|kubernetes|devops|cloud|portal|server|database|geodatabase|sde|python|arcpy|imagery|remote\s+sensing|solutions|product\s+engineer|support|consultant|architect|administrator|system|security|middle\s+east|saudi|riyadh|dubai|uae|qatar|remote\s+eligible|web\s+developer|javascript)/i;
        let cnt = 0;
        for (const j of (data.jobs || [])) {
          const loc = j.location?.name || "";
          const check = `${j.title} ${loc}`;
          if (!keepRx.test(check)) continue;
          if (/^(accountant|accounting|payroll|receptionist|facilities|custodian|cook|barista|benefits|paralegal)/i.test(j.title) && !MIDDLE_EAST_RE.test(loc)) continue;
          fresh.push(scoreBrowserJob({
            id: `esri_${j.id}`, title: j.title, company: "Esri", location: loc, url: j.absolute_url,
            sourceId: "esri_greenhouse", sourceName: "Esri Official", postedAt: j.updated_at,
            employmentRaw: "Full Time", description: j.content || "", isRemote: /\bremote\b/i.test(`${j.title} ${loc}`.replace(/remote\s+sensing/gi, "")),
            extraTags: ["Esri Direct"]
          }));
          cnt++;
        }
        liveSources.push({ id: "esri_greenhouse", name: "Esri Official Careers", status: "ok", count: cnt, note: "Live CORS" });
      }
    } catch {}

    // 2. Freelancer.com Live Active Projects (CORS *)
    try {
      let flCnt = 0;
      const flSeen = new Set();
      for (const q of ["ArcGIS", "GIS", "Esri", "Geospatial", "QGIS"]) {
        try {
          const r = await fetch(`https://www.freelancer.com/api/projects/0.1/projects/active/?query=${encodeURIComponent(q)}&limit=12&full_description=true&job_details=true`);
          if (!r.ok) continue;
          const d = await r.json();
          for (const p of (d.result?.projects || [])) {
            if (flSeen.has(p.id)) continue;
            const skills = (p.jobs || []).map((s) => s.name);
            const desc = p.description || p.preview_description || "";
            if (!STRICT_GIS_RE.test(`${p.title} ${desc} ${skills.join(" ")}`)) continue;
            flSeen.add(p.id);
            const cur = p.currency?.code || "USD";
            const rate = p.type === "hourly" ? "/hr" : " fixed";
            const sal = p.budget ? `${cur} ${p.budget.minimum} - ${p.budget.maximum}${rate}` : "Open Bid";
            fresh.push(scoreBrowserJob({
              id: `fl_${p.id}`, title: p.title, company: "Freelancer.com Client",
              location: "Worldwide (Remote Freelance)", url: `https://www.freelancer.com/projects/${p.seo_url || p.id}`,
              sourceId: "freelancer", sourceName: "Freelancer.com",
              postedAt: p.time_submitted ? new Date(p.time_submitted * 1000).toISOString() : new Date().toISOString(),
              employmentRaw: `Freelance ${p.type}`, salary: sal, description: desc,
              isRemote: true, isFreelance: true, extraTags: skills.slice(0, 4)
            }));
            flCnt++;
          }
        } catch {}
      }
      liveSources.push({ id: "freelancer", name: "Freelancer.com Live Gigs", status: "ok", count: flCnt, note: "Live CORS" });
    } catch {}

    // 3. SmartRecruiters AECOM & Egis (CORS *)
    const srTargets = [
      { slug: "AECOM2", label: "AECOM", urls: [
        "https://api.smartrecruiters.com/v1/companies/AECOM2/postings?q=GIS&limit=35",
        "https://api.smartrecruiters.com/v1/companies/AECOM2/postings?q=ArcGIS&limit=35",
        "https://api.smartrecruiters.com/v1/companies/AECOM2/postings?q=GIS&country=ae&limit=15",
        "https://api.smartrecruiters.com/v1/companies/AECOM2/postings?q=GIS&country=sa&limit=15"
      ]},
      { slug: "EgisGroup", label: "Egis", urls: [
        "https://api.smartrecruiters.com/v1/companies/EgisGroup/postings?q=GIS&limit=30"
      ]}
    ];
    const cMap = { AE:"United Arab Emirates", SA:"Saudi Arabia", QA:"Qatar", OM:"Oman", KW:"Kuwait", BH:"Bahrain", JO:"Jordan", EG:"Egypt", US:"United States", GB:"United Kingdom", CA:"Canada", AU:"Australia", FR:"France" };
    for (const t of srTargets) {
      let cnt = 0;
      const seen = new Set();
      for (const u of t.urls) {
        try {
          const r = await fetch(u);
          if (!r.ok) continue;
          const d = await r.json();
          for (const p of (d.content || [])) {
            if (seen.has(p.id)) continue;
            seen.add(p.id);
            const cc = (p.location?.country || "").toUpperCase();
            const isMena = ["AE","SA","QA","OM","KW","BH","JO","EG"].includes(cc);
            const titleCheck = `${p.name} ${p.department?.label || ""}`;
            if (!/(\bgis\b|arcgis|esri|geospatial|spatial|cartograph|lidar|remote\s+sensing|geomatics|mapping|bim\/gis)/i.test(titleCheck)) {
              if (!(isMena && /(digital\s+delivery|digital\s+solutions|urbanism)/i.test(titleCheck))) continue;
            }
            const loc = [p.location?.city, cMap[cc] || cc].filter(Boolean).join(", ") + (p.location?.remote ? " (Remote)" : "");
            fresh.push(scoreBrowserJob({
              id: `sr_${t.slug}_${p.id}`, title: p.name, company: t.label, location: loc,
              url: `https://jobs.smartrecruiters.com/${t.slug}/${p.id}`,
              sourceId: `smartrecruiters_${t.slug.toLowerCase()}`, sourceName: `${t.label} Careers`,
              postedAt: p.releasedDate, employmentRaw: p.typeOfEmployment?.label || "Full-time",
              description: `Live ${t.label} engineering & geospatial role in ${loc}. Department: ${p.department?.label || "GIS & Digital"}.`,
              isRemote: Boolean(p.location?.remote)
            }));
            cnt++;
          }
        } catch {}
      }
      liveSources.push({ id: `sr_${t.slug.toLowerCase()}`, name: `${t.label} (SmartRecruiters)`, status: "ok", count: cnt, note: "Live CORS" });
    }

    // 4. Geospatial Greenhouse Boards (Planet Labs, BlackSky, Capella, Spire, HawkEye360)
    let geoCnt = 0;
    for (const [slug, name] of [["planetlabs","Planet Labs"],["blacksky","BlackSky"],["capellaspace","Capella Space"],["spire","Spire Global"],["hawkeye360","HawkEye 360"]]) {
      try {
        const r = await fetch(`https://boards-api.greenhouse.io/v1/boards/${slug}/jobs`);
        if (!r.ok) continue;
        const d = await r.json();
        for (const j of (d.jobs || [])) {
          const loc = j.location?.name || "";
          if (!/(gis|arcgis|esri|geospatial|spatial|imagery|remote\s+sensing|earth\s+observation|solutions|cloud|devops|kubernetes|mapping|dubai|riyadh|uae|saudi|remote)/i.test(`${j.title} ${loc}`)) continue;
          fresh.push(scoreBrowserJob({
            id: `gh_${slug}_${j.id}`, title: j.title, company: name, location: loc, url: j.absolute_url,
            sourceId: "greenhouse_geo", sourceName: `${name} Careers`, postedAt: j.updated_at,
            employmentRaw: "Full Time", description: `Live geospatial / earth observation role at ${name} (${loc}).`,
            isRemote: /\bremote\b/i.test(`${j.title} ${loc}`.replace(/remote\s+sensing/gi, ""))
          }));
          geoCnt++;
        }
      } catch {}
    }
    liveSources.push({ id: "greenhouse_geo", name: "Geospatial & EO Boards", status: "ok", count: geoCnt, note: "Live CORS" });

    // Merge fresh live CORS jobs with any preloaded jobs (dedupe by URL)
    const mapByUrl = new Map();
    for (const j of fresh) mapByUrl.set(normalizeUrl(j.url), j);
    for (const existing of state.rawJobs) {
      const k = normalizeUrl(existing.url);
      if (!mapByUrl.has(k)) mapByUrl.set(k, existing);
    }

    state.rawJobs = Array.from(mapByUrl.values());
    if (state.sources.length === 0) state.sources = liveSources;
    state.generatedAt = new Date().toISOString();
    recomputeAllScores();
    populateSourceFilter();
    renderAll();

    state.isSyncing = false;
    setSyncUi(false);
    if (!silent) {
      showToast(`Live CORS sync complete: ${fresh.length} live postings merged (${state.jobs.length} total).`);
    }
  }

  function normalizeUrl(u) {
    return String(u || "").replace(/\?.*$/, "").replace(/\/+$/, "").toLowerCase();
  }

  // ========================================================================
  // Filtering, Sorting & Rendering
  // ========================================================================
  function populateSourceFilter() {
    const sel = $("filterSource");
    const prev = sel.value;
    const names = Array.from(new Set(state.jobs.map((j) => j.sourceName).filter(Boolean))).sort();
    sel.innerHTML = `<option value="all">All Live Sources (${names.length})</option>` +
      names.map((n) => `<option value="${escapeHtml(n)}">${escapeHtml(n)}</option>`).join("");
    if (names.includes(prev)) sel.value = prev;
  }

  function applyFilters() {
    const q = state.search.trim().toLowerCase();
    const list = state.jobs.filter((j) => {
      const tr = state.tracker[j.id];
      if (state.preset === "esri" && !(j.isEsriStack || j.isArcGISEnterprise || j.isEsriDirect)) return false;
      if (state.preset === "middle_east" && !j.isMiddleEast) return false;
      if (state.preset === "remote_anywhere" && j.remoteScope !== "anywhere") return false;
      if (state.preset === "freelance" && !["freelance", "part_time", "contract"].includes(j.workType)) return false;
      if (state.preset === "top_match" && j.matchScore < 75) return false;
      if (state.preset === "saved" && !(tr && (tr.saved || (tr.status && tr.status !== "new")))) return false;

      if (state.workType !== "all" && j.workType !== state.workType) return false;
      if (state.remoteScope === "anywhere" && j.remoteScope !== "anywhere") return false;
      if (state.remoteScope === "middle_east" && !j.isMiddleEast) return false;
      if (state.remoteScope === "regional" && j.remoteScope !== "regional") return false;
      if (state.remoteScope === "onsite" && !["onsite", "hybrid"].includes(j.remoteScope)) return false;
      if (state.sourceFilter !== "all" && j.sourceName !== state.sourceFilter) return false;

      if (q) {
        const hay = `${j.title} ${j.company} ${j.location} ${j.sourceName} ${(j.tags || []).join(" ")} ${j.excerpt || ""} ${j.description || ""}`.toLowerCase();
        const terms = q.split(/\s+/).filter(Boolean);
        if (!terms.every((t) => hay.includes(t))) return false;
      }
      return true;
    });

    if (state.sortBy === "newest") {
      list.sort((a, b) => new Date(b.postedAt) - new Date(a.postedAt));
    } else if (state.sortBy === "esri") {
      list.sort((a, b) =>
        (Number(b.isArcGISEnterprise) * 3 + Number(b.isEsriDirect) * 2 + Number(b.isEsriStack)) -
        (Number(a.isArcGISEnterprise) * 3 + Number(a.isEsriDirect) * 2 + Number(a.isEsriStack)) ||
        (b.matchScore - a.matchScore)
      );
    } else if (state.sortBy === "salary") {
      list.sort((a, b) => Number(Boolean(b.salary)) - Number(Boolean(a.salary)) || (b.matchScore - a.matchScore));
    } else {
      list.sort((a, b) => (b.matchScore - a.matchScore) || (new Date(b.postedAt) - new Date(a.postedAt)));
    }

    state.filteredJobs = list;
  }

  function renderAll() {
    updateStatsAndCounts();
    renderFeatured();
    applyFilters();
    renderFeed();
    renderSourcesHealth();
    renderCustomSkills();
  }

  function updateStatsAndCounts() {
    const jobs = state.jobs;
    const esriCnt = jobs.filter((j) => j.isEsriStack || j.isArcGISEnterprise || j.isEsriDirect).length;
    const entCnt = jobs.filter((j) => j.isArcGISEnterprise).length;
    const menaCnt = jobs.filter((j) => j.isMiddleEast).length;
    const anyCnt = jobs.filter((j) => j.remoteScope === "anywhere").length;
    const flCnt = jobs.filter((j) => ["freelance", "part_time", "contract"].includes(j.workType)).length;
    const topCnt = jobs.filter((j) => j.matchScore >= 75).length;
    const savedCnt = jobs.filter((j) => {
      const tr = state.tracker[j.id];
      return tr && (tr.saved || (tr.status && tr.status !== "new"));
    }).length;

    $("kpiTotal").textContent = jobs.length;
    $("kpiEsri").textContent = esriCnt;
    $("kpiEnterpriseSub").textContent = `${entCnt} ArcGIS Enterprise core`;
    $("kpiMena").textContent = menaCnt;
    $("kpiAnywhere").textContent = anyCnt;
    $("kpiFreelance").textContent = flCnt;
    $("kpiTopMatch").textContent = topCnt;

    $("cntAll").textContent = jobs.length;
    $("cntEsri").textContent = esriCnt;
    $("cntMena").textContent = menaCnt;
    $("cntAnywhere").textContent = anyCnt;
    $("cntFreelance").textContent = flCnt;
    $("cntTop").textContent = topCnt;
    $("cntSaved").textContent = savedCnt;

    const okSources = state.sources.filter((s) => s.status === "ok").length;
    $("footerSourceCount").textContent = `${okSources || 5} live feeds connected`;

    if (state.generatedAt) {
      const dt = new Date(state.generatedAt);
      $("lastUpdatedText").textContent = `Updated ${dt.toLocaleString(undefined, { month: "short", day: "numeric", hour: "2-digit", minute: "2-digit" })}`;
    }

    // Tracker summary bar
    const isSavedTab = state.preset === "saved";
    $("trackerBar").classList.toggle("hidden", !isSavedTab);
    if (isSavedTab) {
      const counts = { saved: 0, applied: 0, pitched: 0, interviewing: 0 };
      Object.values(state.tracker).forEach((t) => {
        if (counts[t.status] !== undefined) counts[t.status]++;
        else if (t.saved) counts.saved++;
      });
      $("trackerStatsText").textContent = `${savedCnt} tracked · ${counts.applied} Applied · ${counts.pitched} Pitched · ${counts.interviewing} Interviewing`;
    }
  }

  function renderFeatured() {
    const grid = $("featuredGrid");
    if (state.jobs.length === 0) {
      grid.innerHTML = "";
      return;
    }

    const pick1 = state.jobs.find((j) => j.isArcGISEnterprise) || state.jobs.find((j) => j.isEsriStack) || state.jobs[0];
    const pick2 = state.jobs.find((j) => j.isMiddleEast && j.id !== pick1?.id) || state.jobs.find((j) => j.id !== pick1?.id);
    const pick3 = state.jobs.find((j) => (j.workType === "freelance" || j.remoteScope === "anywhere") && j.id !== pick1?.id && j.id !== pick2?.id) || state.jobs.find((j) => j.id !== pick1?.id && j.id !== pick2?.id);

    const picks = [
      { job: pick1, cls: "", kicker: "ArcGIS Enterprise Spotlight" },
      { job: pick2, cls: "feat-mena", kicker: "Middle East / GCC Pick" },
      { job: pick3, cls: "feat-remote", kicker: "Work-From-Anywhere / Gig" }
    ].filter((p) => p.job);

    grid.innerHTML = picks.map(({ job, cls, kicker }) => `
      <article class="featured-card ${cls}" data-open-job="${escapeHtml(job.id)}">
        <div class="feat-kicker">
          <span>${escapeHtml(kicker)}</span>
          <span class="badge ${scoreBadgeClass(job.matchTier)}">${job.matchScore}% Match</span>
        </div>
        <h3 class="feat-title">${escapeHtml(job.title)}</h3>
        <div class="feat-meta">${escapeHtml(job.company)} · ${escapeHtml(job.location)} · ${escapeHtml(job.sourceName)}</div>
        <div class="feat-why">
          <strong>Why it fits:</strong> ${escapeHtml((job.matchReasons || []).slice(0, 3).join(" · "))}
        </div>
      </article>
    `).join("");
  }

  function scoreBadgeClass(tier) {
    if (tier === "top") return "score-top";
    if (tier === "strong") return "score-strong";
    if (tier === "good") return "score-good";
    return "score-related";
  }

  function workTypeLabel(wt) {
    return { full_time: "Full-Time", part_time: "Part-Time", contract: "Contract", freelance: "Freelance Gig" }[wt] || "Full-Time";
  }

  function renderFeed() {
    const feed = $("jobFeed");
    feed.classList.toggle("list-mode", state.viewMode === "list");

    const total = state.filteredJobs.length;
    $("resultsMetaText").textContent = `Showing ${Math.min(state.shownCount, total)} of ${total} matching geospatial roles`;

    if (total === 0) {
      feed.innerHTML = `
        <div class="empty-state">
          <h3>No matching GIS postings for this filter</h3>
          <p>Try clearing a keyword, switching to <strong>All GIS Jobs</strong>, or opening our <strong>MENA &amp; Gig Launchers</strong> for LinkedIn, Bayt, GulfTalent, Upwork, and regional Esri Distributors.</p>
          <button class="btn btn-primary" id="btnResetFiltersEmpty">Reset All Filters</button>
        </div>
      `;
      $("loadMoreWrap").classList.add("hidden");
      const resetBtn = $("btnResetFiltersEmpty");
      if (resetBtn) resetBtn.addEventListener("click", resetFilters);
      return;
    }

    const slice = state.filteredJobs.slice(0, state.shownCount);
    feed.innerHTML = slice.map((job) => renderJobCard(job)).join("");
    $("loadMoreWrap").classList.toggle("hidden", total <= state.shownCount);
  }

  function renderJobCard(job) {
    const tr = state.tracker[job.id];
    const isSaved = Boolean(tr && tr.saved);
    const status = tr?.status && tr.status !== "new" ? tr.status : "";
    const cardClasses = [
      "job-card",
      job.isArcGISEnterprise ? "is-enterprise" : "",
      job.isMiddleEast ? "is-mena" : ""
    ].filter(Boolean).join(" ");

    const badges = [];
    badges.push(`<span class="badge badge-source">${escapeHtml(job.sourceName)}</span>`);
    if (job.isArcGISEnterprise) badges.push(`<span class="badge badge-esri">ArcGIS Enterprise</span>`);
    else if (job.isEsriDirect) badges.push(`<span class="badge badge-esri">Esri Direct</span>`);
    else if (job.isEsriStack) badges.push(`<span class="badge badge-esri">Esri Stack</span>`);

    if (job.isMiddleEast) badges.push(`<span class="badge badge-mena">Middle East</span>`);
    if (job.remoteScope === "anywhere") badges.push(`<span class="badge badge-anywhere">Remote · Anywhere</span>`);
    else if (job.remoteScope === "regional") badges.push(`<span class="badge badge-regional">Remote · Regional</span>`);

    if (job.workType !== "full_time") {
      badges.push(`<span class="badge badge-freelance">${escapeHtml(workTypeLabel(job.workType))}</span>`);
    }
    if (status) {
      badges.push(`<span class="badge badge-status">${escapeHtml(status)}</span>`);
    }

    const tagsHtml = (job.tags || []).slice(0, 6).map((t) => {
      const isCore = /arcgis|portal|sde|esri|arcpy/i.test(t);
      return `<span class="tech-tag ${isCore ? "esri-core" : ""}">${escapeHtml(t)}</span>`;
    }).join("");

    const tooltip = escapeHtml((job.matchReasons || []).join(" • "));

    return `
      <article class="${cardClasses}">
        <div class="card-top">
          <div class="card-badges">${badges.join("")}</div>
          <div class="score-pill ${scoreBadgeClass(job.matchTier)}" title="${tooltip}">
            <span class="num">${job.matchScore}%</span>
            <span class="lbl">Match</span>
          </div>
        </div>

        <div class="list-main">
          <button class="job-title-btn" data-open-job="${escapeHtml(job.id)}">${escapeHtml(job.title)}</button>
          <div class="job-meta-row">
            <span class="meta-company">${escapeHtml(job.company)}</span>
            <span>${escapeHtml(job.location)}</span>
            ${job.salary ? `<span class="meta-salary">${escapeHtml(job.salary)}</span>` : ""}
          </div>
        </div>

        <p class="job-excerpt">${escapeHtml(job.excerpt || job.description || "")}</p>

        ${tagsHtml ? `<div class="tag-row">${tagsHtml}</div>` : ""}

        <div class="card-footer">
          <span class="card-date">${escapeHtml(relativeDate(job.postedAt))} · ${escapeHtml(workTypeLabel(job.workType))}</span>
          <div class="card-actions">
            <button class="save-btn ${isSaved ? "saved" : ""}" data-toggle-save="${escapeHtml(job.id)}">
              ${isSaved ? "★ Saved" : "☆ Save"}
            </button>
            <button class="btn btn-secondary btn-sm" data-open-job="${escapeHtml(job.id)}">Brief &amp; Pitch</button>
            <a class="btn btn-primary btn-sm" href="${escapeHtml(job.url)}" target="_blank" rel="noopener noreferrer">
              ${job.workType === "freelance" ? "Bid ↗" : "Apply ↗"}
            </a>
          </div>
        </div>
      </article>
    `;
  }

  function resetFilters() {
    state.preset = "all";
    state.search = "";
    state.workType = "all";
    state.remoteScope = "all";
    state.sourceFilter = "all";
    state.shownCount = state.pageSize;
    $("searchInput").value = "";
    $("btnClearSearch").classList.add("hidden");
    $("filterWorkType").value = "all";
    $("filterRemoteScope").value = "all";
    $("filterSource").value = "all";
    document.querySelectorAll(".preset-tab").forEach((b) => b.classList.toggle("active", b.dataset.preset === "all"));
    document.querySelectorAll(".chip").forEach((c) => c.classList.remove("active"));
    renderAll();
  }

  // ========================================================================
  // Slide-Over Job Brief Drawer & Tailored ArcGIS Enterprise Pitch Builder
  // ========================================================================
  function openJobDrawer(jobId) {
    const job = state.jobs.find((j) => j.id === jobId);
    if (!job) return;
    state.activeJobId = jobId;
    const tr = state.tracker[jobId] || { saved: false, status: "new", notes: "" };

    $("drawerSourceBadge").textContent = job.sourceName;
    const mb = $("drawerMatchBadge");
    mb.textContent = `${job.matchScore}% Profile Match`;
    mb.className = `badge ${scoreBadgeClass(job.matchTier)}`;

    $("drawerTitle").textContent = job.title;
    $("drawerSub").textContent = `${job.company} · ${job.location} · ${workTypeLabel(job.workType)} · Posted ${relativeDate(job.postedAt)}${job.salary ? " · " + job.salary : ""}`;
    $("drawerApplyBtn").href = job.url;
    $("drawerApplyBtn").textContent = job.workType === "freelance" ? "Open Project & Submit Bid ↗" : "Apply Directly on Source Site ↗";
    $("drawerSaveBtn").textContent = tr.saved ? "★ Saved in Tracker" : "☆ Save Job";
    $("drawerStatusSelect").value = tr.status || "new";

    $("drawerReasons").innerHTML = (job.matchReasons || []).map((r) => `<span class="reason-pill">${escapeHtml(r)}</span>`).join("");
    $("drawerTags").innerHTML = (job.tags || []).map((t) => `<span class="tech-tag esri-core">${escapeHtml(t)}</span>`).join("");
    $("drawerPitchText").textContent = generateTailoredPitch(job);
    $("drawerDesc").textContent = job.description || job.excerpt || "Click 'Apply Directly' to read the full posting on the employer's site.";
    $("drawerNotes").value = tr.notes || "";

    $("drawerBackdrop").classList.remove("hidden");
    $("jobDrawer").classList.remove("hidden");
    document.body.style.overflow = "hidden";
  }

  function closeJobDrawer() {
    $("drawerBackdrop").classList.add("hidden");
    $("jobDrawer").classList.add("hidden");
    document.body.style.overflow = "";
    state.activeJobId = null;
  }

  function generateTailoredPitch(job) {
    const isGig = job.workType === "freelance" || job.workType === "contract";
    const tags = (job.tags || []).slice(0, 4).join(", ") || "ArcGIS Enterprise, Portal, Server & Enterprise Geodatabases";
    const opener = isGig
      ? `Hi — I am an Esri ArcGIS Administrator with 3+ years of hands-on end-to-end ArcGIS Enterprise experience, and I can deliver "${job.title}" remotely with clean documentation and fast turnaround.`
      : `Hello Hiring Team at ${job.company} — I am an Esri ArcGIS Administrator with 3+ years of hands-on end-to-end ArcGIS Enterprise experience applying for the ${job.title} role.`;

    return [
      opener,
      "",
      `• End-to-End ArcGIS Enterprise Administration: Base & HA deployments, upgrades/patching, Portal for ArcGIS, ArcGIS Server, Data Store, Web Adaptor, SSL/SSO/SAML security, and Enterprise Geodatabase (SDE) management.`,
      `• Automation & Spatial Delivery: Python / ArcPy & ArcGIS API for Python administration scripts, service publishing pipelines, Experience Builder, Dashboards, Field Maps, and Survey123 workflows.`,
      `• Direct Relevance to This Role: Aligned with your focus on ${tags}${job.isMiddleEast ? " and ready for Middle East / GCC timezone collaboration or relocation." : " and fully equipped for independent remote delivery."}`
    ].join("\n");
  }

  function toggleSaveJob(jobId) {
    const cur = state.tracker[jobId] || { saved: false, status: "new", notes: "" };
    cur.saved = !cur.saved;
    if (cur.saved && cur.status === "new") cur.status = "saved";
    if (!cur.saved && cur.status === "saved") cur.status = "new";
    cur.updatedAt = new Date().toISOString();
    state.tracker[jobId] = cur;
    persistTracker();
    updateStatsAndCounts();
    if (state.preset === "saved") applyFilters();
    renderFeed();
    if (state.activeJobId === jobId) {
      $("drawerSaveBtn").textContent = cur.saved ? "★ Saved in Tracker" : "☆ Save Job";
      $("drawerStatusSelect").value = cur.status;
    }
    showToast(cur.saved ? "Saved to your tracker" : "Removed from saved");
  }

  function exportTrackerCsv() {
    const rows = [["Title", "Company", "Location", "Work Type", "Match Score", "Status", "Salary/Budget", "Notes", "URL"]];
    for (const job of state.jobs) {
      const tr = state.tracker[job.id];
      if (!tr || (!tr.saved && (!tr.status || tr.status === "new"))) continue;
      rows.push([
        job.title, job.company, job.location, workTypeLabel(job.workType),
        job.matchScore, tr.status || "saved", job.salary || "", tr.notes || "", job.url
      ]);
    }
    const csv = rows.map((r) => r.map((v) => `"${String(v).replace(/"/g, '""')}"`).join(",")).join("\n");
    downloadTextFile(`geodispatch-tracker-${new Date().toISOString().slice(0, 10)}.csv`, csv, "text/csv;charset=utf-8");
    showToast(`Exported ${rows.length - 1} tracked roles to CSV`);
  }

  // ========================================================================
  // Smart Search Launchers (LinkedIn, Bayt, GulfTalent, Upwork, Esri MENA)
  // ========================================================================
  function renderLaunchers() {
    const focus = $("launcherFocusSelect").value;
    const extra = $("launcherCustomTerm").value.trim();

    const baseMap = {
      enterprise: '"ArcGIS Enterprise" OR "ArcGIS Administrator" OR "Portal for ArcGIS" OR "ArcGIS Server"',
      esri_all: '"ArcGIS" OR "Esri" OR "Experience Builder" OR "Field Maps" OR "ArcGIS Pro"',
      freelance: '("ArcGIS" OR "Esri" OR "GIS") ("freelance" OR "part-time" OR "contract" OR "consultant")',
      geospatial_cloud: '("ArcGIS" OR "GIS" OR "Geospatial") ("Kubernetes" OR "FME" OR "PostGIS" OR "ArcPy" OR "AWS" OR "Azure")'
    };
    const simpleMap = {
      enterprise: "ArcGIS Enterprise Administrator",
      esri_all: "Esri ArcGIS GIS",
      freelance: "ArcGIS GIS Freelance",
      geospatial_cloud: "ArcGIS Geospatial Cloud FME"
    };
    const boolQ = extra ? `(${baseMap[focus]}) AND "${extra}"` : baseMap[focus];
    const simpleQ = extra ? `${simpleMap[focus]} ${extra}` : simpleMap[focus];
    const encBool = encodeURIComponent(boolQ);
    const encSimple = encodeURIComponent(simpleQ);

    const groups = [
      {
        title: "Middle East & GCC Job Portals (UAE, KSA, Qatar, Oman, Bahrain, Kuwait)",
        items: [
          { name: "LinkedIn — UAE & Dubai", desc: "Past 30 days · Boolean ArcGIS filter", url: `https://www.linkedin.com/jobs/search/?keywords=${encBool}&location=United%20Arab%20Emirates&f_TPR=r2592000` },
          { name: "LinkedIn — Saudi Arabia (KSA)", desc: "Riyadh, NEOM, Jeddah, Eastern Province", url: `https://www.linkedin.com/jobs/search/?keywords=${encBool}&location=Saudi%20Arabia&f_TPR=r2592000` },
          { name: "LinkedIn — Qatar, Oman, Kuwait & Bahrain", desc: "GCC GIS & Enterprise roles", url: `https://www.linkedin.com/jobs/search/?keywords=${encBool}&location=Qatar&f_TPR=r2592000` },
          { name: "Bayt.com — Middle East GIS", desc: "Leading MENA job portal (UAE/KSA/QA)", url: `https://www.bayt.com/en/international/jobs/${encodeURIComponent(simpleQ.toLowerCase().replace(/\s+/g, "-"))}-jobs/` },
          { name: "GulfTalent — GCC ArcGIS / GIS", desc: "Executive & senior technical roles in Gulf", url: `https://www.gulftalent.com/jobs/search?search_keyword=${encSimple}` },
          { name: "Naukrigulf — Gulf GIS Jobs", desc: "High volume UAE & Saudi GIS openings", url: `https://www.naukrigulf.com/${encodeURIComponent(simpleQ.toLowerCase().replace(/\s+/g, "-"))}-jobs` },
          { name: "Indeed UAE — ArcGIS / Esri", desc: "Dubai & Abu Dhabi live listings", url: `https://ae.indeed.com/jobs?q=${encSimple}` },
          { name: "Indeed Saudi Arabia — ArcGIS", desc: "Riyadh, NEOM & KSA live listings", url: `https://sa.indeed.com/jobs?q=${encSimple}` },
          { name: "Indeed Qatar — ArcGIS / GIS", desc: "Doha & Lusail infrastructure GIS", url: `https://qa.indeed.com/jobs?q=${encSimple}` }
        ]
      },
      {
        title: "Official Esri Distributors & Middle East GIS Mega-Employers",
        items: [
          { name: "Esri Official Careers", desc: "Global & Regional HQ openings", url: `https://www.esri.com/en-us/about/careers/job-search?q=${encSimple}` },
          { name: "Esri Saudi Arabia", desc: "Official Esri distributor in KSA", url: "https://www.esrisaudiarabia.com/en-us/about/careers/overview" },
          { name: "GISTEC (Esri UAE)", desc: "Official Esri distributor in UAE", url: "https://www.gistec.com/careers/" },
          { name: "Khatib & Alami", desc: "Major MENA Esri Platinum Partner", url: "https://www.khatibalami.com/careers" },
          { name: "Esri Northeast Africa", desc: "Egypt, Levant & MENA GIS projects", url: "https://www.esrinea.com/en-us/about/careers/overview" },
          { name: "NEOM Careers (GIS / Digital Twin)", desc: "Saudi mega-project spatial infrastructure", url: "https://careers.neom.com/careers?query=GIS" },
          { name: "Parsons Middle East", desc: "Smart cities & enterprise GIS in GCC", url: "https://jobs.parsons.com/jobs?keywords=GIS&location=Middle+East" },
          { name: "WSP Careers — GIS", desc: "Middle East & global remote GIS", url: "https://www.wsp.com/en-gl/careers" },
          { name: "AtkinsRéalis Careers — GIS", desc: "UAE, Saudi Arabia & global digital GIS", url: "https://careers.atkinsrealis.com/jobs?keywords=GIS" }
        ]
      },
      {
        title: "Work-From-Anywhere, Part-Time, Freelance & Direct ATS X-Ray",
        items: [
          { name: "Upwork — ArcGIS & GIS Freelance", desc: "Hourly & fixed remote Esri contracts", url: `https://www.upwork.com/nx/search/jobs/?q=${encSimple}&sort=recency` },
          { name: "Freelancer.com — GIS & ArcGIS", desc: "Active remote project bids worldwide", url: `https://www.freelancer.com/jobs/?keyword=${encSimple}` },
          { name: "LinkedIn — Worldwide Remote GIS", desc: "Work-type = Remote · All regions", url: `https://www.linkedin.com/jobs/search/?keywords=${encBool}&f_WT=2&f_TPR=r2592000` },
          { name: "LinkedIn — Contract & Part-Time GIS", desc: "Contract (C) + Part-Time (P) + Remote", url: `https://www.linkedin.com/jobs/search/?keywords=${encBool}&f_JT=C%2CP&f_WT=2` },
          { name: "Google X-Ray: Direct ATS Boards", desc: "Greenhouse, Lever, Ashby & Workday ArcGIS", url: `https://www.google.com/search?q=${encodeURIComponent('(site:boards.greenhouse.io OR site:job-boards.greenhouse.io OR site:jobs.lever.co OR site:jobs.smartrecruiters.com OR site:jobs.ashbyhq.com) ' + boolQ)}` },
          { name: "GISjobs.com & MyGISJobs", desc: "Dedicated GIS career portals", url: "https://www.gisjobs.com/" }
        ]
      }
    ];

    $("launchersGrid").innerHTML = groups.map((g) => `
      <div class="launcher-group">
        <h4>${escapeHtml(g.title)}</h4>
        <div class="launcher-cards">
          ${g.items.map((it) => `
            <a class="launcher-item" href="${escapeHtml(it.url)}" target="_blank" rel="noopener noreferrer">
              <strong>${escapeHtml(it.name)} <span>↗</span></strong>
              <span>${escapeHtml(it.desc)}</span>
            </a>
          `).join("")}
        </div>
      </div>
    `).join("");
  }

  // ========================================================================
  // Blog Post / Weekly Digest Exporter (Markdown, LinkedIn, Standalone HTML)
  // ========================================================================
  function renderDigestOutput() {
    const limit = Number($("digestLimit").value) || 20;
    const jobs = state.filteredJobs.slice(0, limit);
    const today = new Date().toLocaleDateString(undefined, { year: "numeric", month: "long", day: "numeric" });
    const fmt = state.digestFormat;

    if (fmt === "markdown") {
      const lines = [
        `# Esri ArcGIS Enterprise, Middle East & Remote GIS Jobs — ${today}`,
        "",
        `Curated live dispatch of **${jobs.length} verified geospatial opportunities** spanning Esri ArcGIS Enterprise, Middle East (UAE/KSA/Qatar/GCC), Work-From-Anywhere Remote, Part-Time, and Freelance GIS gigs.`,
        "",
        "---",
        ""
      ];
      jobs.forEach((j, idx) => {
        lines.push(`### ${idx + 1}. [${j.title}](${j.url})`);
        lines.push(`- **Company:** ${j.company} · **Location:** ${j.location} · **Type:** ${workTypeLabel(j.workType)}${j.salary ? ` · **Comp/Budget:** ${j.salary}` : ""}`);
        lines.push(`- **Stack:** ${(j.tags || []).join(", ") || "GIS / Geospatial"} · **Source:** ${j.sourceName} · **Admin Fit:** ${j.matchScore}%`);
        if (j.excerpt) lines.push(`- ${j.excerpt}`);
        lines.push("");
      });
      $("digestOutput").value = lines.join("\n");
      return;
    }

    if (fmt === "linkedin") {
      const top = jobs.slice(0, Math.min(10, jobs.length));
      const lines = [
        `🌍 Weekly Esri, ArcGIS Enterprise & Remote GIS Jobs Radar (${today})`,
        "",
        `Here are ${top.length} live geospatial roles across ArcGIS Enterprise, Middle East (UAE/Saudi/GCC), Work-From-Anywhere Remote & Freelance gigs:`,
        ""
      ];
      top.forEach((j, idx) => {
        const icon = j.isMiddleEast ? "🏜️" : j.workType === "freelance" ? "💼" : j.isArcGISEnterprise ? "🗺️" : "🌐";
        lines.push(`${idx + 1}. ${icon} ${j.title} — ${j.company} (${j.location} | ${workTypeLabel(j.workType)})`);
        lines.push(`   ↳ ${j.url}`);
      });
      lines.push("", "#GIS #ArcGIS #ArcGISEnterprise #Esri #GeospatialJobs #RemoteGIS #MiddleEastJobs #UAEJobs #SaudiJobs");
      $("digestOutput").value = lines.join("\n");
      return;
    }

    // Standalone HTML Newsletter / Embeddable Blog Post
    const itemsHtml = jobs.map((j) => `
      <article style="border:1px solid #dde5ef;border-radius:10px;padding:16px;margin-bottom:14px;background:#fff;">
        <div style="font-size:12px;color:#0079c1;font-weight:700;margin-bottom:4px;">${escapeHtml(j.sourceName)} · ${escapeHtml(workTypeLabel(j.workType))} · ${j.matchScore}% Match</div>
        <h3 style="margin:0 0 6px;font-size:18px;"><a href="${escapeHtml(j.url)}" style="color:#0b2545;text-decoration:none;">${escapeHtml(j.title)}</a></h3>
        <div style="font-size:13px;color:#4b5e76;margin-bottom:8px;"><strong>${escapeHtml(j.company)}</strong> — ${escapeHtml(j.location)}${j.salary ? " · " + escapeHtml(j.salary) : ""}</div>
        <p style="margin:0 0 10px;font-size:14px;color:#334155;">${escapeHtml(j.excerpt || "")}</p>
        <a href="${escapeHtml(j.url)}" style="display:inline-block;background:#0079c1;color:#fff;padding:7px 13px;border-radius:6px;text-decoration:none;font-size:13px;font-weight:600;">View &amp; Apply ↗</a>
      </article>`).join("\n");

    $("digestOutput").value = `<!DOCTYPE html>
<html lang="en"><head><meta charset="UTF-8"><title>GeoDispatch GIS Jobs — ${escapeHtml(today)}</title></head>
<body style="font-family:system-ui,-apple-system,sans-serif;max-width:820px;margin:28px auto;padding:0 16px;background:#f6f8fb;color:#0f1d30;">
  <h1 style="margin-bottom:6px;">Esri ArcGIS Enterprise, Middle East &amp; Remote GIS Jobs</h1>
  <p style="color:#4b5e76;margin-top:0;">Edition: ${escapeHtml(today)} · ${jobs.length} live curated geospatial roles</p>
  ${itemsHtml}
</body></html>`;
  }

  function downloadTextFile(filename, content, mime) {
    const blob = new Blob([content], { type: mime });
    const a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = filename;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  }

  // ========================================================================
  // Settings: Sources Health, Custom Skills, Optional API Keys
  // ========================================================================
  function renderSourcesHealth() {
    const el = $("sourcesHealthList");
    if (!state.sources.length) {
      el.innerHTML = `<div class="hint-text">No source metadata yet. Click Sync Live Feeds.</div>`;
      return;
    }
    el.innerHTML = state.sources.map((s) => {
      const cls = s.status === "ok" ? "s-ok" : s.status === "optional" ? "s-opt" : "s-err";
      const lbl = s.status === "ok" ? `${s.count} jobs` : s.status === "optional" ? "Optional Key" : "Error";
      return `
        <div class="source-row">
          <div>
            <span class="s-name">${escapeHtml(s.name)}</span>
            <span class="s-note">${escapeHtml(s.note || "")}</span>
          </div>
          <span class="s-pill ${cls}">${escapeHtml(lbl)}</span>
        </div>
      `;
    }).join("");
  }

  function renderCustomSkills() {
    const el = $("customSkillsList");
    el.innerHTML = state.customSkills.map((sk) => `
      <button class="skill-chip-del" data-del-skill="${escapeHtml(sk)}" title="Click to remove">${escapeHtml(sk)} &times;</button>
    `).join("");
  }

  async function loadServerConfigIntoModal() {
    if (state.runtimeMode !== "local") return;
    try {
      const r = await fetch("/api/config", { cache: "no-store" });
      if (!r.ok) return;
      const cfg = await r.json();
      $("stJsearch").textContent = cfg.hasJsearchKey ? "✓ Key saved (leave blank to keep)" : "";
      $("stAdzuna").textContent = cfg.hasAdzunaKey ? "✓ App ID & Key saved (leave blank to keep)" : "";
      $("stJooble").textContent = cfg.hasJoobleKey ? "✓ Key saved (leave blank to keep)" : "";
      $("inpExtraGH").value = (cfg.extraGreenhouseBoards || []).join(", ");
      $("inpExtraSR").value = (cfg.extraSmartRecruitersCompanies || []).join(", ");
    } catch {}
  }

  async function saveApiConfig() {
    if (state.runtimeMode !== "local") {
      showToast("Start locally via Start-GeoJobsBlog.bat to save API keys to config.json.");
      return;
    }
    const payload = {
      jsearchRapidApiKey: $("inpJsearchKey").value.trim() || "__KEEP__",
      adzunaAppId: $("inpAdzunaId").value.trim() || "__KEEP__",
      adzunaAppKey: $("inpAdzunaKey").value.trim() || "__KEEP__",
      joobleApiKey: $("inpJoobleKey").value.trim() || "__KEEP__",
      extraGreenhouseBoards: $("inpExtraGH").value.split(",").map((s) => s.trim()).filter(Boolean),
      extraSmartRecruitersCompanies: $("inpExtraSR").value.split(",").map((s) => s.trim()).filter(Boolean)
    };
    try {
      const r = await fetch("/api/config", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(payload)
      });
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      closeModal("settingsModal");
      showToast("Saved config.json — refreshing all feeds now...");
      await handleRefresh();
    } catch (e) {
      showToast("Failed to save config: " + e.message);
    }
  }

  function openModal(id) {
    $(id).classList.remove("hidden");
    document.body.style.overflow = "hidden";
    if (id === "launchersModal") renderLaunchers();
    if (id === "digestModal") renderDigestOutput();
    if (id === "settingsModal") { renderSourcesHealth(); renderCustomSkills(); loadServerConfigIntoModal(); }
  }

  function closeModal(id) {
    $(id).classList.add("hidden");
    document.body.style.overflow = "";
  }

  // ========================================================================
  // Event Wiring
  // ========================================================================
  function bindEvents() {
    $("btnTheme").addEventListener("click", () => {
      const cur = document.documentElement.getAttribute("data-theme");
      applyTheme(cur === "dark" ? "light" : "dark");
    });

    $("btnRefresh").addEventListener("click", handleRefresh);
    $("btnLaunchers").addEventListener("click", () => openModal("launchersModal"));
    $("btnOpenLaunchersInline").addEventListener("click", () => openModal("launchersModal"));
    $("btnDigest").addEventListener("click", () => openModal("digestModal"));
    $("footerOpenDigest").addEventListener("click", () => openModal("digestModal"));
    $("btnSettings").addEventListener("click", () => openModal("settingsModal"));
    $("btnOpenApiInline").addEventListener("click", () => openModal("settingsModal"));
    $("footerOpenSettings").addEventListener("click", () => openModal("settingsModal"));

    $("btnToggleFeatured").addEventListener("click", () => {
      const fg = $("featuredGrid");
      const hidden = fg.classList.toggle("hidden");
      $("btnToggleFeatured").textContent = hidden ? "Show spotlight" : "Hide spotlight";
      try { localStorage.setItem(STORAGE_KEYS.hideFeatured, hidden ? "1" : "0"); } catch {}
    });

    // Preset Tabs & KPI Cards
    function selectPreset(preset) {
      state.preset = preset;
      state.shownCount = state.pageSize;
      document.querySelectorAll(".preset-tab").forEach((b) => b.classList.toggle("active", b.dataset.preset === preset));
      updateStatsAndCounts();
      applyFilters();
      renderFeed();
    }
    document.querySelectorAll(".preset-tab, .kpi-card").forEach((el) => {
      el.addEventListener("click", () => selectPreset(el.dataset.preset));
    });

    // Search & Filters
    $("searchInput").addEventListener("input", (e) => {
      state.search = e.target.value;
      state.shownCount = state.pageSize;
      $("btnClearSearch").classList.toggle("hidden", !state.search);
      applyFilters();
      renderFeed();
    });
    $("btnClearSearch").addEventListener("click", () => {
      state.search = "";
      $("searchInput").value = "";
      $("btnClearSearch").classList.add("hidden");
      document.querySelectorAll(".chip").forEach((c) => c.classList.remove("active"));
      applyFilters();
      renderFeed();
    });

    $("filterWorkType").addEventListener("change", (e) => { state.workType = e.target.value; state.shownCount = state.pageSize; applyFilters(); renderFeed(); });
    $("filterRemoteScope").addEventListener("change", (e) => { state.remoteScope = e.target.value; state.shownCount = state.pageSize; applyFilters(); renderFeed(); });
    $("filterSource").addEventListener("change", (e) => { state.sourceFilter = e.target.value; state.shownCount = state.pageSize; applyFilters(); renderFeed(); });
    $("sortBy").addEventListener("change", (e) => { state.sortBy = e.target.value; applyFilters(); renderFeed(); });

    $("viewBlog").addEventListener("click", () => {
      state.viewMode = "blog";
      $("viewBlog").classList.add("active");
      $("viewList").classList.remove("active");
      renderFeed();
    });
    $("viewList").addEventListener("click", () => {
      state.viewMode = "list";
      $("viewList").classList.add("active");
      $("viewBlog").classList.remove("active");
      renderFeed();
    });

    // Quick Chips
    $("quickChips").addEventListener("click", (e) => {
      const chip = e.target.closest(".chip");
      if (!chip) return;
      const q = chip.dataset.query;
      const already = chip.classList.contains("active");
      document.querySelectorAll(".chip").forEach((c) => c.classList.remove("active"));
      if (already) {
        state.search = "";
        $("searchInput").value = "";
      } else {
        chip.classList.add("active");
        state.search = q;
        $("searchInput").value = q;
      }
      $("btnClearSearch").classList.toggle("hidden", !state.search);
      state.shownCount = state.pageSize;
      applyFilters();
      renderFeed();
    });

    // Load More
    $("btnLoadMore").addEventListener("click", () => {
      state.shownCount += state.pageSize;
      renderFeed();
    });

    // Delegated clicks on Job Feed & Featured Strip
    function handleJobActionClick(e) {
      const saveEl = e.target.closest("[data-toggle-save]");
      if (saveEl) {
        e.stopPropagation();
        toggleSaveJob(saveEl.dataset.toggleSave);
        return;
      }
      const openEl = e.target.closest("[data-open-job]");
      if (openEl) {
        openJobDrawer(openEl.dataset.openJob);
      }
    }
    $("jobFeed").addEventListener("click", handleJobActionClick);
    $("featuredGrid").addEventListener("click", handleJobActionClick);

    // Drawer controls
    $("btnCloseDrawer").addEventListener("click", closeJobDrawer);
    $("drawerBackdrop").addEventListener("click", closeJobDrawer);
    $("drawerSaveBtn").addEventListener("click", () => { if (state.activeJobId) toggleSaveJob(state.activeJobId); });
    $("drawerStatusSelect").addEventListener("change", (e) => {
      if (!state.activeJobId) return;
      const cur = state.tracker[state.activeJobId] || { saved: true, status: "saved", notes: "" };
      cur.status = e.target.value;
      cur.saved = cur.status !== "new" && cur.status !== "archived";
      cur.updatedAt = new Date().toISOString();
      state.tracker[state.activeJobId] = cur;
      persistTracker();
      updateStatsAndCounts();
      renderFeed();
      $("drawerSaveBtn").textContent = cur.saved ? "★ Saved in Tracker" : "☆ Save Job";
      showToast(`Status updated to ${cur.status}`);
    });
    $("drawerNotes").addEventListener("input", (e) => {
      if (!state.activeJobId) return;
      const cur = state.tracker[state.activeJobId] || { saved: true, status: "saved", notes: "" };
      cur.notes = e.target.value;
      cur.updatedAt = new Date().toISOString();
      state.tracker[state.activeJobId] = cur;
      persistTracker();
    });
    $("btnCopyPitch").addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText($("drawerPitchText").textContent);
        showToast("Tailored ArcGIS Enterprise pitch copied!");
      } catch {
        showToast("Select and copy the pitch text above.");
      }
    });

    // Tracker Bar actions
    $("btnExportCsv").addEventListener("click", exportTrackerCsv);
    $("btnClearSaved").addEventListener("click", () => {
      Object.keys(state.tracker).forEach((k) => {
        if (state.tracker[k].status === "archived") delete state.tracker[k];
      });
      persistTracker();
      renderAll();
      showToast("Cleared archived entries");
    });

    // Modal closers & backdrops
    document.querySelectorAll(".modal-close").forEach((b) => b.addEventListener("click", () => closeModal(b.dataset.close)));
    document.querySelectorAll(".modal").forEach((m) => {
      m.addEventListener("click", (e) => { if (e.target === m) closeModal(m.id); });
    });
    document.addEventListener("keydown", (e) => {
      if (e.key === "Escape") {
        closeJobDrawer();
        ["launchersModal", "digestModal", "settingsModal"].forEach(closeModal);
      }
    });

    // Launchers dynamic updates
    $("launcherFocusSelect").addEventListener("change", renderLaunchers);
    $("launcherCustomTerm").addEventListener("input", renderLaunchers);

    // Digest modal controls
    document.querySelectorAll(".seg-btn").forEach((b) => {
      b.addEventListener("click", () => {
        document.querySelectorAll(".seg-btn").forEach((x) => x.classList.remove("active"));
        b.classList.add("active");
        state.digestFormat = b.dataset.format;
        renderDigestOutput();
      });
    });
    $("digestLimit").addEventListener("change", renderDigestOutput);
    $("btnCopyDigest").addEventListener("click", async () => {
      try {
        await navigator.clipboard.writeText($("digestOutput").value);
        showToast("Blog digest copied to clipboard!");
      } catch {
        $("digestOutput").select();
        document.execCommand("copy");
        showToast("Blog digest copied!");
      }
    });
    $("btnDownloadDigest").addEventListener("click", () => {
      const ext = state.digestFormat === "markdown" ? "md" : state.digestFormat === "html" ? "html" : "txt";
      const mime = state.digestFormat === "html" ? "text/html;charset=utf-8" : "text/plain;charset=utf-8";
      downloadTextFile(`esri-gis-jobs-dispatch-${new Date().toISOString().slice(0, 10)}.${ext}`, $("digestOutput").value, mime);
      showToast(`Downloaded .${ext} blog digest!`);
    });

    // Custom Skill Boosters
    function addSkill() {
      const val = $("customSkillInput").value.trim();
      if (!val) return;
      if (!state.customSkills.some((s) => s.toLowerCase() === val.toLowerCase())) {
        state.customSkills.push(val);
        persistCustomSkills();
        recomputeAllScores();
        renderAll();
        showToast(`Added "${val}" (+4 match boost)`);
      }
      $("customSkillInput").value = "";
    }
    $("btnAddSkill").addEventListener("click", addSkill);
    $("customSkillInput").addEventListener("keydown", (e) => { if (e.key === "Enter") { e.preventDefault(); addSkill(); } });
    $("customSkillsList").addEventListener("click", (e) => {
      const btn = e.target.closest("[data-del-skill]");
      if (!btn) return;
      const target = btn.dataset.delSkill;
      state.customSkills = state.customSkills.filter((s) => s !== target);
      persistCustomSkills();
      recomputeAllScores();
      renderAll();
      showToast(`Removed "${target}"`);
    });

    // Save API Keys
    $("btnSaveApiConfig").addEventListener("click", saveApiConfig);
  }

  // Boot
  loadLocalStorage();
  bindEvents();
  initData();
})();
