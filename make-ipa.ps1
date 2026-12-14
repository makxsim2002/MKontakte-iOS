# make-ipa.ps1 — собрать MKontakte.ipa одной командой (Windows).
#
# Как работает:
#   1. берёт сохранённый GitHub-токен из Git Credential Manager;
#   2. пушит проект в ветку "build" вашего репозитория;
#   3. GitHub Actions собирает .ipa на macOS-раннере (Xcode);
#   4. скрипт ждёт сборку, скачивает артефакт и кладёт MKontakte.ipa рядом.
#
# Запуск:
#   powershell -ExecutionPolicy Bypass -File make-ipa.ps1
#
# Параметры (обычно не нужны):
#   -Repo makxsim2002/MKontakte-iOS   репозиторий (по умолчанию — origin)
#   -Branch build                     ветка для сборки
#   -OutFile MKontakte.ipa            имя итогового файла
#   -TimeoutMin 30                    максимум ожидания

param(
    [string]$Repo = "",
    [string]$Branch = "build",
    [string]$OutFile = "MKontakte.ipa",
    [int]$TimeoutMin = 30
)

$ErrorActionPreference = "Continue"
try {
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $OutputEncoding = [Text.Encoding]::UTF8
} catch { }

$root = $PSScriptRoot
Set-Location $root

function Fail([string]$msg) {
    Write-Host ""
    Write-Host "ОШИБКА: $msg" -ForegroundColor Red
    exit 1
}

function Find-Git {
    $c = Get-Command git -ErrorAction SilentlyContinue
    if ($c) { return $c.Source }
    foreach ($p in @("C:\Program Files\Git\cmd\git.exe", "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe")) {
        if (Test-Path $p) { return $p }
    }
    return $null
}

$git = Find-Git
if (-not $git) { Fail "не найден git. Установите: winget install --id Git.Git -e" }

# --- 1. Токен GitHub ----------------------------------------------------------
Write-Host "[1/6] Получаю токен GitHub из Git Credential Manager ..."
$cred = "protocol=https`nhost=github.com`n`n" | & $git credential fill 2>$null
$token = ($cred | Where-Object { $_ -like "password=*" }) -replace "^password=", ""
if (-not $token) {
    Fail "токен не найден. Выполните один раз: git push (введя логин/токен) либо gh auth login"
}
$h = @{ Authorization = "Bearer $token"; "User-Agent" = "koda-build-ipa"; Accept = "application/vnd.github+json" }

try {
    $me = Invoke-RestMethod -Uri "https://api.github.com/user" -Headers $h
} catch {
    Fail "токен не принят GitHub ($($_.Exception.Message))"
}
Write-Host "      аккаунт: $($me.login)"

# --- 2. Репозиторий -----------------------------------------------------------
if (-not $Repo) {
    $url = (& $git remote get-url origin 2>$null)
    if ($url -match "github\.com[:/](?<r>[^/]+/[^/]+?)(\.git)?$") {
        $Repo = $Matches["r"]
    } else {
        $Repo = "$($me.login)/MKontakte-iOS"
    }
}
Write-Host "[2/6] Репозиторий: $Repo"

# --- 3. Коммит и пуш в ветку сборки ------------------------------------------
Write-Host "[3/6] Отправляю код в ветку $Branch ..."
if (-not (Test-Path (Join-Path $root ".git"))) {
    & $git init -b main *> $null
    & $git config user.name $me.login
    & $git config user.email "$($me.login)@users.noreply.github.com"
}
& $git add -A *> $null
& $git diff --cached --quiet
if ($LASTEXITCODE -ne 0) { & $git commit -q -m "Build MKontakte IPA" *> $null }

& $git remote get-url origin *> $null
if ($LASTEXITCODE -ne 0) { & $git remote add origin "https://github.com/$Repo.git" }

& $git push origin "main:$Branch" 2>&1 | ForEach-Object { Write-Host "      $_" }
if ($LASTEXITCODE -ne 0) { Fail "не удалось отправить код в $Repo (ветка $Branch)" }

# --- 4. Ожидание запуска ------------------------------------------------------
Write-Host "[4/6] Жду запуск сборки на GitHub Actions ..."
$startedAt = (Get-Date).ToUniversalTime().AddMinutes(-2)
$run = $null
for ($i = 0; $i -lt 30 -and -not $run; $i++) {
    Start-Sleep -Seconds 6
    try {
        $runs = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/actions/runs?branch=$Branch&per_page=5" -Headers $h
        $run = $runs.workflow_runs |
            Where-Object { [datetime]$_.created_at -ge $startedAt } |
            Sort-Object { [datetime]$_.created_at } -Descending |
            Select-Object -First 1
    } catch { }
}
if (-not $run) { Fail "сборка не запустилась. Проверьте https://github.com/$Repo/actions" }
Write-Host "      run #$($run.run_number): https://github.com/$Repo/actions/runs/$($run.id)"

# --- 5. Ожидание завершения ---------------------------------------------------
Write-Host "[5/6] Сборка идёт (Xcode, ~3-5 мин) ..."
$deadline = (Get-Date).AddMinutes($TimeoutMin)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 15
    $run = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/actions/runs/$($run.id)" -Headers $h
    Write-Host "      $($run.status)"
    if ($run.status -eq "completed") { break }
}
if ($run.status -ne "completed") { Fail "истекло время ожидания: https://github.com/$Repo/actions/runs/$($run.id)" }
if ($run.conclusion -ne "success") { Fail "сборка завершилась с ошибкой ($($run.conclusion)): https://github.com/$Repo/actions/runs/$($run.id)" }

# --- 6. Скачивание ------------------------------------------------------------
Write-Host "[6/6] Скачиваю .ipa ..."
$arts = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/actions/runs/$($run.id)/artifacts" -Headers $h
$art = $arts.artifacts | Where-Object { $_.name -eq "MKontakte-ipa" } | Select-Object -First 1
if (-not $art) { Fail "артефакт MKontakte-ipa не найден" }

$tmp = Join-Path $env:TEMP ("ipa_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$zip = Join-Path $tmp "artifact.zip"
Invoke-WebRequest -Uri $art.archive_download_url -Headers $h -OutFile $zip -UseBasicParsing
Expand-Archive -Path $zip -DestinationPath $tmp -Force

$ipa = Get-ChildItem -Path $tmp -Filter *.ipa -Recurse | Select-Object -First 1
if (-not $ipa) { Fail "в артефакте нет .ipa" }

$dest = Join-Path $root $OutFile
Copy-Item $ipa.FullName $dest -Force
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ""
Write-Host "ГОТОВО: $dest ($([math]::Round((Get-Item $dest).Length / 1KB, 1)) КБ)" -ForegroundColor Green
Write-Host ""
Write-Host "Установка на iPhone из Windows (Sideloadly, https://sideloadly.io):"
Write-Host "  1. Подключите iPhone кабелем."
Write-Host "  2. Перетащите $OutFile в окно Sideloadly."
Write-Host "  3. Введите Apple ID и нажмите Start."
Write-Host "  Бесплатный Apple ID: приложение работает 7 дней, затем повторите установку."
