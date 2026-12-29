# Shared helpers for the laboratory scripts (sourced, Bash 3.2 compatible). 0.6.2.
# Why: the 0.6.1 campaign on the M5 (app-20261215-153804) failed because the Mac went to sleep in the middle of the
# laboratory: a 22 s transmission took 7.5 min, a 9 s reconnection test 16 min, so the Parrots closed streams half way
# and the clients saw time jumps. Results produced while the machine slept or was suspended are not valid evidence in
# either direction, so the labs now (1) keep the Mac awake while they run, (2) record the macOS wake time around every
# client run and the wall-clock duration of each run, and (3) report signals and client exit codes instead of dying
# with an opaque status (0.6.1 run app-20261215-152435: pYSF lab ended with code 129 = SIGHUP).

# lab_wake_mark: macOS time of the last wake from sleep (changes when the machine slept); empty elsewhere.
lab_wake_mark() {
  if [ "$(uname -s)" = Darwin ]; then sysctl -n kern.waketime 2>/dev/null | tr -d '\n' | sed 's/"/ /g'; fi
}

# lab_keep_awake: prevent idle/system/display sleep for the lifetime of this shell (macOS caffeinate). A closed lid on
# battery can still sleep the Mac; that case is detected by lab_wake_mark and invalidates the run.
LAB_CAFFEINATE_PID=""
lab_keep_awake() {
  if command -v caffeinate > /dev/null 2>&1; then
    caffeinate -dims -w $$ < /dev/null > /dev/null 2>&1 &
    LAB_CAFFEINATE_PID=$!
    echo "   reposo del sistema impedido mientras dura el laboratorio (caffeinate, pid ${LAB_CAFFEINATE_PID})"
  fi
}

# lab_now: wall-clock seconds (durations of whole client runs; second resolution is enough for the limits used).
lab_now() { date +%s; }

# lab_snapshot <file>: processes of the laboratory, for signal diagnostics.
lab_snapshot() {
  ps -ax -o pid,ppid,pgid,stat,etime,command 2>/dev/null \
    | grep -E "PID|_client|Parrot|YSFReflector|run_protocol_lab|run_pysf_lab|validate.sh|build_app.sh|caffeinate" \
    | grep -v grep > "$1" 2>/dev/null || true
}
