# Dokumentasi Perubahan (Changelog) — Smart Incubator

Dokumen ini merangkum seluruh perubahan kode dan konfigurasi terbaru pada repositori **Smart Incubator (`i2aspo-incubator`)**.

---

## Ringkasan Pembaruan (2026-12-20) — Audio / Mic Cry Detection & Camera MP4 Fix

| File | Perubahan |
| :--- | :--- |
| `raspberry-pi/camera/camera_service.py` | Memperbaiki bug Linux (`ValueError: flush of closed file`) pada `Recorder.stop()` akibat pemanggilan `proc.stdin.close()` sebelum `proc.communicate()` yang menggagalkan perubahan nama `.part` menjadi `.mp4`, serta menambahkan pemulihan otomatis file `rec_*.part` yang sudah utuh menjadi `.mp4` saat layanan start. |
| `raspberry-pi/cry-recognition/two_stage_model.py` | Menyinkronkan `cry_threshold` dari `config.yaml` ke `TwoStageModel` (memicu `label: cry` sekaligus inferensi alasan Stage 2 pada ambang yang sama), serta menambahkan atribut kompatibilitas (`interp`, `out`, `labels`, `features()`, `Plan.type`) untuk `inspect_model.py`. |
| `raspberry-pi/cry-recognition/cry_service.py` | Mengganti `AudioRing` dari `deque` float Python menjadi *circular buffer* NumPy `float32` berkapasitas tetap; menambahkan fallback *sample rate* dan *channel* (`mono → stereo` dengan downmix otomatis) pada `open_stream()`; serta meneruskan `cry_threshold` saat inisialisasi model 2-tahap. |
| `raspberry-pi/cry-recognition/mic_select.py` | Menambahkan opsi `refresh_idle=True` saat menunggu mikrofon (mode fallback ALSA tanpa PipeWire) agar *hot-plug* mikrofon USB terdeteksi tanpa mengganggu stream aktif. |
| `raspberry-pi/cry-recognition/inspect_model.py` | Memperbaiki kompatibilitas dengan `TwoStageModel` dan mengganti `librosa` dengan `soundfile` + `resample` bawaan `cry_service.py`. |
| `audio_detector.py` | Memperbaiki `SyntaxError` argumen `--sr-in`, menambahkan fallback *sample rate* & stereo, serta pembersihan status MQTT (`crying: false` dan `offline`) saat dihentikan. |
| `raspberry-pi/scripts/kirim_ke_pi.ps1` & `pasang_kiriman.sh` | Menyertakan modul `cry-recognition` (`two_stage_model.py`, `mic_select.py`, `inspect_model.py`) serta `camera_service.py` ke paket deploy, disertai auto-restart `cry-recognition` dan `incubator-camera` saat filenya berubah. |

---

## Ringkasan Pembaruan (2026-12-11)

Pembaruan mencakup empat area utama:
1. **Sinkronisasi ambang alarm baterai rendah (`≤ 20%`)** di seluruh lapisan (ESP32-S3, mesin alarm FSM, dan dashboard web) beserta notifikasi audio & browser.
2. **Penataan ulang layout dashboard klinis** (grid 4 kolom sesuai prioritas klinis + pita batas aman pada grafik tren).
3. **Optimasi latensi live streaming kamera MJPEG** di Raspberry Pi 5.
4. **Peningkatan skrip deployment laptop → Raspberry Pi** menggunakan arsip terkompresi `.tgz` dengan tetap mempertahankan mode `-DryRun`.

---

## Rincian Perubahan per Modul

### 1. Sinkronisasi Alarm Baterai Rendah (`≤ 20%`)

Sebelumnya ambang peringatan baterai berbeda antar komponen (`< 35%` / `< 20%` di ESP32, `< 30%` di `fsm.py` dan dashboard). Kini seluruh komponen memakai ambang yang seragam (`≤ 20%`):

| File | Perubahan |
| :--- | :--- |
| `esp32s3-firmware/src/main.cpp` | Menyeragamkan kondisi `powerCritical` (`!mainsOk && socPercent <= 20`) dan `powerWarn` (`!mainsOk || socPercent <= 20`), serta merapikan format kode (`clang-format`). |
| `fsm.py` | Mengubah ambang `POWER_WARNING` dari `< 30.0` menjadi `<= 20.0`, menambahkan pesan advisory `"Battery low (<soc>% <= 20%)."`, dan menyertakan kondisi baterai rendah / `POWER_WARNING` pada indikator `in_cabin_buzzer`. |
| `raspberry-pi/dashboard/config.js` | Mengubah `limits.soc.min` dari `30` menjadi `20`. |
| `raspberry-pi/dashboard/app.js` | Menambahkan fungsi `notifyBatteryLow()` (nada peringatan ganda Web Audio API tiap 10 detik + *Browser Notification* saat transisi ke `≤ 20%`), highlight `.is-warning` pada kartu `#tile-power`, dan pembaruan teks batas menjadi `warning ≤ 20%` dengan histeresis pemulihan `+5%`. |

