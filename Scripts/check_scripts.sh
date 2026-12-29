#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Verificación previa (0.4.1): scripts Bash, fuentes C/C++ y mecanismo de informe ante fallos.
#   Scripts/check_scripts.sh            todo (lo ejecuta build_app.sh como primera etapa)
#   Scripts/check_scripts.sh --estatico solo el análisis estático
# Origen: en 0.4.0, en el M5,
#   1) test_dmr.c usaba sprintf, declarado obsoleto por el SDK de macOS 27.2 (error con -Werror);
#   2) «$STAGE_NAME» seguido de «»» abortó la trampa de salida de build_app.sh con set -u (con el ctype de macOS el byte
#      C2 cuenta como letra y Bash lo tomó como parte del nombre), y no se generó el informe comprimido.
# Comprobaciones:
#   A. sintaxis de todos los .sh con cada Bash disponible (/bin/bash es 3.2 en macOS);
#   B. variables seguidas de bytes no ASCII sin llaves; construcciones de Bash 4+; herramientas solo GNU en los
#      scripts que se ejecutan en el Mac;
#   C. funciones C obsoletas o retiradas en el SDK de macOS en Sources/, Tests/ y Lab/ (código propio);
#   D. el propio detector se prueba con muestras que deben fallar (para que no quede «ciego»);
#   E. simulación de fallos en todas las etapas de build_app.sh (HP6ELA_SIMULAR_FALLO), con cada Bash y con los
#      locales de prueba: el .tar.gz de diagnóstico debe generarse siempre, legible y con el resultado correcto.
# Compatible con Bash 3.2. No compila nada, no toca dist/, el Escritorio ni la carpeta temporal de entregas (usa un directorio temporal).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
FALLOS=0; OKS=0
ok() { echo "OK    $*"; OKS=$((OKS + 1)); }
ko() { echo "FALLO $*"; FALLOS=$((FALLOS + 1)); }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/hp6ela-check.XXXXXX")" || { echo "FALLO no se pudo crear un directorio temporal"; exit 2; }
trap 'rm -rf "$TMP"' EXIT
PY="$(command -v python3 || true)"

# Bash disponibles: el del sistema (3.2 en macOS) y el del PATH si es otro (p. ej. Homebrew).
SHELLS="/bin/bash"
b="$(command -v bash || true)"
if [ -n "$b" ] && [ "$b" != /bin/bash ] && ! [ /bin/bash -ef "$b" ]; then SHELLS="$SHELLS $b"; fi
for sh in $SHELLS; do echo "Bash: $sh — $("$sh" -c 'echo "$BASH_VERSION"')"; done

SCRIPTS="$(find Scripts Lab -name '*.sh' -type f ! -path 'Lab/.deps/*' ! -path 'Lab/results/*' | LC_ALL=C sort)"

# ---- A. sintaxis
for sh in $SHELLS; do
  n=0; bad=0
  for f in $SCRIPTS; do
    n=$((n + 1))
    if ! "$sh" -n "$f" 2> "$TMP/syntax.err"; then bad=$((bad + 1)); ko "sintaxis ($sh): $f"; sed 's/^/      /' "$TMP/syntax.err"; fi
  done
  [ "$bad" -eq 0 ] && ok "sintaxis: $n scripts con $sh"
done

# ---- B, C, D. análisis estático (Python 3 del sistema o de Xcode; el contenido se lee como bytes)
if [ -z "$PY" ]; then
  ko "no hay python3 (lo instalan Xcode y las Command Line Tools): no se puede hacer el análisis estático"
else
  if "$PY" -I - "$ROOT" > "$TMP/static.txt" 2>&1 <<'PYEOF'
import os, re, sys
root = sys.argv[1]
bad = 0
quiet = False
def report(msg):
    global bad
    bad += 1
    if not quiet: print("FALLO " + msg)

