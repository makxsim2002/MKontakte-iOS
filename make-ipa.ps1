# make-ipa.ps1 — собрать MKontakte.ipa на macOS-раннере GitHub Actions.
#
# Что делает:
#   1. находит git и gh (GitHub CLI);
#   2. при необходимости создаёт репозиторий на GitHub и заливает проект;
#   3. запускает workflow .github/workflows/build-ipa.yml (macOS 14 + Xcode);
#   4. ждёт завершения сборки и скачивает артефакт;
#   5. кладёт MKontakte.ipa в текущую папку.
#
# Первый запуск:
#   powershell -ExecutionPolicy Bypass -File make-ipa.ps1 -Login ВАШ_ЛОГИН_GITHUB
#
# Повторная сборка (репозиторий уже создан):
#   powershell -ExecutionPolicy Bypass -File make-ipa.ps1
#
# Нужен вход в GitHub CLI (один раз): gh auth login

param(
    [string]$Login = "",
    [string]$RepoName = "MKontakte-iOS",
    [string]$Branch = "main",
    [string]$OutFile = "MKontakte.ipa",
    [int]$TimeoutMin = 30,
    [string]$Token = ""
)

$ErrorActionPreference = "Continue"
try {
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $OutputEncoding = [Text.Encoding]::UTF8
} catch { }

# Токен можно передать вместо gh auth login:
#   powershell -ExecutionPolicy Bypass -File make-ipa.ps1 -Token ghp_xxx
if ($Token) { $env:GH_TOKEN = $Token }

$root = $PSScriptRoot
Set-Location $root

function Find-Tool([string]$name, [string[]]$paths) {
    $cmd = Get-Command $name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    foreach ($p in $paths) { if (Test-Path $p) { return $p } }
    return $null
}

$git = Find-Tool "git" @(
    "C:\Program Files\Git\cmd\git.exe",
    "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe"
)
$gh = Find-Tool "gh" @(
    "C:\Program Files\GitHub CLI\gh.exe",
    "$env:LOCALAPPDATA\GitHubCLI\bin\gh.exe"
)

function Fail([string]$msg) {
    Write-Host ""
    Write-Host "ОШИБКА: $msg" -ForegroundColor Red
    exit 1
}

if (-not $git) { Fail "не найден git. Установите: winget install --id Git.Git -e" }
if (-not $gh) { Fail "не найден GitHub CLI. Установите: winget install --id GitHub.cli -e" }

