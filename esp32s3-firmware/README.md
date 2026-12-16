# ESP32-S3 Incubator Firmware

Firmware mikrokontroler **ESP32-S3 (DevKitC-1)** untuk akuisisi sensor klinis, evaluasi FSM & *Code Blue* lokal, tampilan 2× OLED, alarm lokal (LED + buzzer + tombol mute), pemantauan *Dual-Charging Power* (PLN + Panel Surya/LiFePO4), serta pengiriman telemetri real-time melalui protokol MQTT.

---

## Fitur Utama
- **Sensor Suhu Tubuh Non-Kontak (`MLX90614` / GY-906)**:
  - Mengukur suhu tubuh/kulit bayi secara inframerah non-kontak pada alamat I2C/SMBus **`0x5A`** (`100 kHz`).
  - Memicu **Code Blue** langsung apabila suhu tubuh keluar dari rentang aman `36.2–37.5 °C`.
- **Dual-I2C Architecture (`100 kHz`, SMBus-compatible)**:
  - `I2C_Bus0` (`GPIO 8 / GPIO 9`): **SHT31** (`0x44`, suhu & kelembapan kabin utama) + **OLED 1** (`0x3C`) + opsional MLX90614 (`0x5A`).
  - `I2C_Bus1` (`GPIO 10 / GPIO 11`): **OLED 2** (`0x3C`) + rekomendasi **MLX90614** (`0x5A`, auto-detect di Bus 1 lalu Bus 0).
- **Sensor Cadangan Kabin (`DHT11`)**:
  - Terpasang di **GPIO 4** sebagai pembanding/cadangan SHT31.
- **Sensor Detak Jantung 3-Pin ("Love" Pulse Sensor)**:
  - Terpasang di **GPIO 7 (ADC1)** dan dibaca pada task FreeRTOS tersendiri (`pulseSensorTask`, `~100 Hz`) di Core 1 dengan deteksi kontak kulit terkalibrasi.
- **Timbangan Bayi Dual Load Cell (`2× HX711`)**:
  - Load Cell Kiri pada **GPIO 16 (DT) / GPIO 17 (SCK)** dan Load Cell Kanan pada **GPIO 18 (DT) / GPIO 21 (SCK)**.
- **Sistem Dual-Charging Mandiri (PLN 14.6V + Panel Surya 9V/ZK-4KX + LiFePO4 12.8V 6Ah)**:
  - Perpindahan daya PLN ↔ Baterai/Surya terjadi secara pasif di level hardware (**0 ms**, *diode OR-ing*).
  - **Deteksi PLN (`MAINS_FAIL`)** membaca pembagi tegangan `R1 = 39 kΩ / R2 = 10 kΩ` (+ Zener `3.3 V`) melalui **GPIO 2 (ADC1_CH1)** dengan histeresis analog (`>= 2000 mV` = PLN OK, `<= 1500 mV` = PLN padam).
  - **Simulasi/Indikator SoC Baterai (`POT_SOC_PIN`)** dibaca melalui **GPIO 1 (ADC1_CH0)**.

---

## Tabel Pinout Lengkap ESP32-S3 (DevKitC-1)

> Seluruh definisi pin di bawah terpusat di [`include/config.h`](include/config.h) dan dipakai langsung oleh [`src/main.cpp`](src/main.cpp).

