param(
    [string]$EnvFile = (Join-Path $PSScriptRoot '.env'),
    [string]$OutFile = (Join-Path $PSScriptRoot 'onebox-api-test.html')
)

if (-not (Test-Path -LiteralPath $EnvFile)) {
    Write-Host "ERROR: .env not found at $EnvFile"
    exit 1
}

$config = @{}
foreach ($line in Get-Content -LiteralPath $EnvFile) {
    if ($line -match '^\s*([A-Z_][A-Z0-9_]*)\s*=\s*(.*?)\s*$') {
        $config[$matches[1]] = $matches[2]
    }
}

$baseUrl   = $config['ONEBOX_BASE_URL'].TrimEnd('/')
$clientId  = $config['ONEBOX_CLIENT_ID']
$secret    = $config['ONEBOX_CLIENT_SECRET']
$channelId = $config['ONEBOX_CHANNEL_ID']

$REDACTED = '***REDACTED***'

function Encode-HtmlText {
    param([string]$s)
    if ($null -eq $s) { return '' }
    return $s.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;')
}

function Build-Curl {
    param(
        [string]$Method,
        [string]$Url,
        [hashtable]$Headers,
        [System.Collections.Specialized.OrderedDictionary]$BodyForm
    )
    $lines = @("curl -X $Method '$Url'")
    foreach ($h in $Headers.Keys) {
        $lines += "  -H '$($h): $($Headers[$h])'"
    }
    if ($BodyForm) {
        foreach ($k in $BodyForm.Keys) {
            $lines += "  -d '$($k)=$($BodyForm[$k])'"
        }
    }
    return ($lines -join " \`n")
}

# ===== Call 1: Auth =====
$authUrl = "$baseUrl/oauth/token"
$authBodyReal = [ordered]@{
    grant_type    = 'client_credentials'
    channel_id    = $channelId
    client_id     = $clientId
    client_secret = $secret
}
$authBodyDisplay = [ordered]@{
    grant_type    = 'client_credentials'
    channel_id    = $channelId
    client_id     = $clientId
    client_secret = $REDACTED
}
$authCurl = Build-Curl -Method 'POST' -Url $authUrl `
    -Headers @{ 'Content-Type' = 'application/x-www-form-urlencoded' } `
    -BodyForm $authBodyDisplay

$authResp = Invoke-WebRequest -Uri $authUrl -Method Post `
    -ContentType 'application/x-www-form-urlencoded' `
    -Body $authBodyReal -UseBasicParsing
$authStatus = [int]$authResp.StatusCode
$authJson = $authResp.Content | ConvertFrom-Json
$token = $authJson.access_token

$authDisplayObj = $authResp.Content | ConvertFrom-Json
if ($authDisplayObj.access_token) { $authDisplayObj.access_token = $REDACTED }
if ($authDisplayObj.jti)          { $authDisplayObj.jti          = $REDACTED }
if ($authDisplayObj.authInfo)     { $authDisplayObj.authInfo     = $REDACTED }
$authRespBody = $authDisplayObj | ConvertTo-Json -Depth 10

# ===== Call 2: Sessions =====
$sessionsUrl = "$baseUrl/catalog-api/v1/sessions"
$sessionsCurl = Build-Curl -Method 'GET' -Url $sessionsUrl `
    -Headers ([ordered]@{ Authorization = "Bearer $REDACTED" }) -BodyForm $null

$sessionsResp = Invoke-WebRequest -Uri $sessionsUrl -Method Get `
    -Headers @{ Authorization = "Bearer $token" } -UseBasicParsing
$sessionsStatus = [int]$sessionsResp.StatusCode
$sessionsJson = $sessionsResp.Content | ConvertFrom-Json

$sessionsTotal = $sessionsJson.metadata.total
$sessionsTruncated = [pscustomobject][ordered]@{
    metadata = $sessionsJson.metadata
    data     = @($sessionsJson.data[0])
}
$sessionsRespBody = $sessionsTruncated | ConvertTo-Json -Depth 10
$sessionsTruncNote = "Truncated to first session of $sessionsTotal for readability."

$firstSessionId = $sessionsJson.data[0].id

# ===== Call 3: Availability =====
$availUrl = "$baseUrl/catalog-api/v1/sessions/$firstSessionId/availability"
$availCurl = Build-Curl -Method 'GET' -Url $availUrl `
    -Headers ([ordered]@{ Authorization = "Bearer $REDACTED" }) -BodyForm $null

$availResp = Invoke-WebRequest -Uri $availUrl -Method Get `
    -Headers @{ Authorization = "Bearer $token" } -UseBasicParsing