---

### 2. Pembaruan UI & Grafik Dashboard

| File | Perubahan |
| :--- | :--- |
| `raspberry-pi/dashboard/index.html` | Mengurutkan kartu vital berdasarkan bobot klinis: **Skin Temperature (NTC · Code Blue)** dan **Heart Rate (Pulse · Code Blue)** ditempatkan pertama, diikuti **Incubator Temperature** dan **Humidity**. Kartu **Crying** disusun berdampingan (`.cry-body`), sementara 3 kartu pendukung (**Weight**, **Power**, **Backup DHT11**) dikelompokkan dalam `.vitals-secondary` berformat ringkas (`.compact`). |
| `raspberry-pi/dashboard/style.css` | Mengubah `.vitals` menjadi grid 4 kolom dengan breakpoint responsif (`1040px`, `760px`, `560px`), menambahkan layout `.vital-cry` (`grid-column: span 2`) dan `.vitals-secondary`, variabel warna netral untuk grafik berat (`--series-ink`, `--series-ink-2`), serta peningkatan kontras teks badge `.vital.is-warning .reading .flag` (`#241800`). |
| `raspberry-pi/dashboard/app.js` | Menambahkan plugin Chart.js **`limitBands`** untuk menggambar pita batas aman berarsir langsung pada grafik Suhu (kulit & udara), Kelembapan, dan Detak Jantung; mengubah palet grafik berat menjadi warna tinta netral dengan garis putus-putus untuk sisi kanan; serta menjaga blok `#cry-reason` tetap tampil statis (`--` / `"No active crying"`) agar tata letak tidak bergeser. |

---

### 3. Optimasi Live Stream Kamera

| File | Perubahan |
| :--- | :--- |
| `raspberry-pi/camera/camera_service.py` | Menurunkan resolusi stream default dari `1280×720` menjadi **`960×540`** dan kualitas JPEG dari `80` menjadi **`68`**; menambahkan `buffer_count=2` dan `queue=False` pada `PiCamSource`; mengaktifkan opsi soket `TCP_NODELAY` dan `SO_SNDBUF=65536`; serta memperketat header anti-cache (`no-store, no-cache, must-revalidate, max-age=0`, `Pragma: no-cache`) untuk mengurangi *buffer lag* MJPEG. |
| `raspberry-pi/systemd/camera.service` | Memperbarui `ExecStart` ke `--width 960 --height 540 --fps 15 --quality 68`. |

---

### 4. Peningkatan Skrip Deployment ke Raspberry Pi

| File | Perubahan |
| :--- | :--- |
| `raspberry-pi/scripts/kirim_ke_pi.ps1` | Memperluas daftar file yang dikirim (mencakup `fsm.py`, `.gitignore`, `dashboard/`, `fsm.service`, `smart-incubator.acl`, `cry_service.py`, `loadcell/`, skrip-skrip Pi, dan `main.cpp`) dengan pengemasan arsip `tar.gz` tunggal sebelum transfer `scp`. Opsi **`-DryRun`** dipertahankan untuk verifikasi kelengkapan file sebelum deploy. |
| `raspberry-pi/scripts/pasang_kiriman.sh` | Menyesuaikan instalasi dari arsip berstruktur penuh, otomatis membersihkan akhiran baris Windows (`CRLF → LF`), melindungi `raspberry-pi/cry-recognition/config.yaml` agar kredensial lokal Pi tidak tertimpa, memvalidasi daftar akun sebelum menyalin ACL Mosquitto, serta me-restart layanan `cry-recognition` otomatis jika `cry_service.py` berubah. |

---

## Verifikasi Sebelum Commit

- **Sintaks Python:** `fsm.py` dan `raspberry-pi/camera/camera_service.py` lolos kompilasi (`py_compile`).
- **Integritas Frontend:** Seluruh DOM ID dan variabel CSS yang direferensikan oleh `app.js` terverifikasi hadir di `index.html` dan `style.css` (0 hilang).
- **Skrip Deploy:** `kirim_ke_pi.ps1 -DryRun` berjalan sukses dan memverifikasi seluruh 16 file/folder target.
- **Catatan Pengingat:**
  - `DEMO_FAST_DELAY` pada `esp32s3-firmware/src/main.cpp` masih bernilai `true` (30 detik untuk demo); ubah ke `false` (180 detik) untuk pengambilan data resmi paper.
  - Apabila perubahan kamera ingin ikut terpasang di Raspberry Pi, salin `camera_service.py` dan `camera.service` lalu jalankan `sudo systemctl daemon-reload && sudo systemctl restart incubator-camera`.
