# Smart Incubator

Pemantauan inkubator bayi: suhu, kelembapan, detak jantung, dan deteksi tangisan,
ditampilkan real-time di web dashboard.

```
┌──────────────────────┐   MQTT 1883    ┌─────────────────── Raspberry Pi 5 ───────────────────┐
│ ESP32-S3             │ ─────────────▶ │ Mosquitto ◀── cry_service.py ◀── Mic Bluetooth (HFP) │
│  MLX90614 (I2C, 0x5A)│ incubator/     │    │            (TFLite)                             │
│  SHT31 (I2C0, 0x44)  │  sensors       │    ▼                                                 │
│  DHT11 (GPIO4)       │                │  nginx :80 ── /       → dashboard (HTML/JS)          │
│  Pulse 3-Pin (GPIO7) │                │           └─ /mqtt   → proxy ke Mosquitto WS         │
│  2x HX711 + 2x OLED  │                └──────────────────────────────────────────────────────┘
└──────────────────────┘                                 ▲ browser (HP / laptop di LAN)
          ▲
          │ Dual-Charging DC-UPS (0 ms pasif):
          │ PLN Charger 14.6V (Dioda) + Panel Surya 9V/ZK-4KX + LiFePO4 12.8V 6Ah
```

## Isi proyek

| Folder | Isi |
|---|---|
| `esp32s3-firmware/` | Firmware PlatformIO (Arduino). Pengaturan di `include/config.h` ([Panduan Firmware](esp32s3-firmware/README.md)) |
| `raspberry-pi/mosquitto/` | Konfigurasi broker + ACL (setiap klien hanya boleh menulis ke topic miliknya) |
| `raspberry-pi/nginx/` | Webserver dashboard + proxy WebSocket `/mqtt` |
| `raspberry-pi/dashboard/` | Web dashboard (MQTT.js + Chart.js), batas alarm di `config.js` ([Panduan Dashboard](raspberry-pi/dashboard/README.md)) |
| `raspberry-pi/cry-recognition/` | Layanan klasifikasi tangisan 2-tahap (TFLite) |
| `raspberry-pi/loadcell/` | Driver & kalibrasi timbangan bayi HX711 di Raspberry Pi 5 ([Panduan Load Cell](raspberry-pi/loadcell/README.md)) |
| `raspberry-pi/scripts/` | `setup_pi.sh`, `kirim_ke_pi.ps1`, `mqtt_to_csv.py`, `check_health.sh` ([Panduan Skrip](raspberry-pi/scripts/README.md)) |
| `raspberry-pi/systemd/` | User service (`cry-recognition`, `fsm`, `camera`) agar otomatis jalan saat boot |
| `docs/` | Dokumentasi arsitektur, [Skema MQTT](docs/MQTT_SCHEMA.md), dan [Aturan Klinis FSM](docs/FSM_CLINICAL_RULES.md) |

---

## 1. Wiring ESP32-S3 (DevKitC-1)

Tabel pinout utama yang sinkron dengan `esp32s3-firmware/include/config.h` dan `src/main.cpp` (rincian lengkap seluruh pin LED, tombol, buzzer, dan OLED ada di [Panduan Firmware](esp32s3-firmware/README.md)):

| Sensor / Modul | Pin modul | ESP32-S3 | Keterangan |
|---|---|---|---|
| **SHT31** + **OLED 1** | SDA / SCL | **GPIO 8** / **GPIO 9** | Bus I2C-0 (`100 kHz`; SHT31 `0x44`, OLED 1 `0x3C`) |
| **OLED 2** + **MLX90614** | SDA / SCL | **GPIO 10** / **GPIO 11** | Bus I2C-1 (`100 kHz`; OLED 2 `0x3C`, MLX90614 `0x5A`, suplai **`3V3`**) |
| **DHT11** (cadangan) | VCC / DATA / GND | 3V3 / **GPIO 4** / GND | Pull-up `10 kΩ` ke `3V3` bila modul tanpa resistor |
| **Pulse Sensor 3-Pin** | `+` / `S` / `-` | 3V3 / **GPIO 7** / GND | `ADC1`, task FreeRTOS `~100 Hz` di Core 1 |
| **HX711 #1 & #2** (berat) | DT / SCK | **GPIO 16/17** & **GPIO 18/21** | Load cell kiri (`16/17`) dan kanan (`18/21`) |
| **Tombol Mute & Buzzer** | Switch / Signal | **GPIO 5** / **GPIO 6** | Mute alarm *Code Blue* & buzzer kabin |
| **LED Hijau / Kuning / Merah** | Anoda | **GPIO 12 / 13 / 14** | Indikator status `NORMAL` / `WARN` / `CRITICAL` |
| **Potensio SoC & `MAINS_FAIL`** | ADC1 | **GPIO 1** & **GPIO 2** | `GPIO 2` membaca pembagi `39 kΩ / 10 kΩ` dari Charger PLN |

