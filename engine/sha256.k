module orbit_sha256

import "core.k"

// SHA-256 for source .torrent fingerprints. Words are 16-bit halves stored
// as dword pairs, as in sha1.k.

func digest256(b) { emit digest256Raw(binData(b), 0, binLen(b)) }
func digest256Hex(b) { emit binHex(digest256(b)) }

func digest256Load(dst, base, hex) {
    let n = len(hex) / 4
    let i = 0
    while i < n {
        let v = 0
        let j = 0
        while j < 4 {
            v = v * 16 + hexValue(bufGetByte(hex, i * 4 + j))
            j += 1
        }
        bufSetDwordAt(dst, base + i * 4, v)
        i += 1
    }
    emit dst
}

// Layout: 0 state (64), 64 schedule (512), 576 constants (512), 1088 work (64).
func digest256Raw(src, off, count) {
    let st = bufNew(1152)
    digest256Load(st, 0, "6a09e667bb67ae853c6ef372a54ff53a510e527f9b05688c1f83d9ab5be0cd19")
    digest256Load(st, 576, "428a2f9871374491b5c0fbcfe9b5dba53956c25b59f111f1923f82a4ab1c5ed5d807aa9812835b01243185be550c7dc372be5d7480deb1fe9bdc06a7c19bf174e49b69c1efbe47860fc19dc6240ca1cc2de92c6f4a7484aa5cb0a9dc76f988da983e5152a831c66db00327c8bf597fc7c6e00bf3d5a7914706ca63511429296727b70a852e1b21384d2c6dfc53380d13650a7354766a0abb81c2c92e92722c85a2bfe8a1a81a664bc24b8b70c76c51a3d192e819d6990624f40e3585106aa07019a4c1161e376c082748774c34b0bcb5391c0cb34ed8aa4a5b9cca4f682e6ff3748f82ee78a5636f84c878148cc7020890befffaa4506cebbef9a3f7c67178f2")
    let pos = 0
    while pos + 64 <= count {
        digest256Block(st, src, off + pos)
        pos += 64
    }
    let rest = count - pos
    let tail = bufNew(128)
    rawCopy(tail, 0, src, off + pos, rest)
    bufSetByte(tail, rest, 128)
    let total = 64
    if rest >= 56 { total = 128 }
    let bitsHi = shr(count, 13)
    let bitsLo = shl(bitAnd(count, 8191), 3)
    bufSetByte(tail, total - 5, shr(bitsHi, 16))
    bufSetByte(tail, total - 4, bitAnd(shr(bitsHi, 8), 255))
    bufSetByte(tail, total - 3, bitAnd(bitsHi, 255))
    bufSetByte(tail, total - 2, shr(bitsLo, 8))
    bufSetByte(tail, total - 1, bitAnd(bitsLo, 255))
    digest256Block(st, tail, 0)
    if total == 128 { digest256Block(st, tail, 64) }
    let out = binZeroed(32)
    let d = binData(out)
    let i = 0
    while i < 16 {
        let half = bufGetDwordAt(st, i * 4)
        bufSetByte(d, i * 2, shr(half, 8))
        bufSetByte(d, i * 2 + 1, bitAnd(half, 255))
        i += 1
    }
    emit out
}

// High half of (h:l) rotated right by n (0 < n < 32).
func digest256RotHi(h, l, n) {
    if n > 16 { emit digest256RotHi(l, h, n - 16) }
    if n == 16 { emit l }
    emit bitOr(shr(h, n), shl(bitAnd(l, shl(1, n) - 1), 16 - n))
}

func digest256RotLo(h, l, n) { emit digest256RotHi(l, h, n) }

func digest256Put(st, o, h, l) {
    bufSetDwordAt(st, o, bitAnd(h + shr(l, 16), 65535))
    bufSetDwordAt(st, o + 4, bitAnd(l, 65535))
    emit st
}

