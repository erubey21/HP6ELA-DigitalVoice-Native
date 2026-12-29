#!/usr/bin/env python3
"""Medidas objetivas simples entre voz original y decodificada (no PESQ/POLQA).
Alineación (desde 0.2.0): por correlación de la envolvente logarítmica (RMS de 5 ms, paso de 1 ms), no de la forma
de onda. Los vocoders MBE y Codec 2 no conservan la fase, de modo que la correlación de forma de onda elegía picos
falsos en voz muy periódica (sintesis.wav: 4 ms en lugar de ~18 ms en Codec 2). Se informa también el retardo por
forma de onda (lag_forma_onda_ms) para diagnóstico. Fuera de 5–80 ms se marca alineacion_dudosa.
Informa nivel (dB), distancia log-espectral (LSD) en tramas activas y correlación de envolvente."""
import sys, json
import numpy as np

def load(p):
    return np.frombuffer(open(p, 'rb').read(), dtype='<i2').astype(np.float64)

def frames(x, n=256, hop=80):
    w = np.hanning(n)
    k = (len(x) - n) // hop
    return np.stack([x[i*hop:i*hop+n] * w for i in range(max(k, 0))])

def env_lag(x, y, maxms=150):
    def env(s):
        k = 40
        e = np.sqrt(np.convolve(s * s, np.ones(k) / k, 'same') + 1.0)
        return np.log10(e[::8])
    ex, ey = env(x), env(y)
    best_r, best_l = -2.0, 0
    for L in range(0, maxms + 1):
        a = ex[:len(ex) - L] if L else ex
        b = ey[L:L + len(a)]
        n = min(len(a), len(b))
        if n < 100:
            break
        r = np.corrcoef(a[:n], b[:n])[0, 1]
        if r > best_r:
            best_r, best_l = r, L
    return best_l * 8

def main(ref_p, dec_p):
    x, y = load(ref_p), load(dec_p)
    m = min(len(x), len(y))
    c = np.correlate(y[:m], x[:m] , mode='full')[m-1:m-1+800]   # diagnóstico: retardo por forma de onda 0..100 ms
    lag_wave = int(np.argmax(np.abs(c)))
    lag = env_lag(x, y)
    y = y[lag:]; m = min(len(x), len(y)); x, y = x[:m], y[:m]
    X, Y = frames(x), frames(y)
    ex = (X**2).sum(1)
    act = ex > ex.max() * 10**(-35/10)                          # tramas a <35 dB del máximo
    PX = np.abs(np.fft.rfft(X[act], axis=1))**2 + 1e-3
    PY = np.abs(np.fft.rfft(Y[act], axis=1))**2 + 1e-3
    band = slice(int(300/8000*256), int(3400/8000*256))
    lsd = np.mean(np.sqrt(np.mean((10*np.log10(PX[:, band]/PY[:, band]))**2, axis=1)))
    lvl = 10*np.log10((Y[act]**2).sum() / (X[act]**2).sum())
    envx = np.log10(ex[act] + 1); envy = np.log10((Y[act]**2).sum(1) + 1)
    r = float(np.corrcoef(envx, envy)[0, 1])
    peak = float(np.abs(y).max() / 32768)
    clip = int((np.abs(y) >= 32760).sum())
    return dict(lag_ms=lag/8, lag_forma_onda_ms=lag_wave/8, alineacion_dudosa=not (5 <= lag/8 <= 80), level_db=round(float(lvl), 2), lsd_db=round(float(lsd), 2),
                env_corr=round(r, 3), peak_fs=round(peak, 3), clipped=clip, active_frames=int(act.sum()))

if __name__ == '__main__':
    print(json.dumps(main(sys.argv[1], sys.argv[2])))