$availStatus = [int]$availResp.StatusCode
$availJson = $availResp.Content | ConvertFrom-Json
$availRespBody = $availJson | ConvertTo-Json -Depth 10

# Truncate availability if too large
if ($availRespBody.Length -gt 8000) {
    $availTrunc = [pscustomobject][ordered]@{
        id           = $availJson.id
        name         = $availJson.name
        availability = $availJson.availability
        price_types  = $availJson.price_types
        sectors      = if ($availJson.sectors) { @($availJson.sectors[0]) + @('... (further sectors truncated)') } else { $null }
    }
    $availRespBody = $availTrunc | ConvertTo-Json -Depth 10
    $availTruncNote = "Sectors array truncated for readability."
} else {
    $availTruncNote = $null
}

# ===== Build HTML =====
$tpl = @'
<!DOCTYPE html>
<html lang="es">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>ONEBOX API - Reference</title>
<style>
:root {
    --bg: #0d1117;
    --card: #161b22;
    --code: #0a0e14;
    --border: #30363d;
    --text: #c9d1d9;
    --muted: #8b949e;
    --dim: #6e7681;
    --accent: #7AB1D9;
    --green: #3fb950;
    --orange: #f0883e;
    --blue: #58a6ff;
    --yellow: #f2cc60;
    --red: #f85149;
    --purple: #d2a8ff;
}
*, *::before, *::after { box-sizing: border-box; }
body {
    margin: 0;
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", system-ui, sans-serif;
    color: var(--text);
    background: var(--bg);
    line-height: 1.6;
}
.topbar {
    border-bottom: 1px solid var(--border);
    padding: 1rem 2rem;
    background: var(--card);
}
.topbar h1 {
    margin: 0;
    font-size: 1.25rem;
    font-weight: 600;
}
.topbar h1 .accent { color: var(--accent); }
.topbar .subtitle {
    margin: 0.25rem 0 0;
    color: var(--muted);
    font-size: 0.85rem;
}
.container {
    max-width: 1280px;
    margin: 0 auto;
    padding: 2rem;
    display: grid;
    grid-template-columns: 220px 1fr;
    gap: 2.5rem;
}
.sidebar {
    position: sticky;
    top: 1.5rem;
    align-self: start;
}
.sidebar h3 {
    color: var(--muted);
    text-transform: uppercase;
    font-size: 0.7rem;
    letter-spacing: 0.08em;
    margin: 0 0 0.5rem;
    font-weight: 600;
}
.sidebar nav a {
    display: block;
    color: var(--text);
    text-decoration: none;
    padding: 0.45rem 0;
    font-size: 0.9rem;
    border-bottom: 1px solid var(--border);
    transition: color 0.15s;
}
.sidebar nav a:hover { color: var(--accent); }
.notice {
    background: rgba(122,177,217,0.08);
    border-left: 3px solid var(--accent);
    padding: 0.85rem 1rem;
    margin: 0 0 2.5rem;
    border-radius: 0 4px 4px 0;
    font-size: 0.88rem;
}
.notice strong { color: var(--accent); }
.endpoint {
    margin: 0 0 4rem;
    padding-bottom: 3rem;
    border-bottom: 1px solid var(--border);
}
.endpoint:last-child { border-bottom: none; }
.endpoint-meta {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    margin-bottom: 0.4rem;
    flex-wrap: wrap;
}
.method {
    display: inline-block;
    padding: 0.2rem 0.6rem;
    border-radius: 4px;
    font-size: 0.72rem;
    font-weight: 700;
    letter-spacing: 0.05em;
    font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
}
.method-post { background: rgba(240,136,62,0.13); color: var(--orange); border: 1px solid rgba(240,136,62,0.4); }
.method-get  { background: rgba(63,185,80,0.13);  color: var(--green);  border: 1px solid rgba(63,185,80,0.4); }
.endpoint-path {
    font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
    color: var(--text);
    font-size: 0.92rem;
    background: var(--code);
    padding: 0.25rem 0.55rem;
    border-radius: 4px;
    border: 1px solid var(--border);
    word-break: break-all;
}
.endpoint h2 {
    margin: 0.5rem 0 0.5rem;
    font-size: 1.5rem;
    font-weight: 600;
}
.endpoint > p.desc {
    color: var(--muted);
    margin: 0 0 1.5rem;
    max-width: 720px;
}
.params {
    margin: 1.5rem 0;
}
.params h3 {
    color: var(--muted);
    font-size: 0.7rem;
    text-transform: uppercase;
    letter-spacing: 0.08em;
    font-weight: 600;
    margin: 0 0 0.6rem;
}
.params table {
    width: 100%;
    border-collapse: collapse;
    background: var(--card);
    border: 1px solid var(--border);
    border-radius: 6px;
    overflow: hidden;
    font-size: 0.88rem;
}
.params th, .params td {
    padding: 0.6rem 0.85rem;
    text-align: left;
    border-bottom: 1px solid var(--border);
    vertical-align: top;
}
.params tr:last-child td { border-bottom: none; }
.params th {
    color: var(--muted);
    font-weight: 600;
    text-transform: uppercase;
    font-size: 0.68rem;
    letter-spacing: 0.06em;
    background: rgba(255,255,255,0.02);
}
.params .pname { font-family: ui-monospace, monospace; color: var(--accent); white-space: nowrap; }
.params .ptype { font-family: ui-monospace, monospace; color: var(--purple); font-size: 0.83rem; white-space: nowrap; }
.params .preq  { color: var(--orange); font-size: 0.72rem; text-transform: uppercase; letter-spacing: 0.04em; }
.pair {
    display: grid;
    grid-template-columns: 1fr 1fr;
    gap: 1rem;
    margin-top: 1.5rem;
}
.pane {
    background: var(--card);
    border: 1px solid var(--border);
    border-radius: 6px;
    overflow: hidden;
    display: flex;
    flex-direction: column;
}
.pane-header {
    padding: 0.55rem 0.95rem;
    border-bottom: 1px solid var(--border);
    font-size: 0.72rem;
    text-transform: uppercase;
    letter-spacing: 0.07em;
    color: var(--muted);
    font-weight: 600;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 0.5rem;
}
.status {
    display: inline-block;
    padding: 0.15rem 0.5rem;
    border-radius: 3px;
    font-size: 0.7rem;
    font-weight: 700;
    font-family: ui-monospace, monospace;
    text-transform: none;
    letter-spacing: 0;
}
.status-2xx { background: rgba(63,185,80,0.15); color: var(--green); }
.status-4xx, .status-5xx { background: rgba(248,81,73,0.15); color: var(--red); }
.pane pre {
    margin: 0;
    padding: 1rem;
    background: var(--code);
    font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
    font-size: 0.83rem;
    line-height: 1.55;
    overflow-x: auto;
    white-space: pre;
    flex: 1;
    color: var(--text);
}
.trunc-note {
    color: var(--dim);
    font-style: italic;
    font-size: 0.8rem;
    padding: 0.4rem 1rem;
    background: var(--code);
    border-top: 1px solid var(--border);
}
.json-key     { color: var(--blue); }
.json-string  { color: var(--yellow); }
.json-number  { color: var(--purple); }
.json-literal { color: var(--orange); }
.bash-cmd     { color: var(--green); font-weight: 600; }
.bash-flag    { color: var(--blue); }
.bash-string  { color: var(--yellow); }
.bash-url     { color: var(--accent); }
.redacted     { color: var(--red); font-weight: 600; }
@media (max-width: 880px) {
    .container { grid-template-columns: 1fr; padding: 1rem; gap: 1rem; }
    .sidebar { position: static; }
    .pair { grid-template-columns: 1fr; }
    .pane pre { font-size: 0.78rem; }
}
</style>
</head>
<body>
<div class="topbar">
    <h1><span class="accent">ONEBOX</span> API &middot; Reference</h1>
    <p class="subtitle">RC Celta Avisame project &middot; the three calls we use end-to-end</p>
