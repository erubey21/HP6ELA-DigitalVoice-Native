#!/usr/bin/env python3
"""Veredicto del laboratorio de protocolos YSF DN/VW, NXDN y P25 (fases E y F). Criterios fijos (Documentation/ACCEPTANCE.md):
- contraste bit a bit: 0 fallos y >0 comparaciones; el control negativo DEBE fallar (>0 fallos);
- TX sin habilitar: el núcleo devuelve -2, no envía ningún paquete y no hay eco;
- eco del Parrot oficial: audio recibido idéntico bit a bit a la referencia local (mismo codificador y decodificador),
  sin pérdidas ni ocultación, terminado con terminador; acústica informativa con los umbrales de la campaña;
- degradación: se detectan las pérdidas (drop) y los duplicados (dup) y la llamada se cierra; con reordenamiento
  (swap) el paquete tardío se descarta (pérdida + duplicado) — limitación documentada, informativa;
- reconexión: el enlace se pierde y se recupera solo (≥2 enlaces, ≥1 pérdida), sin transmitir.
0.6.2 (campaña app-20261215-153804: el Mac entró en reposo durante el laboratorio):
- validez de cada ejecución: código de salida 0 del cliente, sin reposo del sistema y duración dentro del límite
  (eco/degradación: 2 × duración de la voz + 20 s; TX bloqueada: 20 s; reconexión: 35 s). Si no, la prueba FALLA con
  el motivo; un resultado obtenido con el equipo dormido o suspendido no vale como evidencia;
- degradación más estricta: con duplicados, tramas == las enviadas (con relleno) y sin pérdidas ni ocultación; con
  pérdidas, tramas + ocultadas == las enviadas (cada pérdida se oculta y la llamada conserva su duración).
Uso: veredicto_protocolos.py <carpeta de resultados>"""
import json, os, sys

out = sys.argv[1]
rows = [json.loads(l) for l in open(os.path.join(out, "resultados.jsonl")) if l.strip()]

def events(rel):
    p = os.path.join(out, rel)
    ev = []
    if os.path.exists(p):
        for l in open(p, errors="replace"):
            l = l.strip()
            if l.startswith("{"):
                try: ev.append(json.loads(l))
                except ValueError: pass
    return ev

def first(ev, name):
    return next((e for e in ev if e.get("ev") == name), None)

def expected_frames(p, frames_tx):
    pad = 5 if p.startswith("ysf") else (1 if p.startswith("p25") else 4)   # P25: one record per frame, no padding
    return frames_tx + ((pad - frames_tx % pad) % pad) if frames_tx >= 0 else -1

def validity(d, limit_s):
    """Run validity (0.6.2): exit code, macOS sleep and wall-clock duration. Returns (ok, reason)."""
    if "rc" not in d: return True, ""                       # results from older labs: no metadata
    if d.get("reposo"): return False, "REPOSO DEL SISTEMA durante la prueba (no válida)"
    if d.get("rc") != 0: return False, f"cliente terminó con código {d.get('rc')}"
    if d.get("duracion_s", 0) > limit_s: return False, f"duró {d.get('duracion_s')} s > {limit_s:.0f} s (suspendida o ralentizada)"
    return True, ""

