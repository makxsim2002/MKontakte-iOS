<#
.SYNOPSIS
    Собирает MKontakte-iOS.ipa через GitHub Actions (macOS-раннер) и скачивает готовый файл.

.DESCRIPTION
    Скрипт делает всё автоматически:
      1. Проверяет токен GitHub.
      2. Создаёт (или использует существующий) репозиторий.
      3. Загружает исходники проекта одним коммитом.
      4. Запускает workflow "Build iOS IPA (MKontakte)".
      5. Ждёт окончания сборки и скачивает артефакт.
      6. Кладёт MKontakte-iOS.ipa рядом со скриптом.

.PARAMETER Token
    GitHub-токен (classic: scopes repo + workflow). Если не указан, берётся из $env:GITHUB_TOKEN.

.PARAMETER RepoName
    Имя репозитория (по умолчанию MKontakte-iOS).

.PARAMETER Private
    Создать приватный репозиторий.

.EXAMPLE
    .\build-ipa-github.ps1 -Token ghp_xxxxxxxxxxxx

.EXAMPLE
    $env:GITHUB_TOKEN = "ghp_xxxxxxxxxxxx"; .\build-ipa-github.ps1 -Private
#>
[CmdletBinding()]
param(
    [string]$Token = $env:GITHUB_TOKEN,
    [string]$RepoName = "MKontakte-iOS",
    [switch]$Private,
    [int]$TimeoutMinutes = 40
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$ApiBase = "https://api.github.com"
$Root = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$WorkflowFile = ".github/workflows/build-ios-ipa.yml"

if ([string]::IsNullOrWhiteSpace($Token)) {
    Write-Host "ОШИБКА: не задан токен GitHub." -ForegroundColor Red
    Write-Host "Получите токен: https://github.com/settings/tokens (scopes: repo, workflow)"
    Write-Host "Затем: .\build-ipa-github.ps1 -Token <ВАШ_ТОКЕН>"
    exit 1
}

function Invoke-GitHub {
    param(
        [string]$Method = "GET",
        [string]$Uri,
        [string]$Body,
        [switch]$AllowNotFound
    )
    $headers = @{
        "Authorization"        = "Bearer $Token"
        "Accept"               = "application/vnd.github+json"
        "User-Agent"           = "MKontakte-Build-Script"
        "X-GitHub-Api-Version" = "2022-11-28"
    }
    try {
        if ($null -ne $Body -and $Body -ne "") {
            return Invoke-RestMethod -Method $Method -Uri $Uri -Headers $headers -Body $Body -ContentType "application/json; charset=utf-8"
        }
        return Invoke-RestMethod -Method $Method -Uri $Uri -Headers $headers
    }
    catch {
        $status = $null
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
        if ($AllowNotFound -and ($status -eq 404 -or $status -eq 409)) { return $null }
        $msg = $_.Exception.Message
        try {
            $reader = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream())
            $detail = $reader.ReadToEnd()
            if ($detail) { $msg = "$msg`n$detail" }
        } catch { }
        throw "GitHub API $Method $Uri -> HTTP $status`n$msg"
    }
}

Write-Host "== 1/6 Проверка токена ==" -ForegroundColor Cyan
$me = Invoke-GitHub -Uri "$ApiBase/user"
$owner = $me.login
Write-Host "   Аккаунт: $owner"

Write-Host "== 2/6 Репозиторий $owner/$RepoName ==" -ForegroundColor Cyan
$repo = Invoke-GitHub -Uri "$ApiBase/repos/$owner/$RepoName" -AllowNotFound
if (-not $repo) {
    $createBody = '{"name":"' + $RepoName + '","private":' + ([bool]$Private).ToString().ToLower() + ',"auto_init":false,"description":"MKontakte iOS IPA builder"}'
    $repo = Invoke-GitHub -Method POST -Uri "$ApiBase/user/repos" -Body $createBody
    Write-Host "   Создан новый репозиторий."
} else {
    Write-Host "   Репозиторий уже существует, обновляю файлы."
}

Write-Host "== 3/6 Загрузка файлов проекта ==" -ForegroundColor Cyan
$skipRoots = @(".git", "artifacts", "ipa_out", "ipa_out_artifacts", "build", "DerivedData")
$files = @()
foreach ($f in Get-ChildItem -Path $Root -Recurse -File -Force) {
    $rel = $f.FullName.Substring($Root.Length).TrimStart('\', '/') -replace '\\', '/'
    $seg0 = $rel.Split('/')[0]
    if ($skipRoots -contains $seg0) { continue }
    if ($rel -like "*.ipa" -or $rel -like "*.zip") { continue }
    if ($f.Name -eq "build-ipa-github.ps1") { continue }
    $files += [pscustomobject]@{ Rel = $rel; Full = $f.FullName }
}
if ($files.Count -eq 0) { throw "В папке проекта не найдено файлов для загрузки: $Root" }

$entries = @()
foreach ($f in $files) {
    $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($f.Full))
    $blobBody = '{"content":"' + $b64 + '","encoding":"base64"}'
    $blob = Invoke-GitHub -Method POST -Uri "$ApiBase/repos/$owner/$RepoName/git/blobs" -Body $blobBody
    $entries += [pscustomobject]@{ Path = $f.Rel; Sha = $blob.sha }
    Write-Host "   + $($f.Rel)"
}

