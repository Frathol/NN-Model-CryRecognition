#!/usr/bin/env bash
# =====================================================================
#  Pasang kiriman proyek dari laptop di Raspberry Pi.
#  Dipanggil otomatis oleh kirim_ke_pi.ps1, atau manual dari folder kiriman:
#    bash ~/kiriman-code-blue/raspberry-pi/scripts/pasang_kiriman.sh            # cari repo otomatis
#    bash ~/kiriman-code-blue/raspberry-pi/scripts/pasang_kiriman.sh <folder-repo>
#
#  Isi kiriman memakai susunan folder yang sama dengan repo. Yang dilakukan:
#   1. Backup file repo yang akan ditimpa, dashboard di /var/www/smart-incubator,
#      ACL Mosquitto dan layanan fsm ke ~/backup-pi_<tanggal>.
#   2. Salin semua file kiriman ke repo (config.yaml cry-recognition TIDAK disentuh).
#   3. Salin dashboard ke /var/www/smart-incubator.
#   4. Pasang ACL repo ke /etc/mosquitto bila tidak menghapus akun yang sedang dipakai.
#   5. Bila belum ada: akun MQTT 'fsm' dan izin ESP32 membaca status tangisan.
#   6. Jalankan ulang cry-recognition bila cry_service.py berubah, dan layanan fsm.
#   7. Pasang layanan event-log (riwayat alarm ke CSV) dan konfigurasi nginx repo
#      (diuji dengan nginx -t; bila gagal, konfigurasi lama dikembalikan).
# =====================================================================
set -euo pipefail

BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"   # akar folder kiriman
REPO="${1:-}"
WEB_ROOT="${WEB_ROOT:-/var/www/smart-incubator}"
ACL="${ACL:-/etc/mosquitto/smart-incubator.acl}"
ACL_OWNER="${ACL_OWNER:-root:mosquitto}"
PASSWD="${PASSWD:-/etc/mosquitto/passwd}"
CONF_DIR="$HOME/.config/smart-incubator"
UNIT="$HOME/.config/systemd/user/fsm.service"
LOG_UNIT="$HOME/.config/systemd/user/event-log.service"
NGINX_SITE="${NGINX_SITE:-/etc/nginx/sites-available/smart-incubator}"
CRY_SVC="raspberry-pi/cry-recognition/cry_service.py"
KEEP="raspberry-pi/cry-recognition/config.yaml"   # berisi password layanan di Pi -> jangan ditimpa

step() { echo -e "\n\033[1;36m==> $*\033[0m"; }
warn() { echo -e "\033[1;33m[!] $*\033[0m"; }

[[ $EUID -eq 0 ]] && { echo "Jalankan sebagai user biasa (bukan root/sudo)."; exit 1; }
[[ -f "$BASE/raspberry-pi/systemd/fsm.service" ]] || { echo "Isi kiriman tidak lengkap di $BASE."; exit 1; }

# File dari Windows bisa berakhiran CRLF; bash dan systemd tidak menerimanya
find "$BASE" -type f \( -name '*.sh' -o -name '*.service' -o -name '*.acl' -o -name '*.py' \
     -o -name '*.yaml' -o -name '.gitignore' \) -exec sed -i 's/\r$//' {} +