ok = True
print(f"{'prueba':34} {'detalle':62} veredicto")
for d in rows:
    p = d["prueba"]
    good, detail, info = True, "", False
    if p == "fuente":
        good, detail = False, f"{d['nombre']}: {d['estado']}"
    elif p.endswith("_capa"):
        good = d["fallos"] == 0 and d["comprobaciones"] > 0 and d["codigo"] == 0
        detail = f"{d['comprobaciones']} comparaciones, {d['fallos']} fallos (código {d['codigo']})"
    elif p.endswith("_control_negativo"):
        good = d["fallos"] > 0
        detail = f"{d['fallos']} fallos detectados con un bit alterado" + ("" if good else " — el contraste NO discrimina")
    elif p == "laboratorio_senal":
        good, detail = False, f"señal {d.get('senal')} recibida (ver {d.get('procesos')})"
    elif p == "laboratorio_entorno":
        good = not d.get("reposo", False)
        detail = f"{d.get('so')} · {d.get('duracion_s')} s · reposo {'SÍ: campaña no válida, repetir con el equipo despierto' if d.get('reposo') else 'no'}"
    elif p in ("ysf_parrot", "nxdn_parrot", "ysfvw_parrot", "p25_parrot", "entrada"):
        good, detail = False, d.get("estado", "") + " " + d.get("motivo", "")
    elif p.endswith("_tx_bloqueada"):
        ev = events(d["archivo"]); b = first(ev, "tx_blocked"); a = first(ev, "after_blocked")
        good = bool(first(ev, "linked")) and b is not None and b.get("rc") == -2 and b.get("data_out") == 0 and a is not None and a.get("echo") == 0
        detail = f"enlace {'sí' if first(ev, 'linked') else 'no'} · rc {b.get('rc') if b else '?'} · enviados {b.get('data_out') if b else '?'} · eco {a.get('echo') if a else '?'}"
        v_ok, why = validity(d, 20)
        if not v_ok: good, detail = False, why
    elif p.endswith("_eco_parrot"):
        ev = events(d["archivo"]); tx = first(ev, "tx_end"); rx = first(ev, "rx_end"); ac = d.get("acustica") or {}
        frames_tx = tx.get("frames", -1) if tx else -1
        expected = expected_frames(p, frames_tx)
        good = (rx is not None and tx is not None and d.get("identico_a_referencia") is True and rx.get("frames") == expected
                and rx.get("lost") == 0 and rx.get("concealed") == 0 and rx.get("terminated") == 1
                and (not p.startswith("ysfvw") or (rx.get("vw_frames") == expected and rx.get("dt") == 3)))
        acok = ac and abs(ac.get("level_db", 99)) <= 1.5 and ac.get("clipped", 1) == 0 and ac.get("env_corr", 0) >= 0.90
        detail = (f"{d['voz'][:10]} · tx {frames_tx} tramas/{(tx.get('packets') or tx.get('records')) if tx else '?'} paq · rx {rx.get('frames') if rx else '—'} · "
                  f"idéntico {d.get('identico_a_referencia')} · env {ac.get('env_corr', '?')} nivel {ac.get('level_db', '?')}")
        if good and not acok and not ac.get("alineacion_dudosa"):
            detail += " · acústica fuera de umbral (REVISAR)"
        v_ok, why = validity(d, 2 * max(frames_tx, 0) * 0.02 + 20)
        if not v_ok: good, detail = False, why
    elif p.endswith("_degradacion"):
        ev = events(d["archivo"]); rx = first(ev, "rx_end"); tx = first(ev, "tx_end"); t = d["tipo"]
        frames_tx = tx.get("frames", -1) if tx else -1
        exp = expected_frames(p, frames_tx)
        if rx is None:
            good, detail = False, f"{t}: sin fin de llamada"
        else:
            lost, dup, fr, con = rx.get("lost", 0), rx.get("dup", 0), rx.get("frames", 0), rx.get("concealed", 0)
            if t == "drop-5": good = lost > 0 and con > 0 and fr + con == exp
            elif t == "dup-5": good = dup > 0 and lost == 0 and con == 0 and fr == exp
            else: info = True
            detail = f"{t}: tramas {fr}/{exp} · perdidos {lost} · ocultadas {con} · duplicados {dup}"
        if not info:
            v_ok, why = validity(d, 2 * max(frames_tx, 0) * 0.02 + 20)
            if not v_ok: good, detail = False, f"{t}: {why}"
    elif p.endswith("_reconexion"):
        ev = events(d["archivo"]); h = first(ev, "hold_end"); s = first(ev, "summary")
        good = h is not None and h.get("links", 0) >= 2 and h.get("losses", 0) >= 1 and h.get("state") == "LINKED" and (s or {}).get("data_out", 1) == 0
        detail = f"enlaces {h.get('links') if h else '?'} · pérdidas {h.get('losses') if h else '?'} · estado final {h.get('state') if h else '?'} · datos enviados {(s or {}).get('data_out', '?')}"
        v_ok, why = validity(d, 35)
        if not v_ok: good, detail = False, why
    else:
        info, detail = True, json.dumps(d)[:60]
    if not info: ok &= good
    v = "informativo" if info else ("OK" if good else "FALLO")
    print(f"{p:34} {detail[:62]:62} {v}")
print("RESULTADO GLOBAL:", "OK" if ok else "HAY FALLOS")
sys.exit(0 if ok else 1)