- Seluruh sensor analog (`Pulse`, `SoC`, `MAINS_FAIL`) wajib di pin **ADC1 (`GPIO 1–10`)**: `ADC2` tidak dapat dipakai saat WiFi aktif.
- **MLX90614 (`0x5A`)** otomatis terdeteksi di Bus I2C-1 (`GPIO 10/11`, disarankan) maupun Bus I2C-0 (`GPIO 8/9`). Pin **`GPIO 3`** (bekas NTC lama) saat ini **kosong/bebas**.
- **Rangkaian Dual-Charging (Otonom):** Charger PLN `14.6 V` (via Dioda Schottky 5A) dan Panel Surya `9 V` → `ZK-4KX` (`14.2 V` via Dioda Schottky 5A) mengisi paralel **Baterai LiFePO4 `12.8 V 6 Ah`** untuk menyuplai Pi 5 (`XL4015 #1`, `5.10 V`) dan ESP32-S3 (`XL4015 #2`, `5.00 V` ke pin `5V/VIN`) tanpa jeda (*0 ms failover*).
- Untuk mengubah pemetaan pin, cukup edit `esp32s3-firmware/include/config.h` tanpa mengubah logika di `src/main.cpp`.

## 2. Setup Raspberry Pi 5

Raspberry Pi OS (Bookworm/Trixie, 64-bit). Salin folder proyek ke Pi, lalu:

```bash
cd smart-incubator/raspberry-pi
chmod +x scripts/*.sh
./scripts/setup_pi.sh
```

Script akan menanyakan password untuk 4 akun MQTT:

| User | Hak | Dipakai oleh |
|---|---|---|
| `esp32` | tulis `incubator/sensors`, `incubator/esp32/status` | firmware |
| `cryservice` | tulis `incubator/cry/#` | cry_service.py |
| `dashboard` | **baca saja** `incubator/#` | browser (password terlihat di JS, makanya read-only) |
| `admin` | semua | debugging |

Disarankan memberi Pi **IP statis** (atau reservasi DHCP di router), karena IP ini
dipakai di `config.h` ESP32.

## 3. Flash ESP32-S3

1. Edit `esp32s3-firmware/include/config.h`: WiFi, `MQTT_HOST` (IP Pi), `MQTT_PASS` (password user `esp32`).
2. Dengan VS Code + PlatformIO: *Upload*, atau CLI:
   ```bash
   cd esp32s3-firmware
   pio run -t upload && pio device monitor
   ```
3. Cek di Pi: `mosquitto_sub -h localhost -u admin -P '<pw>' -t 'incubator/#' -v`

## 4. Mic Bluetooth

Pairing sekali (lihat komentar di `scripts/connect_bt_mic.sh`), lalu isi MAC-nya
di `~/.config/smart-incubator/cry.env` (`BT_MIC_MAC=AA:BB:CC:DD:EE:FF`).
Script otomatis dijalankan sebelum service start: menyambung mic, memilih profil
**headset (HFP/HSP)**, dan menjadikannya input default.