# ---------------------------------------------------------------------
step "Mencari folder repo di Pi"
if [[ -z "$REPO" ]]; then
  mapfile -t found < <(find "$HOME" -maxdepth 4 -type f -name fsm.py -not -path "$BASE/*" \
                         -not -path '*/backup*' -not -path '*/.venv/*' 2>/dev/null \
                       | while read -r f; do d=$(dirname "$f"); [[ -d "$d/raspberry-pi/dashboard" ]] && echo "$d"; done)
  if (( ${#found[@]} == 0 )); then
    echo "Folder repo tidak ditemukan di $HOME."
    echo "Ulangi dengan menyebut foldernya, contoh: bash $0 /home/$(id -un)/Documents/i2aspo-incubator"
    exit 1
  elif (( ${#found[@]} == 1 )); then
    REPO="${found[0]}"
  else
    echo "Ada ${#found[@]} folder repo:"; printf '  %s\n' "${found[@]}"
    # 1) Pilih folder yang dipakai layanan yang sudah terpasang (path terpanjang yang cocok)
    units=$(cat "$HOME/.config/systemd/user/fsm.service" "$HOME/.config/systemd/user/cry-recognition.service" \
                /etc/systemd/system/incubator-camera.service 2>/dev/null || true)
    for d in "${found[@]}"; do
      if grep -qF "$d/" <<<"$units" && (( ${#d} > ${#REPO} )); then REPO="$d"; fi
    done
    if [[ -n "$REPO" ]]; then
      echo "Dipilih (dipakai layanan yang sudah terpasang): $REPO"
    else
      # 2) Tidak ada layanan yang menunjuk: pilih folder terluar bila folder lain ada di dalamnya
      outer=$(printf '%s\n' "${found[@]}" | awk '{ print length, $0 }' | sort -n | head -1 | cut -d' ' -f2-)
      for d in "${found[@]}"; do
        [[ "$d" == "$outer" || "$d" == "$outer"/* ]] || { outer=""; break; }
      done
      if [[ -z "$outer" ]]; then
        echo "Tidak bisa memilih otomatis. Ulangi dengan menyebut foldernya: bash $0 <folder-repo>"
        exit 1
      fi
      REPO="$outer"
      echo "Dipilih folder terluar (belum ada layanan yang menunjuk ke salah satunya): $REPO"
    fi
  fi
fi
REPO="$(cd "$REPO" && pwd)"
[[ -d "$REPO/raspberry-pi/dashboard" ]] || { echo "$REPO bukan folder repo (tidak ada raspberry-pi/dashboard)."; exit 1; }
echo "Repo: $REPO"
CRY_DIR="$REPO/raspberry-pi/cry-recognition"

mapfile -t FILES < <(cd "$BASE" && find . -type f ! -name 'kiriman.tgz' | sed 's|^\./||' | sort)
FILES=("${FILES[@]/#$KEEP/}")   # buang config.yaml bila ikut terkirim
mapfile -t FILES < <(printf '%s\n' "${FILES[@]}" | sed '/^$/d')

# ---------------------------------------------------------------------
B="$HOME/backup-pi_$(date +%Y%m%d_%H%M%S)"
step "Backup versi yang sekarang ke $B"
mkdir -p "$B/www" "$B/repo"
[[ -d "$WEB_ROOT" ]] && sudo cp -a "$WEB_ROOT/." "$B/www/"
for f in "${FILES[@]}"; do
  if [[ -f "$REPO/$f" ]]; then mkdir -p "$B/repo/$(dirname "$f")"; cp -a "$REPO/$f" "$B/repo/$f"; fi
done
sudo test -f "$ACL" && sudo cp "$ACL" "$B/etc-smart-incubator.acl"
[[ -f "$UNIT" ]] && cp "$UNIT" "$B/"
[[ -f "$LOG_UNIT" ]] && cp "$LOG_UNIT" "$B/"
sudo test -f "$NGINX_SITE" && sudo cp "$NGINX_SITE" "$B/nginx-smart-incubator.conf"
sudo chown -R "$(id -un):$(id -gn)" "$B"
cat > "$B/KEMBALIKAN.txt" <<TXT
Mengembalikan versi sebelum kiriman $(date '+%Y-%m-%d %H:%M'):
  cp -a $B/repo/. $REPO/
  sudo cp -a $B/www/. $WEB_ROOT/
  sudo cp $B/etc-smart-incubator.acl $ACL && sudo systemctl restart mosquitto
  systemctl --user restart fsm cry-recognition
  sudo cp $B/nginx-smart-incubator.conf $NGINX_SITE && sudo systemctl reload nginx
File yang sebelumnya belum ada di repo tidak dihapus otomatis.
TXT

# ---------------------------------------------------------------------
step "Menyalin file proyek ke repo"
cry_before=$(md5sum "$REPO"/raspberry-pi/cry-recognition/*.py 2>/dev/null | md5sum | cut -d' ' -f1 || true)
cam_before=$(md5sum "$REPO/raspberry-pi/camera/camera_service.py" 2>/dev/null | cut -d' ' -f1 || true)
n_new=0; n_upd=0; n_same=0
for f in "${FILES[@]}"; do
  if [[ ! -f "$REPO/$f" ]]; then
    echo "  baru       $f"; n_new=$((n_new + 1))
  elif cmp -s "$BASE/$f" "$REPO/$f"; then
    n_same=$((n_same + 1)); continue
  else
    echo "  diperbarui $f"; n_upd=$((n_upd + 1))
  fi
  mkdir -p "$REPO/$(dirname "$f")"
  cp "$BASE/$f" "$REPO/$f"
done
echo "Baru: $n_new, diperbarui: $n_upd, sudah sama: $n_same. ($KEEP di Pi tidak diubah)"

step "Memasang dashboard ke $WEB_ROOT"
sudo mkdir -p "$WEB_ROOT"
sudo cp "$BASE"/raspberry-pi/dashboard/* "$WEB_ROOT/"
ls -1 "$WEB_ROOT"

# ---------------------------------------------------------------------
step "ACL Mosquitto"
if ! sudo test -f "$ACL"; then
  warn "ACL $ACL tidak ditemukan. Jalankan setup_pi.sh dulu."; exit 1
fi
acl_changed=0
REPO_ACL="$REPO/raspberry-pi/mosquitto/smart-incubator.acl"
if [[ ! -f "$REPO_ACL" ]]; then
  echo "ACL repo tidak ada; ACL aktif tidak diubah."
elif sudo cmp -s "$REPO_ACL" "$ACL"; then
  echo "ACL aktif sudah sama dengan ACL repo."
else
  missing=$(comm -23 <(sudo grep -E '^user ' "$ACL" | awk '{print $2}' | sort -u) \
                     <(grep -E '^user ' "$REPO_ACL" | awk '{print $2}' | sort -u))
  if [[ -n "$missing" ]]; then
    warn "ACL aktif punya akun yang tidak ada di ACL repo: $(echo $missing). ACL aktif tidak ditimpa."
  else
    sudo cp "$REPO_ACL" "$ACL"
    sudo chown "$ACL_OWNER" "$ACL"; sudo chmod 640 "$ACL"
    echo "ACL repo dipasang ke $ACL (yang lama ada di backup)."
    acl_changed=1
  fi
fi

step "Akun MQTT 'fsm'"
if sudo grep -q '^user fsm' "$ACL" && [[ -f "$CONF_DIR/fsm.env" ]]; then
  echo "Sudah ada, tidak diubah."
else
  echo "Akun 'fsm' belum lengkap. Buat password-nya sekarang (dipakai fsm.py untuk masuk ke broker)."
  while true; do
    read -rsp "Password MQTT untuk user 'fsm': " p1; echo
    read -rsp "Ulangi password: " p2; echo
    [[ -n "$p1" && "$p1" == "$p2" ]] && break
    echo "Tidak cocok / kosong, ulangi."
  done
  sudo mosquitto_passwd -b "$PASSWD" fsm "$p1"
  if ! sudo grep -q '^user fsm' "$ACL"; then
    printf '\n# Mesin alarm FSM (fsm.py): baca semua, tulis keputusan alarm\nuser fsm\ntopic read  incubator/#\ntopic write incubator/fsm/state\n' \
      | sudo tee -a "$ACL" >/dev/null
  fi
  mkdir -p "$CONF_DIR"
  ( umask 077; printf 'MQTT_PASSWORD=%s\n' "$p1" > "$CONF_DIR/fsm.env" )
  acl_changed=1
fi

step "Izin ESP32 membaca status tangisan"
if ! sudo grep -q '^user esp32' "$ACL"; then
  warn "Blok 'user esp32' tidak ada di $ACL; lewati."
elif sudo grep -Eq '^topic read +incubator/cry/state' "$ACL"; then
  echo "Sudah ada, tidak diubah."
else
  sudo sed -i -e '/^user esp32[[:space:]]*$/a topic read  incubator/cry/status' \
              -e '/^user esp32[[:space:]]*$/a topic read  incubator/cry/state' "$ACL"
  echo "Ditambahkan: topic read incubator/cry/state dan incubator/cry/status untuk user esp32."
  acl_changed=1
fi
if (( acl_changed )); then
  sudo systemctl restart mosquitto
  sleep 2
  echo "mosquitto: $(systemctl is-active mosquitto)"
fi

# ---------------------------------------------------------------------
step "Layanan deteksi tangisan (cry-recognition)"
cry_after=$(md5sum "$REPO"/raspberry-pi/cry-recognition/*.py 2>/dev/null | md5sum | cut -d' ' -f1 || true)
if [[ "$cry_before" == "$cry_after" ]]; then
  echo "Modul cry-recognition tidak berubah; layanan tidak dijalankan ulang."
elif systemctl --user cat cry-recognition >/dev/null 2>&1; then
  systemctl --user restart cry-recognition
  sleep 5
  echo "cry-recognition: $(systemctl --user is-active cry-recognition)"
  journalctl --user -u cry-recognition -n 6 --no-pager -o cat || true
else
  echo "Layanan cry-recognition belum terpasang; lewati."
fi

step "Layanan kamera (incubator-camera)"
cam_after=$(md5sum "$REPO/raspberry-pi/camera/camera_service.py" 2>/dev/null | cut -d' ' -f1 || true)
if [[ "$cam_before" == "$cam_after" ]]; then
  echo "camera_service.py tidak berubah; layanan tidak dijalankan ulang."
elif systemctl cat incubator-camera >/dev/null 2>&1; then
  sudo systemctl restart incubator-camera
  sleep 2
  echo "incubator-camera: $(systemctl is-active incubator-camera)"
else
  echo "Layanan incubator-camera belum terpasang; lewati."
fi

step "Layanan fsm"
PY="$CRY_DIR/.venv/bin/python"
mkdir -p "$(dirname "$UNIT")"
sed -e "s|__CRY_DIR__|$CRY_DIR|g" -e "s|__FSM_PY__|$REPO/fsm.py|g" "$BASE/raspberry-pi/systemd/fsm.service" > "$UNIT"
if [[ ! -x "$PY" ]]; then
  warn "venv $CRY_DIR/.venv tidak ada; memakai python3 sistem (butuh paho-mqtt)."
  sed -i "s|$CRY_DIR/.venv/bin/python|/usr/bin/python3|" "$UNIT"
fi
systemctl --user daemon-reload
systemctl --user enable fsm >/dev/null 2>&1
systemctl --user restart fsm
main=$(systemctl --user show -p MainPID --value fsm 2>/dev/null || echo 0)
others=$(pgrep -af 'python[0-9.]* .*fsm\.py' | awk -v m="$main" '$1 != m' || true)
sudo loginctl enable-linger "$(id -un)"
sleep 5
echo "fsm: $(systemctl --user is-active fsm)"
journalctl --user -u fsm -n 6 --no-pager -o cat || true
if [[ -n "$others" ]]; then
  warn "Ada fsm.py lain yang jalan manual (bukan dari layanan):"
  echo "$others"
  warn "Hentikan yang manual itu supaya tidak ada dua mesin alarm."
fi

# ---------------------------------------------------------------------
step "Layanan event-log (riwayat alarm ke CSV)"
LOGGER="$REPO/raspberry-pi/event-log/event_logger.py"
if [[ ! -f "$LOGGER" || ! -f "$BASE/raspberry-pi/systemd/event-log.service" ]]; then
  warn "event_logger.py / event-log.service tidak ada di kiriman; lewati."
else
  sed -e "s|__PY__|$PY|g" -e "s|__LOGGER_PY__|$LOGGER|g" "$BASE/raspberry-pi/systemd/event-log.service" > "$LOG_UNIT"
  [[ -x "$PY" ]] || sed -i "s|$PY|/usr/bin/python3|" "$LOG_UNIT"
  systemctl --user daemon-reload
  systemctl --user enable event-log >/dev/null 2>&1
  systemctl --user restart event-log
  sleep 3
  echo "event-log: $(systemctl --user is-active event-log)"
  journalctl --user -u event-log -n 4 --no-pager -o cat || true
fi

step "nginx (/logs/ untuk unduh riwayat)"
REPO_NGINX="$REPO/raspberry-pi/nginx/smart-incubator.conf"
if [[ ! -f "$REPO_NGINX" ]] || ! sudo test -f "$NGINX_SITE"; then
  echo "Konfigurasi nginx repo/aktif tidak ditemukan; lewati (jalankan setup_pi.sh)."
elif sudo cmp -s "$REPO_NGINX" "$NGINX_SITE"; then
  echo "Konfigurasi nginx sudah sama dengan repo."
else
  sudo cp "$NGINX_SITE" "$NGINX_SITE.bak"
  sudo install -m 644 "$REPO_NGINX" "$NGINX_SITE"
  if sudo nginx -t 2>/dev/null; then
    sudo systemctl reload nginx
    echo "Konfigurasi nginx repo dipasang (yang lama ada di backup)."
  else
    sudo cp "$NGINX_SITE.bak" "$NGINX_SITE"
    warn "nginx -t gagal dengan konfigurasi repo; konfigurasi lama dikembalikan."
  fi
  sudo rm -f "$NGINX_SITE.bak"
fi
sudo test -s /etc/nginx/smart-incubator-camera.htpasswd \
  || warn "Akun kamera nginx belum ada -> unduh riwayat & kamera minta password; jalankan setup_camera.sh"

# ---------------------------------------------------------------------
IP=$(hostname -I 2>/dev/null | awk '{print $1}')
step "Selesai"
cat <<TXT
Dashboard : http://${IP:-<ip-pi>}/   (tekan Ctrl+Shift+R di browser)
Masuk     : akun MQTT 'dashboard' dan password-nya
Backup    : $B   (cara mengembalikan ada di KEMBALIKAN.txt)
Log       : journalctl --user -u fsm -f    |    journalctl --user -u cry-recognition -f
Riwayat   : ~/incubator-logs/events.csv  (unduh dari tombol Download CSV di Event log)
Uji alarm : matikan ESP32, lalu
            MQTT_PASSWORD='<pw admin>' python3 $REPO/raspberry-pi/scripts/test_alarm_scenarios.py
TXT
