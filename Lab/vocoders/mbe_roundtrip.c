// Laboratorio HP6ELA: ida y vuelta PCM -> parámetros -> trama FEC -> decodificador mbelib-neo -> PCM.
// Uso: mbe_roundtrip {dstar|ambe2450|imbe} [ber] [seed] < in.s16 > out.s16
// Mide: igualdad de bits tras FEC, errores corregidos, tipos de trama. No es prueba de interoperabilidad.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <mbelib-neo/mbelib.h>

static unsigned long long rng = 88172645463325252ull;
static double urand(void) { rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17; return (rng >> 11) * (1.0 / 9007199254740992.0); }

int main(int argc, char** argv) {
    if (argc < 2) { fprintf(stderr, "uso: %s dstar|ambe2450|imbe [ber] [seed]\n", argv[0]); return 2; }
    const char* mode = argv[1];
    double ber = argc > 2 ? atof(argv[2]) : 0.0;
    if (argc > 3) rng ^= strtoull(argv[3], 0, 10) * 0x9E3779B97F4A7C15ull;
    int m = !strcmp(mode, "dstar") ? 0 : !strcmp(mode, "ambe2450") ? 1 : !strcmp(mode, "imbe") ? 2 : -1;
    if (m < 0) return 2;
    void* enc = m == 0 ? (void*)mbe_ambe2400EncoderAlloc() : m == 1 ? (void*)mbe_ambe2450EncoderAlloc() : (void*)mbe_imbe4400EncoderAlloc();
    if (!enc) return 3;
    mbe_parms ecur, eprev, eenh, dcur, dprev, denh;
    mbe_initMbeParms(&ecur, &eprev, &eenh);
    mbe_initMbeParms(&dcur, &dprev, &denh);
    short in[160], out[160];
    long frames = 0, bitmis = 0, errsum = 0, tones = 0, flippedbits = 0, enc_err = 0;
    int flush = 0;
    for (;;) {
        size_t n = fread(in, sizeof(short), 160, stdin);
        if (n == 0) { if (flush) break; flush = 1; memset(in, 0, sizeof in); }
        else if (n < 160) memset(in + n, 0, (160 - n) * sizeof(short));
        char d[88], d2[88];
        int rc;
        mbe_process_result r; mbe_initProcessResult(&r);
        if (m == 2) {
            char fr[8][23];
            rc = mbe_encodeImbe4400ParmsShort(enc, in, d, &ecur, &eprev);
            if (rc < 0) { enc_err++; break; }
            mbe_moveMbeParms(&ecur, &eprev);
            mbe_encodeImbe7200x4400Frame(d, fr);
            for (int i = 0; i < 8; i++) for (int j = 0; j < 23; j++) if (ber > 0 && urand() < ber) { fr[i][j] ^= 1; flippedbits++; }
            mbe_processImbe7200x4400Frame(out, &r, fr, d2, &dcur, &dprev, &denh);
            for (int i = 0; i < 88; i++) bitmis += d[i] != d2[i];
        } else {
            char fr[4][24];
            if (m == 0) rc = mbe_encodeAmbe2400ParmsShort(enc, in, d, &ecur, &eprev);
            else rc = mbe_encodeAmbe2450ParmsShort(enc, in, d, &ecur, &eprev);
            if (rc < 0) { enc_err++; break; }
            if (m == 1 && rc == MBE_AMBE2450_FRAME_TONE) tones++;
            mbe_moveMbeParms(&ecur, &eprev);
            if (m == 0) mbe_encodeAmbe3600x2400Frame(d, fr); else mbe_encodeAmbe3600x2450Frame(d, fr);
            for (int i = 0; i < 4; i++) for (int j = 0; j < 24; j++) if (ber > 0 && urand() < ber) { fr[i][j] ^= 1; flippedbits++; }
            if (m == 0) mbe_processAmbe3600x2400Frame(out, &r, fr, d2, &dcur, &dprev, &denh);
            else mbe_processAmbe3600x2450Frame(out, &r, fr, d2, &dcur, &dprev, &denh);
            for (int i = 0; i < 49; i++) if (!(m == 0 && i == 24)) bitmis += d[i] != d2[i];
        }
        errsum += r.total_errors;
        fwrite(out, sizeof(short), 160, stdout);
        frames++;
        if (flush) break;
    }
    if (m == 0) mbe_ambe2400EncoderFree(enc); else if (m == 1) mbe_ambe2450EncoderFree(enc); else mbe_imbe4400EncoderFree(enc);
    fprintf(stderr, "{\"mode\":\"%s\",\"ber\":%g,\"frames\":%ld,\"param_bit_mismatch\":%ld,\"flipped_channel_bits\":%ld,\"fec_errors_reported\":%ld,\"tone_frames\":%ld,\"encode_errors\":%ld}\n",
            mode, ber, frames, bitmis, flippedbits, errsum, tones, enc_err);
    return enc_err ? 1 : 0;
}
