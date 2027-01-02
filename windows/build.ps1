# Builds TopNote-Setup.exe on Windows. Run: powershell -ExecutionPolicy Bypass -File windows\build.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot; $out = "$root\build"; $app = "$out\TopNote"
if (Test-Path $out) { Remove-Item $out -Recurse -Force }
New-Item -ItemType Directory "$app\python", "$app\app\web", "$out\parts" | Out-Null
$ProgressPreference = 'SilentlyContinue'
function Get-Part($url, $file, $sha) {
  Invoke-WebRequest $url -OutFile "$out\parts\$file" -UseBasicParsing
  if ((Get-FileHash "$out\parts\$file" -Algorithm SHA256).Hash -ne $sha) { throw "$file is not the file we expected" }
}
Get-Part 'https://www.python.org/ftp/python/3.14.11/python-3.14.11-embed-amd64.zip' 'python.zip' '52b9775fe08eb7344068fb2ea161482cd78fdccbbe921603271cd60aaaec5964'
Get-Part 'https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/1.0.2903.40/microsoft.web.webview2.1.0.2903.40.nupkg' 'webview.zip' 'ef128016dd1e51c59178c827ed5b8aa3322c57afa8675d930f8109505542ad74'
Expand-Archive "$out\parts\python.zip" "$app\python"
Expand-Archive "$out\parts\webview.zip" "$out\parts\webview"
Set-Content "$app\python\python314._pth" "python314.zip`n.`n..\app" -Encoding ascii
$wv = "$out\parts\webview"
Copy-Item "$wv\lib\net462\Microsoft.Web.WebView2.Core.dll", "$wv\lib\net462\Microsoft.Web.WebView2.WinForms.dll", "$wv\runtimes\win-x64\native\WebView2Loader.dll" $app
Copy-Item "$wv\LICENSE.txt" "$app\WebView2-license.txt"
Copy-Item "$root\*.py" "$app\app"
Copy-Item "$root\web\*" "$app\app\web" -Recurse
& "$app\python\python.exe" -m compileall -q --invalidation-mode unchecked-hash "$app\app"   # so the first start is quick too
if ($LASTEXITCODE) { throw 'Python did not work' }
$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
& $csc /nologo /target:winexe /platform:x64 /optimize+ "/out:$app\TopNote.exe" "/win32icon:$PSScriptRoot\icon.ico" "/win32manifest:$PSScriptRoot\app.manifest" `
  "/resource:$PSScriptRoot\icon.ico,icon.ico" "/resource:$PSScriptRoot\logo.png,logo.png" "/reference:$app\Microsoft.Web.WebView2.Core.dll" "/reference:$app\Microsoft.Web.WebView2.WinForms.dll" "$PSScriptRoot\TopNote.cs"
if ($LASTEXITCODE) { throw 'TopNote.exe was not built' }
$iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe"
if (!(Test-Path $iscc)) { choco install innosetup -y --no-progress | Out-Null }
& $iscc /Q "$PSScriptRoot\setup.iss"
if ($LASTEXITCODE) { throw 'The installer was not built' }
Get-Item "$out\TopNote-Setup.exe" | ForEach-Object { "{0}: {1:n1} MB" -f $_.Name, ($_.Length / 1MB) }
