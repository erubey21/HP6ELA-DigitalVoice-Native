# Contributing / Cómo colaborar

Thank you for helping. The most valuable contribution right now is **real-world testing**: different Macs, macOS versions, countries, networks and reflectors.

## Ways to help

1. **Test reports (RX/TX).** Use the *RX/TX test report* issue template. Say which mode, network, reflector or talkgroup, Mac and macOS version you used, and what worked. Failures matter as much as successes.
2. **Bug reports.** Use the *Bug report* template. Attach the text from **Copiar diagnóstico** (copy diagnostics) of the mode you were using. It never contains passwords, but read it before posting and remove anything you prefer to keep private.
3. **Feature requests.** Use the *Feature request* template.
4. **Discussions.** Use GitHub Discussions for questions, interoperability notes and network-specific setups.
5. **Code.** Open an issue first, so we can agree on the approach.

## Rules for every test

- Only transmit where your licence allows it, on reflectors whose rules allow test traffic. Prefer a **Parrot or echo** service, and identify with your callsign.
- Never post passwords, hotspot or master passwords, AllStarLink secrets, tokens or private keys. If you exposed one, rotate it.
- Do not report a reflector that refuses to link, or a module with no echo, as a defect of the app until you have checked the reflector's status and rules. Many reflectors restrict modules, require registration or are offline.

## Code contributions

- **Licence.** By contributing you agree that your contribution is licensed under GPL-3.0-or-later. Do not submit code you cannot license that way: no GPL-2.0-only files, no code without a declared licence, no proprietary SDKs.
- **Language.** Code, comments and tests are in English. User-facing text in the app is in Spanish for now; translations are welcome.
- **Safety first.** No automatic connection or transmission, no protocol bridging, no weakening of the TX guards, sanitizers, warnings-as-errors or tests.
- **Verification.** Run `Scripts/build_app.sh --campaign` before opening a pull request. It runs the privacy audit, the C tests with ASan and UBSan, XCTest, the start-up test and the labs, and it must finish with `RESULTADO: OK` and 0 compiler warnings.
- **Commits.** Keep commits small and focused, and explain *why* in the message.

## Code of conduct

Be courteous and helpful, as on the air. Harassment, discrimination and personal attacks are not accepted in issues, discussions or pull requests.

---

## Cómo colaborar (español)

Lo que más ayuda ahora son las **pruebas reales**: distintos Mac, versiones de macOS, países, redes y reflectores.

- **Informes de RX/TX:** plantilla «RX/TX test report». Indique modo, red, reflector o TG, Mac, versión de macOS y resultado.
- **Errores:** plantilla «Bug report», con el texto de «Copiar diagnóstico». Revíselo antes de publicarlo.
- **Ideas:** plantilla «Feature request».
- **Preguntas y notas:** Discussions.

**Reglas para las pruebas:**
- Transmita solo donde lo permitan su licencia y las reglas del reflector. Prefiera los servicios Parrot o de eco, e identifíquese con su indicativo.
- Nunca publique contraseñas, tokens ni claves.
- Antes de culpar a la app, compruebe el estado y las reglas del reflector.

**Código:**
- Se acepta bajo GPL-3.0-or-later.
- Código y comentarios en inglés.
- Sin TX ni conexiones automáticas, ni puentes entre protocolos.
- Hay que superar `Scripts/build_app.sh --campaign` con 0 avisos.