VAR_NONASCII = re.compile(rb'\$([A-Za-z_][A-Za-z0-9_]*|[0-9#?@*!$-])(?=[\x80-\xff])')
BASH4 = [(re.compile(p), d) for p, d in [
    (rb'\bdeclare\s+-[a-zA-Z]*A', 'declare -A (Bash 4)'), (rb'\b(mapfile|readarray)\b', 'mapfile/readarray (Bash 4)'),
    (rb'\$\{[A-Za-z_][A-Za-z0-9_]*(,,?|\^\^?)\}', '${var,,} / ${var^^} (Bash 4)'), (rb'&>>', '&>> (Bash 4)'),
    (rb'\|&', '|& (Bash 4)'), (rb'\bcoproc\b', 'coproc (Bash 4)'), (rb'\b(local|declare)\s+-n\b', 'nameref (Bash 4.3)'),
    (rb'\bwait\s+-n\b', 'wait -n (Bash 4.3)'), (rb';;&|;&\s*$', 'case ;& / ;;& (Bash 4)'),
    (rb'\[-1\]\}', 'índice negativo (Bash 4.3)'), (rb'\$\{[A-Za-z_][A-Za-z0-9_]*@[QEPAa]\}', '${var@Q} (Bash 4.4)'),
    (rb'\bEPOCH(SECONDS|REALTIME)\b', 'EPOCHSECONDS (Bash 5)')]]
GNU_ONLY = [(re.compile(p), d) for p, d in [
    (rb'\bsed\s+-i\b(?!\s*[\'"]{2}|\s*\.)', 'sed -i sin sufijo (BSD sed lo interpreta distinto)'),
    (rb'\bgrep\s+(-[a-zA-Z]*P|--perl)', 'grep -P (no existe en macOS)'), (rb'\bstat\s+-c\b', 'stat -c (GNU)'),
    (rb'\b(sha256sum|nproc|timeout)\b', 'herramienta GNU ausente en macOS'), (rb'\bxargs\s+-d\b', 'xargs -d (GNU)'),
    (rb'-printf\b', 'find -printf (GNU)'), (rb'\bdate\s+-d\b', 'date -d (GNU)'), (rb'\bbase64\s+-w\b', 'base64 -w (GNU)')]]
MAC_RUN = {'Scripts/build_app.sh', 'Scripts/test.sh', 'Scripts/validate.sh', 'Scripts/audit-arm64.sh',
           'Scripts/prepare-deps.sh', 'Scripts/build.sh', 'Scripts/check_scripts.sh', 'Scripts/crear_firma_local.sh', 'Lab/vocoders/run_vocoder_campaign.sh', 'Lab/protocols/run_protocol_lab.sh'}
C_BANNED = re.compile(rb'(?<![A-Za-z0-9_])(v?sprintf|gets|tmpnam|tempnam|mktemp|syscall|valloc|vfork)\s*\(')

def strip_c_comments(b):
    b = re.sub(rb'/\*.*?\*/', lambda m: b'\n' * m.group(0).count(b'\n'), b, flags=re.S)
    b = re.sub(rb'//[^\n]*', b'', b)
    return re.sub(rb'"(\\.|[^"\\\n])*"', b'""', b)

HEREDOC_QUOTED = re.compile(rb"<<-?\s*(['\"])([A-Za-z_][A-Za-z0-9_]*)\1")

def check_shell(rel, data):
    found = 0
    term = None
    for i, line in enumerate(data.split(b'\n'), 1):
        if term is not None:                       # heredoc entre comillas: no lo interpreta Bash (Python, SQL…)
            if line.strip() == term: term = None
            continue
        m = HEREDOC_QUOTED.search(line)
        if m: term = m.group(2)
        if line.lstrip().startswith(b'#') or b'check_scripts: permitido' in line:
            continue
        if VAR_NONASCII.search(line):
            report("%s:%d: variable seguida de texto no ASCII sin llaves (use ${var}): %s" % (rel, i, line.strip().decode('utf-8', 'replace')[:120])); found += 1
        for rx, d in BASH4:
            if rx.search(line):
                report("%s:%d: %s" % (rel, i, d)); found += 1
        if rel in MAC_RUN:
            for rx, d in GNU_ONLY:
                if rx.search(line):
                    report("%s:%d: %s" % (rel, i, d)); found += 1
    return found

def check_c(rel, data):
    found = 0
    for i, line in enumerate(strip_c_comments(data).split(b'\n'), 1):
        m = C_BANNED.search(line)
        if m:
            report("%s:%d: %s() está obsoleta o retirada en el SDK de macOS (use snprintf, mkstemp…)" % (rel, i, m.group(1).decode())); found += 1
    return found

