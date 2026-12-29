# Security policy / Política de seguridad

## Supported versions

Only the latest public beta gets fixes. The project is in pre-release (0.9.x) until 1.0.0.

## Reporting a vulnerability

Please **do not open a public issue** for a security problem. Write to **erubey21@hotmail.com** with the subject `SECURITY: HP6ELA Digital Voice Native` and include:

- the version and build (shown in the About window);
- the macOS version and Mac model;
- the steps to reproduce, and the impact you expect.

**Do not include real passwords, tokens or private keys.** If you think a credential has been exposed, rotate it with the network that issued it first.

You will get an acknowledgement as soon as possible. This is a volunteer project, so there is no guaranteed response time. Fixes are published as a new beta, and the reporter is credited unless they prefer not to be.

## Security design in short

- **No transmission without the operator.** No connection or TX happens automatically. The app starts in a safe state, with TX blocked until the callsign and the IDs a mode needs are entered. «Solo recepción» blocks all TX, a TOT is applied to every mode, and TX is refused while receiving.
- **Credentials stay in the macOS keychain only.** They never go into settings, logs, the history database or diagnostics. DMR uses the Homebrew SHA-256 challenge, and AllStarLink tokens are kept only in memory and in the keychain.
- **Encrypted transport where the source offers it.** Directory downloads prefer HTTPS. App Transport Security allows plain HTTP for one host only (the HP3ICC mirror, which serves only HTTP), and an HTTP source never overrides a verified HTTPS entry. There is no `NSAllowsArbitraryLoads`.
- **Hardened build.** C code is tested with AddressSanitizer, UndefinedBehaviorSanitizer and `-Werror`. The app is signed with the hardened runtime and a single entitlement (audio input). It is not sandboxed. `Scripts/privacy_audit.py` blocks builds that contain personal paths, keys or listed personal data.
- **Ad hoc signing (current limitation).** Public betas are ad hoc signed and **not notarised** until the project has an Apple Developer ID. Verify each download with its SHA-256 and see [INSTALL](INSTALL.md).

Amateur radio protocols (D-STAR, DMR, YSF, NXDN, P25, M17, IAX2 voice) carry no encryption, and in most countries encrypting amateur traffic is not allowed. Anything you transmit can be heard by anyone.

---

## Política de seguridad (español)

Solo la beta pública más reciente recibe correcciones.

**Para informar de una vulnerabilidad,** no abra un issue público. Escriba a **erubey21@hotmail.com** con el asunto `SECURITY: HP6ELA Digital Voice Native` e incluya:

- la versión;
- la versión de macOS y el modelo de Mac;
- los pasos para reproducirla y su impacto.

**No envíe contraseñas, tokens ni claves reales.** Si cree que una credencial quedó expuesta, cámbiela primero con la red que la emitió.

**Diseño:**
- Sin TX ni conexiones automáticas.
- TX bloqueada hasta configurar la identidad que necesita cada modo.
- Credenciales solo en el llavero de macOS.
- HTTPS preferente y una sola excepción HTTP.
- Pruebas con sanitizers.
- Auditoría de privacidad en cada compilación.

Las betas públicas tienen firma ad hoc y no están notarizadas.

Los protocolos de radioaficionado no van cifrados: lo que transmita puede escucharlo cualquiera.
