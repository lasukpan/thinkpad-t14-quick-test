#!/usr/bin/env bash
# ThinkPad T14 (Ryzen 7 PRO 4650U) — Ubuntu 24.04 quick check
# Usage: ./t14-check.sh [--install] [--no-stress] [--no-speedtest]

set -euo pipefail
IFS=$'\n\t'

AUTO_INSTALL=0
RUN_STRESS=1
RUN_SPEEDTEST=1

for arg in "$@"; do
  case "$arg" in
    --install) AUTO_INSTALL=1 ;;
    --no-stress) RUN_STRESS=0 ;;
    --no-speedtest) RUN_SPEEDTEST=0 ;;
    *) echo "Unknown arg: $arg" >&2; exit 1 ;;
  esac
done

TS="$(date +%Y%m%d_%H%M%S)"
LOG="$HOME/t14_check_${TS}.log"
TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT

say() { echo -e "$@" | tee -a "$LOG"; }
hr() { say "\n--------------------------------------------------------------------------------\n"; }

have() { command -v "$1" >/dev/null 2>&1; }

apt_install() {
  local pkgs=("$@")
  if [[ $AUTO_INSTALL -eq 1 ]]; then
    if have apt-get && have sudo; then
      sudo apt-get update -y >>"$LOG" 2>&1 || true
      sudo apt-get install -y "${pkgs[@]}" | tee -a "$LOG"
    else
      say "apt-get/sudo недоступны — пропускаю установку: ${pkgs[*]}"
    fi
  else
    say "Не хватает пакетов: ${pkgs[*]}\nЗапусти скрипт с флагом --install, чтобы поставить автоматически."
  fi
}

need_pkgs=()
# Блоки проверки нужных утилит
have smartctl || need_pkgs+=("smartmontools")
have nvme || need_pkgs+=("nvme-cli")
have glxinfo || need_pkgs+=("mesa-utils")
have sensors || need_pkgs+=("lm-sensors")
have stress || need_pkgs+=("stress")
have lsusb || need_pkgs+=("usbutils")
have lspci || need_pkgs+=("pciutils")
have upower || need_pkgs+=("upower")
have rfkill || need_pkgs+=("rfkill")
have bluetoothctl || need_pkgs+=("bluez")
have ip || need_pkgs+=("iproute2")
if [[ $RUN_SPEEDTEST -eq 1 ]]; then have speedtest-cli || need_pkgs+=("speedtest-cli"); fi