# D. el detector debe detectar sus propias muestras (si no, el análisis no vale nada)
probes_sh = [b'echo "etapa \xc2\xab$STAGE_NAME\xc2\xbb (c\xc3\xb3digo $rc)"', b'declare -A x', b'x=${y,,}']
probes_c = [b'static void f(char*o){ sprintf(o, "%d", 1); }', b'char*t=tmpnam(0);']
saved = bad
quiet = True
miss = 0
for p in probes_sh:
    before = bad; check_shell('Scripts/build_app.sh', p)
    if bad == before: miss += 1
for p in probes_c:
    before = bad; check_c('muestra.c', p)
    if bad == before: miss += 1
for kind, p in [('sh', b'echo "etapa \xc2\xab${STAGE_NAME}\xc2\xbb"'), ('sh', b"python3 - <<'PYEOF'\nx = '$A\xc2\xbb'\nPYEOF"),
                ('c', b'snprintf(o, n, "%d", 1);'), ('c', b'/* sprintf( en comentario */')]:
    before = bad
    if kind == 'sh': check_shell('Scripts/build_app.sh', p)
    else: check_c('muestra.c', p)
    if bad != before: miss += 1
bad = saved
quiet = False
if miss:
    report("el detector no reconoce %d de sus muestras de prueba" % miss)
else:
    print("OK    detector probado con %d muestras (positivas y negativas)" % (len(probes_sh) + len(probes_c) + 4))

nsh = nc = 0
for top in ('Scripts', 'Lab', 'Sources', 'Tests'):
    for d, dirs, files in os.walk(os.path.join(root, top)):
        rd = os.path.relpath(d, root)
        if rd.startswith(('Lab/.deps', 'Lab/results', 'Lab/compat')) or '/.build' in rd:
            dirs[:] = []; continue
        for f in files:
            rel = os.path.join(rd, f)
            p = os.path.join(d, f)
            if f.endswith('.sh'):
                nsh += 1; check_shell(rel, open(p, 'rb').read())
            elif f.endswith(('.c', '.h', '.cpp', '.cc', '.m')):
                nc += 1; check_c(rel, open(p, 'rb').read())
if bad == 0:
    print("OK    análisis estático: %d scripts (variables junto a texto no ASCII, Bash 4+, herramientas GNU) y %d fuentes C/C++ (funciones obsoletas del SDK)" % (nsh, nc))
sys.exit(1 if bad else 0)
PYEOF
  then cat "$TMP/static.txt"; OKS=$((OKS + $(grep -c '^OK' "$TMP/static.txt")))
  else cat "$TMP/static.txt"; FALLOS=$((FALLOS + $(grep -c '^FALLO' "$TMP/static.txt") + 0)); [ "$FALLOS" -gt 0 ] || FALLOS=1
  fi
fi

