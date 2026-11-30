# GeoDispatch — Esri ArcGIS Enterprise, Middle East & Remote GIS Job Blog

A hybrid **local Windows tool + publish-ready static job blog** built specifically for an **Esri ArcGIS Enterprise Administrator (3+ years end-to-end workflows)** looking for:

- **Esri / ArcGIS Product & Enterprise roles** (Portal for ArcGIS, ArcGIS Server, Data Store, Web Adaptor, Enterprise Geodatabase/SDE, ArcPy, Experience Builder, Field Maps, Kubernetes)
- **Middle East / GCC GIS roles** (UAE, Dubai, Abu Dhabi, Saudi Arabia, Riyadh, NEOM, Qatar, Doha, Oman, Bahrain, Kuwait)
- **Work-From-Anywhere Remote Geospatial roles** (clearly separated from region-locked remote jobs)
- **Full-Time, Part-Time, Contract & Live Freelance GIS Gigs**

Zero Node.js or Python installation required on Windows — powered by built-in Windows PowerShell and vanilla HTML/CSS/JS.

---

## 1. Quick Start on Windows (1 Click)

1. Double-click **`Start-GeoJobsBlog.bat`**.
2. It starts a local PowerShell web server (`http://127.0.0.1:8787`) and opens GeoDispatch in your browser.
3. Click **Refresh All Feeds** anytime to pull fresh live listings from all connected sources.

> You can also double-click **`Refresh-JobsNow.bat`** to update `data/jobs.json` without starting the server, or open `index.html` directly in any browser (it preloads `data/jobs-data.js` and supports live browser CORS syncing).

---

## 2. Live Sources Connected Out of the Box (Zero API Keys Required)

- **Esri Official Careers** (Greenhouse live board — filtered for ArcGIS Enterprise, technical, remote & Middle East roles)
- **Himalayas Remote GIS Search** (10 targeted live queries: `ArcGIS Enterprise`, `ArcGIS`, `Esri`, `ArcGIS Remote`, `GIS`, `geospatial`, `FME`, `PostGIS`, `QGIS`, `GIS Saudi`)
- **AECOM & Egis SmartRecruiters** (Middle East UAE/Saudi/Qatar/Bahrain + global GIS & BIM/GIS roles)
- **Freelancer.com Official Active Projects API** (Live fixed-price & hourly ArcGIS, GIS, Esri, QGIS & Cartography gigs)
- **Earth Observation & Geospatial Greenhouse Boards** (Planet Labs, BlackSky, Capella Space, Spire Global, HawkEye 360, Geotab, Careem, Databricks)
- **Global Remote Boards** (RemoteOK, Remotive, WorkingNomads, WeWorkRemotely RSS, Arbeitnow — strictly filtered to eliminate false positives like "logistics")
- **Smart Search Launchers** (1-click pre-filtered Boolean links for login-gated boards: LinkedIn MENA/Remote/Part-Time, Bayt.com, GulfTalent, Naukrigulf, Indeed UAE/KSA/Qatar, Upwork, Esri Saudi Arabia, GISTEC UAE, Khatib & Alami, NEOM, Parsons, WSP, AtkinsRéalis, and Google Direct ATS X-Ray)

---

## 3. Optional Free-Tier API Keys (Unlock LinkedIn, Indeed & Gulf Boards Automatically)

Click **Sources & Profile** in the top bar (or copy `config.example.json` to `config.json`) to add any optional free API keys:

| Provider | Free Tier | What It Unlocks |
|---|---|---|
| **RapidAPI JSearch** | ~200 req/month free | Live Google Jobs index covering **LinkedIn, Indeed, Glassdoor, GulfTalent & Bayt** for UAE/Saudi/Qatar/Remote ArcGIS roles |
| **Adzuna API** | Free developer tier | Global ArcGIS & GIS listings |
| **Jooble API** | Free developer key | Middle East & global ArcGIS/GIS roles |

`config.json` is listed in `.gitignore` and never exposed over HTTP.

---

## 4. Publish as a Free Live Public Job Blog (GitHub Pages / Netlify)

### GitHub Pages (with Automatic Daily Refresh — Zero Git Install Needed!)
1. Double-click **`Publish-ToGitHub.bat`** (uses GitHub's official REST API — no Git or `gh` install required).
2. Approve a GitHub Personal Access Token (`repo` + `workflow` scopes — the script opens the pre-filled GitHub page for you) and paste it privately in the terminal.
3. The script automatically creates `esri-geojobs-blog`, uploads all files in one clean commit, enables **GitHub Pages (GitHub Actions)**, and triggers `.github/workflows/daily-refresh.yml`!
4. (Optional) Add `JSEARCH_RAPIDAPI_KEY`, `ADZUNA_APP_ID`, `ADZUNA_APP_KEY`, or `JOOBLE_API_KEY` under **Settings → Secrets and variables → Actions** to auto-index LinkedIn/Indeed/Gulf listings daily.
5. Your live blog URL (`https://<your-username>.github.io/esri-geojobs-blog/`) refreshes automatically every morning at `06:00 UTC` — and you can also click **Sync Live Feeds** directly on the page anytime!

### Netlify / Cloudflare Pages (30-Second Drag & Drop)
1. Run `Refresh-JobsNow.bat` to update `data/jobs.json`.
2. Drag and drop the `esri-geojobs-blog` folder onto Netlify Drop or Cloudflare Pages. Visitors also get live CORS syncing right inside the browser!

---

## 5. Optional Daily Auto-Refresh on Your Windows PC

Run this once in PowerShell to refresh jobs automatically every morning at 8:30 AM (no admin rights required):

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\register-daily-task.ps1 -Time "08:30"
```
