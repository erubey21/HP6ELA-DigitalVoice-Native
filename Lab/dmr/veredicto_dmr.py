#!/usr/bin/env python3
"""Veredicto del laboratorio DMR contra ADN DMR Peer Server 2.7.1. Cada fila declara qué demuestra y qué no."""
import json
import sys

rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip().startswith("{")]
ok_all = True


def show(name, good, detail):
    global ok_all
    ok_all &= bool(good)
    print(f"{name:34} {'OK' if good else 'FALLO':6} {detail}")


for d in rows:
    p = d["prueba"]
    try:
        if p == "autenticacion_selfservice":
            b = d["bd"]
            show(p, d["estado"] >= 1 and d["pass_redactado_en_servidor"] >= 1 and d["contrasena_en_registros"] == 0
                 and b["hash_pbkdf2"] == 64 and b["modo_rptc"] == "4",
                 f"conectado; PASS redactado por el servidor; hash PBKDF2 en BD ({b['hash_pbkdf2']} hex); modo RPTC {b['modo_rptc']} (simplex)")
        elif p == "autenticacion_erronea":
            show(p, d["rechazo"] >= 1 and d["inicios_sesion"] == 1 and d["fallo_en_servidor"] >= 1,
                 f"rechazada; {d['inicios_sesion']} intento (sin bucle de reintentos)")
        elif p == "opciones_locales":
            show(p, d["conectado"] >= 1 and d["estaticos_aplicados"] >= 1 and d["hash_tras_opciones_locales"] == 0,
                 "TS2=91 aplicado por el servidor; la contraseña de autoservicio queda borrada (comportamiento ADN)")
        elif p == "voz_grupo_ts2":
            rx, tx, lc, emb = d["rx_resumen"], d["tx"], d["lc_cabecera"] or {}, d["lc_embebido"] or {}
            sonda = d["sonda_adn"]
            good = (tx and rx["rx_tramas"] == tx["tramas"] and rx["ocultadas"] == 0 and rx["cabeceras"] >= 1 and rx["terminadores"] >= 1
                    and lc.get("valido") and lc.get("src") == 1234567 and lc.get("dst") == 91 and emb.get("dst") == 91
                    and d["audio_identico_a_referencia"] and sonda["flujos_tg91"] >= 1)
            ac = d.get("acustica", {})
            show(p, good, f"{rx['rx_tramas']}/{tx['tramas'] if tx else '?'} tramas; LC cabecera/embebido 1234567→TG91; audio idéntico a la "
                          f"referencia local: {d['audio_identico_a_referencia']}; sonda ADN: {sonda['flujos_tg91']} flujo(s) TG91; "
                          f"env {ac.get('env_corr', '?')} · nivel {ac.get('level_db', '?')} dB · recortes {ac.get('clipped', '?')}")
        elif p == "voz_privada":
            lc = d["lc_privada_recibida"] or {}
            show(p, lc.get("dst") == 7140999 and lc.get("valido") and lc.get("flco") == 3,
                 f"LC privada recibida: {bool(lc)} (dst {lc.get('dst')})")
        elif p == "tg_dinamico_y_tg4000":
            show(p, d["recibido_en_tg93_tras_activar"] >= 1 and d["recibido_en_tg93_tras_tg4000"] == 0,
                 f"TG93 tras activarlo: {d['recibido_en_tg93_tras_activar']}; tras TG4000: {d['recibido_en_tg93_tras_tg4000']}; filas en peer_dynamic_tgs: {d['persistencia_bd']}")
        elif p == "reinicio_servidor":
            r = d["resultado"]
            show(p, r["reconectado"] and r["estado_final"] == "conectado", f"{r['caidas_detectadas']} caída(s) detectada(s): {', '.join(r['motivos'])}; reconectado")
        elif p == "perdidas_duplicados_desorden":
            rx = d["rx_resumen"]; ac = d.get("acustica", {})
            show(p, rx["rx_tramas"] > 0 and (rx["perdidas"] + rx["duplicadas"] + rx["tardias"]) > 0 and rx["ocultadas"] > 0,
                 f"perdidas {rx['perdidas']}, duplicadas {rx['duplicadas']}, tardías {rx['tardias']}, ocultadas {rx['ocultadas']} tramas; "
                 f"env {ac.get('env_corr', '?')} · nivel {ac.get('level_db', '?')} dB · recortes {ac.get('clipped', '?')}")
        elif p == "credenciales_en_resultados":
            show(p, d["archivos_con_la_contrasena"] == 0, f"{d['archivos_con_la_contrasena']} archivos con la contraseña de laboratorio")
    except (KeyError, TypeError) as e:
        show(p, False, f"fila incompleta ({e})")

print("RESULTADO GLOBAL:", "OK" if ok_all else "FALLO")
print("Alcance: laboratorio aislado con el servidor ADN oficial. No demuestra la conexión al master real 7141 ni una")
print("transmisión recibida por una estación independiente por RF.")
sys.exit(0 if ok_all else 1)