# ---- E. Opcionalidad de `app` por ámbito léxico en los controladores Swift (0.5.2; patrón de los fallos de 0.5.0/0.5.1)
if [ -n "$PY" ]; then
  OPT="$ROOT/Lab/compat/swift_optional_scope.py"
  printf '%s\n' 'func f() {' '    guard let app else { return }' '    x = app?.settings.y ?? 1' '}' > "$TMP/opt_mal1.swift"
  printf '%s\n' 'func g() {' '    guard armed else { return }' '    x = app.settings.y' '}' > "$TMP/opt_mal2.swift"
  printf '%s\n' 'func h() {' '    guard let app else { return }' '    x = app.settings.y' '}' 'func k() { app?.z() }' > "$TMP/opt_bien.swift"
  if "$PY" -I "$OPT" "$TMP/opt_mal1.swift" > /dev/null 2>&1 || "$PY" -I "$OPT" "$TMP/opt_mal2.swift" > /dev/null 2>&1 \
     || ! "$PY" -I "$OPT" "$TMP/opt_bien.swift" > /dev/null 2>&1; then
    ko "el detector de opcionalidad de app no distingue las muestras positivas y negativas"
  elif "$PY" -I "$OPT" "$ROOT"/Sources/HP6ELADigitalVoiceNative/*.swift > "$TMP/opt.txt" 2>&1; then
    ok "opcionalidad de app por ámbito: $(head -1 "$TMP/opt.txt" | sed 's/.*: //') referencias correctas (detector probado con 3 muestras)"
  else
    cat "$TMP/opt.txt"; ko "uso de app incompatible con su ámbito (ver líneas anteriores)"
  fi
  # Envoltorios de propiedad (@State, @AppStorage…) sobre declaraciones múltiples (fallo visto en Xcode con 0.5.2).
  WRP="$ROOT/Lab/compat/swift_wrapper_decl.py"
  printf '%s\n' '    @State private var a = "", b = ""' > "$TMP/wrp_mal.swift"
  printf '%s\n' '    @State private var m: [String: Int] = [:]' '    @AppStorage("k") var v = f(a, b)' '    @State private var t = "a, b"' > "$TMP/wrp_bien.swift"
  if "$PY" -I "$WRP" "$TMP/wrp_mal.swift" > /dev/null 2>&1 || ! "$PY" -I "$WRP" "$TMP/wrp_bien.swift" > /dev/null 2>&1; then
    ko "el detector de declaraciones múltiples con envoltorio no distingue las muestras"
  elif "$PY" -I "$WRP" "$ROOT"/Sources/*/*.swift "$ROOT"/Tests/*/*.swift > "$TMP/wrp.txt" 2>&1; then
    ok "envoltorios de propiedad: una variable por declaración ($(sed 's/.* en //' "$TMP/wrp.txt"); detector probado con 2 muestras)"
  else
    cat "$TMP/wrp.txt"; ko "envoltorio de propiedad sobre una declaración múltiple (ver líneas anteriores)"
  fi
  # 0.5.3: M17 CONN/LSTN must follow «Solo recepción»; the legacy LSTN preference must not drive the connection or the PTT.
  if grep -n 'settings\.listenOnly' "$ROOT"/Sources/HP6ELADigitalVoiceNative/*.swift > "$TMP/lstn.txt" 2>/dev/null; then
    cat "$TMP/lstn.txt"; ko "M17: la preferencia LSTN antigua vuelve a controlar la conexión o el PTT (regresión de 0.5.2)"
  else
    ok "M17: modo CONN/LSTN derivado de «Solo recepción» (sin preferencia LSTN independiente)"
  fi
fi

# ---- F. App Transport Security (0.8.1): sin NSAllowsArbitraryLoads* y una sola excepción HTTP, datafiles.2ham.link sin subdominios
if grep -n 'NSAllowsArbitraryLoads' Resources/Info.plist > "$TMP/ats.txt" 2>/dev/null; then
  cat "$TMP/ats.txt"; ko "Info.plist: NSAllowsArbitraryLoads* no está permitido"
else
  ok "Info.plist: sin NSAllowsArbitraryLoads"
fi
if [ -n "$PY" ]; then
  if "$PY" -I - Resources/Info.plist <<'PYEOF'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], "rb"))
ats = d.get("NSAppTransportSecurity", {})
dom = ats.get("NSExceptionDomains", {})
okk = set(ats) <= {"NSExceptionDomains"} and list(dom) == ["datafiles.2ham.link"] \
    and dom["datafiles.2ham.link"] == {"NSIncludesSubdomains": False, "NSExceptionAllowsInsecureHTTPLoads": True}
sys.exit(0 if okk else 1)
PYEOF
  then ok "Info.plist: excepción ATS limitada a datafiles.2ham.link (sin subdominios)"
  else ko "Info.plist: la configuración ATS no es exactamente la excepción de datafiles.2ham.link"
  fi
fi

[ "${1:-}" = "--estatico" ] && { echo "RESUMEN: $OKS OK, $FALLOS fallos (solo análisis estático)"; [ "$FALLOS" -eq 0 ]; exit $?; }

# ---- E. simulación de fallos en build_app.sh
# Locales: el heredado y, en macOS, LC_CTYPE=UTF-8 (el de Terminal, donde se produjo el fallo). Se pueden añadir
# otros con HP6ELA_LOCALES_PRUEBA="es_ES.ISO8859-1 …" (en Linux, un locale de un byte reproduce el ctype de macOS).
LOCALES="heredado"
[ "$(uname -s)" = Darwin ] && LOCALES="$LOCALES UTF-8"
LOCALES="$LOCALES ${HP6ELA_LOCALES_PRUEBA:-}"

# Muestra mínima del defecto de 0.4.0: con llaves debe funcionar en todos los Bash y locales.
for sh in $SHELLS; do
  for loc in $LOCALES; do
    if [ "$loc" = heredado ]; then
      out="$("$sh" -c 'set -u; E=x; echo "«${E}»"' 2>&1)"; unb="$("$sh" -c 'set -u; E=x; echo "«$E»"' 2>&1)"  # check_scripts: permitido (reproducción del defecto)
    else
      out="$(LC_ALL= LC_CTYPE="$loc" "$sh" -c 'set -u; E=x; echo "«${E}»"' 2>&1)"; unb="$(LC_ALL= LC_CTYPE="$loc" "$sh" -c 'set -u; E=x; echo "«$E»"' 2>&1)"  # check_scripts: permitido
    fi
    if [ "$out" = "«x»" ]; then
      case "$unb" in *unbound*) ok "llaves junto a «»: correcto con $sh, locale $loc (sin llaves este entorno SÍ falla: el defecto de 0.4.0 se reproduce)";;
                     *) ok "llaves junto a «»: correcto con $sh, locale $loc";; esac
    else
      ko "llaves junto a «» con ${sh}, locale ${loc}: «${out}»"
    fi
  done
done

# 0.9.0-rc4: the simulations must not inherit the folders of the build that runs this preflight. A campaign started
# with HP6ELA_TEMP_DIR (or HP6ELA_INFORME_DIR / HP6ELA_RESULTADOS_DIR) exported made the default-folder simulation write
# its report there instead of the fake HOME, so that check failed and a stray report landed in the real folder. Each
# simulation sets exactly the variables it tests.
unset HP6ELA_TEMP_DIR HP6ELA_INFORME_DIR HP6ELA_RESULTADOS_DIR HP6ELA_SIMULAR_FALLO
STAGES="preflight entorno respaldo dependencias pruebas compilacion app arranque firma dmg notarizacion campana"
CASES="$STAGES entorno:variable pruebas:variable dmg:variable"
for sh in $SHELLS; do
  for loc in $LOCALES; do
    good=0; total=0
    for c in $CASES; do
      total=$((total + 1))
      W="$TMP/sim"; rm -rf "$W"; mkdir -p "$W/informe" "$W/res"
      if [ "$loc" = heredado ]; then
        HP6ELA_SIMULAR_FALLO="$c" HP6ELA_INFORME_DIR="$W/informe" HP6ELA_RESULTADOS_DIR="$W/res" \
          "$sh" Scripts/build_app.sh --campaign > "$W/out" 2> "$W/err"; rc=$?
      else
        LC_ALL= LC_CTYPE="$loc" HP6ELA_SIMULAR_FALLO="$c" HP6ELA_INFORME_DIR="$W/informe" HP6ELA_RESULTADOS_DIR="$W/res" \
          "$sh" Scripts/build_app.sh --campaign > "$W/out" 2> "$W/err"; rc=$?
      fi
      st="${c%%:*}"; why=""
      [ "$rc" -ne 0 ] || why="código de salida 0"
      tgz="$(ls "$W/informe"/*.tar.gz 2>/dev/null | sed -n '1p')"
      if [ -z "$why" ] && [ -z "$tgz" ]; then why="no se generó el .tar.gz"; fi
      if [ -z "$why" ]; then
        mkdir -p "$W/x"
        if ! ( cd "$W/x" && tar -xzf "$tgz" ) 2>/dev/null; then why="el .tar.gz no se puede leer"; fi
      fi
      if [ -z "$why" ]; then
        rs="$(ls "$W/x"/*/resumen.txt 2>/dev/null | sed -n '1p')"
        if [ -z "$rs" ]; then why="el paquete no contiene resumen.txt"
        elif ! grep -q "RESULTADO: FALLO en la etapa «.*» (${st}, código" "$rs"; then why="resumen.txt sin la línea RESULTADO de la etapa ${st}"
        fi
      fi
      if [ -z "$why" ]; then
        case "$c" in
          *:variable) grep -q "HP6ELA_VARIABLE_INEXISTENTE_PARA_PRUEBA" "$W/err" || why="no se produjo el fallo por variable no definida";
                      if grep "unbound variable" "$W/err" | grep -qv "HP6ELA_VARIABLE_INEXISTENTE_PARA_PRUEBA"; then why="variable no definida inesperada"; fi;;
          *) if grep -q "unbound variable" "$W/err"; then why="variable no definida: $(grep -m1 'unbound variable' "$W/err")"; fi;;
        esac
      fi
      if [ -z "$why" ]; then good=$((good + 1)); else ko "simulación «${c}» (${sh}, locale ${loc}): ${why}"; sed -n '1,8p' "$W/err" | sed 's/^/      /'; fi
    done
    [ "$good" -eq "$total" ] && ok "simulación de fallos: $good/$total etapas generan el informe comprimido ($sh, locale $loc)"
  done
