/* =====================================================================
 *  MQTT PALSU untuk mode uji dashboard tanpa Raspberry Pi.
 *
 *  Dipakai HANYA oleh preview_dashboard.py: server itu menyajikan file ini
 *  sebagai vendor/mqtt.min.js. File ini tidak pernah dikirim ke Pi.
 *
 *  - Meniru mqtt.connect() dari mqtt.js: login dengan username/password apa saja
 *    langsung berhasil, lalu pesan dummy dikirim ke topic yang sama dengan ESP32,
 *    layanan tangisan, dan fsm.py.
 *  - Menampilkan banner "data dummy" di atas halaman dan panel pemilih skenario
 *    beserta keterangan apa yang seharusnya terlihat di dashboard.
 *  - Pesan "alarm engine" (incubator/fsm/state) di sini hanya tiruan isi pesan
 *    fsm.py, bukan hasil logika fsm.py. Untuk menguji fsm.py sungguhan pakai
 *    test_alarm_scenarios.py di Raspberry Pi.
 * ===================================================================== */
(() => {
  "use strict";

  const KEY = "uji.scenario";
  const SCENARIOS = {
    normal: {
      title: "Normal",
      note: "Semua nilai dalam batas. Status hijau \"All readings within limits\", tidak ada alarm.",
    },
    menangis: {
      title: "Bayi menangis",
      note: "Tangisan 91 %, dugaan lapar. Banner merah \"Baby crying\". Detak jantung 172 tidak memicu alarm karena bayi sedang menangis.",
    },
    suhu_udara: {
      title: "Suhu udara tinggi",
      note: "Suhu inkubator 34,6 °C, di atas batas 34 °C. Banner merah \"Temperature out of range\", kotak suhu ditandai \"Above limit\".",
    },
    kelembapan: {
      title: "Kelembapan rendah",
      note: "Kelembapan 44 %RH, di bawah batas 50 %RH. Banner merah \"Humidity out of range\".",
    },
    kulit_dingin: {
      title: "Code Blue: suhu tubuh rendah",
      note: "Suhu tubuh (MLX90614) 35,9 °C, di bawah 36,2 °C. Langsung Code Blue tanpa jeda.",
    },
    jantung_tinggi: {
      title: "Detak jantung tinggi",
      note: "170 BPM tanpa menangis. Setelah 10 detik (jeda demo) muncul peringatan kuning \"Heart rate above normal\".",
    },
    baterai: {
      title: "Listrik PLN putus, baterai lemah",
      note: "Listrik PLN putus (beralih ke Solar + LiFePO4 15 %). Peringatan \"Mains power lost\" dan \"Battery low\". Bunyi beep hanya terdengar setelah Anda pernah mengklik halaman.",
    },
    sensor_mati: {
      title: "Sensor node mati",
      note: "ESP32 berhenti mengirim. Sekitar 10 detik kemudian status \"Sensor node\" menjadi offline, muncul peringatan \"Sensor fault\", dan pembacaan berhenti diperbarui. Alarm dari skenario sebelumnya tetap tampil karena tidak ada data baru yang menghapusnya.",
    },
  };

  let scene = "normal";
  try { const s = sessionStorage.getItem(KEY); if (s && SCENARIOS[s]) scene = s; } catch { /* storage blocked */ }
  let sceneSince = Date.now();
  const listeners = new Set();   // functions called when the scenario changes

  function setScene(s) {
    scene = s; sceneSince = Date.now();
    try { sessionStorage.setItem(KEY, s); } catch { /* storage blocked */ }
    listeners.forEach((f) => f());
    renderPanel();
  }

  // ------------------------------------------------------------------
  //  Dummy payloads, same shape as the firmware / cry service / fsm.py
  // ------------------------------------------------------------------
  const wave = (t, period, amp) => Math.sin((2 * Math.PI * t) / period) * amp;
  const noise = (amp) => (Math.random() - 0.5) * amp;

  function sensors(t) {
    const s = scene;
    const air = s === "suhu_udara" ? 34.6 + noise(0.1) : 33.2 + wave(t, 90, 0.4) + noise(0.1);
    const hum = s === "kelembapan" ? 44 + noise(0.6) : 62 + wave(t, 150, 4) + noise(0.5);
    const skin = s === "kulit_dingin" ? 35.9 + noise(0.04) : 36.7 + wave(t, 120, 0.15) + noise(0.04);
    const bpm = s === "menangis" ? 172 + Math.round(noise(4))
      : s === "jantung_tinggi" ? 170 + Math.round(noise(3))
        : 138 + Math.round(wave(t, 60, 8) + noise(3));
    const total = 2850 + wave(t, 300, 4) + noise(3);
    return {
      mlx90614: { temp: +skin.toFixed(2), ambient: +air.toFixed(2), sensor_ok: true },
      sht31: { temp: +air.toFixed(2), hum: +hum.toFixed(1) },
      dht11: { temp: +(air - 0.4 + noise(0.6)).toFixed(1), hum: +(hum + noise(3)).toFixed(1) },
      heart: { bpm, contact: true, ir: 82000, sensor_ok: true },
      weight: { total_g: +total.toFixed(0), left_g: +(total / 2 - 6).toFixed(0), right_g: +(total / 2 + 6).toFixed(0), sensor_ok: true, calibrated: true },
      power: s === "baterai"
        ? { soc_pct: 15, mains_ok: false, mains_mv: 120, backup_source: "SOLAR_LIFEPO4_AUTONOMOUS", status: "SOLAR+LIFEPO4" }
        : { soc_pct: 88, mains_ok: true, mains_mv: 2980, backup_source: "SOLAR_LIFEPO4_AUTONOMOUS", status: "PLN+SOLAR:OK" },
      alarm: { fsm_state: "NORMAL", buzzer_muted: false, hr_high_delay_s: 10 },
      fsm_state: "NORMAL",
      uptime_s: t,
      rssi: -52,
    };
  }

  function fsmState() {
    const held = (Date.now() - sceneSince) / 1000;
    const pick = {
      normal: ["IDLE_NORMAL", "Normal monitoring."],
      menangis: ["CRYING_DISTRESS", "Baby crying. [Stage-2 advisory suggestion: hungry (72%) - non-diagnostic]."],
      suhu_udara: ["THERMAL_HAZARD", "Air temperature above 34.0 °C. Inspect the heater and the hood."],
      kelembapan: ["HUMIDITY_HAZARD", "Humidity below 50 %RH. Check the water reservoir."],
      kulit_dingin: ["CODE_BLUE", "Skin temperature below 36.2 °C. Check the baby now."],
      jantung_tinggi: held >= 10 ? ["VITAL_SIGN_ALERT", "Heart rate above normal for the set delay."] : ["IDLE_NORMAL", "Normal monitoring."],
      baterai: ["MAINS_FAIL", "Mains power lost, running on battery (15%)."],
      sensor_mati: ["SENSOR_FAULT", "No data from the sensor node."],
    }[scene];
    const alerts = pick[0] === "IDLE_NORMAL" ? [] : scene === "baterai" ? ["MAINS_FAIL", "POWER_WARNING"] : [pick[0]];
    return { state: pick[0], active_alerts: alerts, advisory: pick[1], ts: Date.now() / 1000 };
  }

  function cry() {
    const c = scene === "menangis";
    return {
      result: { cry_prob: c ? 0.91 : 0.03 + Math.random() * 0.03, level_db: c ? 68 : 40 + Math.round(noise(4)), label: c ? "cry" : "silence", source: "mic" },
      state: c ? { crying: true, since: sceneSince / 1000, cry_prob: 0.91, reason: "hungry", reason_conf: 0.72 } : { crying: false },
    };
  }

  // ------------------------------------------------------------------
  //  Minimal stand-in for mqtt.connect(): on/subscribe/end, string payloads
  // ------------------------------------------------------------------
  window.mqtt = {
    connect() {
      const handlers = {};
      const timers = [];
      let open = true;
      const fire = (ev, ...a) => (handlers[ev] || []).forEach((f) => { try { f(...a); } catch (e) { console.error(e); } });
      const msg = (topic, body) => open && fire("message", topic, typeof body === "string" ? body : JSON.stringify(body));
      const client = {
        on(ev, f) { (handlers[ev] = handlers[ev] || []).push(f); return client; },
        subscribe() { return client; },
        publish() { return client; },
        end() { open = false; timers.forEach(clearInterval); fire("close"); return client; },
      };
      const start = Date.now();
      let espState = null;
      const tickSensors = () => {
        const want = scene === "sensor_mati" ? "offline" : "online";
        if (want !== espState) { espState = want; msg("incubator/esp32/status", want); }
        if (want === "online") msg("incubator/sensors", sensors(Math.round((Date.now() - start) / 1000)));
      };
      const tickCry = () => { const c = cry(); msg("incubator/cry/result", c.result); msg("incubator/cry/state", c.state); };
      const tickFsm = () => msg("incubator/fsm/state", fsmState());
      setTimeout(() => {
        if (!open) return;
        fire("connect");
        msg("incubator/cry/status", "online");
        tickSensors(); tickCry(); tickFsm();
        timers.push(setInterval(tickSensors, 2000), setInterval(tickCry, 1000), setInterval(tickFsm, 5000));
        listeners.add(() => { tickSensors(); tickCry(); tickFsm(); });
      }, 300);
      return client;
    },
  };

  // ------------------------------------------------------------------
  //  "Data dummy" banner + scenario panel
  // ------------------------------------------------------------------
  const css = `
body:has(.uji-panel){padding-bottom:72px}
.uji-banner{background:#1f2a44;color:#fff;font:600 14px/1.4 system-ui,"Segoe UI",sans-serif;padding:8px 16px;text-align:center}
.uji-banner span{font-weight:400;opacity:.9}
.uji-panel{position:fixed;right:16px;bottom:16px;z-index:50;width:min(340px,calc(100vw - 32px));background:#fff;color:#121212;
  border:1px solid #1f2a44;border-top:4px solid #1f2a44;border-radius:4px;font:14px/1.4 system-ui,"Segoe UI",sans-serif;box-shadow:0 6px 24px rgba(0,0,0,.18)}
.uji-panel summary{padding:10px 14px;font-weight:700;cursor:pointer;min-height:44px;display:flex;align-items:center}
.uji-panel .uji-body{padding:0 14px 12px;max-height:60vh;overflow:auto}
.uji-panel label{display:flex;gap:8px;align-items:flex-start;padding:6px 0;cursor:pointer}
.uji-panel input{margin:3px 0 0;accent-color:#1f2a44}
.uji-panel .uji-note{margin:8px 0 0;padding:8px 10px;background:#eef1f7;border-radius:3px;font-size:13px}
.uji-panel .uji-foot{margin:8px 0 0;font-size:12px;color:#5d5c56}`;

  function mountUi() {
    if (document.getElementById("uji-panel")) return;
    const style = document.createElement("style"); style.textContent = css; document.head.appendChild(style);

    const banner = document.createElement("div");
    banner.className = "uji-banner"; banner.setAttribute("role", "note");
    banner.innerHTML = "MODE UJI: DATA DUMMY <span>· Semua angka buatan, bukan dari inkubator. Username dan password apa saja diterima.</span>";
    document.body.prepend(banner);
    if (!document.getElementById("overview")) return;   // sign-in page: banner only, no scenario panel

    const panel = document.createElement("details");
    panel.className = "uji-panel"; panel.id = "uji-panel";
    panel.open = window.innerWidth > 760;
    const sum = document.createElement("summary"); sum.textContent = "Skenario uji (data dummy)";
    const body = document.createElement("div"); body.className = "uji-body";
    const group = document.createElement("div"); group.setAttribute("role", "radiogroup"); group.setAttribute("aria-label", "Skenario uji");
    for (const [id, sc] of Object.entries(SCENARIOS)) {
      const lab = document.createElement("label");
      const r = document.createElement("input"); r.type = "radio"; r.name = "uji-scene"; r.value = id;
      r.addEventListener("change", () => setScene(id));
      lab.append(r, document.createTextNode(sc.title));
      group.appendChild(lab);
    }
    const note = document.createElement("p"); note.className = "uji-note"; note.id = "uji-note"; note.setAttribute("aria-live", "polite");
    const foot = document.createElement("p"); foot.className = "uji-foot";
    foot.textContent = "Pesan alarm engine di sini tiruan, bukan hasil fsm.py. Kamera tidak tersedia. Download CSV hanya berisi kejadian sejak halaman dibuka, karena riwayat lengkap ada di Raspberry Pi.";
    body.append(group, note, foot);
    panel.append(sum, body);
    document.body.appendChild(panel);
    renderPanel();
  }

  function renderPanel() {
    const note = document.getElementById("uji-note");
    if (!note) return;
    document.querySelectorAll('input[name="uji-scene"]').forEach((r) => { r.checked = r.value === scene; });
    note.textContent = "Yang seharusnya terlihat: " + SCENARIOS[scene].note;
  }

  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", mountUi);
  else mountUi();
})();
