$ErrorActionPreference = 'Stop'
$p = Join-Path $PSScriptRoot 'build-ipa-github.ps1'
$t = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8)
$null = [ScriptBlock]::Create($t)
[IO.File]::WriteAllText($p, $t, (New-Object System.Text.UTF8Encoding($true)))
$b = [IO.File]::ReadAllBytes($p)
Write-Host ("PS-SYNTAX-OK  BOM={0:X2}{1:X2}{2:X2} size={3}" -f $b[0], $b[1], $b[2], $b.Length)

# Проверка, что Device Flow доступен из PowerShell
$r = Invoke-RestMethod -Method POST -Uri 'https://github.com/login/device/code' `
    -Headers @{ 'Accept' = 'application/json'; 'User-Agent' = 'MKontakte-Build-Script' } `
    -ContentType 'application/x-www-form-urlencoded' `
    -Body @{ client_id = '178c6fc778ccc68e1d6a'; scope = 'repo workflow' }
Write-Host ("DEVICE-FLOW-OK code={0} uri={1} interval={2} expires={3}" -f $r.user_code, $r.verification_uri, $r.interval, $r.expires_in)