$ref = Invoke-GitHub -Uri "$ApiBase/repos/$owner/$RepoName/git/ref/heads/main" -AllowNotFound
$treeJson = ($entries | ForEach-Object {
    '{"path":"' + $_.Path + '","mode":"100644","type":"blob","sha":"' + $_.Sha + '"}'
}) -join ','

if ($ref) {
    $parentCommit = Invoke-GitHub -Uri "$ApiBase/repos/$owner/$RepoName/git/commits/$($ref.object.sha)"
    $treeBody = '{"base_tree":"' + $parentCommit.tree.sha + '","tree":[' + $treeJson + ']}'
} else {
    $treeBody = '{"tree":[' + $treeJson + ']}'
}
$tree = Invoke-GitHub -Method POST -Uri "$ApiBase/repos/$owner/$RepoName/git/trees" -Body $treeBody

$message = "MKontakte iOS build: $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
if ($ref) {
    $commitBody = '{"message":"' + $message + '","tree":"' + $tree.sha + '","parents":["' + $ref.object.sha + '"]}'
} else {
    $commitBody = '{"message":"' + $message + '","tree":"' + $tree.sha + '","parents":[]}'
}
$commit = Invoke-GitHub -Method POST -Uri "$ApiBase/repos/$owner/$RepoName/git/commits" -Body $commitBody

if ($ref) {
    $patchBody = '{"sha":"' + $commit.sha + '","force":true}'
    Invoke-GitHub -Method PATCH -Uri "$ApiBase/repos/$owner/$RepoName/git/refs/heads/main" -Body $patchBody | Out-Null
} else {
    $newRefBody = '{"ref":"refs/heads/main","sha":"' + $commit.sha + '"}'
    Invoke-GitHub -Method POST -Uri "$ApiBase/repos/$owner/$RepoName/git/refs" -Body $newRefBody | Out-Null
}
Write-Host "   Коммит: $($commit.sha.Substring(0,7))"

Write-Host "== 4/6 Запуск сборки ==" -ForegroundColor Cyan
Start-Sleep -Seconds 6
$dispatchBody = '{"ref":"main"}'
$dispatched = $false
for ($i = 1; $i -le 10; $i++) {
    try {
        Invoke-GitHub -Method POST -Uri "$ApiBase/repos/$owner/$RepoName/actions/workflows/build-ios-ipa.yml/dispatches" -Body $dispatchBody | Out-Null
        $dispatched = $true
        break
    } catch {
        if ($i -eq 10) { throw }
        Write-Host "   Workflow ещё индексируется, повтор через 6 с ($i/10)..."
        Start-Sleep -Seconds 6
    }
}
if (-not $dispatched) { throw "Не удалось запустить workflow." }
$startedAt = (Get-Date).ToUniversalTime().AddMinutes(-2)

Write-Host "== 5/6 Ожидание сборки (до $TimeoutMinutes мин) ==" -ForegroundColor Cyan
$run = $null
$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
$lastStatus = ""
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 10
    $runs = Invoke-GitHub -Uri "$ApiBase/repos/$owner/$RepoName/actions/runs?event=workflow_dispatch&per_page=10"
    $cand = $runs.workflow_runs |
        Where-Object { $_.path -eq $WorkflowFile -and ([datetime]$_.created_at).ToUniversalTime() -ge $startedAt } |
        Sort-Object { [datetime]$_.created_at } -Descending |
        Select-Object -First 1
    if ($cand) {
        $run = $cand
        if ($run.status -ne $lastStatus) {
            $lastStatus = $run.status
            Write-Host "   Статус: $($run.status)"
        }
        if ($run.status -eq "completed") { break }
    }
}

if (-not $run) { throw "Сборка не появилась в течение $TimeoutMinutes минут. Проверьте Actions в репозитории." }
Write-Host "   Ссылка на сборку: $($run.html_url)"

if ($run.conclusion -ne "success") {
    Write-Host "ОШИБКА: сборка завершилась со статусом '$($run.conclusion)'." -ForegroundColor Red
    Write-Host "Откройте лог: $($run.html_url)"
    exit 1
}

Write-Host "== 6/6 Скачивание IPA ==" -ForegroundColor Cyan
$arts = Invoke-GitHub -Uri "$ApiBase/repos/$owner/$RepoName/actions/runs/$($run.id)/artifacts"
$art = $arts.artifacts | Select-Object -First 1
if (-not $art) { throw "Артефакт не найден, хотя сборка успешна." }

$zipPath = Join-Path $Root "MKontakte-artifacts.zip"
if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
& curl.exe -L -sS -H "Authorization: Bearer $Token" -H "Accept: application/vnd.github+json" -o "$zipPath" "$($art.archive_download_url)"
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $zipPath)) { throw "Не удалось скачать артефакт." }

$outDir = Join-Path $Root "ipa_out_artifacts"
if (Test-Path $outDir) { Remove-Item $outDir -Recurse -Force }
Expand-Archive -Path $zipPath -DestinationPath $outDir -Force
$ipa = Get-ChildItem -Path $outDir -Recurse -Filter *.ipa | Select-Object -First 1
if (-not $ipa) { throw "В артефакте нет .ipa файла." }

$finalPath = Join-Path $Root "MKontakte-iOS.ipa"
Copy-Item $ipa.FullName $finalPath -Force
$sizeMb = [math]::Round((Get-Item $finalPath).Length / 1MB, 2)

Write-Host ""
Write-Host "ГОТОВО: $finalPath ($sizeMb МБ)" -ForegroundColor Green
Write-Host "Установка на iPhone: AltStore, SideStore, Sideloadly, ESign или TrollStore."
