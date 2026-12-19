<#
  Kirim file proyek dari laptop ke Raspberry Pi, lalu pasang di sana dengan
  raspberry-pi/scripts/pasang_kiriman.sh (backup dulu, lalu salin ke repo Pi,
  dashboard ke /var/www, ACL Mosquitto, dan jalankan ulang layanan yang perlu).

  Pemakaian (PowerShell, dari folder repo):
    powershell -ExecutionPolicy Bypass -File .\raspberry-pi\scripts\kirim_ke_pi.ps1
    ... -Pi user@alamat-lain -Repo /home/irengberi/Documents/i2aspo-incubator

  -Pi      user@alamat Raspberry Pi (bawaan: Pi tim, irengberi@10.223.183.158)
  -Repo    folder repo di Pi; kosongkan supaya dicari otomatis
  -DryRun  cek kelengkapan file lokal tanpa menjalankan tar/ssh/scp ke Pi

  Password Pi akan ditanya beberapa kali (ssh, scp, sudo).
  raspberry-pi/cry-recognition/config.yaml SENGAJA tidak dikirim: di Pi file itu
  berisi password yang dipakai layanan deteksi tangisan.
#>
param(
  [string]$Pi = "irengberi@10.223.183.158",
  [string]$Repo = "",
  [switch]$DryRun
)
$ErrorActionPreference = "Stop"
Set-Location (Resolve-Path (Join-Path $PSScriptRoot "..\.."))

# File dan folder yang dikirim (susunan folder sama dengan repo)
$files = @(
  "fsm.py",
  ".gitignore",
  "raspberry-pi/dashboard",
  "raspberry-pi/camera/camera_service.py",
  "raspberry-pi/systemd/camera.service",
  "raspberry-pi/systemd/fsm.service",
  "raspberry-pi/systemd/event-log.service",
  "raspberry-pi/event-log/event_logger.py",
  "raspberry-pi/nginx/smart-incubator.conf",
  "raspberry-pi/mosquitto/smart-incubator.acl",
  "raspberry-pi/cry-recognition/cry_service.py",
  "raspberry-pi/cry-recognition/two_stage_model.py",
  "raspberry-pi/cry-recognition/mic_select.py",
  "raspberry-pi/cry-recognition/inspect_model.py",
  "raspberry-pi/loadcell",
  "raspberry-pi/scripts/pasang_kiriman.sh",
  "raspberry-pi/scripts/kirim_ke_pi.ps1",
  "raspberry-pi/scripts/ambil_dari_pi.ps1",
  "raspberry-pi/scripts/test_alarm_scenarios.py",
  "raspberry-pi/scripts/mqtt_to_csv.py",
  "raspberry-pi/scripts/setup_pi.sh",
  "raspberry-pi/scripts/setup_autostart.sh",
  "raspberry-pi/scripts/setup_camera.sh",
  "esp32s3-firmware/platformio.ini",
  "esp32s3-firmware/include/config.h",
  "esp32s3-firmware/src/main.cpp"
)
foreach ($f in $files) { if (-not (Test-Path $f)) { throw "File tidak ditemukan: $f" } }

if ($DryRun) {
  Write-Host "[DryRun] Semua file ditemukan dan siap dikirim ke ${Pi}:" -ForegroundColor Green
  $files | ForEach-Object { Write-Host "  - $_" }
  exit 0
}

Write-Host "`n[1/4] Membungkus file proyek..." -ForegroundColor Cyan
$tgz = Join-Path $env:TEMP "kiriman-code-blue.tgz"
if (Test-Path $tgz) { Remove-Item $tgz }
tar -czf $tgz --exclude=__pycache__ --exclude=*.pyc $files
if ($LASTEXITCODE -ne 0) { throw "Gagal membuat arsip." }
Write-Host ("  {0:N0} KB" -f ((Get-Item $tgz).Length / 1KB))

Write-Host "`n[2/4] Menyiapkan folder ~/kiriman-code-blue di Pi..." -ForegroundColor Cyan
ssh $Pi "rm -rf ~/kiriman-code-blue && mkdir -p ~/kiriman-code-blue"
if ($LASTEXITCODE -ne 0) { throw "ssh ke $Pi gagal. Cek alamat Pi dan pastikan laptop satu jaringan dengan Pi." }

Write-Host "`n[3/4] Mengirim..." -ForegroundColor Cyan
scp $tgz "${Pi}:~/kiriman-code-blue/kiriman.tgz"
if ($LASTEXITCODE -ne 0) { throw "scp gagal." }

Write-Host "`n[4/4] Memasang di Pi..." -ForegroundColor Cyan
ssh -t $Pi "cd ~/kiriman-code-blue && tar xzf kiriman.tgz --warning=no-unknown-keyword && sed -i 's/\r$//' raspberry-pi/scripts/pasang_kiriman.sh && bash raspberry-pi/scripts/pasang_kiriman.sh $Repo"
if ($LASTEXITCODE -ne 0) { throw "Pemasangan di Pi gagal; lihat pesan di atas." }
Write-Host "`nSelesai." -ForegroundColor Green
