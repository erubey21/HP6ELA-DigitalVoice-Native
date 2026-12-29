// SPDX-License-Identifier: GPL-3.0-or-later
// Phase G: byte-exact cross-check of our FCS network layer (Sources/CDVYSF fcsn_*, ysfl in FCS mode) against the
// real CFCSNetwork of G4KLX YSFClients (pinned b709e418), compiled from its sources and driven over loopback UDP:
// PING, INFO, DATA (YSFD → 130 B), DATA (130 B → YSFD) and CLOSE, with DN and VW streams from our encoder.
// The reference class is compiled unmodified; only this file sees its members as public (system headers included
// first), so the harness can point it at 127.0.0.1 instead of resolving <room>.xreflector.net. Negative control: one
// altered bit must be detected.
//   xcheck_fcs            (XCHECK_NEGATIVO=1 or --negativo: negative control)
#include <map>
#include <string>
#include <utility>
#include <vector>
#include <netdb.h>
#include <sys/types.h>
#include "UDPSocket.h"
#include "RingBuffer.h"
#include "Timer.h"
#include "Utils.h"
#define private public
#include "FCSNetwork.h"
#undef private

extern "C" {
#include "dvysf/ysf.h"
#include "dvysf/ysf_voice.h"
}

#include <arpa/inet.h>
#include <cstdarg>
#include <cstdlib>
#include <cstdio>
#include <cstring>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
#include <vector>

void Log(unsigned int, const char*, ...) {}
void LogInitialise(unsigned int, unsigned int) {}
void LogFinalise() {}
void WriteJSON(const std::string&, nlohmann::json&, bool) {}
// CUtils::dump is only called with debug on; stubbed so Utils.cpp (time formatting) is not needed.
void CUtils::dump(int, const std::string&, const unsigned char*, unsigned int) {}

static int comparisons = 0, failures = 0;
static bool negative = false;
static void cmp(const char* what, const unsigned char* ref, const unsigned char* ours, size_t n) {
    std::vector<unsigned char> o(ours, ours + n);
    if (negative && comparisons == 3 && n > 0) o[n / 2] ^= 0x01;      // altered bit in one comparison
    comparisons++;
    if (memcmp(ref, o.data(), n) != 0) {
        failures++;
        if (failures <= 5) fprintf(stderr, "DIFERENCIA en %s (%zu bytes)\n", what, n);
    }
}

static int server_fd = -1;
static sockaddr_in server_addr{}, client_addr{};
static int srv_recv(unsigned char* b, size_t cap, int timeout_ms = 500) {
    pollfd p{server_fd, POLLIN, 0};
    if (poll(&p, 1, timeout_ms) <= 0) return -1;
    socklen_t l = sizeof client_addr;
    return (int)recvfrom(server_fd, b, cap, 0, (sockaddr*)&client_addr, &l);
}
static void srv_send(const unsigned char* b, size_t n) { sendto(server_fd, b, n, 0, (sockaddr*)&client_addr, sizeof client_addr); }

