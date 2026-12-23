<div align="center">

<h1><code>cron-watch</code></h1>
<p><strong>Auditor defensivo de tareas programadas y drift de persistencia.</strong></p>
<p>Bash (Linux / Git Bash) · PowerShell nativo (Windows) · 100% local</p>

![Bash](https://img.shields.io/badge/Shell-Bash-4EAA25?style=flat-square&logo=gnubash&logoColor=white)
![PowerShell](https://img.shields.io/badge/Shell-PowerShell-5391FE?style=flat-square&logo=powershell&logoColor=white)
![Platform](https://img.shields.io/badge/OS-Linux%20%7C%20Windows%20%7C%20Git%20Bash-0078D6?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-181717?style=flat-square)

</div>

---

## Que hace `cron-watch`

Inventaria tareas programadas en local, aplica heuristicas defensivas sobre comandos y rutas de ejecucion, y compara el estado actual contra una linea base previa para detectar cambios (`+` / `-`) sin modificar el sistema.

* **Linux / Git Bash (`cron-watch.sh`):** audita crontab de usuario, `/etc/crontab`, `/etc/cron.d/*`, scripts periodicos en `/etc/cron.{hourly,daily,weekly,monthly}` y timers de `systemd`.
* **Windows (`windows/cron-watch.ps1`):** audita el Programador de tareas via `Get-ScheduledTask`, excluyendo `\Microsoft\` por defecto.
* **Baseline diffing:** guarda snapshots locales (`TSV` en Bash, `JSON` en PowerShell) para detectar altas, bajas o cambios de comando.
* **Contrato uniforme:** modo silencioso (`-q` / `-Quiet`) y codigos de salida `0` (`OK`), `1` (error) y `2` (`WARN` / drift).

> **Nota defensiva:** una heuristica marca patrones de riesgo (tuberias de descarga, rutas temporales/escribibles, comandos codificados o LOLBins), no veredictos absolutos. Revisa siempre el contexto del binario antes de asumir compromiso.

---

## Estructura del repositorio

~~~text
cron-watch/
├── cron-watch.sh              # CLI en Bash (Linux / Git Bash)
├── windows/
│   └── cron-watch.ps1         # CLI nativo en PowerShell (Task Scheduler)
├── baselines/                 # Ignorado por .gitignore (snapshots locales)
├── .gitignore
└── README.md
~~~

---

## Requisitos

* **Bash (`cron-watch.sh`):** Bash en Linux o Git Bash. Opcionalmente `crontab` y `systemctl` (puedes omitir timers con `--no-systemd`).
* **PowerShell (`windows/cron-watch.ps1`):** Windows PowerShell 5.1 o PowerShell 7+ con el modulo `ScheduledTasks` (`Get-ScheduledTask`).

---

## Instalacion y uso

### Linux / Git Bash

~~~bash
git clone https://github.com/Fernandez-Nico/cron-watch.git
cd cron-watch
chmod +x cron-watch.sh

# Guardar linea base inicial (TSV)
./cron-watch.sh --save baselines/local.tsv

# Auditar y comparar contra linea base en modo silencioso
./cron-watch.sh -b baselines/local.tsv -q

# Omitir timers de systemd
./cron-watch.sh --no-systemd
~~~

### Windows (PowerShell)

~~~powershell
git clone https://github.com/Fernandez-Nico/cron-watch.git
cd cron-watch

# Si descargaste el repo como ZIP
Unblock-File .\windows\cron-watch.ps1

# Guardar linea base inicial (JSON)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows\cron-watch.ps1 -SaveBaseline .\baselines\windows.json

# Comparar contra baseline (excluye \Microsoft\ por defecto)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows\cron-watch.ps1 -Baseline .\baselines\windows.json -Quiet

# Incluir tareas bajo \Microsoft\
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\windows\cron-watch.ps1 -IncludeMicrosoft
~~~

> Si ejecutas el `.ps1` desde **Git Bash**, usa barras normales en `-File ./windows/cron-watch.ps1` y convierte rutas con `$(cygpath -w "$PWD/baselines/windows.json")`.

---

## Opciones y codigos de salida

| Bash (`cron-watch.sh`) | PowerShell (`windows/cron-watch.ps1`) | Descripcion |
| :--- | :--- | :--- |
| `-b`, `--baseline FILE` | `-Baseline FILE` | Compara el inventario actual con un snapshot previo. |
| `-s`, `--save FILE` | `-SaveBaseline FILE` | Guarda el snapshot actual en disco. |
| `--no-systemd` | `-IncludeMicrosoft` | Ajusta el alcance (omite timers en Bash / incluye `\Microsoft\` en Windows). |
| `-q`, `--quiet` | `-Quiet` | Salida minima (`OK` / `WARN`). |
| `-h`, `--help` | `-Help` | Muestra la ayuda. |
| `exit 0` | `exit 0` | Sin hallazgos ni drift. |
| `exit 1` | `exit 1` | Error de uso, permisos o archivo inaccesible. |
| `exit 2` | `exit 2` | Hallazgos heuristicos o cambios respecto a la baseline. |

---

## Licencia

Distribuido bajo la licencia **MIT**.
