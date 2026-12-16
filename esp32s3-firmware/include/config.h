#pragma once
// =====================================================================
//  Konfigurasi Node Sensor & Alarm Smart Incubator (ESP32-S3)
//  Seluruh pin GPIO, alamat I2C, jaringan, dan ambang batas dipusatkan
//  di file ini agar mudah disesuaikan dengan wiring fisik tim.
// =====================================================================

// ---------- WiFi ----------
#define WIFI_SSID       "Nama jaringan"
#define WIFI_PASSWORD   "Frathol23091"

// ---------- MQTT (Mosquitto di Raspberry Pi 5) ----------
#define MQTT_HOST       "10.223.183.158"     // IP Statis Raspberry Pi 5
#define MQTT_PORT       1883
#define MQTT_USER       "esp32"
#define MQTT_PASS       "12345678"
#define MQTT_CLIENT_ID  "incubator-esp32s3"

#define TOPIC_SENSORS     "incubator/sensors"       // Publish JSON periodik
#define TOPIC_STATUS      "incubator/esp32/status"  // LWT online / offline
#define TOPIC_CRY_STATE   "incubator/cry/state"     // Subscribe: {"crying": true/false, ...}
#define TOPIC_CRY_STATUS  "incubator/cry/status"    // Subscribe: online / no_mic / offline

// ---------- Interval & Mode Uji ----------
#define SENSOR_READ_MS       1000    // Update OLED & FSM lokal tiap 1 detik
#define PUBLISH_INTERVAL_MS  5000    // Publish JSON ke MQTT tiap 5 detik
#define USE_DUMMY_SOC        false   // false = baca Potensio 3.3V di POT_SOC_PIN

// Ubah DEMO_FAST_DELAY ke true (30 detik) saat demo, dan kembalikan ke false
// (180 detik) untuk pengambilan data paper!
#define DEMO_FAST_DELAY      true
#define HR_LOW_DELAY_MS      10000UL // 10 detik untuk BPM < 100 (ASU/CAHS)
#define HR_HIGH_DELAY_MS     (DEMO_FAST_DELAY ? 30000UL : 180000UL)

// ---------- Ambang Batas Klinis (Sinkron dengan Dashboard & fsm.py) ----------
#define SKIN_SAFE_MIN        36.2f   // °C suhu tubuh/kulit bayi (MLX90614 -> Code Blue langsung)
#define SKIN_SAFE_MAX        37.5f
#define CABIN_SAFE_MIN       32.0f   // °C suhu udara kabin (SHT31 -> CRITICAL Kabin)
#define CABIN_SAFE_MAX       34.0f

// =====================================================================
//  Pemetaan Pin Hardware ESP32-S3-DevKitC-1
// =====================================================================
// Catatan GPIO bebas (tersedia bila ingin memindahkan pin):
//   - GPIO 3  (ADC1_CH2): Kosong / bebas (sebelumnya dipakai NTC lama)
//   - GPIO 15 (ADC2_CH4): Kosong (hindari untuk ADC saat WiFi aktif; aman untuk digital)
//   - GPIO 38, 39, 40, 41, 42: Kosong (GPIO digital umum)

// ---------- 2x Bus I2C Hardware (100 kHz, kompatibel SMBus MLX90614) ----------
// Bus I2C-0 -> SHT31 (0x44) + OLED 1 (0x3C) [+ opsional MLX90614 0x5A]
#define I2C0_SDA        8
#define I2C0_SCL        9
// Bus I2C-1 -> OLED 2 (0x3C) + rekomendasi MLX90614 (0x5A)
#define I2C1_SDA        10
#define I2C1_SCL        11

// ---------- Sensor Suhu Tubuh Non-Kontak MLX90614 (I2C / SMBus) ----------
// Suplai modul GY-906 / MLX90614 ke 3V3 (bukan 5V) agar level SDA/SCL 3.3 V.
// MLX_PREFERRED_BUS:
//   -1 = Auto-detect (cek Bus I2C-1 GPIO 10/11 lebih dulu, lalu Bus I2C-0 GPIO 8/9)
//    1 = Paksa hanya Bus I2C-1 (I2C1_SDA / I2C1_SCL)
//    0 = Paksa hanya Bus I2C-0 (I2C0_SDA / I2C0_SCL)
#define MLX_I2C_ADDR       0x5A
#define MLX_PREFERRED_BUS  -1
#define MLX_TEMP_OFFSET_C  0.0f      // Offset kalibrasi (°C) terhadap termometer klinis

// ---------- Sensor Lingkungan Kabin Cadangan (DHT11) ----------
#define DHT_PIN         4
#define DHT_TYPE        DHT11

// ---------- Sensor Detak Jantung "Love" 3-Pin (ADC1) ----------
// S -> GPIO 7, + -> 3.3V, - -> GND
#define PULSE_SENSOR_PIN 7
#define HR_AVG_SIZE      5

// ---------- Tombol Mute Code Blue & Buzzer ----------
#define BUTTON_MUTE_PIN 5
#define BUZZER_PIN      6

// ---------- 3x LED Status Eksternal & RGB Onboard ----------
#define LED_GREEN_PIN   12
#define LED_YELLOW_PIN  13
#define LED_RED_PIN     14
#define NEOPIXEL_PIN    48
#define NUM_PIXELS      1

// ---------- 2x Load Cell HX711 (Berat Bayi Kiri & Kanan) ----------
#define LC1_DT          16
#define LC1_SCK         17
#define LC2_DT          18
#define LC2_SCK         21

// ---------- Sistem Dual-Power (PLN 14.6V + Panel Surya ZK-4KX + LiFePO4 12.8V) ----------
// POT_SOC_PIN (GPIO 1, ADC1_CH0): Pembacaan % baterai SoC (potensiometer demo / pembagi)
// MAINS_DETECT_PIN (GPIO 2, ADC1_CH1): Kabel kuning MAINS_FAIL dari pembagi R1=39k / R2=10k
//   sebelum Dioda Schottky #1 (+ Zener 3.3V paralel R2).
//   PLN 14.6V -> ~2.98V (atau ~2.55V saat CC); PLN padam -> 0V (tarikan R2 ke GND).
#define POT_SOC_PIN           1
#define MAINS_DETECT_PIN      2
#define MAINS_USE_ADC_DIVIDER true
#define MAINS_OK_MIN_MV       2000   // >= 2.0 V dianggap PLN terhubung (MAINS_OK)
#define MAINS_FAIL_MAX_MV     1500   // <= 1.5 V dianggap PLN padam (MAINS_FAIL)