</div>
<div class="container">
    <aside class="sidebar">
        <h3>Endpoints</h3>
        <nav>
            <a href="#auth">1. Authentication</a>
            <a href="#sessions">2. List sessions</a>
            <a href="#availability">3. Seat availability</a>
        </nav>
    </aside>
    <main>
        <p class="notice"><strong>Note.</strong> Every example below is a live captured call. All real secrets (<code>client_secret</code>, <code>access_token</code>, <code>jti</code>, <code>authInfo</code>) have been replaced with <span class="redacted">***REDACTED***</span> so this page is safe to share.</p>

        <section id="auth" class="endpoint">
            <div class="endpoint-meta">
                <span class="method method-post">POST</span>
                <code class="endpoint-path">__AUTH_URL__</code>
            </div>
            <h2>1. Authentication</h2>
            <p class="desc">Exchange the channel's client credentials for an OAuth2 bearer access token. The token expires in 12 hours and must be sent on every subsequent call as <code>Authorization: Bearer &#123;token&#125;</code>. Cache it; do not ask for a new token on every request.</p>

            <div class="params">
                <h3>Body parameters (form-urlencoded)</h3>
                <table>
                    <thead><tr><th>Name</th><th>Type</th><th>Required</th><th>Description</th></tr></thead>
                    <tbody>
                        <tr><td class="pname">grant_type</td><td class="ptype">string</td><td class="preq">required</td><td>Always <code>client_credentials</code>.</td></tr>
                        <tr><td class="pname">channel_id</td><td class="ptype">string</td><td class="preq">required</td><td>Tenant identifier provided by ONEBOX.</td></tr>
                        <tr><td class="pname">client_id</td><td class="ptype">string</td><td class="preq">required</td><td>OAuth client name. For this project: <code>seller-channel-client</code>.</td></tr>
                        <tr><td class="pname">client_secret</td><td class="ptype">string</td><td class="preq">required</td><td>Client secret. Stored in <code>.env</code>, never committed.</td></tr>
                    </tbody>
                </table>
            </div>

            <div class="pair">
                <div class="pane">
                    <div class="pane-header"><span>Request</span></div>
                    <pre><code class="lang-bash">__AUTH_CURL__</code></pre>
                </div>
                <div class="pane">
                    <div class="pane-header"><span>Response</span><span class="status status-2xx">__AUTH_STATUS__</span></div>
                    <pre><code class="lang-json">__AUTH_RESP__</code></pre>
                </div>
            </div>
        </section>

        <section id="sessions" class="endpoint">
            <div class="endpoint-meta">
                <span class="method method-get">GET</span>
                <code class="endpoint-path">__SESSIONS_URL__</code>
            </div>
            <h2>2. List sessions</h2>
            <p class="desc">Returns every session (match) configured on the channel: venue, date, price range, sale flags, and per-price-type seat availability inline. Used by <code>generate-sessions-cards.ps1</code> to populate the cards page; also the source of truth for the Mailchimp signup form's grada dropdown.</p>

            <div class="params">
                <h3>Headers</h3>
                <table>
                    <thead><tr><th>Name</th><th>Required</th><th>Description</th></tr></thead>
                    <tbody>
                        <tr><td class="pname">Authorization</td><td class="preq">required</td><td><code>Bearer &#123;access_token&#125;</code> from call 1.</td></tr>
                    </tbody>
                </table>
            </div>

            <div class="pair">
                <div class="pane">
                    <div class="pane-header"><span>Request</span></div>
                    <pre><code class="lang-bash">__SESSIONS_CURL__</code></pre>
                </div>
                <div class="pane">
                    <div class="pane-header"><span>Response</span><span class="status status-2xx">__SESSIONS_STATUS__</span></div>
                    <pre><code class="lang-json">__SESSIONS_RESP__</code></pre>
                    <div class="trunc-note">__SESSIONS_TRUNC_NOTE__</div>
                </div>
            </div>
        </section>

        <section id="availability" class="endpoint">
            <div class="endpoint-meta">
                <span class="method method-get">GET</span>
                <code class="endpoint-path">__AVAIL_URL_DISPLAY__</code>
            </div>
            <h2>3. Seat availability</h2>
            <p class="desc">Granular per-sector (per-grada) availability for a single session. Use this when the alert workflow needs to verify that a particular grada (e.g. "Marcador") still has free seats before triggering a Mailchimp campaign for fans subscribed to that grada.</p>

            <div class="params">
                <h3>Path parameters</h3>
                <table>
                    <thead><tr><th>Name</th><th>Type</th><th>Required</th><th>Description</th></tr></thead>
                    <tbody>
                        <tr><td class="pname">sessionId</td><td class="ptype">integer</td><td class="preq">required</td><td>Session ID from call 2 (<code>data[].id</code>).</td></tr>
                    </tbody>
                </table>
                <h3 style="margin-top:1.25rem">Headers</h3>
                <table>
                    <thead><tr><th>Name</th><th>Required</th><th>Description</th></tr></thead>
                    <tbody>
                        <tr><td class="pname">Authorization</td><td class="preq">required</td><td><code>Bearer &#123;access_token&#125;</code> from call 1.</td></tr>
                    </tbody>
                </table>
            </div>

            <div class="pair">
                <div class="pane">
                    <div class="pane-header"><span>Request</span></div>
                    <pre><code class="lang-bash">__AVAIL_CURL__</code></pre>
                </div>
                <div class="pane">
                    <div class="pane-header"><span>Response</span><span class="status status-2xx">__AVAIL_STATUS__</span></div>
                    <pre><code class="lang-json">__AVAIL_RESP__</code></pre>
                    <div class="trunc-note">__AVAIL_TRUNC_NOTE__</div>
                </div>
            </div>
        </section>
    </main>
