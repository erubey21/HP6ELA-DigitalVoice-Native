#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Privacy audit of a source tree before publishing (0.9.0-rc4).

Reports, without printing the matched values:
  * tokens whose SHA-256 is in an optional local deny-list, provided via
    HP6ELA_PRIVACY_DENY_FILE (keep that file outside the repository);
  * absolute paths of a personal home folder (/Users/<name>/...);
  * private keys, certificates and keychain or SQLite files;
  * credential-looking assignments with a non-trivial value outside Tests/ and Lab/ (dummy lab secrets live there).
Exit 1 if anything is found. Usage: privacy_audit.py [tree] or privacy_audit.py --binary EXECUTABLE.
"""
import hashlib, os, re, sys

# Keep any personal deny-list entirely outside the repository. Hashes of short
# numeric IDs, telephone numbers or names may be guessable.
DENY_FILE = os.environ.get("HP6ELA_PRIVACY_DENY_FILE")
DENY = set()
if DENY_FILE:
    with open(DENY_FILE, encoding="ascii") as f:
        DENY = {line.strip().lower() for line in f if line.strip()}
    if any(not re.fullmatch(r"[0-9a-f]{64}", value) for value in DENY):
        raise ValueError("Invalid SHA-256 in private deny-list")
SKIP_DIRS = {".build", ".swiftpm", ".git", "Vendor", ".deps", "results", "dist", "__pycache__", "node_modules", "target", ".venv"}
TEXT_EXT = {".swift", ".c", ".h", ".cpp", ".py", ".sh", ".md", ".txt", ".plist", ".entitlements", ".yml", ".yaml",
            ".json", ".in", ".conf", ".rs", ".toml", ".spdx", ".html", ".css", ".strings", ""}
BAD_FILES = re.compile(r"\.(p12|pem|key|cer|keychain|keychain-db|mobileprovision|sqlite|sqlite3|db|jks|ovpn)$|^id_(rsa|ed25519|ecdsa)", re.I)
HOME_PATH = re.compile(r"/Users/(?!Shared/|<|\$|\{|xxx|usuario|user/|you/)[A-Za-z0-9._-]+/")
PRIVATE_KEY = re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")
CRED = re.compile(r"""(?i)\b(password|passwd|secret|token|api[_-]?key)\b\s*[:=]\s*["']([^"'\s]{12,})["']""")
TOKENS = re.compile(r"[A-Za-z0-9]+")
DIGITS = re.compile(r"\d[\d\-_ ]{3,}\d")

def h(s):
    return hashlib.sha256(s.lower().encode()).hexdigest()

def main():
    root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), ".."))
    found = 0
    for dp, dn, fn in os.walk(root):
        dn[:] = [d for d in dn if d not in SKIP_DIRS]
        for f in fn:
            p = os.path.join(dp, f); rel = os.path.relpath(p, root)
            if BAD_FILES.search(f):
                print(f"PRIVACIDAD archivo sensible por tipo: {rel}"); found += 1; continue
            if os.path.splitext(f)[1].lower() not in TEXT_EXT or f in ("SHA256SUMS",):
                continue
            try:
                lines = open(p, encoding="utf-8", errors="replace").read().splitlines()
            except OSError:
                continue
            lab = rel.startswith(("Tests" + os.sep, "Lab" + os.sep))
            for n, line in enumerate(lines, 1):
                why = []
                cands = set(t for t in TOKENS.findall(line)) | set(re.sub(r"[\-_ ]", "", d) for d in DIGITS.findall(line))
                if any(h(c) in DENY for c in cands): why.append("dato personal de la lista de exclusión")
                if HOME_PATH.search(line): why.append("ruta absoluta de una carpeta personal")
                if PRIVATE_KEY.search(line): why.append("clave privada")
                m = CRED.search(line)
                if not lab and m and not re.search(r"(?i)example|ejemplo|prueba|test|lab|dummy", m.group(2)): why.append("posible credencial")
                for w in why:
                    print(f"PRIVACIDAD {w}: {rel}:{n}"); found += 1
    print(f"RESUMEN privacidad: {found} hallazgos")
    return 1 if found else 0

def binary_audit(path):
    data = open(path, "rb").read()
    findings = int(b"/Users/" in data)
    tokens = set(re.findall(rb"[A-Za-z0-9]+", data))
    forbidden = any(hashlib.sha256(token.lower()).hexdigest() in DENY for token in tokens)
    findings += int(forbidden)
    if b"/Users/" in data:
        print("PRIVACIDAD ejecutable: ruta absoluta de desarrollo presente (valor omitido)")
    if forbidden:
        print("PRIVACIDAD ejecutable: dato personal de la lista de exclusión (valor omitido)")
    print(f"RESUMEN privacidad binaria: {findings} hallazgos")
    return int(bool(findings))


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--binary":
        sys.exit(binary_audit(sys.argv[2]))
    sys.exit(main())
