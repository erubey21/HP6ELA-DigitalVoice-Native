#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Detecta declaraciones con un envoltorio de propiedad (o macro accesora) que declaran
varias variables a la vez, p. ej. `@State private var a = "", b = ""`.

Swift no admite un envoltorio de propiedad sobre una declaración múltiple: con @State
(macro accesora en SwiftUI moderno) produce «'@State' can only be applied to a 'var'
declaration with a simple name» y «Cannot find '$b' in scope» (fallo de 0.5.2 visto en
Xcode). Uso: swift_wrapper_decl.py archivo.swift [...]; sale con 1 si hay problemas.
"""
import re
import sys

ENVOLTORIOS = ("State", "Binding", "AppStorage", "SceneStorage", "FocusState", "Published",
               "Environment", "EnvironmentObject", "ObservedObject", "StateObject", "Bindable",
               "GestureState", "Namespace", "FetchRequest", "Query", "ObservationIgnored")
PATRON = re.compile(r"^\s*@(?:%s)\b" % "|".join(ENVOLTORIOS))
DECL = re.compile(r"\b(?:var|let)\s+[A-Za-z_]\w*")


def coma_de_nivel_superior(texto: str) -> bool:
    """True si hay una coma fuera de paréntesis, corchetes, llaves y literales de cadena."""
    nivel = 0
    en_cadena = False
    i = 0
    while i < len(texto):
        c = texto[i]
        if en_cadena:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                en_cadena = False
        elif c == '"':
            en_cadena = True
        elif c == "/" and texto[i:i + 2] == "//":
            break
        elif c in "([{<":
            nivel += 1
        elif c in ")]}>":
            nivel = max(0, nivel - 1)
        elif c == "," and nivel == 0:
            return True
        i += 1
    return False


def revisar(ruta: str) -> list:
    problemas = []
    with open(ruta, encoding="utf-8") as f:
        for n, linea in enumerate(f, 1):
            if not PATRON.match(linea):
                continue
            m = DECL.search(linea)
            if m and coma_de_nivel_superior(linea[m.end():]):
                problemas.append(f"{ruta}:{n}: envoltorio de propiedad sobre una declaración múltiple: {linea.strip()}")
    return problemas


def main(argv: list) -> int:
    if not argv:
        print("uso: swift_wrapper_decl.py archivo.swift [...]", file=sys.stderr)
        return 2
    todos = []
    for ruta in argv:
        todos.extend(revisar(ruta))
    if todos:
        print("\n".join(todos))
        return 1
    print(f"declaraciones con envoltorio revisadas en {len(argv)} archivos: 0")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