</div>

<script>
function highlightJson(el) {
    const text = el.textContent;
    const escaped = text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    const highlighted = escaped.replace(
        /("(?:\\.|[^"\\])*"\s*:)|("(?:\\.|[^"\\])*")|(\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b)|(\btrue\b|\bfalse\b|\bnull\b)/g,
        function(m, key, str, num, lit) {
            if (key) return '<span class="json-key">' + key + '</span>';
            if (str) {
                if (m.indexOf('***REDACTED***') !== -1) {
                    return '<span class="json-string redacted">' + m + '</span>';
                }
                return '<span class="json-string">' + str + '</span>';
            }
            if (num) return '<span class="json-number">' + num + '</span>';
            if (lit) return '<span class="json-literal">' + lit + '</span>';
            return m;
        }
    );
    el.innerHTML = highlighted;
}
function highlightBash(el) {
    let text = el.textContent;
    text = text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    text = text.replace(/('[^']*')/g, function(m) {
        if (m.indexOf('***REDACTED***') !== -1) {
            return '<span class="bash-string redacted">' + m + '</span>';
        }
        return '<span class="bash-string">' + m + '</span>';
    });
    text = text.replace(/(^|\s)(curl)(\s)/g, '$1<span class="bash-cmd">$2</span>$3');
    text = text.replace(/(\s)(-{1,2}[A-Za-z][\w-]*)/g, '$1<span class="bash-flag">$2</span>');
    el.innerHTML = text;
}
document.querySelectorAll('code.lang-json').forEach(highlightJson);
document.querySelectorAll('code.lang-bash').forEach(highlightBash);
document.querySelectorAll('.trunc-note').forEach(function(el) {
    if (!el.textContent.trim()) el.style.display = 'none';
});
</script>
</body>
</html>
'@

