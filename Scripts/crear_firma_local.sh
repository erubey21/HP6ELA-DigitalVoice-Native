#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Crea UNA VEZ una identidad local de firma de código, persistente, para HP6ELA Digital Voice Native (0.5.0).
#
# Por qué: con firma ad hoc el requisito designado de la app es el hash de cada compilación (TN3127), así que el llavero
# (contraseña del master) y el permiso de micrófono vuelven a preguntar tras cada actualización. Firmando siempre con la
# misma identidad, el requisito pasa a ser «identificador + certificado» y se mantiene entre compilaciones. El llavero no
# exige un certificado de Apple para esto (TN2206: las identidades autofirmadas sirven para el llavero).
#
# Qué hace, y nada más:
#   - genera una clave RSA 2048 y un certificado autofirmado de 10 años, solo con uso «firma de código»;
#   - los importa en el llavero de inicio de sesión, con la clave utilizable solo por /usr/bin/codesign;
#   - marca el certificado como de confianza SOLO para firma de código y solo para este usuario (macOS pide la
#     contraseña una vez; no cambia la confianza del sistema ni la de otros usos);
#   - borra los archivos temporales (la clave privada no queda en disco fuera del llavero).
# Si ya existe una identidad persistente (esta, Apple Development o Developer ID), no hace nada.
# Para deshacerlo: Acceso a Llaveros → «HP6ELA Digital Voice Firma Local» → eliminar certificado y clave.
#
# Con una cuenta de Apple en Xcode (Ajustes → Cuentas, gratuita) se obtiene un certificado «Apple Development», que
# build_app.sh prefiere a esta identidad local.
set -uo pipefail
NAME="HP6ELA Digital Voice Firma Local"
KC="${HOME}/Library/Keychains/login.keychain-db"
OPENSSL=/usr/bin/openssl     # LibreSSL del sistema: su PKCS#12 lo importa «security» sin problemas

[ "$(uname -s)" = Darwin ] || { echo "Solo en macOS."; exit 2; }
if security find-identity -v -p codesigning 2>/dev/null | grep -qE "\"(${NAME}|Apple Development:|Developer ID Application:)"; then
  echo "Ya hay una identidad de firma persistente; no se crea otra."
  security find-identity -v -p codesigning 2>/dev/null | grep -E "\"(${NAME}|Apple Development:|Developer ID Application:)" | sed 's/^/  /'
  exit 0
fi
[ -f "$KC" ] || { echo "No se encontró el llavero de inicio de sesión (${KC})."; exit 2; }

T="$(mktemp -d "${TMPDIR:-/tmp}/hp6ela-firma.XXXXXX")" || exit 2
trap 'rm -rf "$T"' EXIT
umask 077
cat > "$T/cfg" <<'CFG'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = HP6ELA Digital Voice Firma Local
O = HP6ELA
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
CFG

echo "1/4 Generando clave y certificado autofirmado (solo firma de código, 10 años)…"
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -sha256 -days 3650 -keyout "$T/key.pem" -out "$T/cert.pem" -config "$T/cfg" \
  > "$T/openssl.log" 2>&1 || { cat "$T/openssl.log"; echo "FALLO al generar el certificado."; exit 3; }

echo "2/4 Empaquetando para importar (contraseña temporal aleatoria, solo para este paso)…"
P12PW="$("$OPENSSL" rand -hex 16)"
"$OPENSSL" pkcs12 -export -inkey "$T/key.pem" -in "$T/cert.pem" -name "$NAME" -out "$T/id.p12" -passout "pass:${P12PW}" \
  > "$T/openssl.log" 2>&1 || { cat "$T/openssl.log"; echo "FALLO al empaquetar."; exit 3; }
rm -f "$T/key.pem"

echo "3/4 Importando en el llavero de inicio de sesión (clave utilizable solo por codesign)…"
security import "$T/id.p12" -k "$KC" -P "$P12PW" -T /usr/bin/codesign || { echo "FALLO al importar en el llavero."; exit 4; }

echo "4/4 Marcando el certificado como de confianza solo para firma de código (macOS pedirá su contraseña)…"
security add-trusted-cert -r trustRoot -p codeSign -k "$KC" "$T/cert.pem" || { echo "FALLO al marcar la confianza (¿se canceló el diálogo?)."; exit 5; }

if security find-identity -v -p codesigning 2>/dev/null | grep -qF "\"${NAME}\""; then
  echo "OK: identidad «${NAME}» lista. La primera firma puede mostrar «codesign quiere usar la clave…»: pulse «Permitir siempre»."
  exit 0
fi
echo "FALLO: la identidad no aparece como válida para firma de código."
exit 6
