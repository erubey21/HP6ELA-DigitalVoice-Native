#!/usr/bin/env python3
"""Veredicto de la campaña según Documentation/ACCEPTANCE.md (umbrales fijos, no ajustables por ejecución).
Canal limpio mbelib-neo y cruces: nivel ±1,5 dB, 0 recortes, envolvente >= 0,90.
Controles negativos: deben FALLAR (envolvente < 0,90 o LSD > 15 dB o |nivel| > 3 dB).
Codec 2: solo se informa (su criterio es la transparencia bit a bit frente a c2dec, verificada en el laboratorio M17).
Filas con alineacion_dudosa se marcan REVISAR en lugar de OK/FALLO."""
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1])]
ok = True
print(f"{'voz':10} {'prueba':38} {'nivel':>6} {'LSD':>6} {'env':>6} {'rec':>4} {'retardo':>8}  veredicto")
for d in rows:
    a = d.get('acustica'); p = d['prueba']
    if p == 'dmr_capa_frente_mmdvmhost':
        good = d['fallos'] == 0 and d['comprobaciones'] > 0 and d['codigo'] == 0; ok &= good
        print(f"{'—':10} {p:38} {str(d['comprobaciones']) + ' comprobaciones, ' + str(d['fallos']) + ' fallos':>36}  {'OK' if good else 'FALLO'}"); continue
    if p == 'produccion_fec_frente_blip25':
        v = 'OK' if d['identica'] else 'FALLO'; ok &= d['identica']
        print(f"{d['voz'][:10]:10} {p + '/' + d['modo']:38} {'FEC idéntica bit a bit (' + str(d['bytes']) + ' bits)':>36}  {v}"); continue
    if p in ('produccion_dstar_dv_mmdvmhost', 'dstar_fec_mmdvmhost') and d['resultado']['bits_volteados_por_trama'] == 0:
        r = d['resultado']; good = r['tramas'] > 0 and r['tramas_sin_error'] == r['tramas']; ok &= good
        print(f"{d['voz'][:10]:10} {p:38} {str(r['tramas_sin_error']) + '/' + str(r['tramas']) + ' tramas DV válidas':>36}  {'OK' if good else 'FALLO'}"); continue
    if not a or (p == 'neo_ida_vuelta' and d.get('ber') != 0):
        continue
    name = p + (f"/{d['modo']}" if 'modo' in d else '')
    if p.startswith('control_negativo'):   # basura decodificada: la alineación no tiene sentido y no se exige
        failed = a['env_corr'] < 0.90 or a['lsd_db'] > 15 or abs(a['level_db']) > 3
        v = 'OK (falla como se espera)' if failed else 'FALLO (el control no discrimina)'
    elif a.get('alineacion_dudosa'):
        v = 'REVISAR (alineación)'
    elif p == 'codec2':
        v = 'informativo'
    else:
        good = abs(a['level_db']) <= 1.5 and a['clipped'] == 0 and a['env_corr'] >= 0.90
        v = 'OK' if good else 'FALLO'
    ok &= not v.startswith('FALLO')
    print(f"{d['voz'][:10]:10} {name:38} {a['level_db']:6.2f} {a['lsd_db']:6.2f} {a['env_corr']:6.3f} {a['clipped']:4d} {a['lag_ms']:7.1f}ms  {v}")
print('RESULTADO GLOBAL:', 'OK' if ok else 'HAY FALLOS')
sys.exit(0 if ok else 1)
