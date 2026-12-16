# Skrip Utilitas & Deployment (`raspberry-pi/scripts`)

Kumpulan skrip otomasi untuk instalasi, pengujian simulasi, pencatatan dataset CSV, dan sinkronisasi kode antara laptop pengembangan dan **Raspberry Pi 5**.

## Daftar Skrip

| Nama Berkas | Lingkungan | Fungsi Utama |
| :--- | :--- | :--- |
| `setup_pi.sh` | Bash (Pi) | Instalasi awal Mosquitto, Nginx, Python venv, dan akun MQTT. |
| `setup_autostart.sh` | Bash (Pi) | Mengaktifkan systemd service agar berjalan otomatis saat boot. |
| `setup_camera.sh` | Bash (Pi) | Konfigurasi layanan streaming kamera Raspberry Pi. |
| `connect_bt_mic.sh` | Bash (Pi) | Menghubungkan mikrofon Bluetooth dengan profil HFP/HSP secara otomatis. |
| `dummy_esp32.sh` | Bash (Pi/Linux) | Simulator publikasi payload JSON `incubator/sensors` tanpa perangkat ESP32 fisik. |
| `mqtt_to_csv.py` | Python 3 | Merekam telemetri sensor & hasil inferensi tangisan dari MQTT ke berkas CSV eksperimen. |
| `test_alarm_scenarios.py` | Python 3 | Pengujian skenario klinis FSM (*Normal*, *Cry Watch*, *Pre-Alarm*, *Code Blue*, *Thermal Cutoff*). |
| `check_health.sh` | Bash (Pi) | Memeriksa status layanan Mosquitto, Nginx, dan systemd service inkubator. |
| `kirim_ke_pi.ps1` | PowerShell (Windows) | Mengirim perubahan dashboard & `fsm.py` ke Raspberry Pi melalui SSH/SCP. |
| `ambil_dari_pi.ps1` | PowerShell (Windows) | Mengambil snapshot konfigurasi dan berkas terbaru dari Raspberry Pi ke lokal. |
| `pasang_kiriman.sh` | Bash (Pi) | Memasang berkas kiriman di Raspberry Pi dan me-restart layanan terkait. |
| `../event-log/event_logger.py` | Python 3 (Pi, layanan `event-log`) | Mencatat riwayat alarm dan status perangkat ke `~/incubator-logs/events.csv` secara terus-menerus; diunduh lewat tombol **Download CSV** di Event log. |
| `preview_dashboard.py` | Python 3 (Windows/Linux) | Menjalankan dashboard di laptop dengan **data dummy**, tanpa Raspberry Pi, broker, maupun ESP32. Memakai `preview/fake_mqtt.js`. |

## Uji dashboard dengan data dummy (tanpa Raspberry Pi)

Untuk melihat tampilan dashboard dan reaksinya terhadap alarm tanpa perangkat apa pun. Dari folder repo:

```powershell
py -3 raspberry-pi/scripts/preview_dashboard.py
```

(di Linux: `python3 raspberry-pi/scripts/preview_dashboard.py`; bila port 8080 terpakai tambahkan `--port 8090`)

1. Browser terbuka di `http://localhost:8080`. Login dengan username dan password **apa saja**.
2. Di atas halaman ada banner **MODE UJI: DATA DUMMY** sebagai tanda bahwa semua angka buatan.
3. Pilih skenario di panel **Skenario uji** (kanan bawah). Di bawah pilihan tertulis apa yang seharusnya terlihat di dashboard.

| Skenario | Data yang dikirim | Yang seharusnya terlihat |
| :--- | :--- | :--- |
| Normal | Semua nilai dalam batas | Status hijau "All readings within limits" |
| Bayi menangis | Tangisan 91 %, dugaan lapar, BPM 172 | Banner merah "Baby crying"; BPM tinggi tidak memicu alarm |
| Suhu udara tinggi | SHT31 34,6 °C | Banner merah "Temperature out of range", kotak suhu "Above limit" |
| Kelembapan rendah | 44 %RH | Banner merah "Humidity out of range" |
| Code Blue: suhu tubuh rendah | MLX90614 35,9 °C | Banner merah "Code Blue", langsung tanpa jeda |
| Detak jantung tinggi | 170 BPM tanpa menangis | Setelah 10 detik (jeda demo): peringatan kuning "Heart rate above normal" |
| Listrik PLN putus, baterai lemah | Mains putus (beralih ke Solar + LiFePO4), baterai 15 % | Peringatan "Mains power lost" dan "Battery low" |
| Sensor node mati | ESP32 berhenti mengirim | ~10 detik kemudian "Sensor node: offline" dan "Sensor fault" |

Batasan mode ini:

- File dashboard tidak diubah. Server hanya mengganti `vendor/mqtt.min.js` dengan `preview/fake_mqtt.js`, dan file itu tidak ikut terpasang ke `/var/www` di Pi.
- Pesan *alarm engine* (`incubator/fsm/state`) hanya tiruan isi pesan `fsm.py`, bukan hasil logika `fsm.py`. Untuk menguji `fsm.py` sungguhan pakai `test_alarm_scenarios.py` di Pi.
- Grafik memakai Chart.js dari CDN, jadi laptop perlu internet. Kamera tidak tersedia.
- **Download CSV** di mode ini hanya berisi kejadian sejak halaman dibuka, karena riwayat lengkap ada di Raspberry Pi.

## Riwayat kejadian (event log) dan unduh CSV

Riwayat lengkap disimpan **di Raspberry Pi** oleh layanan `event-log` (`raspberry-pi/event-log/event_logger.py`), bukan di browser. Layanan ini menyala otomatis bersama Pi dan tetap mencatat walaupun dashboard tidak dibuka.

- **Lokasi file:** `~/incubator-logs/events.csv` di Pi. Satu file yang terus ditambah. Kolomnya `date, time, level, source, event, details`, dan isinya bisa dibuka di Excel.
- **Yang dicatat:**
  - setiap alarm/peringatan dari `fsm.py` saat mulai dan saat kembali normal, beserta saran dan nilai sensor saat itu;
  - mesin alarm berhenti mengirim;
  - ESP32 dan deteksi tangisan online/offline;
  - koneksi broker terputus;
  - pencatat menyala/berhenti, sehingga celah saat Pi mati terlihat.
- **Cara mengunduh:** tombol **Download CSV** di bagian Event log dashboard (`http://<ip-pi>/logs/events.csv`). Browser meminta password yang sama dengan kamera (`setup_camera.sh`). Kalau pencatat tidak bisa dijangkau, dashboard mengunduh kejadian sejak halaman dibuka dan menuliskan alasannya.
- **Pemasangan:** otomatis oleh `kirim_ke_pi.ps1` → `pasang_kiriman.sh` (memasang layanan dan konfigurasi nginx `/logs/`, diuji dengan `nginx -t`), atau `setup_autostart.sh`. Layanan memakai akun MQTT `fsm` yang sudah ada (hanya membaca).
- **Cek di Pi:**

  ```bash
  systemctl --user status event-log
  ```

  ```bash
  tail ~/incubator-logs/events.csv
  ```

Tabel Event log di dashboard tetap menampilkan 50 kejadian terakhir sejak halaman dibuka, termasuk aksi kamera yang hanya terjadi di browser.