int main(int argc, char** argv) {
    for (int i = 1; i < argc; i++) if (!strcmp(argv[i], "--negativo")) negative = true;
    if (getenv("XCHECK_NEGATIVO")) negative = true;
    server_fd = socket(AF_INET, SOCK_DGRAM, 0);
    server_addr.sin_family = AF_INET; server_addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK); server_addr.sin_port = 0;
    if (bind(server_fd, (sockaddr*)&server_addr, sizeof server_addr) != 0) { perror("bind"); return 2; }
    socklen_t sl = sizeof server_addr; getsockname(server_fd, (sockaddr*)&server_addr, &sl);

    CFCSNetwork fcs(0U, "HP6ELA", 0U, 0U, "FJ08", 1230001U, false);
    sockaddr_storage ss{}; memcpy(&ss, &server_addr, sizeof server_addr);
    if (!fcs.m_socket.open(ss)) { fprintf(stderr, "no se abrió el socket de referencia\n"); return 2; }
    fcs.m_addresses["FCS002"] = std::make_pair(ss, (unsigned int)sizeof(sockaddr_in));

    const char* room = "FCS00290";
    unsigned char b[256];
    // PING
    if (!fcs.writeLink(room)) { fprintf(stderr, "writeLink falló\n"); return 2; }
    int n = srv_recv(b, sizeof b);
    unsigned char ours[256];
    fcsn_build_ping(ours, "HP6ELA", room);
    if (n != FCS_PING_BYTES) { fprintf(stderr, "PING de referencia de %d bytes\n", n); return 1; }
    cmp("PING", b, ours, FCS_PING_BYTES);
    // reply 10 B → LINKED → INFO (reference software field "MMDVM": our builder fed the same values)
    srv_send((const unsigned char*)"PONGFCS002", 10);
    for (int i = 0; i < 20 && fcs.m_state != FCS_STATE::LINKED; i++) { usleep(10000); fcs.clock(10U); }
    n = srv_recv(b, sizeof b);
    fcsn_build_info(ours, 0, 0, "FJ08", "MMDVM", 1230001);
    if (n != FCS_INFO_BYTES) { fprintf(stderr, "INFO de referencia de %d bytes\n", n); return 1; }
    cmp("INFO", b, ours, FCS_INFO_BYTES);
    { unsigned char d[200]; while (fcs.read(d) > 0U) {} }        // drop the pong converted to YSFP

    for (int vw = 0; vw <= 1; vw++) {
        // our TX stream (header, 50 frames of voice, terminator)
        std::vector<std::vector<unsigned char>> ysfd;
        ysfv_tx* tx = ysfv_tx_create(); ysfv_tx_set_vw(tx, vw);
        unsigned char pkt[YSFD_BYTES];
        ysfv_tx_start(tx, "HP6ELA", "HP6ELA", NULL, 0, pkt); ysfd.emplace_back(pkt, pkt + YSFD_BYTES);
        for (int f = 0; f < 50; f++) {
            int16_t pcm[160]; for (int i = 0; i < 160; i++) pcm[i] = (int16_t)(7000.0 * __builtin_sin((f * 160 + i) * (0.03 + 0.01 * vw)));
            if (ysfv_tx_pcm(tx, pcm, pkt)) ysfd.emplace_back(pkt, pkt + YSFD_BYTES);
        }
        unsigned char fin[2][YSFD_BYTES]; int k = ysfv_tx_finish(tx, &fin[0][0]);
        for (int i = 0; i < k; i++) ysfd.emplace_back(fin[i], fin[i] + YSFD_BYTES);
        ysfv_tx_free(tx);
        // YSFD → 130 B
        for (auto& y : ysfd) {
            fcs.write(y.data());
            n = srv_recv(b, sizeof b);
            fcsn_data_from_ysfd(ours, y.data(), room);
            if (n != FCS_DATA_BYTES) { fprintf(stderr, "DATA de referencia de %d bytes\n", n); return 1; }
            cmp(vw ? "DATA→FCS VW" : "DATA→FCS DN", b, ours, FCS_DATA_BYTES);
        }
        // 130 B → YSFD (the reference counter starts where it is and advances by 2 per frame)
        unsigned char counter = fcs.m_n;
        for (auto& y : ysfd) {
            unsigned char f130[FCS_DATA_BYTES]; fcsn_data_from_ysfd(f130, y.data(), room);
            srv_send(f130, sizeof f130);
            unsigned char d[200]; unsigned int got = 0;
            for (int i = 0; i < 50 && got == 0; i++) { usleep(2000); fcs.clock(2U); got = fcs.read(d); }
            fcsn_ysfd_from_data(ours, f130, room, counter);
            counter = (unsigned char)(counter + 2);
            if (got != YSFD_BYTES) { fprintf(stderr, "lectura de referencia de %u bytes\n", got); return 1; }
            cmp(vw ? "FCS→YSFD VW" : "FCS→YSFD DN", d, ours, YSFD_BYTES);
        }
    }
    // CLOSE ×3
    fcs.writeUnlink(3U);
    fcsn_build_close(ours);
    for (int i = 0; i < 3; i++) { n = srv_recv(b, sizeof b); if (n != FCS_CLOSE_BYTES) { fprintf(stderr, "CLOSE de %d bytes\n", n); return 1; } cmp("CLOSE", b, ours, FCS_CLOSE_BYTES); }

    printf("xcheck_fcs: %d comparaciones, %d fallos\n", comparisons, failures);
    return failures ? 1 : 0;
}
