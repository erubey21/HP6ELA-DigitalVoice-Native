#!/usr/bin/env python3
# Extrae de YSF2DMR (MMDVM_CM) las tablas y funciones que sirven de oráculo para xcheck_ysf.cpp. El cuerpo de las
# funciones se copia literalmente; solo se sustituyen sus salidas (colas internas de YSF2DMR) por búferes locales.
# Uso: extract_ysf2dmr_ref.py <MMDVM_CM/YSF2DMR> <salida.inc>
import re, sys
src_dir, out = sys.argv[1], sys.argv[2]
mc = open(f"{src_dir}/ModeConv.cpp", encoding="utf-8", errors="replace").read()
yp = open(f"{src_dir}/YSFPayload.cpp", encoding="utf-8", errors="replace").read()

def table(text, name):
    m = re.search(r"const unsigned (?:int|char) " + name + r"\[\] = \{.*?\};", text, re.S)
    if not m: sys.exit(f"tabla {name} no encontrada")
    return m.group(0)

def body(text, sig):
    i = text.index(sig); j = text.index("{", i); depth = 0
    for k in range(j, len(text)):
        if text[k] == "{": depth += 1
        elif text[k] == "}":
            depth -= 1
            if depth == 0: return text[j:k + 1]
    sys.exit(f"función {sig} incompleta")

parts = ["// GENERADO por extract_ysf2dmr_ref.py a partir de MMDVM_CM/YSF2DMR (GPL-2.0-or-later). No editar."]
for n in ["PRNG_TABLE", "DMR_A_TABLE", "DMR_B_TABLE", "DMR_C_TABLE", "INTERLEAVE_TABLE_26_4", "WHITENING_DATA"]:
    parts.append(table(mc, n))
parts.append(table(yp, "INTERLEAVE_TABLE_5_20"))
parts.append("const unsigned int YSF_SYNC_LENGTH_BYTES_ = 5U, YSF_FICH_LENGTH_BYTES_ = 25U;")
# putAMBE2YSF → vchFromAMBE(a, b, dat_c, out13)
b = body(mc, "void CModeConv::putAMBE2YSF(")
b = b.replace("m_YSF.addData(&TAG_DATA, 1U);", "").replace("m_YSF.addData(ysfFrame, 13U);", "::memcpy(out13, ysfFrame, 13U);")
b = re.sub(r"\n\s*m_ysfN \+= 1U;", "", b)
parts.append("static void vchFromAMBE(unsigned int a, unsigned int b, unsigned int dat_c, unsigned char* out13)\n" + b)
# putYSF → abcFromFrame(data, idx, &a, &b, &c): la llamada a putAMBE2DMR del VCH pedido devuelve sus datos
b = body(mc, "void CModeConv::putYSF(")
b = b.replace("putAMBE2DMR(dat_a, dat_b, dat_c);", "if (j == (unsigned int)want) { ra = dat_a; rb = dat_b; rc = dat_c; }")
b = b.replace("assert(data != NULL);", "").replace("YSF_SYNC_LENGTH_BYTES + YSF_FICH_LENGTH_BYTES", "YSF_SYNC_LENGTH_BYTES_ + YSF_FICH_LENGTH_BYTES_")
parts.append("static void abcFromFrame(unsigned char* data, int want, uint32_t& ra, uint32_t& rb, uint32_t& rc)\n" + b)
# writeVDMode2Data de su YSFPayload (YSFConvolution y CRC de MMDVMHost son las mismas clases)
b = body(yp, "void CYSFPayload::writeVDMode2Data(")
b = b.replace("YSF_SYNC_LENGTH_BYTES + YSF_FICH_LENGTH_BYTES", "YSF_SYNC_LENGTH_BYTES_ + YSF_FICH_LENGTH_BYTES_").replace("YSF_CALLSIGN_LENGTH", "10U")
parts.append("static void writeVDMode2Data(unsigned char* data, const unsigned char* dt)\n" + b)
open(out, "w").write("\n\n".join(parts) + "\n")
print(f"oráculo extraído: {out}")
