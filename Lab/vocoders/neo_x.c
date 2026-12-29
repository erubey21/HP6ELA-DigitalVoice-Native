// Herramienta de prueba cruzada con mbelib-neo (no es diagnóstico de producción).
// neo_x enc49|dec49|enc88|dec88 [order] < in > out      (parámetros empaquetados MSB primero)
// neo_x encfr2400|encfr2450|encfr7200 < pcm > planos     (tramas FEC como planos de bits, 1 byte por bit)
// order: 0 = orden natural del vector (por defecto); 1 = bits invertidos dentro de cada byte
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <mbelib-neo/mbelib.h>

static int order = 0;
static void pack(const char* d, int nb, unsigned char* out) {
    memset(out, 0, (nb + 7) / 8);
    for (int i = 0; i < nb; i++) if (d[i]) out[i / 8] |= order ? (1u << (i % 8)) : (0x80u >> (i % 8));
}
static void unpack(const unsigned char* in, int nb, char* d) {
    for (int i = 0; i < nb; i++) d[i] = (in[i / 8] >> (order ? (i % 8) : (7 - i % 8))) & 1;
}

int main(int argc, char** argv) {
    if (argc < 2) return 2;
    const char* m = argv[1];
    if (argc > 2) order = atoi(argv[2]);
    mbe_parms c, p, e; mbe_initMbeParms(&c, &p, &e);
    short pcm[160]; char d[88]; unsigned char b[18];
    long n = 0;
    int dv = !strcmp(m, "encdv");
    if (dv) m = "encfr2400";
    if (!strncmp(m, "enc", 3)) {
        int kind = !strcmp(m, "enc49") || !strcmp(m, "encfr2450") ? 1 : !strcmp(m, "encfr2400") ? 0 : 2;
        void* enc = kind == 0 ? (void*)mbe_ambe2400EncoderAlloc() : kind == 1 ? (void*)mbe_ambe2450EncoderAlloc() : (void*)mbe_imbe4400EncoderAlloc();
        int last = 0;
        while (!last) {
            size_t r = fread(pcm, 2, 160, stdin);
            if (r < 160) { memset(pcm + r, 0, (160 - r) * 2); last = 1; if (r == 0 && n == 0) break; }
            int rc = kind == 0 ? mbe_encodeAmbe2400ParmsShort(enc, pcm, d, &c, &p)
                   : kind == 1 ? mbe_encodeAmbe2450ParmsShort(enc, pcm, d, &c, &p)
                               : mbe_encodeImbe4400ParmsShort(enc, pcm, d, &c, &p);
            if (rc < 0) return 1;
            mbe_moveMbeParms(&c, &p);
            if (!strcmp(m, "enc49")) { pack(d, 49, b); fwrite(b, 1, 7, stdout); }
            else if (!strcmp(m, "enc88")) { pack(d, 88, b); fwrite(b, 1, 11, stdout); }
            else if (kind == 2) { char fr[8][23]; mbe_encodeImbe7200x4400Frame(d, fr); fwrite(fr, 1, sizeof fr, stdout); }
            else { char fr[4][24]; if (kind == 0) mbe_encodeAmbe3600x2400Frame(d, fr); else mbe_encodeAmbe3600x2450Frame(d, fr);
                if (dv) { unsigned char b9[9]; mbe_encodeDStarDVData(fr, b9); fwrite(b9, 1, 9, stdout); } else fwrite(fr, 1, sizeof fr, stdout); }
            n++;
        }
    } else {
        int nb = !strcmp(m, "dec49") ? 49 : 88, by = nb == 49 ? 7 : 11;
        while (fread(b, 1, by, stdin) == (size_t)by) {
            mbe_process_result res; mbe_initProcessResult(&res);
            unpack(b, nb, d);
            if (nb == 49) mbe_processAmbe2450Data(pcm, &res, d, &c, &p, &e);
            else mbe_processImbe4400Data(pcm, &res, d, &c, &p, &e);
            fwrite(pcm, 2, 160, stdout); n++;
        }
    }
    fprintf(stderr, "neo %s frames=%ld\n", m, n);
    return 0;
}
