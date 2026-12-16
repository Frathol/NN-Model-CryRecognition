#!/usr/bin/env python3
"""
Pencatat riwayat kejadian (event log) Smart Incubator di Raspberry Pi.

Berjalan terus sebagai layanan (systemd user service "event-log"), terlepas dari
apakah dashboard sedang dibuka. Yang dicatat ke CSV:
  - setiap alarm/peringatan dari mesin alarm fsm.py (incubator/fsm/state) saat
    MULAI dan saat KEMBALI NORMAL, beserta saran (advisory) dan nilai sensor saat itu;
  - mesin alarm berhenti mengirim (> 30 detik) dan kembali lagi;
  - node sensor ESP32 online/offline (incubator/esp32/status);
  - status deteksi tangisan (incubator/cry/status);
  - koneksi ke broker terputus/tersambung, dan pencatat ini menyala/berhenti
    (supaya celah waktu saat Pi mati terlihat di riwayat).

File  : <log-dir>/events.csv  (default ~/incubator-logs), satu file, terus ditambah.
        Kolom: date, time, level, source, event, details. UTF-8 dengan BOM agar
        Excel menampilkan "°C" dengan benar.
Unduh : server HTTP kecil di 127.0.0.1:8082 menyajikan GET /events.csv. nginx
        meneruskan http://<ip-pi>/logs/events.csv ke sini (dengan password yang
        sama dengan kamera). Tombol "Download CSV" di dashboard memakai alamat itu.

Pemakaian manual (di Pi; biasanya dijalankan oleh layanan):
  MQTT_PASSWORD='<pw fsm>' python3 event_logger.py --user fsm
"""
import argparse
import csv
import json
import os
import pathlib
import signal
import sys
import threading
import time
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

COLUMNS = ["date", "time", "level", "source", "event", "details"]

TOPIC_FSM_STATE = "incubator/fsm/state"
TOPIC_ESP_STATUS = "incubator/esp32/status"
TOPIC_CRY_STATUS = "incubator/cry/status"
TOPICS = (TOPIC_FSM_STATE, TOPIC_ESP_STATUS, TOPIC_CRY_STATUS)

# Same names and levels as the dashboard (raspberry-pi/dashboard/app.js, FSM_LABEL)
FSM_LABEL = {
    "CODE_BLUE": ("Alarm", "Code Blue"),
    "THERMAL_HAZARD": ("Alarm", "Temperature out of range"),
    "HUMIDITY_HAZARD": ("Alarm", "Humidity out of range"),
    "CRYING_DISTRESS": ("Alarm", "Baby crying"),
    "MAINS_FAIL": ("Warning", "Mains power lost"),
    "SENSOR_FAULT": ("Warning", "Sensor fault"),
    "VITAL_SIGN_ALERT": ("Warning", "Heart rate above normal"),
    "INACTIVITY_INFO": ("Warning", "No movement"),
    "POWER_WARNING": ("Warning", "Battery low"),
    "IDLE_NORMAL": ("Normal", "All readings within limits"),
}
FSM_SILENT_S = 30.0   # fsm.py publishes at least every 5 s


def label(state):
    return FSM_LABEL.get(state, ("Warning", state))


def summary(m):
    """Short sensor snapshot from fsm.py's telemetry_summary, for the details column."""
    t = m.get("telemetry_summary") or {}
    parts = []

    def add(key, fmt):
        v = t.get(key)
        if isinstance(v, (int, float)) and not isinstance(v, bool):
            parts.append(fmt.format(v))
    add("t_skin", "skin {:.1f} °C")
    add("hr", "HR {:.0f} BPM")
    add("t_air", "air {:.1f} °C")
    add("rh", "RH {:.0f} %")
    add("soc", "battery {:.0f} %")
    if t.get("cry") is True:
        parts.append("crying")
    return ", ".join(parts)