$tpl = $tpl.Replace('__AUTH_URL__',          (Encode-HtmlText $authUrl))
$tpl = $tpl.Replace('__AUTH_CURL__',         (Encode-HtmlText $authCurl))
$tpl = $tpl.Replace('__AUTH_STATUS__',       "$authStatus OK")
$tpl = $tpl.Replace('__AUTH_RESP__',         (Encode-HtmlText $authRespBody))

$tpl = $tpl.Replace('__SESSIONS_URL__',      (Encode-HtmlText $sessionsUrl))
$tpl = $tpl.Replace('__SESSIONS_CURL__',     (Encode-HtmlText $sessionsCurl))
$tpl = $tpl.Replace('__SESSIONS_STATUS__',   "$sessionsStatus OK")
$tpl = $tpl.Replace('__SESSIONS_RESP__',     (Encode-HtmlText $sessionsRespBody))
$tpl = $tpl.Replace('__SESSIONS_TRUNC_NOTE__', (Encode-HtmlText $sessionsTruncNote))

$availDisplayPath = "$baseUrl/catalog-api/v1/sessions/{sessionId}/availability"
$tpl = $tpl.Replace('__AVAIL_URL_DISPLAY__', (Encode-HtmlText $availDisplayPath))
$tpl = $tpl.Replace('__AVAIL_CURL__',        (Encode-HtmlText $availCurl))
$tpl = $tpl.Replace('__AVAIL_STATUS__',      "$availStatus OK")
$tpl = $tpl.Replace('__AVAIL_RESP__',        (Encode-HtmlText $availRespBody))
$tpl = $tpl.Replace('__AVAIL_TRUNC_NOTE__',  (Encode-HtmlText $availTruncNote))

$utf8NoBom = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($OutFile, $tpl, $utf8NoBom)

Write-Host "Wrote $OutFile"
Write-Host "Calls captured: auth($authStatus), sessions($sessionsStatus, $sessionsTotal total), availability($availStatus, sessionId=$firstSessionId)"
