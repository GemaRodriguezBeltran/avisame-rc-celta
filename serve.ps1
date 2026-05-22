param(
    [int]$Port = 8080,
    [string]$Root = $PSScriptRoot
)

$mime = @{
    '.html' = 'text/html; charset=utf-8'
    '.htm'  = 'text/html; charset=utf-8'
    '.css'  = 'text/css; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'
    '.png'  = 'image/png'
    '.jpg'  = 'image/jpeg'
    '.jpeg' = 'image/jpeg'
    '.gif'  = 'image/gif'
    '.svg'  = 'image/svg+xml'
    '.ico'  = 'image/x-icon'
    '.webp' = 'image/webp'
    '.txt'  = 'text/plain; charset=utf-8'
    '.woff' = 'font/woff'
    '.woff2'= 'font/woff2'
}

$listener = New-Object System.Net.HttpListener
$prefix = "http://localhost:$Port/"
$listener.Prefixes.Add($prefix)
$listener.Start()

Write-Host "Serving '$Root' at $prefix"
Write-Host "Open: ${prefix}landing.html"
Write-Host "Press Ctrl+C to stop."

try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        $req = $context.Request
        $res = $context.Response

        $relPath = [System.Uri]::UnescapeDataString($req.Url.AbsolutePath).TrimStart('/')
        if ([string]::IsNullOrEmpty($relPath)) { $relPath = 'landing.html' }

        $fullPath = Join-Path $Root $relPath
        $resolved = $null
        try { $resolved = (Resolve-Path -LiteralPath $fullPath -ErrorAction Stop).Path } catch {}

        $rootResolved = (Resolve-Path -LiteralPath $Root).Path

        if ($resolved -and $resolved.StartsWith($rootResolved, [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $resolved -PathType Leaf)) {
            $ext = [System.IO.Path]::GetExtension($resolved).ToLower()
            $contentType = if ($mime.ContainsKey($ext)) { $mime[$ext] } else { 'application/octet-stream' }
            $bytes = [System.IO.File]::ReadAllBytes($resolved)
            $res.ContentType = $contentType
            $res.ContentLength64 = $bytes.Length
            $res.StatusCode = 200
            $res.OutputStream.Write($bytes, 0, $bytes.Length)
            Write-Host "200 $($req.HttpMethod) $($req.Url.AbsolutePath)"
        }
        else {
            $body = [System.Text.Encoding]::UTF8.GetBytes("404 Not Found: $relPath")
            $res.StatusCode = 404
            $res.ContentType = 'text/plain; charset=utf-8'
            $res.ContentLength64 = $body.Length
            $res.OutputStream.Write($body, 0, $body.Length)
            Write-Host "404 $($req.HttpMethod) $($req.Url.AbsolutePath)"
        }

        $res.OutputStream.Close()
    }
}
finally {
    $listener.Stop()
    $listener.Close()
}