class EventTracker:
    """Turns MQTT messages into event rows. No I/O, so it can be tested on its own."""

    def __init__(self):
        self.alerts = None        # set of active fsm alerts; None until the first fsm message
        self.fsm_seen = None      # time of the last fsm message
        self.fsm_silent = False
        self.esp = None
        self.cry = None

    def handle(self, topic, text, now):
        if topic == TOPIC_FSM_STATE:
            return self._fsm(text, now)
        if topic == TOPIC_ESP_STATUS:
            v = text.strip()
            if v == self.esp:
                return []
            first, self.esp = self.esp is None, v
            lvl = "Info" if v == "online" else "Warning"
            return [(lvl, "Sensor node", f"Sensor node {v}", "status when the logger started" if first else "")]
        if topic == TOPIC_CRY_STATUS:
            v = text.strip()
            if v == self.cry:
                return []
            first, self.cry = self.cry is None, v
            lvl = "Info" if v == "online" else "Warning"
            return [(lvl, "Cry detection", f"Cry detection {v}", "status when the logger started" if first else "")]
        return []

    def _fsm(self, text, now):
        try:
            m = json.loads(text)
        except ValueError:
            return []
        if not isinstance(m, dict) or "state" not in m:
            return []
        rows = []
        self.fsm_seen = now
        if self.fsm_silent:
            self.fsm_silent = False
            rows.append(("Info", "Alarm engine", "Alarm engine sending again", ""))
        alerts = set(a for a in (m.get("active_alerts") or []) if isinstance(a, str))
        advisory = str(m.get("advisory") or "")
        snap = summary(m)
        details = " | ".join(x for x in (advisory if advisory != "Normal monitoring." else "", snap) if x)
        if self.alerts is None:
            self.alerts = alerts
            lvl, name = label(m["state"]) if alerts else ("Info", label("IDLE_NORMAL")[1])
            rows.append((lvl, "Alarm engine", f"Current state: {name}",
                         "state when the logger started" + (f" | {details}" if details else "")))
            for a in sorted(alerts - {m["state"]}):
                alvl, aname = label(a)
                rows.append((alvl, "Alarm engine", aname, "already active when the logger started"))
            return rows
        for a in sorted(alerts - self.alerts, key=lambda s: list(FSM_LABEL).index(s) if s in FSM_LABEL else 99):
            lvl, name = label(a)
            rows.append((lvl, "Alarm engine", name, details))
        for a in sorted(self.alerts - alerts):
            rows.append(("Normal", "Alarm engine", f"{label(a)[1]} back to normal", snap))
        self.alerts = alerts
        return rows

    def check_silence(self, now):
        if self.fsm_seen is not None and not self.fsm_silent and now - self.fsm_seen > FSM_SILENT_S:
            self.fsm_silent = True
            return [("Warning", "Alarm engine",
                     f"Alarm engine silent for more than {FSM_SILENT_S:.0f} s",
                     "fsm.py stopped or lost the broker; alarms are not being evaluated")]
        return []


def safe_cell(v):
    """Stop spreadsheet apps from treating a cell as a formula."""
    s = str(v)
    return "'" + s if s[:1] in ("=", "+", "-", "@") else s


class CsvLog:
    def __init__(self, path):
        self.path = pathlib.Path(path)
        self.lock = threading.Lock()
        self.path.parent.mkdir(parents=True, exist_ok=True)
        if not self.path.exists() or self.path.stat().st_size == 0:
            with open(self.path, "w", encoding="utf-8-sig", newline="") as f:
                csv.writer(f).writerow(COLUMNS)

    def write(self, rows, now=None):
        if not rows:
            return
        dt = datetime.fromtimestamp(now or time.time())
        with self.lock, open(self.path, "a", encoding="utf-8", newline="") as f:
            w = csv.writer(f)
            for lvl, src, event, details in rows:
                w.writerow([dt.strftime("%Y-%m-%d"), dt.strftime("%H:%M:%S"), lvl, src,
                            safe_cell(event), safe_cell(details)])
                print(f"[EVENT] {lvl:7} {src}: {event}" + (f" ({details})" if details else ""), flush=True)
            f.flush()
            os.fsync(f.fileno())

    def read_bytes(self):
        with self.lock:
            return self.path.read_bytes()


