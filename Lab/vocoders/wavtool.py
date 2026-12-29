#!/usr/bin/env python3
"""WAV <-> PCM 16 bits 8 kHz mono (laboratorio). Admite WAVE_FORMAT_EXTENSIBLE con subformato PCM.
No normaliza ni recorta. Si la entrada no es 8 kHz mono, convierte con afconvert (macOS) o, en su defecto,
con scipy.signal.resample_poly, y lo informa en la salida JSON.
uso: wavtool.py tos16 entrada.wav salida.s16 | wavtool.py towav entrada.s16 salida.wav"""
import json, os, struct, subprocess, sys, tempfile, shutil

PCM_GUID = bytes.fromhex("0100000000001000800000aa00389b71")

def read_wav(path):
    d = open(path, "rb").read()
    if d[:4] != b"RIFF" or d[8:12] != b"WAVE":
        raise SystemExit("no es RIFF/WAVE")
    pos, fmt, data = 12, None, None
    while pos + 8 <= len(d):
        cid, size = d[pos:pos + 4], struct.unpack("<I", d[pos + 4:pos + 8])[0]
        body = d[pos + 8:pos + 8 + size]
        if cid == b"fmt ":
            tag, ch, rate, _, align, bits = struct.unpack("<HHIIHH", body[:16])
            if tag == 0xFFFE:
                if len(body) < 40 or body[24:40] != PCM_GUID:
                    raise SystemExit("WAVE_FORMAT_EXTENSIBLE con subformato distinto de PCM")
                tag = 1
            fmt = dict(tag=tag, ch=ch, rate=rate, bits=bits, align=align)
        elif cid == b"data":
            data = body
        pos += 8 + size + (size & 1)
    if not fmt or data is None or fmt["tag"] != 1:
        raise SystemExit("formato no admitido (se requiere PCM entero)")
    return fmt, data

def to_s16(src, dst):
    fmt, data = read_wav(src)
    info = dict(entrada=os.path.basename(src), frecuencia=fmt["rate"], canales=fmt["ch"], bits=fmt["bits"],
                duracion_s=round(len(data) / fmt["align"] / fmt["rate"], 3), conversion="ninguna")
    if fmt["rate"] == 8000 and fmt["ch"] == 1 and fmt["bits"] == 16:
        open(dst, "wb").write(data)
    elif shutil.which("afconvert"):
        with tempfile.TemporaryDirectory() as t:
            out = os.path.join(t, "o.wav")
            subprocess.check_call(["afconvert", "-f", "WAVE", "-d", "LEI16@8000", "-c", "1", src, out])
            open(dst, "wb").write(read_wav(out)[1])
        info["conversion"] = "afconvert LEI16@8000 mono (sin normalizar)"
    else:
        import numpy as np
        from scipy.signal import resample_poly
        from math import gcd
        if fmt["bits"] != 16:
            raise SystemExit("sin afconvert solo se admite PCM 16 bits")
        x = np.frombuffer(data, "<i2").reshape(-1, fmt["ch"]).astype(np.float64).mean(axis=1)
        g = gcd(8000, fmt["rate"])
        y = resample_poly(x, 8000 // g, fmt["rate"] // g)
        np.clip(np.round(y), -32768, 32767).astype("<i2").tofile(dst)
        info["conversion"] = "promedio de canales + resample_poly (sin normalizar)"
    print(json.dumps(info, ensure_ascii=False))

def to_wav(src, dst):
    pcm = open(src, "rb").read()
    hdr = b"RIFF" + struct.pack("<I", 36 + len(pcm)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, 8000, 16000, 2, 16) \
        + b"data" + struct.pack("<I", len(pcm))
    open(dst, "wb").write(hdr + pcm)

if __name__ == "__main__":
    {"tos16": to_s16, "towav": to_wav}[sys.argv[1]](sys.argv[2], sys.argv[3])
