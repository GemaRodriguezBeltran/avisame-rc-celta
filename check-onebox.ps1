param(
    [string]$EnvFile = (Join-Path $PSScriptRoot '.env')
)

if (-not (Test-Path -LiteralPath $EnvFile)) {
    Write-Host "ERROR: .env file not found at $EnvFile"
    exit 1
}

$config = @{}
foreach ($line in Get-Content -LiteralPath $EnvFile) {
    if ($line -match '^\s*([A-Z_][A-Z0-9_]*)\s*=\s*(.*?)\s*$') {
        $config[$matches[1]] = $matches[2]
    }
}

$baseUrl   = $config['ONEBOX_BASE_URL']
$clientId  = $config['ONEBOX_CLIENT_ID']
$secret    = $config['ONEBOX_CLIENT_SECRET']
$channelId = $config['ONEBOX_CHANNEL_ID']

$missing = @()
if (-not $baseUrl)   { $missing += 'ONEBOX_BASE_URL' }
if (-not $clientId)  { $missing += 'ONEBOX_CLIENT_ID' }
if (-not $secret)    { $missing += 'ONEBOX_CLIENT_SECRET' }
if (-not $channelId) { $missing += 'ONEBOX_CHANNEL_ID' }
if ($missing.Count -gt 0) {
    Write-Host "ERROR: Missing required keys in .env: $($missing -join ', ')"
    exit 1
}

$baseUrl = $baseUrl.TrimEnd('/')

$maskedSecret = if ($secret.Length -gt 8) {
    $secret.Substring(0,4) + '...' + $secret.Substring($secret.Length - 4)
} else { '***' }

function Invoke-OneboxCall {
    param(
        [string]$Uri,
        [string]$Method,
        [hashtable]$Headers,
        $Body,
        [string]$ContentType
    )

    $reqArgs = @{
        Uri             = $Uri
        Method          = $Method
        UseBasicParsing = $true
    }
    if ($Headers)     { $reqArgs.Headers = $Headers }
    if ($Body)        { $reqArgs.Body = $Body }
    if ($ContentType) { $reqArgs.ContentType = $ContentType }

    try {
        $response = Invoke-WebRequest @reqArgs
        return [pscustomobject]@{
            StatusCode = [int]$response.StatusCode
            Body       = $response.Content
            Error      = $null
        }
    } catch {
        $resp = $_.Exception.Response
        if ($null -ne $resp) {
            $status = [int]$resp.StatusCode
            $body = $null
            try {
                $stream = $resp.GetResponseStream()
                if ($stream.CanSeek) { $stream.Position = 0 }
                $reader = New-Object System.IO.StreamReader($stream)
                $body = $reader.ReadToEnd()
                $reader.Close()
            } catch {
                $body = "(could not read response body)"
            }
            return [pscustomobject]@{ StatusCode = $status; Body = $body; Error = $null }
        }
        return [pscustomobject]@{ StatusCode = $null; Body = $null; Error = $_.Exception.Message }
    }
}

function Show-Body {
    param([string]$Body, [int]$MaxChars = 3000)
    if (-not $Body) { Write-Host "(empty body)"; return }
    $pretty = $Body
    try {
        $parsed = $Body | ConvertFrom-Json -ErrorAction Stop
        $pretty = $parsed | ConvertTo-Json -Depth 8
    } catch { }
    if ($pretty.Length -gt $MaxChars) {
        Write-Host $pretty.Substring(0, $MaxChars)
        Write-Host ""
        Write-Host "... (truncated, total $($pretty.Length) chars)"
    } else {
        Write-Host $pretty
    }
}

# ===== Step 1: token =====
$tokenUrl = "$baseUrl/oauth/token"
Write-Host "===== Step 1: POST $tokenUrl ====="
Write-Host "  channel_id    : $channelId"
Write-Host "  client_id     : $clientId"
Write-Host "  client_secret : $maskedSecret"
Write-Host ""

$tokenResult = Invoke-OneboxCall -Uri $tokenUrl -Method Post `
    -ContentType 'application/x-www-form-urlencoded' `
    -Body @{
        grant_type    = 'client_credentials'
        channel_id    = $channelId
        client_id     = $clientId
        client_secret = $secret
    }

if ($tokenResult.Error) {
    Write-Host "Network error: $($tokenResult.Error)"
    exit 2
}

Write-Host "HTTP $($tokenResult.StatusCode)"
Write-Host "----- Token response -----"
Show-Body -Body $tokenResult.Body
Write-Host "--------------------------"
Write-Host ""

if ($tokenResult.StatusCode -ne 200) {
    Write-Host "FAIL: ONEBOX rejected the credentials at /oauth/token (HTTP $($tokenResult.StatusCode))."
    exit 1
}

$tokenJson = $tokenResult.Body | ConvertFrom-Json
$accessToken = $tokenJson.access_token
if (-not $accessToken) {
    Write-Host "FAIL: 200 from /oauth/token but no access_token field in response."
    exit 1
}

$maskedToken = $accessToken.Substring(0, [Math]::Min(8, $accessToken.Length)) + '...'
Write-Host "OK: got access_token ($maskedToken). type=$($tokenJson.token_type), expires_in=$($tokenJson.expires_in)"
Write-Host ""

# ===== Step 2: sessions =====
$sessionsUrl = "$baseUrl/catalog-api/v1/sessions"
Write-Host "===== Step 2: GET $sessionsUrl ====="
Write-Host "  Authorization: Bearer $maskedToken"
Write-Host ""

$sessResult = Invoke-OneboxCall -Uri $sessionsUrl -Method Get `
    -Headers @{ Authorization = "Bearer $accessToken" }

if ($sessResult.Error) {
    Write-Host "Network error: $($sessResult.Error)"
    exit 2
}

Write-Host "HTTP $($sessResult.StatusCode)"
Write-Host "----- Sessions response -----"
Show-Body -Body $sessResult.Body
Write-Host "-----------------------------"
Write-Host ""

if ($sessResult.StatusCode -eq 200) {
    $count = '?'
    try {
        $sessions = $sessResult.Body | ConvertFrom-Json
        if ($sessions -is [System.Array]) {
            $count = $sessions.Count
        } elseif ($sessions.sessions) {
            $count = $sessions.sessions.Count
        } elseif ($sessions.data) {
            $count = $sessions.data.Count
        }
    } catch { }
    Write-Host "OK: token works against /catalog-api/v1/sessions. Sessions returned: $count."
} else {
    Write-Host "PARTIAL: token was issued but /sessions returned HTTP $($sessResult.StatusCode)."
}