func digest256Block(st, src, off) {
    let i = 0
    while i < 16 {
        let p = off + i * 4
        bufSetDwordAt(st, 64 + i * 8, bufGetByte(src, p) * 256 + bufGetByte(src, p + 1))
        bufSetDwordAt(st, 68 + i * 8, bufGetByte(src, p + 2) * 256 + bufGetByte(src, p + 3))
        i += 1
    }
    while i < 64 {
        let o = 64 + i * 8
        let xh = bufGetDwordAt(st, o - 120)
        let xl = bufGetDwordAt(st, o - 116)
        let s0h = bitXor(bitXor(digest256RotHi(xh, xl, 7), digest256RotHi(xh, xl, 18)), shr(xh, 3))
        let s0l = bitXor(bitXor(digest256RotLo(xh, xl, 7), digest256RotLo(xh, xl, 18)), bitOr(shr(xl, 3), shl(bitAnd(xh, 7), 13)))
        let yh = bufGetDwordAt(st, o - 16)
        let yl = bufGetDwordAt(st, o - 12)
        let s1h = bitXor(bitXor(digest256RotHi(yh, yl, 17), digest256RotHi(yh, yl, 19)), shr(yh, 10))
        let s1l = bitXor(bitXor(digest256RotLo(yh, yl, 17), digest256RotLo(yh, yl, 19)), bitOr(shr(yl, 10), shl(bitAnd(yh, 1023), 6)))
        digest256Put(st, o, bufGetDwordAt(st, o - 128) + s0h + bufGetDwordAt(st, o - 56) + s1h, bufGetDwordAt(st, o - 124) + s0l + bufGetDwordAt(st, o - 52) + s1l)
        i += 1
    }
    i = 0
    while i < 16 {
        bufSetDwordAt(st, 1088 + i * 4, bufGetDwordAt(st, i * 4))
        i += 1
    }
    i = 0
    while i < 64 {
        let ah = bufGetDwordAt(st, 1088)
        let al = bufGetDwordAt(st, 1092)
        let bh = bufGetDwordAt(st, 1096)
        let bl = bufGetDwordAt(st, 1100)
        let ch = bufGetDwordAt(st, 1104)
        let cl = bufGetDwordAt(st, 1108)
        let eh = bufGetDwordAt(st, 1120)
        let el = bufGetDwordAt(st, 1124)
        let fh = bufGetDwordAt(st, 1128)
        let fl = bufGetDwordAt(st, 1132)
        let gh = bufGetDwordAt(st, 1136)
        let gl = bufGetDwordAt(st, 1140)
        let s1h = bitXor(bitXor(digest256RotHi(eh, el, 6), digest256RotHi(eh, el, 11)), digest256RotHi(eh, el, 25))
        let s1l = bitXor(bitXor(digest256RotLo(eh, el, 6), digest256RotLo(eh, el, 11)), digest256RotLo(eh, el, 25))
        let chh = bitOr(bitAnd(eh, fh), bitAnd(bitXor(eh, 65535), gh))
        let chl = bitOr(bitAnd(el, fl), bitAnd(bitXor(el, 65535), gl))
        let t1l = bufGetDwordAt(st, 1148) + s1l + chl + bufGetDwordAt(st, 580 + i * 8) + bufGetDwordAt(st, 68 + i * 8)
        let t1h = bitAnd(bufGetDwordAt(st, 1144) + s1h + chh + bufGetDwordAt(st, 576 + i * 8) + bufGetDwordAt(st, 64 + i * 8) + shr(t1l, 16), 65535)
        t1l = bitAnd(t1l, 65535)
        let s0h = bitXor(bitXor(digest256RotHi(ah, al, 2), digest256RotHi(ah, al, 13)), digest256RotHi(ah, al, 22))
        let s0l = bitXor(bitXor(digest256RotLo(ah, al, 2), digest256RotLo(ah, al, 13)), digest256RotLo(ah, al, 22))
        let mh = bitOr(bitAnd(ah, bh), bitAnd(ch, bitOr(ah, bh)))
        let ml = bitOr(bitAnd(al, bl), bitAnd(cl, bitOr(al, bl)))
        let j = 7
        while j > 0 {
            bufSetDwordAt(st, 1088 + j * 8, bufGetDwordAt(st, 1080 + j * 8))
            bufSetDwordAt(st, 1092 + j * 8, bufGetDwordAt(st, 1084 + j * 8))
            j -= 1
        }
        digest256Put(st, 1120, bufGetDwordAt(st, 1120) + t1h, bufGetDwordAt(st, 1124) + t1l)
        digest256Put(st, 1088, t1h + s0h + mh, t1l + s0l + ml)
        i += 1
    }
    i = 0
    while i < 8 {
        digest256Put(st, i * 8, bufGetDwordAt(st, i * 8) + bufGetDwordAt(st, 1088 + i * 8), bufGetDwordAt(st, i * 8 + 4) + bufGetDwordAt(st, 1092 + i * 8))
        i += 1
    }
    emit st
}
