/* Laboratorio: compara direcciones y CRC del núcleo HP6ELA con libm17 (M17 Foundation, GPL-2.0-or-later).
 * Solo para pruebas: libm17 no se enlaza en la aplicación. */
#include "dvproto/m17.h"
#include "m17.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(void) {
    const char alpha[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-/.";
    long n = 0, enc_eq = 0, dec_eq = 0, crc_eq = 0, skipped = 0;
    srand(1714);
    for (int it = 0; it < 200000; it++) {
        char cs[12]; int hash = (it % 5) == 0; int len = 1 + rand() % (hash ? 8 : 9), k = 0;
        if (hash) cs[k++] = '#';
        for (int i = 0; i < len; i++) cs[k++] = alpha[rand() % 39];
        cs[k] = 0;
        uint8_t a[6], b[6];
        if (m17_addr_encode(cs, a) < 0) { skipped++; continue; }
        if (encode_callsign_bytes(b, cs) != 0) { skipped++; continue; }
        n++; enc_eq += !memcmp(a, b, 6);
        char d1[11], d2[16] = {0};
        m17_addr_decode(a, d1); decode_callsign_bytes(d2, a);
        size_t l2 = strlen(d2); while (l2 && d2[l2 - 1] == ' ') d2[--l2] = 0;
        dec_eq += !strcmp(d1, d2);
        uint8_t buf[64]; int bl = rand() % 64; for (int i = 0; i < bl; i++) buf[i] = (uint8_t)rand();
        crc_eq += m17_crc16(buf, (size_t)bl) == CRC_M17(buf, (uint16_t)bl);
    }
    uint8_t a[6], b[6]; int bc = m17_addr_encode("@ALL", a) == M17_ADDR_BROADCAST && encode_callsign_bytes(b, "@ALL") == 0 && !memcmp(a, b, 6);
    printf("{\"casos\":%ld,\"codificacion_igual\":%ld,\"decodificacion_igual\":%ld,\"crc_igual\":%ld,\"omitidos\":%ld,\"broadcast_igual\":%d}\n", n, enc_eq, dec_eq, crc_eq, skipped, bc);
    return (enc_eq == n && dec_eq == n && crc_eq == n && bc) ? 0 : 1;
}