done

# Carpeta de informes no disponible: el paquete debe quedar junto a los resultados.
W="$TMP/sim2"; mkdir -p "$W/res"
HP6ELA_SIMULAR_FALLO=entorno HP6ELA_INFORME_DIR="$W/no-existe" HP6ELA_RESULTADOS_DIR="$W/res" \
  /bin/bash Scripts/build_app.sh > "$W/out" 2> "$W/err"
if ls "$W/res"/app-*.tar.gz > /dev/null 2>&1; then ok "sin carpeta de informes: el informe queda junto a los resultados"; else ko "sin carpeta de informes: no se generó el informe alternativo"; fi
# 0.6.0: default temporary-deliverables folder (spaces + en dash) created on demand, in a fake HOME whose path also has
# spaces and non-ASCII letters; HP6ELA_INFORME_DIR unset so the default path is exercised.
W="$TMP/sim4 año ñ"; mkdir -p "$W/home/Downloads" "$W/res"
HOME="$W/home" HP6ELA_SIMULAR_FALLO=entorno HP6ELA_RESULTADOS_DIR="$W/res" \
  /bin/bash Scripts/build_app.sh > "$W/out" 2> "$W/err"
if ls "$W/home/Downloads/HP6ELA – Development TEMP"/app-*.tar.gz > /dev/null 2>&1; then ok "carpeta temporal «HP6ELA – Development TEMP»: creada y con el informe (rutas con espacios y Unicode)"; else ko "carpeta temporal por omisión: no se generó el informe"; sed -n '1,6p' "$W/err" | sed 's/^/      /'; fi
# 0.9.0-rc4: HP6ELA_TEMP_DIR chooses the temporary-deliverables folder (spaces and non-ASCII letters too); the report
# goes there and not to the default folder under HOME.
W="$TMP/sim5 dir ñ"; mkdir -p "$W/home/Downloads" "$W/res"
HOME="$W/home" HP6ELA_TEMP_DIR="$W/entregas – propias" HP6ELA_SIMULAR_FALLO=entorno HP6ELA_RESULTADOS_DIR="$W/res" \
  /bin/bash Scripts/build_app.sh > "$W/out" 2> "$W/err"
