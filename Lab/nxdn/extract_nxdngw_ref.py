#!/usr/bin/env python3
"""Extrae de NXDNClients (sin modificarlo) las rutinas de referencia que no se pueden enlazar tal cual:
   Voice::createHeader / createTrailer / bucle de tramas de createVoice y la lógica de banderas de
   CNXDNNetwork::writeData. Genera nxdngw_ref.h para Lab/nxdn/xcheck_nxdn.cpp.
   Uso: extract_nxdngw_ref.py <NXDNClients> <salida.h> [<MMDVMHost>]
SPDX-License-Identifier: GPL-3.0-or-later"""
import re, sys

src, out = sys.argv[1], sys.argv[2]
voice = open(f"{src}/NXDNGateway/Voice.cpp", encoding="utf-8").read()
net = open(f"{src}/NXDNGateway/NXDNNetwork.cpp", encoding="utf-8").read()
mmdvm = sys.argv[3] if len(sys.argv) > 3 else None
audio = open(f"{mmdvm}/NXDNAudio.cpp", encoding="utf-8").read() if mmdvm else ""

def grab(pat, text, what):
    m = re.search(pat, text, re.S)
    if not m:
        sys.exit(f"no encontrado: {what}")
    return m.group(1)

header_arr = grab(r"(const unsigned char HEADER\[\] = \{[^}]*\};)", voice, "HEADER")
trailer_arr = grab(r"(const unsigned char TRAILER\[\] = \{[^}]*\};)", voice, "TRAILER")
create_header = grab(r"void CVoice::createHeader\(bool grp, unsigned int dstId\)\s*\{(.*?)\n\}", voice, "createHeader")
create_trailer = grab(r"void CVoice::createTrailer\(bool grp, unsigned int dstId\)\s*\{(.*?)\n\}", voice, "createTrailer")
voice_loop = grab(r"(\tunsigned char sacch\[12U\];.*?\n\t\})\n\n\tcreateTrailer", voice, "bucle de createVoice")
flags = grab(r"(\tbuffer\[9U\] = 0x00U;.*?::memcpy\(buffer \+ 10U, data, 33U\);)", net, "banderas writeData")

def adapt(body):
    body = body.replace("::memcpy(m_voiceData + m_voiceLength, buffer, NXDN_FRAME_LENGTH);", "::memcpy(out, buffer, NXDN_FRAME_LENGTH); out += NXDN_FRAME_LENGTH;")
    body = body.replace("m_voiceLength += NXDN_FRAME_LENGTH;", "")
    return body

with open(out, "w", encoding="utf-8") as f:
    f.write("// Generado por extract_nxdngw_ref.py a partir de NXDNClients (GPL-2.0-or-later). No editar.\n#pragma once\n")
    f.write("namespace nxdngw {\n")
    f.write("const unsigned char BIT_MASK_TABLE[] = { 0x80U, 0x40U, 0x20U, 0x10U, 0x08U, 0x04U, 0x02U, 0x01U };\n")
    f.write("#define WRITE_BIT1(p,i,b) p[(i)>>3] = (b) ? (p[(i)>>3] | BIT_MASK_TABLE[(i)&7]) : (p[(i)>>3] & ~BIT_MASK_TABLE[(i)&7])\n")
    f.write("#define READ_BIT1(p,i)    (p[(i)>>3] & BIT_MASK_TABLE[(i)&7])\n")
    f.write("const unsigned char NXDN_FRAME_LENGTH = 33U;\nconst unsigned int AMBE_LENGTH = 13U;\n")
    f.write(header_arr + "\n" + trailer_arr + "\n")
    f.write("inline void createHeader(unsigned int m_srcId, bool grp, unsigned int dstId, unsigned char* out) {" + adapt(create_header) + "\n}\n")
    f.write("inline void createTrailer(unsigned int m_srcId, bool grp, unsigned int dstId, unsigned char* out) {" + adapt(create_trailer) + "\n}\n")
    f.write("inline void voiceFrames(unsigned int m_srcId, unsigned int tg, unsigned char* ambeData, unsigned int ambeLength, unsigned char* out) {\n" + adapt(voice_loop) + "\n}\n")
    f.write("inline void writeDataBuffer(const unsigned char* data, unsigned short srcId, unsigned short dstId, bool grp, unsigned char* buffer) {\n"
            "\tbuffer[0U] = 'N'; buffer[1U] = 'X'; buffer[2U] = 'D'; buffer[3U] = 'N'; buffer[4U] = 'D';\n"
            "\tbuffer[5U] = (srcId >> 8) & 0xFFU; buffer[6U] = (srcId >> 0) & 0xFFU;\n"
            "\tbuffer[7U] = (dstId >> 8) & 0xFFU; buffer[8U] = (dstId >> 0) & 0xFFU;\n" + flags + "\n}\n")
    f.write("#undef WRITE_BIT1\n#undef READ_BIT1\n}\n")
    if audio:
        f.write("// Tablas de posiciones de bits de MMDVMHost NXDNAudio.cpp (GPL-2.0-or-later).\nnamespace nxdnaudio {\n")
        for t in ("A_TABLE", "B_TABLE", "C_TABLE"):
            f.write(grab(r"(const unsigned int " + t + r"\[\] = \{[^}]*\};)", audio, t) + "\n")
        f.write("}\n")
print("ok", out)
