param(
    [string]$EnvFile = (Join-Path $PSScriptRoot '.env'),
    [string]$OutFile = (Join-Path $PSScriptRoot 'sessions.json')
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

$sessionsResp = Invoke-RestMethod -Uri "$baseUrl/catalog-api/v1/sessions" -Method Get `
    -Headers @{ Authorization = "Bearer $token" }

function Get-Localized {
    param($Obj, [string[]]$Prefer = @('es-ES', 'en-US', 'ca-ES'))
    if ($null -eq $Obj) { return $null }
    foreach ($key in $Prefer) {
        $prop = $Obj.PSObject.Properties[$key]
        if ($prop -and $prop.Value) { return $prop.Value }
    }
    foreach ($prop in $Obj.PSObject.Properties) {
        if ($prop.Value) { return $prop.Value }
    }
    return $null
}

function Get-SessionImage {
    param($Session)
    if ($Session.images.landscape -and $Session.images.landscape.Count -gt 0) {
        $img = Get-Localized -Obj $Session.images.landscape[0]
        if ($img) { return $img }
    }
    if ($Session.event.images.main) {
        $img = Get-Localized -Obj $Session.event.images.main
        if ($img) { return $img }
    }
    if ($Session.event.images.landscape -and $Session.event.images.landscape.Count -gt 0) {
        $img = Get-Localized -Obj $Session.event.images.landscape[0]
        if ($img) { return $img }
    }
    if ($Session.venue.image) { return $Session.venue.image }
    return $null
}

$cards = @()
foreach ($s in $sessionsResp.data) {
    $title = Get-Localized -Obj $s.event.texts.title
    if (-not $title) { $title = $s.event.name }
    if (-not $title) { $title = $s.name }

    $subtitle = $null
    if ($s.name -and $s.name -ne $title) { $subtitle = $s.name }

    $totalSeats = 0
    $availSeats = 0
    if ($s.availability.price_types) {
        foreach ($pt in $s.availability.price_types) {
            if ($pt.availability.total)     { $totalSeats += [int]$pt.availability.total }
            if ($pt.availability.available) { $availSeats += [int]$pt.availability.available }
        }
    }

    $cards += [pscustomobject][ordered]@{
        id             = $s.id
        title          = $title
        subtitle       = $subtitle
        image          = Get-SessionImage -Session $s
        venue          = $s.venue.name
        city           = $s.venue.location.city
        date           = $s.date.start
        priceMin       = $s.price.min.value
        priceMax       = $s.price.max.value
        seatsTotal     = $totalSeats
        seatsAvailable = $availSeats
        soldOut        = [bool]$s.sold_out
        forSale        = [bool]$s.for_sale
        onSale         = [bool]$s.on_sale
    }
}

$json = ConvertTo-Json -InputObject @($cards) -Depth 6
$utf8NoBom = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($OutFile, $json, $utf8NoBom)

Write-Host "Wrote $($cards.Count) sessions to $OutFile"