| Komponen / Fungsi | Pin Modul | Pin ESP32-S3 | Jalur / Keterangan |
| :--- | :--- | :--- | :--- |
| **Potensiometer / Sensor SoC Baterai** | Out | **GPIO 1** | `ADC1_CH0` (input `0–3.1 V` → `0–100%` SoC) |
| **Sensor `MAINS_FAIL` (PLN)** | Kabel Kuning (`R1=39k / R2=10k`) | **GPIO 2** | `ADC1_CH1` (`INPUT`, histeresis `< 1.5 V` FAIL / `> 2.0 V` OK) |
| **DHT11 (Cadangan Kabin)** | DATA | **GPIO 4** | Pull-up `10 kΩ` ke `3V3` (bila modul belum ada resistor) |
| **Tombol Mute Code Blue** | Switch → GND | **GPIO 5** | `INPUT_PULLUP` (aktif `LOW`, mematikan buzzer *latched* Code Blue) |
| **Buzzer Alarm Lokal** | `+` / Signal | **GPIO 6** | Output digital (`CRITICAL` 200 ms, `WARN` 600 ms) |
| **Pulse Sensor 3-Pin ("Love")** | `S` (Signal) | **GPIO 7** | `ADC1_CH6` (`+` → `3V3`, `-` → `GND`, `~100 Hz` Core 1) |
| **Bus I2C-0 (SHT31 + OLED 1)** | SDA / SCL | **GPIO 8** / **GPIO 9** | `100 kHz`; SHT31 (`0x44`) + OLED 1 (`0x3C`) |
| **Bus I2C-1 (OLED 2 + MLX90614)** | SDA / SCL | **GPIO 10** / **GPIO 11** | `100 kHz`; OLED 2 (`0x3C`) + rekomendasi MLX90614 (`0x5A`) |
| **LED Status Hijau (`NORMAL`)** | Anoda (+ resistor) | **GPIO 12** | Output digital `HIGH` saat `NORMAL` |
| **LED Status Kuning (`WARN`)** | Anoda (+ resistor) | **GPIO 13** | Output digital `HIGH` saat `WARN` |
| **LED Status Merah (`CRITICAL`)** | Anoda (+ resistor) | **GPIO 14** | Output digital `HIGH` saat `CRITICAL` / `CODE_BLUE` |
| **HX711 #1 (Load Cell Kiri)** | DT / SCK | **GPIO 16** / **GPIO 17** | `VCC` → `3V3`, `GND` → `GND` |
| **HX711 #2 (Load Cell Kanan)** | DT / SCK | **GPIO 18** / **GPIO 21** | `VCC` → `3V3`, `GND` → `GND` |
| **RGB LED Status WiFi/MQTT** | NeoPixel Onboard | **GPIO 48** | Bawaan board DevKitC-1 (kedip ungu = offline, biru/hijau = online) |
| **Suplai Daya dari `XL4015 #2`** | `OUT+` (`5.00 V`) / `OUT-` | **`5V` (`VIN`)** / **`GND`** | **Jangan** sambung `5V` ke pin `3V3` |

---

## Panduan Pemilihan Pin MLX90614 & Pin GPIO yang Masih Kosong

1. **Penempatan MLX90614 (`0x5A`):**
   - MLX90614 dapat dipasang pada **Bus I2C-1 (`GPIO 10` SDA / `GPIO 11` SCL)** maupun **Bus I2C-0 (`GPIO 8` SDA / `GPIO 9` SCL)**. Alamat `0x5A` tidak bentrok dengan `SHT31` (`0x44`) maupun `OLED` (`0x3C`).
   - Secara default (`MLX_PREFERRED_BUS = -1` di `include/config.h`), firmware otomatis mendeteksi MLX90614 pada Bus I2C-1 lebih dulu lalu Bus I2C-0.
   - Pastikan **pin `VIN` modul MLX90614 (GY-906) disambung ke `3V3` ESP32-S3** (bukan `5V`) agar level sinyal `SDA/SCL` tetap `3.3 V`, dan kedua bus tetap di `100 kHz` (batas SMBus MLX90614).
2. **Pin GPIO Bebas (Jika Tim Ingin Memindahkan Pin):**
   - **`GPIO 3` (`ADC1_CH2`)**: **Kosong/bebas** (sebelumnya dipakai NTC lama; aman untuk sinyal analog maupun digital).
   - **`GPIO 15`**: Kosong (aman untuk digital; hindari ADC karena `ADC2` bentrok dengan WiFi).
   - **`GPIO 38, 39, 40, 41, 42`**: Kosong untuk I/O digital umum (atau I2C remapping via `I2C1_SDA`/`I2C1_SCL` di `include/config.h`).
   - *Catatan:* Hindari `GPIO 19/20` (USB D-/D+ native), `GPIO 26–37` (SPI Flash/PSRAM pada beberapa varian ESP32-S3), dan `GPIO 0/45/46` (strapping pin).

---

## Build & Upload (PlatformIO)

1. Sesuaikan kredensial WiFi, IP broker MQTT, dan opsi pin/kalibrasi (`MLX_TEMP_OFFSET_C`, `DEMO_FAST_DELAY`) di [`include/config.h`](include/config.h).
2. Jalankan perintah kompilasi dan unggah:
   ```bash
   pio run -t upload
   pio device monitor -b 115200
   ```