# --- 1. Авторизация -----------------------------------------------------------
Write-Host "[1/6] Проверяю вход в GitHub ..."
& $gh auth status *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Host ""
    Write-Host "Нужен вход в GitHub (один раз). Выполните в этом же окне терминала:" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "    `"$gh`" auth login" -ForegroundColor White
    Write-Host ""
    Write-Host "Выберите: GitHub.com -> HTTPS -> Login with a web browser, и введите код из браузера."
    Write-Host "Затем запустите этот скрипт снова:"
    Write-Host "    powershell -ExecutionPolicy Bypass -File make-ipa.ps1 -Login ВАШ_ЛОГИН_GITHUB"
    exit 1
}
$account = (& $gh api user --jq .login 2>$null | Select-Object -First 1)
if (-not $account) { Fail "не удалось определить аккаунт GitHub" }
Write-Host "      аккаунт: $account"
if (-not $Login) { $Login = $account }

# --- 2. Локальный git ---------------------------------------------------------
Write-Host "[2/6] Готовлю локальный репозиторий ..."
if (-not (Test-Path (Join-Path $root ".git"))) {
    & $git init -b $Branch *> $null
    & $git config user.name $account
    & $git config user.email "$account@users.noreply.github.com"
}
& $git add -A *> $null
& $git diff --cached --quiet
if ($LASTEXITCODE -ne 0) {
    & $git commit -m "Build MKontakte IPA" *> $null
    Write-Host "      создан коммит"
} else {
    Write-Host "      изменений нет"
}
& $git branch -M $Branch

$fullRepo = "$Login/$RepoName"
& $gh repo view $fullRepo *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Host "[3/6] Создаю репозиторий $fullRepo ..."
    & $gh repo create $fullRepo --private --source . --remote origin --push
    if ($LASTEXITCODE -ne 0) { Fail "не удалось создать репозиторий $fullRepo" }
} else {
    Write-Host "[3/6] Репозиторий $fullRepo уже существует, отправляю изменения ..."
    $hasOrigin = (& $git remote) -contains "origin"
    if (-not $hasOrigin) { & $git remote add origin "https://github.com/$fullRepo.git" }
    & $git push -u origin $Branch --force-with-lease
    if ($LASTEXITCODE -ne 0) { & $git push -u origin $Branch }
    if ($LASTEXITCODE -ne 0) { Fail "не удалось отправить код на GitHub" }
}

# --- 4. Запуск workflow -------------------------------------------------------
Write-Host "[4/6] Запускаю сборку на macOS-раннере ..."
$started = Get-Date
& $gh workflow run build-ipa.yml --ref $Branch --repo $fullRepo
if ($LASTEXITCODE -ne 0) { Fail "не удалось запустить workflow build-ipa.yml" }

Start-Sleep -Seconds 8
$runId = $null
for ($i = 0; $i -lt 10 -and -not $runId; $i++) {
    $runId = (& $gh run list --repo $fullRepo --workflow build-ipa.yml --limit 1 --json databaseId,createdAt --jq ".[0].databaseId" 2>$null | Select-Object -First 1)
    if (-not $runId) { Start-Sleep -Seconds 5 }
}
if (-not $runId) { Fail "сборка не появилась в очереди. Проверьте https://github.com/$fullRepo/actions" }
Write-Host "      run id: $runId"
Write-Host "      https://github.com/$fullRepo/actions/runs/$runId"

# --- 5. Ожидание --------------------------------------------------------------
Write-Host "[5/6] Жду завершения (до $TimeoutMin мин) ..."
$deadline = (Get-Date).AddMinutes($TimeoutMin)
$conclusion = $null
while ((Get-Date) -lt $deadline) {
    $state = (& $gh run view $runId --repo $fullRepo --json status,conclusion --jq '.status + " " + (.conclusion // "")' 2>$null | Select-Object -First 1)
    Write-Host "      $state"
    if ($state -like "completed*") { $conclusion = ($state -split " ")[1]; break }
    Start-Sleep -Seconds 15
}
if (-not $conclusion) { Fail "истекло время ожидания: https://github.com/$fullRepo/actions/runs/$runId" }
if ($conclusion -ne "success") {
    Write-Host ""
    Write-Host "Лог сборки:" -ForegroundColor Yellow
    & $gh run view $runId --repo $fullRepo --log-failed
    Fail "сборка завершилась: $conclusion"
}

# --- 6. Скачивание ------------------------------------------------------------
Write-Host "[6/6] Скачиваю артефакт ..."
$tmp = Join-Path $env:TEMP ("mkontakte_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
& $gh run download $runId --repo $fullRepo --name MKontakte-ipa --dir $tmp
if ($LASTEXITCODE -ne 0) { Fail "не удалось скачать артефакт MKontakte-ipa" }

$ipa = Get-ChildItem -Path $tmp -Filter *.ipa -Recurse | Select-Object -First 1
if (-not $ipa) { Fail "в артефакте нет .ipa" }

$dest = Join-Path $root $OutFile
Copy-Item $ipa.FullName $dest -Force
Remove-Item $tmp -Recurse -Force

$size = [math]::Round((Get-Item $dest).Length / 1MB, 2)
Write-Host ""
Write-Host "ГОТОВО: $dest ($size МБ)" -ForegroundColor Green
Write-Host ""
Write-Host "Установка на iPhone из Windows:"
Write-Host "  1. Sideloadly — https://sideloadly.io"
Write-Host "  2. Подключить iPhone кабелем, перетащить $OutFile"
Write-Host "  3. Ввести Apple ID, нажать Start (бесплатный аккаунт: 7 дней, затем переустановка)"
