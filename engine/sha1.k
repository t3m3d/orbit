module orbit_sha1

import "core.k"

// SHA-1 over raw bytes. Each 32-bit word is kept as two 16-bit halves so
// every intermediate fits in a native integer.

func sha1Hex(b) { emit binHex(sha1(b)) }

func sha1(b) { emit sha1Raw(binData(b), 0, binLen(b)) }

func sha1Range(b, off, count) { emit sha1Raw(binData(b), off, count) }

func sha1Text(text) { emit sha1Raw(text, 0, len(text)) }

// State layout: 5 words as 10 dwords (hi, lo), then 80 schedule words.
func sha1Raw(src, off, count) {
    let st = bufNew(40 + 640)
    sha1SetWord(st, 0, 26437, 8961)
    sha1SetWord(st, 1, 61389, 43913)
    sha1SetWord(st, 2, 39098, 56574)
    sha1SetWord(st, 3, 4146, 21622)
    sha1SetWord(st, 4, 50130, 57840)
    let pos = 0
    while pos + 64 <= count {
        sha1Block(st, src, off + pos)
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
    sha1Block(st, tail, 0)
    if total == 128 { sha1Block(st, tail, 64) }
    let out = binZeroed(20)
    let d = binData(out)
    let i = 0
    while i < 10 {
        let half = bufGetDwordAt(st, i * 4)
        bufSetByte(d, i * 2, shr(half, 8))
        bufSetByte(d, i * 2 + 1, bitAnd(half, 255))
        i += 1
    }
    emit out
}

func sha1SetWord(st, i, hi, lo) {
    bufSetDwordAt(st, i * 8, hi)
    bufSetDwordAt(st, i * 8 + 4, lo)
    emit st
}

func sha1Block(st, src, off) {
    let w = 40
    let i = 0
    while i < 16 {
        let p = off + i * 4
        bufSetDwordAt(st, w + i * 8, bufGetByte(src, p) * 256 + bufGetByte(src, p + 1))
        bufSetDwordAt(st, w + i * 8 + 4, bufGetByte(src, p + 2) * 256 + bufGetByte(src, p + 3))
        i += 1
    }
    while i < 80 {
        let o = w + i * 8
        let hi = bitXor(bitXor(bufGetDwordAt(st, o - 24), bufGetDwordAt(st, o - 64)), bitXor(bufGetDwordAt(st, o - 112), bufGetDwordAt(st, o - 128)))
        let lo = bitXor(bitXor(bufGetDwordAt(st, o - 20), bufGetDwordAt(st, o - 60)), bitXor(bufGetDwordAt(st, o - 108), bufGetDwordAt(st, o - 124)))
        bufSetDwordAt(st, o, bitOr(bitAnd(shl(hi, 1), 65535), shr(lo, 15)))
        bufSetDwordAt(st, o + 4, bitOr(bitAnd(shl(lo, 1), 65535), shr(hi, 15)))
        i += 1
    }
    let ah = bufGetDwordAt(st, 0)
    let al = bufGetDwordAt(st, 4)
    let bh = bufGetDwordAt(st, 8)
    let bl = bufGetDwordAt(st, 12)
    let ch = bufGetDwordAt(st, 16)
    let cl = bufGetDwordAt(st, 20)
    let dh = bufGetDwordAt(st, 24)
    let dl = bufGetDwordAt(st, 28)
    let eh = bufGetDwordAt(st, 32)
    let el = bufGetDwordAt(st, 36)
    i = 0
    while i < 80 {
        let fh = 0
        let fl = 0
        let kh = 0
        let kl = 0
        if i < 20 {
            fh = bitOr(bitAnd(bh, ch), bitAnd(bitXor(bh, 65535), dh))
            fl = bitOr(bitAnd(bl, cl), bitAnd(bitXor(bl, 65535), dl))
            kh = 23170
            kl = 31129
        } else if i < 40 {
            fh = bitXor(bitXor(bh, ch), dh)
            fl = bitXor(bitXor(bl, cl), dl)
            kh = 28377
            kl = 60321
        } else if i < 60 {
            fh = bitOr(bitAnd(bh, ch), bitAnd(dh, bitOr(bh, ch)))
            fl = bitOr(bitAnd(bl, cl), bitAnd(dl, bitOr(bl, cl)))
            kh = 36635
            kl = 48348
        } else {
            fh = bitXor(bitXor(bh, ch), dh)
            fl = bitXor(bitXor(bl, cl), dl)
            kh = 51810
            kl = 49622
        }
        let rh = bitOr(bitAnd(shl(ah, 5), 65535), shr(al, 11))
        let rl = bitOr(bitAnd(shl(al, 5), 65535), shr(ah, 11))
        let o = w + i * 8
        let tl = rl + fl + el + kl + bufGetDwordAt(st, o + 4)
        let th = bitAnd(rh + fh + eh + kh + bufGetDwordAt(st, o) + shr(tl, 16), 65535)
        tl = bitAnd(tl, 65535)
        eh = dh
        el = dl
        dh = ch
        dl = cl
        ch = bitOr(shr(bh, 2), shl(bitAnd(bl, 3), 14))
        cl = bitOr(shr(bl, 2), shl(bitAnd(bh, 3), 14))
        bh = ah
        bl = al
        ah = th
        al = tl
        i += 1
    }
    sha1AddWord(st, 0, ah, al)
    sha1AddWord(st, 1, bh, bl)
    sha1AddWord(st, 2, ch, cl)
    sha1AddWord(st, 3, dh, dl)
    sha1AddWord(st, 4, eh, el)
    emit st
}

func sha1AddWord(st, i, hi, lo) {
    let l = bufGetDwordAt(st, i * 8 + 4) + lo
    let h = bitAnd(bufGetDwordAt(st, i * 8) + hi + shr(l, 16), 65535)
    bufSetDwordAt(st, i * 8, h)
    bufSetDwordAt(st, i * 8 + 4, bitAnd(l, 65535))
    emit st
}