if ls "$W/entregas – propias"/app-*.tar.gz > /dev/null 2>&1 && ! ls "$W/home/Downloads/HP6ELA – Development TEMP"/app-*.tar.gz > /dev/null 2>&1; then
  ok "HP6ELA_TEMP_DIR: el informe va a la carpeta indicada y no a la de omisión"
else ko "HP6ELA_TEMP_DIR: el informe no quedó solo en la carpeta indicada"; sed -n '1,6p' "$W/err" | sed 's/^/      /'; fi
# Etapa desconocida: también debe fallar con informe.
W="$TMP/sim3"; mkdir -p "$W/informe" "$W/res"
HP6ELA_SIMULAR_FALLO=etapa-inexistente HP6ELA_INFORME_DIR="$W/informe" HP6ELA_RESULTADOS_DIR="$W/res" \
  /bin/bash Scripts/build_app.sh > "$W/out" 2> "$W/err"; rc=$?
if [ "$rc" -ne 0 ] && ls "$W/informe"/*.tar.gz > /dev/null 2>&1; then ok "etapa desconocida: falla con informe"; else ko "etapa desconocida: rc=$rc sin informe"; fi

# 0.7.3: a sanitizer failure in a C test must be reported by name ("FALLO SANITIZER" + the AddressSanitizer line), not
# only as "Abort trap: 6" / code 134 as with 0.7.2 on the M5.
if C_SANITIZER_SELFTEST=1 /bin/bash Scripts/test.sh > "$TMP/sanself.log" 2>&1; then
  ko "informe de sanitizers: el programa con desbordamiento no falló"
elif grep -q "FALLO SANITIZER en san_selftest" "$TMP/sanself.log" && grep -q "SANITIZER: .*AddressSanitizer" "$TMP/sanself.log"; then
  ok "informe de sanitizers: un error de AddressSanitizer se nombra en el resumen"
elif grep -qiE "cannot find .*asan|unsupported option .*sanitize|library not found" "$TMP/sanself.log"; then
  echo "INFO  informe de sanitizers: omitido (este compilador no tiene el runtime de ASan)"
else
  ko "informe de sanitizers: falta «FALLO SANITIZER»"; sed -n '1,8p' "$TMP/sanself.log" | sed 's/^/      /'
fi

# 0.6.1: every C test source through the system clang (Apple Clang on the Mac) with -Wall -Wextra -Werror, before the
# test stage. Xcode/XCTest never compiles Tests/CTests, and GCC misses some clang warnings (0.6.0: test_p25 «n2»).
CLANG_CC=""
if cc --version 2>/dev/null | grep -qi clang; then CLANG_CC=cc; elif command -v clang > /dev/null 2>&1; then CLANG_CC=clang; fi
if [ -n "$CLANG_CC" ]; then
  # detector self-test: the 0.6.0 pattern (accumulated, never read) must be rejected by this compiler.
  printf 'int f(void) { int n2 = 0; for (int i = 0; i < 3; i++) n2 += i; return 0; }\n' > "$TMP/n2.c"
  if $CLANG_CC -std=c11 -fsyntax-only -Wall -Wextra -Werror "$TMP/n2.c" > /dev/null 2>&1; then
    echo "INFO  $CLANG_CC no avisa de variables asignadas y no leídas (compilador antiguo)"
  fi
  if [ -d Vendor/build/arm64/include ]; then
    if C_SYNTAX_ONLY=1 CC="$CLANG_CC" /bin/bash Scripts/test.sh > "$TMP/csyntax.log" 2>&1; then
      ok "pruebas C con clang -Wall -Wextra -Werror: $(sed -n 's/^análisis C sin avisos: //p' "$TMP/csyntax.log")"
    else
      ko "pruebas C con clang -Werror: hay avisos o errores"; grep -E "error|warning" "$TMP/csyntax.log" | sed -n '1,8p' | sed 's/^/      /'
    fi
  else
    echo "INFO  pruebas C con clang: omitidas (faltan las cabeceras de Vendor/build/arm64; ejecute Scripts/prepare-deps.sh)"
  fi
else
  echo "INFO  pruebas C con clang: omitidas (no hay clang en este sistema)"
fi

# F. 0.9.0-rc4: privacy audit of the tree (optional external private deny-list, home-folder paths, keys, credential files). The detector
# must also catch its own sample, built at run time so that this script contains no sample in clear.
if command -v python3 > /dev/null 2>&1; then
  PA="$(mktemp -d "${TMPDIR:-/tmp}/privacidad.XXXXXX")"
  printf 'ruta /%s/%s/x\n' "Users" "alguien" > "$PA/muestra.txt"
  if python3 "$ROOT/Scripts/privacy_audit.py" "$PA" > "$PA/out" 2>&1; then ko "auditoría de privacidad: el detector no encontró su propia muestra"
  else ok "auditoría de privacidad: el detector encuentra su muestra"; fi
  if python3 "$ROOT/Scripts/privacy_audit.py" "$ROOT" > "$PA/arbol" 2>&1; then ok "auditoría de privacidad del árbol: 0 hallazgos"
  else ko "auditoría de privacidad del árbol: $(tail -1 "$PA/arbol")"; grep '^PRIVACIDAD' "$PA/arbol" | sed -n '1,10p' | sed 's/^/      /'; fi
  rm -rf "$PA"
else
  echo "INFO  auditoría de privacidad: omitida (no hay python3)"
fi

echo "RESUMEN: $OKS OK, $FALLOS fallos"
[ "$FALLOS" -eq 0 ]