> Penting: lewat Bluetooth, mic hanya aktif di profil HFP/HSP yang kualitasnya
> **16 kHz (mSBC)** atau bahkan **8 kHz (CVSD)**. Jika model dilatih pada audio
> 22–44 kHz, frekuensi di atas 8 kHz akan hilang dan akurasi bisa turun. Uji dengan
> rekaman dari mic yang sama; bila perlu, latih ulang/fine-tune model dengan audio
> yang di-resample ke 16 kHz. Jika memungkinkan, mic USB memberi kualitas lebih baik
> (cukup ganti `audio.device` di config).

Cek perangkat: `.venv/bin/python cry_service.py --list-devices`

## 5. Model cry recognition

1. Salin model ke `raspberry-pi/cry-recognition/model/cry_model.tflite`.
2. Pastikan urutan `labels.txt` sama dengan urutan output model (default: `cry`, `not_cry`).
   Jika output model hanya 1 neuron (sigmoid), nilainya dianggap P(`positive_label`).
3. Jalankan diagnosa:
   ```bash
   cd raspberry-pi/cry-recognition
   .venv/bin/python inspect_model.py --wav contoh_tangisan.wav
   ```
   Script menampilkan bentuk input model dan **preprocessing yang ditebak otomatis**
   (waveform / MFCC / rata-rata MFCC / mel-spectrogram, beserta panjang jendela audio).
4. **Cocokkan dengan kode training Anda** dan sesuaikan `features:` di `config.yaml`.
   Yang paling sering perlu dicek:

   | Di kode training | Di `config.yaml` |
   |---|---|
   | `librosa.load(path, sr=...)` (default 22050) | `sample_rate` |
   | `librosa.feature.mfcc(n_mfcc=...)` | `type: mfcc`, `n_mfcc` |
   | `np.mean(mfcc, axis=1)` | `type: mfcc_mean` |
   | `librosa.feature.melspectrogram(n_mels=...)` + `power_to_db` | `type: melspec`, `n_mels`, `power_to_db` |
   | `n_fft`, `hop_length` | `n_fft`, `hop_length` |
   | durasi potongan audio (mis. 3 detik) | `window_seconds` |
   | normalisasi `(x - mean) / std` | `normalize: standardize` |

   Jika normalisasi memakai mean/std **seluruh dataset** (bukan per-sampel), tambahkan
   konstanta itu di `CryModel.features()`.
5. Verifikasi dengan file dari dataset (hasilnya harus sesuai label aslinya):
   ```bash
   .venv/bin/python cry_service.py --test-file dataset/cry/001.wav
   .venv/bin/python cry_service.py --test-file dataset/not_cry/001.wav
   ```
6. Jalankan service:
   ```bash
   systemctl --user start cry-recognition
   journalctl --user -u cry-recognition -f
   ```

Pengaturan inferensi (`inference:`): inferensi tiap `hop_seconds`, audio di bawah
`silence_db` dilewati, status "menangis" baru aktif setelah `consecutive_for_alert`
jendela berturut-turut di atas `cry_threshold` (mengurangi alarm palsu).

Mendukung model float32 maupun kuantisasi int8/uint8. Jika model memakai op
TensorFlow tambahan (Flex/SELECT_TF_OPS), install `tensorflow` di venv sebagai ganti `ai-edge-litert`.

## 6. Dashboard

Buka `http://<ip-pi>/` dari perangkat di jaringan yang sama. Batas alarm
(suhu, kelembapan, BPM) diatur di `/var/www/smart-incubator/config.js`
(sumbernya `raspberry-pi/dashboard/config.js`).

![Dashboard](docs/dashboard.png)

## Topic MQTT

| Topic | Arah | Isi |
|---|---|---|
| `incubator/sensors` | ESP32 → | `{"mlx90614":{"temp","ambient","sensor_ok"},"sht31":{"temp","hum"},"dht11":{"temp","hum"},"heart":{"bpm","contact","ir","sensor_ok"},"weight":{"total_g","left_g","right_g","sensor_ok"},"power":{"soc_pct","mains_ok","mains_mv","backup_source","status"},"alarm":{...},"fsm_state","uptime_s","rssi"}` tiap 5 detik; nilai gagal = `null` |
| `incubator/esp32/status` | ESP32 → | `online` / `offline` (retained, Last Will) |
| `incubator/cry/result` | Pi → | `{"label","confidence","cry_prob","probabilities","level_db","is_cry","latency_ms","ts"}` tiap jendela |
| `incubator/cry/state` | Pi → | `{"crying","since","cry_prob","ts"}` (retained, hanya saat berubah) |
| `incubator/cry/status` | Pi → | `online` / `no_mic` / `offline` (retained, Last Will) |
| `incubator/cmd/#` | → ESP32 | dicadangkan untuk kontrol (heater, kipas, dsb.) |

