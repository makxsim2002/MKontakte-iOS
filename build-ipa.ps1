# build-ipa.ps1 — сборка MKontakte.ipa из командной строки Windows.
# Сборка идёт на macOS-раннере GitHub Actions, здесь только запуск и скачивание.
#
# Использование:
#   .\build-ipa.ps1 -Repo "login/repo" -Token "ghp_xxx"
#
# Токен: GitHub -> Settings -> Developer settings -> Personal access tokens
#   Fine-grained: права Actions: Read and write, Contents: Read, Metadata: Read
#   Classic:      scope "repo" + "workflow"

param(
    [Parameter(Mandatory = $true)][string]$Repo,
    [Parameter(Mandatory = $true)][string]$Token,
    [string]$Branch = "",
    [string]$OutFile = "MKontakte.ipa",
    [int]$TimeoutMin = 25
)

$ErrorActionPreference = "Stop"

try {
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $OutputEncoding = [Text.Encoding]::UTF8
} catch { }

$api = "https://api.github.com"
$headers = @{
    Authorization          = "Bearer $Token"
    Accept                 = "application/vnd.github+json"
    "X-GitHub-Api-Version" = "2022-11-28"
    "User-Agent"           = "koda-build-ipa"
}

function Invoke-GH {
    param([string]$Method, [string]$Url, $Body)
    $p = @{ Method = $Method; Uri = $Url; Headers = $headers }
    if ($Body) {
        $p.Body = ($Body | ConvertTo-Json -Depth 5)
        $p.ContentType = "application/json"
    }
    Invoke-RestMethod @p
}

function Fail([string]$msg) {
    Write-Host ""
    Write-Host "ОШИБКА: $msg" -ForegroundColor Red
    exit 1
}

# --- 1. Проверка репозитория и ветки -----------------------------------------
Write-Host "[1/6] Проверяю репозиторий $Repo ..."
try {
    $info = Invoke-GH "GET" "$api/repos/$Repo"
} catch {
    Fail "репозиторий не найден или токен не имеет доступа ($($_.Exception.Message))"
}
if (-not $Branch) { $Branch = $info.default_branch }
Write-Host "      ветка: $Branch"

# --- 2. Поиск workflow -------------------------------------------------------
Write-Host "[2/6] Ищу workflow сборки ..."
$wf = $null
try {
    $list = Invoke-GH "GET" "$api/repos/$Repo/actions/workflows"
    $wf = $list.workflows | Where-Object { $_.path -eq ".github/workflows/build-ipa.yml" } | Select-Object -First 1
    if (-not $wf) { $wf = $list.workflows | Where-Object { $_.name -eq "Build IPA" } | Select-Object -First 1 }
} catch {
    Fail "не удалось получить список workflow ($($_.Exception.Message))"
}
if (-not $wf) {
    Fail ".github/workflows/build-ipa.yml не найден в репозитории. Загрузите этот файл в репозиторий (Add file -> Create new file, имя: .github/workflows/build-ipa.yml)."
}
Write-Host "      найден: '$($wf.name)' (id $($wf.id), состояние $($wf.state))"
if ($wf.state -ne "active") { Fail "workflow отключён. Включите его на вкладке Actions." }

# --- 3. Запуск сборки --------------------------------------------------------
Write-Host "[3/6] Запускаю сборку ..."
$startedAt = (Get-Date).ToUniversalTime().AddSeconds(-20)
try {
    Invoke-GH "POST" "$api/repos/$Repo/actions/workflows/$($wf.id)/dispatches" @{ ref = $Branch } | Out-Null
} catch {
    Fail "не удалось запустить workflow ($($_.Exception.Message)). Проверьте права токена (Actions: write) и что ветка '$Branch' существует."
}
Start-Sleep -Seconds 6

# --- 4. Ожидание завершения --------------------------------------------------
Write-Host "[4/6] Жду завершения (до $TimeoutMin мин) ..."
$run = $null
$deadline = (Get-Date).AddMinutes($TimeoutMin)
while ((Get-Date) -lt $deadline) {
    try {
        $runs = Invoke-GH "GET" "$api/repos/$Repo/actions/workflows/$($wf.id)/runs?event=workflow_dispatch&per_page=10"
    } catch {
        Fail "не удалось получить статус сборки ($($_.Exception.Message))"
    }
    $run = $runs.workflow_runs |
        Where-Object { [datetime]$_.created_at -ge $startedAt } |
        Sort-Object { [datetime]$_.created_at } -Descending |
        Select-Object -First 1

    if ($run) {
        Write-Host "      run #$($run.run_number): $($run.status)"
        if ($run.status -eq "completed") { break }
    }
    Start-Sleep -Seconds 10
}

if (-not $run) { Fail "сборка не появилась в очереди. Откройте $($info.html_url)/actions и проверьте вручную." }
if ($run.status -ne "completed") { Fail "истекло время ожидания. Сборка продолжается: $($run.html_url)" }
if ($run.conclusion -ne "success") {
    Write-Host "      лог: $($run.html_url)" -ForegroundColor Yellow
    Fail "сборка завершилась с результатом '$($run.conclusion)'"
}
Write-Host "      успешно: $($run.html_url)"

# --- 5. Скачивание артефакта -------------------------------------------------
Write-Host "[5/6] Скачиваю артефакт ..."
$artifacts = Invoke-GH "GET" "$api/repos/$Repo/actions/runs/$($run.id)/artifacts"
$art = $artifacts.artifacts | Where-Object { $_.name -eq "MKontakte-ipa" } | Select-Object -First 1
if (-not $art) { Fail "артефакт 'MKontakte-ipa' не найден в сборке" }

$tmp = Join-Path $env:TEMP ("mkontakte_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
$zip = Join-Path $tmp "artifact.zip"

$zipUrl = "$api/repos/$Repo/actions/artifacts/$($art.id)/zip"
Invoke-WebRequest -Uri $zipUrl -Headers $headers -UseBasicParsing -OutFile $zip
Write-Host "      скачано: $([math]::Round((Get-Item $zip).Length / 1MB, 2)) МБ"

# --- 6. Распаковка -----------------------------------------------------------
Write-Host "[6/6] Распаковываю ..."
Expand-Archive -Path $zip -DestinationPath $tmp -Force
$ipa = Get-ChildItem -Path $tmp -Filter *.ipa -Recurse | Select-Object -First 1
if (-not $ipa) { Fail "внутри архива нет .ipa" }

$dest = Join-Path (Get-Location) $OutFile
Copy-Item $ipa.FullName $dest -Force
Remove-Item $tmp -Recurse -Force

Write-Host ""
Write-Host "ГОТОВО: $dest" -ForegroundColor Green
Write-Host "Установка на iPhone из Windows: Sideloadly (https://sideloadly.io) — подключить iPhone,"
Write-Host "перетащить $OutFile, ввести Apple ID, Start."
