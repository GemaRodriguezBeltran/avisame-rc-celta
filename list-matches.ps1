param(
    [string]$EnvFile = (Join-Path $PSScriptRoot '.env')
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

$tokenResp = Invoke-RestMethod -Uri "$baseUrl/oauth/token" -Method Post `
    -ContentType 'application/x-www-form-urlencoded' `
    -Body @{
        grant_type    = 'client_credentials'
        channel_id    = $channelId
        client_id     = $clientId
        client_secret = $secret
    }
$token = $tokenResp.access_token

$sessions = Invoke-RestMethod -Uri "$baseUrl/catalog-api/v1/sessions" -Method Get `
    -Headers @{ Authorization = "Bearer $token" }

$total    = $sessions.metadata.total
$returned = @($sessions.data).Count
$first    = $sessions.data[0]

Write-Host "Channel    : $channelId"
Write-Host "Total      : $total"
Write-Host "Returned   : $returned (this page)"
Write-Host "First name : $($first.name)"

if ($total -gt $returned) {
    Write-Host ""
    Write-Host "NOTE: $total total but only $returned in this page. Pagination needed for the full list."
}
