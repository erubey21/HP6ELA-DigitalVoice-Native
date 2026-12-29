// Oráculo independiente (blip25-vocoder, Rust, MIT) para pruebas cruzadas HP6ELA.
// uso: b25tool enc|dec full4400|half2450|full7200|half3600 < entrada > salida
use blip25_vocoder::vocoder::{Rate, Vocoder};
use std::io::{Read, Write};
fn main() {
    let a: Vec<String> = std::env::args().collect();
    if a[1] == "cv" { // vectores de código (Golay + modulación C1) desde tramas naturales de 7 bytes
        let mut inp = Vec::new(); std::io::stdin().read_to_end(&mut inp).unwrap();
        let mut out = std::io::stdout().lock();
        for f in inp.chunks_exact(7) { let info = blip25_vocoder::halfrate::frame::unpack_natural(f);
            let c = blip25_vocoder::halfrate::frame::encode_code_vectors(&info);
            for (k, w) in [(0usize, 24u32), (1, 23), (2, 11), (3, 14)] { for i in (0..w).rev() { out.write_all(&[((c[k] >> i) & 1) as u8]).unwrap(); } } }
        return;
    }
    if a[1] == "cvfull" { // vectores de código IMBE desde carga OP25 de 11 bytes
        use blip25_vocoder::fec::{golay_23_12_encode, hamming_15_11_encode};
        use blip25_vocoder::fullrate::fec::modulation_masks;
        let mut inp = Vec::new(); std::io::stdin().read_to_end(&mut inp).unwrap();
        let mut out = std::io::stdout().lock();
        let w = [12u32, 12, 12, 12, 11, 11, 11, 7];
        for f in inp.chunks_exact(11) {
            let mut bits = Vec::new(); for b in f { for i in (0..8).rev() { bits.push((b >> i) & 1); } }
            let mut u = [0u16; 8]; let mut k = 0;
            for j in 0..8 { for _ in 0..w[j] { u[j] = (u[j] << 1) | bits[k] as u16; k += 1; } }
            let m = modulation_masks(u[0]);
            let v: [u32; 8] = [golay_23_12_encode(u[0]), golay_23_12_encode(u[1]) ^ m[1], golay_23_12_encode(u[2]) ^ m[2],
                golay_23_12_encode(u[3]) ^ m[3], u32::from(hamming_15_11_encode(u[4])) ^ m[4], u32::from(hamming_15_11_encode(u[5])) ^ m[5],
                u32::from(hamming_15_11_encode(u[6])) ^ m[6], u32::from(u[7])];
            let lens = [23u32, 23, 23, 23, 15, 15, 15, 7];
            for j in 0..8 { for i in (0..lens[j]).rev() { out.write_all(&[((v[j] >> i) & 1) as u8]).unwrap(); } }
        }
        return;
    }
    let rate = match a[2].as_str() {
        "full4400" => Rate::FullRate4400x4400, "half2450" => Rate::HalfRate2450x2450,
        "full7200" => Rate::FullRate7200x4400, "half3600" => Rate::HalfRate3600x2450, _ => panic!("rate"),
    };
    let mut inp = Vec::new(); std::io::stdin().read_to_end(&mut inp).unwrap();
    let mut out = std::io::stdout().lock();
    let mut v = Vocoder::new(rate);
    if a[1] == "enc" {
        let pcm: Vec<i16> = inp.chunks_exact(2).map(|c| i16::from_le_bytes([c[0], c[1]])).collect();
        let mut n = 0;
        for f in pcm.chunks(160) { let mut b = [0i16; 160]; b[..f.len()].copy_from_slice(f);
            out.write_all(&v.encode_pcm(&b).unwrap()).unwrap(); n += 1; }
        out.write_all(&v.encode_pcm(&[0i16; 160]).unwrap()).unwrap(); n += 1;
        eprintln!("b25 enc frames={}", n);
    } else {
        let fb = rate.frame_bytes(); let mut n = 0;
        for f in inp.chunks_exact(fb) { for s in v.decode_bits(f).unwrap() { out.write_all(&s.to_le_bytes()).unwrap(); } n += 1; }
        eprintln!("b25 dec frames={}", n);
    }
}