def make_handler(log):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            path = self.path.split("?", 1)[0]
            if path != "/events.csv":
                self.send_error(404)
                return
            body = log.read_bytes()
            name = "incubator-events_" + datetime.now().strftime("%Y-%m-%d_%H%M") + ".csv"
            self.send_response(200)
            self.send_header("Content-Type", "text/csv; charset=utf-8")
            self.send_header("Content-Disposition", f'attachment; filename="{name}"')
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, fmt, *args):
            pass
    return Handler


def main():
    ap = argparse.ArgumentParser(description="Catat riwayat kejadian inkubator ke CSV")
    ap.add_argument("--broker", default="localhost")
    ap.add_argument("--port", type=int, default=1883)
    ap.add_argument("--user", default="fsm", help="akun MQTT yang boleh membaca incubator/#")
    ap.add_argument("--password", default=os.environ.get("MQTT_PASSWORD", ""))
    ap.add_argument("--log-dir", default=str(pathlib.Path.home() / "incubator-logs"))
    ap.add_argument("--http-host", default="127.0.0.1")
    ap.add_argument("--http-port", type=int, default=8082)
    args = ap.parse_args()

    import paho.mqtt.client as mqtt

    log = CsvLog(pathlib.Path(args.log_dir) / "events.csv")
    tracker = EventTracker()
    lock = threading.Lock()
    print(f"[EVENT-LOG] Menyimpan ke {log.path}", flush=True)

    server = ThreadingHTTPServer((args.http_host, args.http_port), make_handler(log))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    print(f"[EVENT-LOG] Unduh di http://{args.http_host}:{args.http_port}/events.csv", flush=True)

    log.write([("Info", "Event logger", "Event logger started", "")])
    broker = {"up": None}

    def on_connect(client, userdata, flags, rc, props=None):
        if rc == 0:
            client.subscribe([(t, 1) for t in TOPICS])
            if broker["up"] is False:
                log.write([("Info", "Event logger", "Broker connection restored", "")])
            broker["up"] = True
        else:
            print("[EVENT-LOG] MQTT ditolak:", rc, "(cek username/password & ACL)", flush=True)

    def on_disconnect(client, userdata, *a):
        if broker["up"]:
            log.write([("Warning", "Event logger", "Broker connection lost",
                        "events are not recorded until it comes back")])
        broker["up"] = False

    def on_message(client, userdata, msg):
        now = time.time()
        with lock:
            rows = tracker.handle(msg.topic, msg.payload.decode("utf-8", errors="ignore"), now)
        log.write(rows, now)

    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id="event_logger")
    client.username_pw_set(args.user, args.password)
    client.on_connect = on_connect
    client.on_disconnect = on_disconnect
    client.on_message = on_message
    client.reconnect_delay_set(1, 30)

    stop = threading.Event()
    signal.signal(signal.SIGTERM, lambda *a: stop.set())
    signal.signal(signal.SIGINT, lambda *a: stop.set())

    while not stop.is_set():
        try:
            client.connect(args.broker, args.port, keepalive=30)
            break
        except OSError as e:
            print("[EVENT-LOG] Broker belum siap:", e, flush=True)
            stop.wait(5)
    client.loop_start()
    while not stop.wait(1.0):
        now = time.time()
        with lock:
            rows = tracker.check_silence(now)
        log.write(rows, now)

    log.write([("Info", "Event logger", "Event logger stopped", "")])
    client.loop_stop()
    server.shutdown()
    return 0


if __name__ == "__main__":
    sys.exit(main())