## Catatan keselamatan

Sistem ini alat bantu pemantauan, **bukan perangkat medis tersertifikasi**. Jangan
jadikan satu-satunya dasar keputusan klinis; kalibrasi sensor suhu terhadap
termometer referensi, dan tentukan batas alarm bersama tenaga medis.

---

# Incubator Cry Detection System Architecture

This document details the architectural flow, data pipelines, and MQTT topics for the **Incubator Cry Detection System**.

---

## 1. System Flow Diagram

```
+--------------------------+
|  Mic (Bluetooth) / WAV   |
+--------------------------+
            |
            v
+-------------------------------------------------------------+
|                     cry_service.py                          |
|  - Powered by 2-Stage Model (two_stage_model.py + features) |
+-------------------------------------------------------------+
            |
            | [Publishes MQTT Messages]
            +-----------------------+-----------------------+
            |                       |                       |
            v                       v                       v
incubator/cry/result     incubator/cry/state      incubator/cry/status
(every 0.5s per window)  (on state change, ret.)  (online/no_mic/offline)
            |                       |                       |
            +-----------------------+-----------------------+
                                    |
                                    v
                        +--------------------------+
                        |     Mosquitto Broker     |
                        +--------------------------+
                                    |
                                    v
                        +--------------------------+
                        |       nginx /mqtt        |
                        +--------------------------+
                                    |
                                    v
                        +--------------------------+
                        |      Web Browser         |
                        +--------------------------+
                                    |
                                    v
                        +--------------------------+
                        |          app.js          |
                        | (Updates index.html &    |
                        |   styled by style.css)   |
                        +--------------------------+
```

---

## 2. Component Breakdown

### A. Input Layer
* **Audio Input Sources:**
* Bluetooth Microphone stream
* Local `.wav` audio files (for testing/simulation)

### B. Processing Core (`cry_service.py`)
* **Machine Learning Engine:** Two-stage classifier model consisting of:
* `two_stage_model.py`: Model architecture and inference logic.
* `features.py`: Audio feature extraction pipeline.
* **Role:** Processes incoming audio frames in real time and classifies cry states.

### C. Messaging Layer (MQTT via Mosquitto)
The processing service broadcasts inferences and telemetry across three primary MQTT topics:

| Topic | Frequency / Trigger | Retained | Purpose |
| :--- | :--- | :--- | :--- |
| `incubator/cry/result` | Every 0.5s | No | Continuous audio window inference results. |
| `incubator/cry/state` | On state change | Yes | Current aggregated cry status (e.g., Crying, Silence, Unknown). |
| `incubator/cry/status` | Telemetry / Lifecycle | Yes | Health status (`online`, `no_mic`, `offline`). |

### D. Reverse Proxy & Frontend Integration
* **Nginx:** Acts as a reverse proxy routing WebSockets (`/mqtt`) from the client browser to the Mosquitto MQTT broker.
* **Web Client:**
* `index.html`: UI structure.
* `style.css`: Presentation styling.
* `app.js`: WebSockets listener subscribing to MQTT topics and dynamically updating UI DOM elements.

---

## 3. Data Flow Steps

1. **Audio Capture & Analysis:** `cry_service.py` receives live audio input or reads a `.wav` file, extracts features via `features.py`, and evaluates predictions using `two_stage_model.py`.
2. **MQTT Publishing:** Results are pushed to `Mosquitto` at defined intervals (0.5s for raw results, event-driven for state changes).
3. **Proxy Routing:** Nginx proxies the MQTT WebSockets protocol to client connections.
4. **UI Render:** `app.js` processes incoming MQTT messages in real time and updates `index.html` to alert users of baby cry events and system health.