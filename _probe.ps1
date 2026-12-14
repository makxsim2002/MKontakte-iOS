$git = 'C:\Program Files\Git\cmd\git.exe'
$root = 'C:\Users\makxs\Downloads\MKontakte-iOS-Native\MKontakte-iOS-Native'
Set-Location $root

if (Test-Path (Join-Path $root '.git')) { "ALREADY_INIT"; exit 0 }

& $git init -b main 2>&1 | Out-String
& $git -C $root config user.name 'MKontakte Builder'
& $git -C $root config user.email 'builder@mkontakte.local'
& $git -C $root add -A 2>&1 | Out-String
& $git -C $root commit -m 'MKontakte iOS native wrapper + IPA build workflow' 2>&1 | Out-String
'--- files tracked ---'
& $git -C $root ls-files