if (( ${#need_pkgs[@]} )); then apt_install "${need_pkgs[@]}"; fi

# Заголовок
hr
say "ThinkPad T14 (Ryzen) — Linux quick check"
say "Время: $(date)"
say "Лог: $LOG"
hr

# 1) Система, ядро, BIOS
say "== Система =="
say "Дистрибутив: $(grep PRETTY_NAME /etc/os-release | cut -d= -f2- | tr -d '\"')"
say "Ядро: $(uname -r)"
say "Арх: $(uname -m)"
say "Аптайм: $(uptime -p || true)"
say "BIOS/UEFI:"
sudo dmidecode -t bios 2>/dev/null | sed 's/^/  /' | tee -a "$LOG" || say "  (нет dmidecode или нет прав — пропускаю)"
hr

# 2) CPU / RAM
say "== CPU и память =="
lscpu | sed 's/^/  /' | tee -a "$LOG"
say "RAM:"
free -h | sed 's/^/  /' | tee -a "$LOG"
say "Слоты памяти (dmidecode):"
sudo dmidecode -t memory 2>/dev/null | sed 's/^/  /' | tee -a "$LOG" || say "  (нет dmidecode или нет прав)"
hr

# 3) Диск/SSD + SMART
say "== Диски и SMART =="
lsblk -o NAME,TYPE,FSTYPE,SIZE,MODEL,MOUNTPOINT | sed 's/^/  /' | tee -a "$LOG"
# NVMe SMART
if have nvme && [[ -e /dev/nvme0 ]]; then
  say "\nNVMe SMART (/dev/nvme0):"
  sudo nvme smart-log /dev/nvme0 2>&1 | sed 's/^/  /' | tee -a "$LOG" || true
fi
# SATA SMART
if have smartctl; then
  for dev in /dev/sd? /dev/nvme?n?; do
    [[ -e "$dev" ]] || continue
    say "\nSMART $dev:"
    sudo smartctl -a "$dev" 2>&1 | sed 's/^/  /' | tee -a "$LOG" || true
  done
fi
hr

# 4) Графика/дисплей
say "== Видео =="
lspci | grep -Ei 'vga|display' | sed 's/^/  /' | tee -a "$LOG" || true
if have glxinfo; then
  say "OpenGL renderer:"
  glxinfo | grep -E "OpenGL renderer|OpenGL version" | sed 's/^/  /' | tee -a "$LOG" || true
fi
# Яркость/подсветка устройства
if [[ -d /sys/class/backlight ]]; then
  say "Подсветка:"
  for b in /sys/class/backlight/*; do
    [[ -e "$b/brightness" ]] || continue
    cur=$(cat "$b/brightness"); max=$(cat "$b/max_brightness")
    say "  $(basename "$b"): $cur / $max"
  done
fi
hr

# 5) Клавиатура/тачпад/трекпойнт
say "== Ввод (клава, тачпад, трекпойнт) =="
if have xinput; then
  xinput list | sed 's/^/  /' | tee -a "$LOG"
else
  say "  xinput не найден — пропускаю детальки X ввода"
fi
# Быстрая проверка клавиш Fn через dmesg
say "Последние события ядра (вдруг ACPI/Fn):"
dmesg | tail -n 50 | sed 's/^/  /' | tee -a "$LOG" || true
hr

# 6) Сеть: Wi‑Fi / BT / Ethernet
say "== Сеть =="
say "Интерфейсы:"
ip -br link | sed 's/^/  /' | tee -a "$LOG"
say "Wi‑Fi адаптер:"
lspci | grep -i wireless | sed 's/^/  /' | tee -a "$LOG" || say "  не найден через lspci (может быть USB)"
lsusb | grep -i -E 'wireless|802\.11|wifi' | sed 's/^/  /' | tee -a "$LOG" || true
say "rfkill:"
rfkill list | sed 's/^/  /' | tee -a "$LOG" || true

if [[ $RUN_SPEEDTEST -eq 1 ]] && have speedtest-cli; then
  say "Speedtest (может занять ~20–40 сек):"
  speedtest-cli --simple 2>&1 | sed 's/^/  /' | tee -a "$LOG" || say "  speedtest не удался"
fi

say "Bluetooth контроллер:"
if have bluetoothctl; then
  bluetoothctl show | sed 's/^/  /' | tee -a "$LOG" || say "  bluetoothctl не вернул данных"
else
  say "  bluetoothctl отсутствует"
fi
hr

# 7) Аудио
say "== Аудио (pipewire/alsa) =="
if have pw-cli; then
  say "PipeWire устройства (сокращенно):"
  pw-cli ls Node 2>/dev/null | grep -E 'id =|node.name|device.profile.name' -m 40 | sed 's/^/  /' | tee -a "$LOG" || true
fi
say "ALSA карты:"
aplay -l 2>&1 | sed 's/^/  /' | tee -a "$LOG" || true
hr

# 8) Камера
say "== Камера =="
ls /dev/video* 2>/dev/null | sed 's/^/  /' | tee -a "$LOG" || say "  /dev/video* не найдены"
# Быстрый udev тест
udevadm info -q property -n /dev/video0 2>/dev/null | sed 's/^/  /' | tee -a "$LOG" || true
hr

# 9) Порты/шины
say "== Порты =="
say "USB (lsusb кратко):"
lsusb | sed 's/^/  /' | tee -a "$LOG" || true
say "PCI (видео/аудио/сеть):"
lspci | grep -Ei 'eth|net|audio|vga|display|usb controller' | sed 's/^/  /' | tee -a "$LOG" || true
hr

# 10) Батарея
say "== Батарея =="
if have upower; then
  BAT_PATH="$(upower -e | grep -i battery || true)"
  if [[ -n "$BAT_PATH" ]]; then
    upower -i "$BAT_PATH" | sed 's/^/  /' | tee -a "$LOG"
  else
    say "  Батарея не найдена через upower"
  fi
else
  say "  upower не установлен"
fi
# EC/доверие датчикам
if [[ -r /sys/class/power_supply/*/charge_full_design || -r /sys/class/power_supply/*/energy_full_design ]]; then
  say "Сырые значения из /sys/class/power_supply:"
  for f in /sys/class/power_supply/*; do
    [[ -d "$f" ]] || continue
    say "  $(basename "$f"):"
    grep -E '^(model_name|manufacturer|status|voltage_now|current_now|power_now|energy_full|energy_full_design|charge_full|charge_full_design|capacity)[: ]' -H "$f"/* 2>/dev/null \
      | sed 's/^/    /' | tee -a "$LOG" || true
  done
fi
hr

# 11) Температуры до нагрузки
say "== Температуры до нагрузки =="
if have sensors; then
  sensors | sed 's/^/  /' | tee -a "$LOG"
else
  say "  lm-sensors отсутствует"
fi
hr

# 12) Стресс‑тест (60 сек) + температуры
if [[ $RUN_STRESS -eq 1 ]] && have stress && have sensors; then
  say "== Стресс‑тест CPU (60 сек) =="
  cores="$(nproc || echo 8)"
  say "Запуск: stress --cpu $cores --timeout 60"
  (stress --cpu "$cores" --timeout 60 >/dev/null 2>&1 &) 
  ST_PID=$!
  sleep 5
  say "Температуры под нагрузкой (старт):"
  sensors | sed 's/^/  /' | tee -a "$LOG" || true
  wait $ST_PID || true
  say "Температуры после 60 сек:"
  sensors | sed 's/^/  /' | tee -a "$LOG" || true
else
  say "Стресс‑тест пропущен (флаг --no-stress или нет stress/sensors)."
fi
hr

# 13) Быстрая проверка подсистем питания (AC/BAT)
say "== Питание =="
for p in /sys/class/power_supply/AC*; do
  [[ -e "$p/online" ]] || continue
  say "  Адаптер $(basename "$p"): online=$(cat "$p/online")"
done
hr

# 14) Резюме
say "== РЕЗЮМЕ =="
say "• Лог сохранён: $LOG"
say "• Проверь разделы: SMART (ошибки/Warning), батарея (energy-full vs design), температуры (>95°C под нагрузкой = повод чистить СО)."
say "• Видео: рендерер OpenGL должен быть AMD (Renoir/Vega), без llvmpipe."
say "• Wi‑Fi/BT: rfkill не должен показывать Hard blocked, speedtest адекватный."
say "• Порты: USB/HDMI/USB‑C DisplayPort — проверь с доком/адаптером вручную."
say "Готово."
