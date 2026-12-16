#!/usr/bin/env python3
"""
Mode uji dashboard dengan DATA DUMMY, tanpa Raspberry Pi, broker, maupun ESP32.

Server lokal ini menyajikan folder raspberry-pi/dashboard apa adanya, kecuali
satu file: permintaan vendor/mqtt.min.js dibelokkan ke preview/fake_mqtt.js,
yaitu MQTT palsu yang mengirim data dummy dan menampilkan panel pemilih skenario.
File dashboard tidak diubah sama sekali.

Pemakaian (dari folder repo, Windows atau Linux):
    py -3 raspberry-pi/scripts/preview_dashboard.py          # Windows
    python3 raspberry-pi/scripts/preview_dashboard.py        # Linux / Pi
    ... --port 8090   # bila port 8080 sedang dipakai

Lalu buka http://localhost:8080 , login dengan username/password apa saja,
dan pilih skenario di panel kanan bawah. Hentikan dengan Ctrl+C.

Catatan:
- Grafik memakai Chart.js dari CDN (folder vendor/ tidak ada di repo), jadi
  laptop perlu internet. Tanpa internet grafik menampilkan pesan "Charts are unavailable".
- Kamera tidak tersedia di mode ini.
- Pesan "alarm engine" hanya tiruan isi pesan fsm.py. Untuk menguji logika fsm.py
  sungguhan pakai test_alarm_scenarios.py di Raspberry Pi.
"""
import argparse
import functools
import http.server
import pathlib
import sys
import webbrowser

HERE = pathlib.Path(__file__).resolve().parent
DASHBOARD = HERE.parent / "dashboard"
FAKE_MQTT = HERE / "preview" / "fake_mqtt.js"


class Handler(http.server.SimpleHTTPRequestHandler):
    def translate_path(self, path):
        if path.split("?", 1)[0] == "/vendor/mqtt.min.js":
            return str(FAKE_MQTT)
        return super().translate_path(path)

    def end_headers(self):
        # Never cache: edits to the dashboard show up on a plain reload
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def log_request(self, code="-", size="-"):
        # Quiet: only report failed requests, except the camera and the optional vendor/ files
        code = int(getattr(code, "value", code)) if str(getattr(code, "value", code)).isdigit() else 0
        path = self.path.split("?", 1)[0]
        if code >= 400 and not path.startswith(("/camera/", "/vendor/")):
            sys.stderr.write(f"  {code} {path}\n")

    def log_error(self, fmt, *args):
        pass


def main():
    ap = argparse.ArgumentParser(description="Uji dashboard dengan data dummy, tanpa Raspberry Pi")
    ap.add_argument("--port", type=int, default=8080)
    ap.add_argument("--no-browser", action="store_true", help="jangan buka browser otomatis")
    args = ap.parse_args()

    for p in (DASHBOARD / "index.html", FAKE_MQTT):
        if not p.exists():
            sys.exit(f"File tidak ditemukan: {p}")

    handler = functools.partial(Handler, directory=str(DASHBOARD))
    try:
        server = http.server.ThreadingHTTPServer(("127.0.0.1", args.port), handler)
    except OSError:
        sys.exit(f"Port {args.port} sedang dipakai. Coba: --port {args.port + 10}")

    url = f"http://localhost:{args.port}/"
    print("MODE UJI: DATA DUMMY")
    print(f"  Dashboard : {url}")
    print("  Login     : username dan password apa saja")
    print("  Skenario  : pilih di panel kanan bawah halaman")
    print("  Berhenti  : Ctrl+C")
    if not args.no_browser:
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nSelesai.")


if __name__ == "__main__":
    main()
