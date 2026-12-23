#!/usr/bin/env bash
set -euo pipefail

BASELINE=""
SAVE_BASELINE=""
QUIET=0
NO_SYSTEMD=0

usage() {
  cat <<'USAGE'
Uso: ./cron-watch.sh [opciones]

Audita tareas cron y timers de systemd en local sin modificar el sistema.

Opciones:
  -b, --baseline FILE       Compara el inventario actual con un snapshot previo
  -s, --save FILE           Guarda el snapshot actual (TSV) en FILE
  --no-systemd              Omite systemd list-timers
  -q, --quiet               Salida mínima (OK / WARN)
  -h, --help                Muestra esta ayuda

Códigos de salida:
  0  Sin hallazgos ni cambios respecto a la línea base
  1  Error de uso o archivo inaccesible
  2  Hallazgos sospechosos o drift frente a la línea base
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -b|--baseline)
      [[ $# -lt 2 ]] && { echo "Error: falta ruta para $1" >&2; exit 1; }
      BASELINE="$2"; shift 2 ;;
    -s|--save)
      [[ $# -lt 2 ]] && { echo "Error: falta ruta para $1" >&2; exit 1; }
      SAVE_BASELINE="$2"; shift 2 ;;
    --no-systemd)
      NO_SYSTEMD=1; shift ;;
    -q|--quiet)
      QUIET=1; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "Error: opción desconocida: $1" >&2
      usage >&2
      exit 1 ;;
  esac
done

TMP_SNAP="$(mktemp)"
trap 'rm -f "$TMP_SNAP"' EXIT

emit_entry() {
  local source="$1"
  local schedule="$2"
  local command="$3"
  # Normaliza tabulaciones/saltos para mantener TSV limpio
  schedule="${schedule//$'\t'/ }"
  command="${command//$'\t'/ }"
  printf '%s\t%s\t%s\n' "$source" "$schedule" "$command" >> "$TMP_SNAP"
}

# 1. Crontab del usuario actual
if command -v crontab >/dev/null 2>&1; then
  while IFS= read -r line; do
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" =~ ^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*= ]] && continue
    sched="$(printf '%s' "$line" | awk '{print $1,$2,$3,$4,$5}')"
    cmd="$(printf '%s' "$line" | cut -d' ' -f6-)"
    emit_entry "user-cron" "$sched" "$cmd"
  done < <(crontab -l 2>/dev/null || true)
fi

# 2. /etc/crontab y /etc/cron.d/*
parse_sys_cron_file() {
  local file="$1"
  [[ -r "$file" ]] || return 0
  while IFS= read -r line; do
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" =~ ^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*= ]] && continue
    sched="$(printf '%s' "$line" | awk '{print $1,$2,$3,$4,$5}')"
    user_field="$(printf '%s' "$line" | awk '{print $6}')"
    cmd="$(printf '%s' "$line" | awk '{for(i=7;i<=NF;i++) printf "%s%s", $i, (i<NF?OFS:"")}')"
    [[ -n "$cmd" ]] && emit_entry "cron:$file($user_field)" "$sched" "$cmd"
  done < "$file"
}

parse_sys_cron_file "/etc/crontab"
if [[ -d /etc/cron.d ]]; then
  for f in /etc/cron.d/*; do
    [[ -f "$f" ]] && parse_sys_cron_file "$f"
  done
fi

# 3. Scripts periódicos en /etc/cron.{hourly,daily,weekly,monthly}
for dir in /etc/cron.hourly /etc/cron.daily /etc/cron.weekly /etc/cron.monthly; do
  [[ -d "$dir" ]] || continue
  for f in "$dir"/*; do
    [[ -e "$f" ]] || continue
    emit_entry "$dir" "periodic" "$f"
  done
done

# 4. Systemd timers (si aplica)
if [[ "$NO_SYSTEMD" -eq 0 ]] && command -v systemctl >/dev/null 2>&1; then
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    unit="$(printf '%s' "$line" | awk '{print $(NF-1)}')"
    activates="$(printf '%s' "$line" | awk '{print $NF}')"
    [[ "$unit" == *".timer" ]] && emit_entry "systemd-timer" "timer" "$unit -> $activates"
  done < <(systemctl list-timers --all --no-pager --no-legend 2>/dev/null || true)
fi

sort -u -o "$TMP_SNAP" "$TMP_SNAP"

if [[ -n "$SAVE_BASELINE" ]]; then
  mkdir -p "$(dirname "$SAVE_BASELINE")"
  cp "$TMP_SNAP" "$SAVE_BASELINE"
fi

# Heurísticas defensivas básicas
FINDINGS=()
while IFS=$'\t' read -r src sched cmd; do
  reasons=()
  if [[ "$cmd" =~ (curl|wget).*( \|[[:space:]]*(sh|bash|zsh)|-[a-zA-Z]*O[[:space:]]*-) ]]; then
    reasons+=("descarga y ejecución en tubería")
  fi
  if [[ "$cmd" =~ (/tmp/|/var/tmp/|/dev/shm/) ]]; then
    reasons+=("ruta temporal/memoria")
  fi
  if [[ "$cmd" =~ (base64[[:space:]]+-d|python3?[[:space:]]+-c|perl[[:space:]]+-e|nc[[:space:]]+-e|mkfifo) ]]; then
    reasons+=("patrón de ejecución dinámica/red")
  fi
  if [[ "$cmd" =~ ^/ ]]; then
    bin_path="$(printf '%s' "$cmd" | awk '{print $1}')"
    if [[ -w "$bin_path" ]]; then
      reasons+=("ejecutable escribible por el usuario actual")
    fi
  fi
  if [[ ${#reasons[@]} -gt 0 ]]; then
    FINDINGS+=("[$src] $cmd -> $(IFS=', '; echo "${reasons[*]}")")
  fi
done < "$TMP_SNAP"

# Comparación contra baseline
DRIFT_ADDED=()
DRIFT_REMOVED=()
if [[ -n "$BASELINE" ]]; then
  if [[ ! -r "$BASELINE" ]]; then
    echo "Error: no se puede leer la línea base: $BASELINE" >&2
    exit 1
  fi
  while IFS= read -r line; do
    DRIFT_ADDED+=("$line")
  done < <(comm -13 <(sort -u "$BASELINE") "$TMP_SNAP")

  while IFS= read -r line; do
    DRIFT_REMOVED+=("$line")
  done < <(comm -23 <(sort -u "$BASELINE") "$TMP_SNAP")
fi

TOTAL_ENTRIES="$(wc -l < "$TMP_SNAP" | tr -d ' ')"
HAS_WARN=0
[[ ${#FINDINGS[@]} -gt 0 || ${#DRIFT_ADDED[@]} -gt 0 || ${#DRIFT_REMOVED[@]} -gt 0 ]] && HAS_WARN=1

if [[ "$QUIET" -eq 1 ]]; then
  if [[ "$HAS_WARN" -eq 1 ]]; then
    echo "WARN"
    exit 2
  else
    echo "OK"
    exit 0
  fi
fi

echo "Entradas auditadas : $TOTAL_ENTRIES"
echo "Hallazgos heurísticos: ${#FINDINGS[@]}"
for f in "${FINDINGS[@]:-}"; do
  [[ -n "$f" ]] && echo "  - $f"
done

if [[ -n "$BASELINE" ]]; then
  echo "Drift vs baseline  : +${#DRIFT_ADDED[@]} / -${#DRIFT_REMOVED[@]}"
  for a in "${DRIFT_ADDED[@]:-}"; do
    [[ -n "$a" ]] && echo "  + $a"
  done
  for r in "${DRIFT_REMOVED[@]:-}"; do
    [[ -n "$r" ]] && echo "  - $r"
  done
fi

if [[ "$HAS_WARN" -eq 1 ]]; then
  exit 2
fi
exit 0
