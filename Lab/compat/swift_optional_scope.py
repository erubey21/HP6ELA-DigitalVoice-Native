#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# 0.5.2: añadido tras los fallos de compilación de 0.5.0 (DMRController 105/318) y 0.5.1 (404). Lo ejecuta
# Scripts/check_scripts.sh antes de compilar Swift. No sustituye al compilador: detecta solo este patrón.
"""Auditoría de opcionalidad de `app` por ámbito léxico en los controladores Swift.
`app` es una propiedad opcional (weak var app: AppModel?). Dentro de un `guard let app` (hasta el cierre del bloque que
lo contiene) o de un `if let app` (dentro del bloque que abre) es una constante NO opcional. Reglas:
  ligado  + `app?.` / `app!` → error (encadenamiento sobre no opcional)
  libre   + `app.`           → error (opcional sin desenvolver)
Se ignoran comentarios, cadenas literales simples y accesos precedidos de punto (self?.app, x.app)."""
import re, sys, glob
def strip(line):
    # quita comentarios // y el contenido de literales "..." (sin interpolaciones anidadas complejas)
    out, i, q = [], 0, False
    while i < len(line):
        c = line[i]
        if not q and line.startswith('//', i): break
        if c == '"' and (i == 0 or line[i-1] != '\\'): q = not q; out.append(c); i += 1; continue
        if q and line.startswith('\\(', i):   # interpolación: conservar el código dentro
            depth, j = 1, i + 2
            while j < len(line) and depth:
                if line[j] == '(': depth += 1
                elif line[j] == ')': depth -= 1
                j += 1
            out.append(' ' + line[i+2:j-1] + ' '); i = j; continue
        out.append(c if not q else ' '); i += 1
    return ''.join(out)
problems, refs = [], 0
for f in sys.argv[1:]:
    depth = 0; binds = []   # pila de profundidades a las que `app` está ligado
    for n, raw in enumerate(open(f, encoding='utf-8'), 1):
        line = strip(raw.rstrip('\n'))
        opens = line.count('{'); closes = line.count('}')
        bind_guard = re.search(r'\bguard\s+(?:[^{]*,\s*)?let\s+app\b(?!\s*=\s*[A-Za-z])', line)
        bind_if = re.search(r'\b(if|while)\s+(?:[^{]*,\s*)?let\s+app\b', line)
        # referencias en esta línea (evaluadas con el estado previo; un `if let app` liga dentro del bloque)
        bound_now = bool(binds)
        if bind_guard: bound_now = True  # guard let app, … else {…}: las referencias del else no usan app
        for m in re.finditer(r'(?<![\w.])app(\?\.|!|\.)', line):
            refs += 1
            op = m.group(1)
            # en la misma línea, tras `if let app … {`, la referencia está dentro del bloque
            if bind_if and m.start() > bind_if.end(): eff = True
            else: eff = bound_now
            if eff and op in ('?.', '!'): problems.append(f"{f}:{n}: `app{op}` sobre valor NO opcional (ligado por guard/if let): {raw.strip()[:110]}")
            if not eff and op == '.': problems.append(f"{f}:{n}: `app.` sobre la propiedad OPCIONAL: {raw.strip()[:110]}")
        new_depth = depth + opens - closes
        if bind_guard: binds.append(depth)               # válido hasta salir del bloque actual
        if bind_if: binds.append(depth + 1)               # válido dentro del bloque que abre
        depth = new_depth
        while binds and depth < binds[-1]: binds.pop()
        if bind_if and binds and binds[-1] == depth + 1 and opens <= closes: binds.pop()  # if let … { … } en una línea
print(f"referencias a app analizadas: {refs}")
for p in problems: print(p)
print("PROBLEMAS:", len(problems))
sys.exit(1 if problems else 0)
