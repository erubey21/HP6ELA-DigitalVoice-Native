// Oráculo independiente: AMBEFEC de MMDVMHost (GPL-2.0) para validar el formato D-STAR DV de mbelib-neo.
#include "AMBEFEC.h"
#include <cstdio>
#include <cstring>
#include <cstdlib>
int main(int argc, char** argv) {
    int flips = argc > 1 ? atoi(argv[1]) : 0; unsigned seed = 12345;
    CAMBEFEC fec; unsigned char b[9], o[9]; long n = 0, errs = 0, restored = 0, zero = 0;
    while (fread(b, 1, 9, stdin) == 9) {
        memcpy(o, b, 9);
        for (int k = 0; k < flips; k++) { seed = seed * 1103515245u + 12345u; int bit = (seed >> 8) % 72; b[bit / 8] ^= 1 << (bit % 8); }
        unsigned e = fec.regenerateDStar(b); errs += e; zero += (e == 0); restored += !memcmp(o, b, 9); n++;
    }
    printf("{\"tramas\":%ld,\"bits_volteados_por_trama\":%d,\"errores_corregidos_total\":%ld,\"tramas_sin_error\":%ld,\"tramas_restauradas_identicas\":%ld}\n", n, flips, errs, zero, restored);
}
// Sustituto mínimo de CUtils::countBits (Utils.cpp arrastra el registro con nlohmann/json).
#include "Utils.h"
unsigned int CUtils::countBits(unsigned int v) { return (unsigned int)__builtin_popcount(v); }
