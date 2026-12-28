module orbit_core

// Shared primitives for the Orbit engine.
//
// Records are fixed arrays of 8-byte slots. Slots hold integers, text, or
// other records, and updates happen in place.
//
// Text values are always NUL-terminated strings. Never pass a bare integer
// where text is expected; convert it with toStr first.

// Keeps the first literal in the program non-numeric. The x86-64 backend
// rewrites a numeric first literal.
func coreAnchor() { emit "orbit-engine" }

// Each record starts with a non-numeric tag. Krypton's == reads pointers as
// strings, so without it a record whose first slot holds 48 would equal 0.
func recNew(slots) {
    let rec = bufNew(slots * 8 + 8)
    bufSetByte(rec, 0, 82)
    emit rec
}
func recGet(rec, slot) { emit bufGetQwordAt(rec, slot * 8 + 8) }
func recSet(rec, slot, value) {
    bufSetQwordAt(rec, slot * 8 + 8, value)
    emit rec
}

// Identity of two records. == compares their contents as strings.
let recProbe = 0

func recSame(a, b) {
    if recProbe == 0 { recProbe = recNew(2) }
    let p = recProbe
    bufSetQwordAt(p, 8, a)
    bufSetQwordAt(p, 16, b)
    emit bufGetWordAt(p, 8) == bufGetWordAt(p, 16) && bufGetWordAt(p, 10) == bufGetWordAt(p, 18) && bufGetWordAt(p, 12) == bufGetWordAt(p, 20) && bufGetWordAt(p, 14) == bufGetWordAt(p, 22)
}

// ---------------------------------------------------------------------------
// Byte buffers: [length, capacity, data]

func binNew(capacity) {
    let cap = capacity
    if cap < 1 { cap = 1 }
    let b = recNew(3)
    recSet(b, 0, 0)
    recSet(b, 1, cap)
    recSet(b, 2, bufNew(cap))
    emit b
}

func binZeroed(length) {
    let b = binNew(length)
    recSet(b, 0, length)
    emit b
}

func binLen(b) { emit recGet(b, 0) }
func binCap(b) { emit recGet(b, 1) }
func binData(b) { emit recGet(b, 2) }

func binAt(b, i) { emit bufGetByte(recGet(b, 2), i) }
func binPut(b, i, v) {
    bufSetByte(recGet(b, 2), i, v)
    emit b
}

func rawCopy(dst, dstOff, src, srcOff, count) {
    let i = 0
    while i + 2 <= count {
        bufSetWordAt(dst, dstOff + i, bufGetWordAt(src, srcOff + i))
        i += 2
    }
    if i < count { bufSetByte(dst, dstOff + i, bufGetByte(src, srcOff + i)) }
    emit dst
}

func binReserve(b, needed) {
    let cap = recGet(b, 1)
    if needed <= cap { emit b }
    let next = cap * 2
    while next < needed { next = next * 2 }
    let data = bufNew(next)
    rawCopy(data, 0, recGet(b, 2), 0, recGet(b, 0))
    recSet(b, 1, next)
    recSet(b, 2, data)
    emit b
}

func binAppend(b, v) {
    let n = recGet(b, 0)
    binReserve(b, n + 1)
    bufSetByte(recGet(b, 2), n, v)
    recSet(b, 0, n + 1)
    emit b
}

func binAppendRaw(b, src, off, count) {
    if count <= 0 { emit b }
    let n = recGet(b, 0)
    binReserve(b, n + count)
    rawCopy(recGet(b, 2), n, src, off, count)
    recSet(b, 0, n + count)
    emit b
}

func binAppendBytes(b, other) {
    emit binAppendRaw(b, recGet(other, 2), 0, recGet(other, 0))
}

func binAppendRange(b, other, off, count) {
    emit binAppendRaw(b, recGet(other, 2), off, count)
}

func binAppendText(b, text) {
    emit binAppendRaw(b, text, 0, len(text))
}

func binFromText(text) {
    let b = binNew(len(text))
    emit binAppendText(b, text)
}

func binSlice(b, off, count) {
    let out = binNew(count)
    emit binAppendRaw(out, recGet(b, 2), off, count)
}

func binEqual(a, b) {
    let n = recGet(a, 0)
    if n != recGet(b, 0) { emit 0 }
    emit rawEqual(recGet(a, 2), 0, recGet(b, 2), 0, n)
}

func rawEqual(a, aOff, b, bOff, count) {
    let i = 0
    while i < count {
        if bufGetByte(a, aOff + i) != bufGetByte(b, bOff + i) { emit 0 }
        i += 1
    }
    emit 1
}

func rawCompare(a, aOff, aLen, b, bOff, bLen) {
    let n = aLen
    if bLen < n { n = bLen }
    let i = 0
    while i < n {
        let x = bufGetByte(a, aOff + i)
        let y = bufGetByte(b, bOff + i)
        if x < y { emit -1 }
        if x > y { emit 1 }
        i += 1
    }
    if aLen < bLen { emit -1 }
    if aLen > bLen { emit 1 }
    emit 0
}

func binCompare(a, b) {
    emit rawCompare(recGet(a, 2), 0, recGet(a, 0), recGet(b, 2), 0, recGet(b, 0))
}

func binEqualText(b, text) {
    let n = len(text)
    if recGet(b, 0) != n { emit 0 }
    emit rawEqual(recGet(b, 2), 0, text, 0, n)
}

// Copies bytes into text. Stops at the first NUL because text cannot hold it.
func rawText(src, off, count) {
    let out = bufNew(count + 1)
    let i = 0
    while i < count {
        let c = bufGetByte(src, off + i)
        if c == 0 { break }
        bufSetByte(out, i, c)
        i += 1
    }
    bufSetByte(out, i, 0)
    emit out
}

func binText(b) { emit rawText(recGet(b, 2), 0, recGet(b, 0)) }
func binTextRange(b, off, count) { emit rawText(recGet(b, 2), off, count) }

func binHasNul(b) {
    let n = recGet(b, 0)
    let d = recGet(b, 2)
    let i = 0
    while i < n {
        if bufGetByte(d, i) == 0 { emit 1 }
        i += 1
    }
    emit 0
}

// Big-endian helpers. 32-bit values are returned as wide integers.
func binU16(b, i) {
    let d = recGet(b, 2)
    emit bufGetByte(d, i) * 256 + bufGetByte(d, i + 1)
}

func binPutU16(b, i, v) {
    let d = recGet(b, 2)
    bufSetByte(d, i, shr(v, 8))
    bufSetByte(d, i + 1, bitAnd(v, 255))
    emit b
}

func binU32(b, i) {
    let d = recGet(b, 2)
    let hi = bufGetByte(d, i) * 256 + bufGetByte(d, i + 1)
    let lo = bufGetByte(d, i + 2) * 256 + bufGetByte(d, i + 3)
    emit wideAdd(wideMul(wide(hi), wide(65536)), wide(lo))
}

func binPutU32(b, i, v) {
    let d = recGet(b, 2)
    let hi = wideInt(wideDiv(v, wide(65536)))
    let lo = wideInt(wideMod(v, wide(65536)))
    bufSetByte(d, i, shr(hi, 8))
    bufSetByte(d, i + 1, bitAnd(hi, 255))
    bufSetByte(d, i + 2, shr(lo, 8))
    bufSetByte(d, i + 3, bitAnd(lo, 255))
    emit b
}

func binAppendU16(b, v) {
    binAppend(b, shr(v, 8))
    emit binAppend(b, bitAnd(v, 255))
}

func binAppendU32(b, v) {
    let n = recGet(b, 0)
    binReserve(b, n + 4)
    binPutU32(b, n, v)
    recSet(b, 0, n + 4)
    emit b
}

// ---------------------------------------------------------------------------
// Vectors: [length, capacity, slots]

func vecNew() {
    let v = recNew(3)
    recSet(v, 0, 0)
    recSet(v, 1, 8)
    recSet(v, 2, bufNew(64))
    emit v
}

func vecLen(v) { emit recGet(v, 0) }
func vecAt(v, i) { emit bufGetQwordAt(recGet(v, 2), i * 8) }
func vecPut(v, i, value) {
    bufSetQwordAt(recGet(v, 2), i * 8, value)
    emit v
}

func vecPush(v, value) {
    let n = recGet(v, 0)
    let cap = recGet(v, 1)
    if n >= cap {
        let next = cap * 2
        let slots = bufNew(next * 8)
        let old = recGet(v, 2)
        let i = 0
        while i < n {
            bufSetQwordAt(slots, i * 8, bufGetQwordAt(old, i * 8))
            i += 1
        }
        recSet(v, 1, next)
        recSet(v, 2, slots)
    }
    bufSetQwordAt(recGet(v, 2), n * 8, value)
    recSet(v, 0, n + 1)
    emit v
}

func vecPop(v) {
    let n = recGet(v, 0)
    if n == 0 { emit 0 }
    let value = vecAt(v, n - 1)
    vecPut(v, n - 1, 0)
    recSet(v, 0, n - 1)
    emit value
}

func vecRemoveAt(v, index) {
    let n = recGet(v, 0)
    if index < 0 || index >= n { emit 0 }
    let value = vecAt(v, index)
    let i = index
    while i + 1 < n {
        vecPut(v, i, vecAt(v, i + 1))
        i += 1
    }
    vecPut(v, n - 1, 0)
    recSet(v, 0, n - 1)
    emit value
}

func vecContainsText(v, text) {
    let n = recGet(v, 0)
    let i = 0
    while i < n {
        if textEqual(vecAt(v, i), text) { emit 1 }
        i += 1
    }
    emit 0
}

// ---------------------------------------------------------------------------
// Text

func textAt(s, i) { emit bufGetByte(s, i) }

func textEqual(a, b) {
    let n = len(a)
    if n != len(b) { emit 0 }
    emit rawEqual(a, 0, b, 0, n)
}

func textEmpty(s) { emit len(s) == 0 }

func textSlice(s, start, end) {
    let n = len(s)
    if start < 0 { start = 0 }
    if end > n { end = n }
    if start >= end { emit "" }
    emit rawText(s, start, end - start)
}

func textCat(a, b) {
    let la = len(a)
    let lb = len(b)
    let out = bufNew(la + lb + 1)
    rawCopy(out, 0, a, 0, la)
    rawCopy(out, la, b, 0, lb)
    bufSetByte(out, la + lb, 0)
    emit out
}

func textCat3(a, b, c) { emit textCat(textCat(a, b), c) }

func textStarts(s, prefix) {
    let n = len(prefix)
    if n > len(s) { emit 0 }
    emit rawEqual(s, 0, prefix, 0, n)
}

func textEnds(s, suffix) {
    let n = len(suffix)
    let total = len(s)
    if n > total { emit 0 }
    emit rawEqual(s, total - n, suffix, 0, n)
}

func textFind(s, needle, from) {
    let n = len(s)
    let m = len(needle)
    if m == 0 { emit from }
    let i = from
    if i < 0 { i = 0 }
    while i + m <= n {
        if rawEqual(s, i, needle, 0, m) { emit i }
        i += 1
    }
    emit -1
}

func textFindByte(s, c, from) {
    let n = len(s)
    let i = from
    while i < n {
        if bufGetByte(s, i) == c { emit i }
        i += 1
    }
    emit -1
}

func asciiLower(c) {
    if c >= 65 && c <= 90 { emit c + 32 }
    emit c
}

func asciiUpper(c) {
    if c >= 97 && c <= 122 { emit c - 32 }
    emit c
}

func textLower(s) {
    let n = len(s)
    let out = bufNew(n + 1)
    let i = 0
    while i < n {
        bufSetByte(out, i, asciiLower(bufGetByte(s, i)))
        i += 1
    }
    bufSetByte(out, n, 0)
    emit out
}

func textUpper(s) {
    let n = len(s)
    let out = bufNew(n + 1)
    let i = 0
    while i < n {
        bufSetByte(out, i, asciiUpper(bufGetByte(s, i)))
        i += 1
    }
    bufSetByte(out, n, 0)
    emit out
}

func textEqualFold(a, b) {
    let n = len(a)
    if n != len(b) { emit 0 }
    let i = 0
    while i < n {
        if asciiLower(bufGetByte(a, i)) != asciiLower(bufGetByte(b, i)) { emit 0 }
        i += 1
    }
    emit 1
}

func textStartsFold(s, prefix) {
    let n = len(prefix)
    if n > len(s) { emit 0 }
    let i = 0
    while i < n {
        if asciiLower(bufGetByte(s, i)) != asciiLower(bufGetByte(prefix, i)) { emit 0 }
        i += 1
    }
    emit 1
}

func isSpaceByte(c) { emit c == 32 || c == 9 || c == 10 || c == 13 }
func isDigitByte(c) { emit c >= 48 && c <= 57 }
func isAlphaByte(c) { emit (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }

func textTrim(s) {
    let start = 0
    let end = len(s)
    while start < end && isSpaceByte(bufGetByte(s, start)) { start += 1 }
    while end > start && isSpaceByte(bufGetByte(s, end - 1)) { end -= 1 }
    emit textSlice(s, start, end)
}

func textSplit(s, sep) {
    let out = vecNew()
    let n = len(s)
    let start = 0
    let i = 0
    while i <= n {
        if i == n || bufGetByte(s, i) == sep {
            vecPush(out, textSlice(s, start, i))
            start = i + 1
        }
        i += 1
    }
    emit out
}

// ---------------------------------------------------------------------------
// Hex and base32

func hexDigit(v) {
    if v < 10 { emit 48 + v }
    emit 87 + v
}

func hexValue(c) {
    if c >= 48 && c <= 57 { emit c - 48 }
    if c >= 97 && c <= 102 { emit c - 87 }
    if c >= 65 && c <= 70 { emit c - 55 }
    emit -1
}

func rawHex(src, off, count) {
    let out = bufNew(count * 2 + 1)
    let i = 0
    while i < count {
        let c = bufGetByte(src, off + i)
        bufSetByte(out, i * 2, hexDigit(shr(c, 4)))
        bufSetByte(out, i * 2 + 1, hexDigit(bitAnd(c, 15)))
        i += 1
    }
    bufSetByte(out, count * 2, 0)
    emit out
}

func binHex(b) { emit rawHex(recGet(b, 2), 0, recGet(b, 0)) }

// Returns 0 when the text is not an even run of hex digits.
func binFromHex(text) {
    let n = len(text)
    if n % 2 != 0 { emit 0 }
    let out = binZeroed(n / 2)
    let d = recGet(out, 2)
    let i = 0
    while i < n {
        let hi = hexValue(bufGetByte(text, i))
        let lo = hexValue(bufGetByte(text, i + 1))
        if hi < 0 || lo < 0 { emit 0 }
        bufSetByte(d, i / 2, hi * 16 + lo)
        i += 2
    }
    emit out
}

func base32Value(c) {
    let u = asciiUpper(c)
    if u >= 65 && u <= 90 { emit u - 65 }
    if u >= 50 && u <= 55 { emit u - 24 }
    emit -1
}

// Decodes unpadded RFC 4648 base32. Returns 0 on invalid input.
func binFromBase32(text) {
    let n = len(text)
    let tail = n % 8
    if tail == 1 || tail == 3 || tail == 6 { emit 0 }
    let out = binNew(n * 5 / 8 + 1)
    let acc = 0
    let bits = 0
    let i = 0
    while i < n {
        let v = base32Value(bufGetByte(text, i))
        if v < 0 { emit 0 }
        acc = shl(acc, 5) + v
        bits += 5
        if bits >= 8 {
            bits -= 8
            binAppend(out, bitAnd(shr(acc, bits), 255))
            acc = bitAnd(acc, shl(1, bits) - 1)
        }
        i += 1
    }
    emit out
}

// ---------------------------------------------------------------------------
// Wide integers
//
// Native integers stop near 2^31, so byte counts and offsets use doubles.
// Wide values are exact integers in [-2^53 + 1, 2^53 - 1]. Only combine
// them with the wide* functions below.

func wide(n) { emit intToFloat(n) }
func wideZero() { emit intToFloat(0) }
func wideMax() { emit fsub(fmul(intToFloat(134217728), intToFloat(67108864)), intToFloat(1)) }
func wideInt(w) { emit floatToInt(w) }
func wideAdd(a, b) { emit fadd(a, b) }
func wideSub(a, b) { emit fsub(a, b) }
func wideMul(a, b) { emit fmul(a, b) }
func wideEq(a, b) { emit feq(a, b) }
func wideLt(a, b) { emit flt(a, b) }
func wideGt(a, b) { emit fgt(a, b) }
func wideLe(a, b) { emit !fgt(a, b) }
func wideGe(a, b) { emit !flt(a, b) }
func wideIsZero(a) { emit feq(a, intToFloat(0)) }
func wideIsNeg(a) { emit flt(a, intToFloat(0)) }

func wideMin(a, b) {
    if flt(a, b) { emit a }
    emit b
}

func wideMaxOf(a, b) {
    if fgt(a, b) { emit a }
    emit b
}

// Floor division for non-negative operands.
func wideDiv(a, b) {
    let q = ffloor(fdiv(a, b))
    let r = fsub(a, fmul(q, b))
    while flt(r, intToFloat(0)) {
        q = fsub(q, intToFloat(1))
        r = fadd(r, b)
    }
    while !flt(r, b) {
        q = fadd(q, intToFloat(1))
        r = fsub(r, b)
    }
    emit q
}

func wideMod(a, b) { emit fsub(a, fmul(wideDiv(a, b), b)) }

func wideCeilDiv(a, b) {
    let q = wideDiv(a, b)
    if fgt(a, fmul(q, b)) { emit fadd(q, intToFloat(1)) }
    emit q
}

// True when the value fits in a native integer.
func wideFitsInt(w) {
    emit !flt(w, intToFloat(0)) && !fgt(w, intToFloat(2000000000))
}

func wideText(w) {
    let neg = flt(w, intToFloat(0))
    let v = w
    if neg { v = fsub(intToFloat(0), w) }
    let base = intToFloat(1000000000)
    let hi = wideDiv(v, base)
    let lo = floatToInt(fsub(v, fmul(hi, base)))
    let body = toStr(lo)
    if fgt(hi, intToFloat(0)) {
        let tail = toStr(lo)
        let pad = 9 - len(tail)
        let zeros = bufNew(pad + 1)
        let i = 0
        while i < pad {
            bufSetByte(zeros, i, 48)
            i += 1
        }
        bufSetByte(zeros, pad, 0)
        body = textCat3(toStr(floatToInt(hi)), zeros, tail)
    }
    if neg { emit textCat("-", body) }
    emit body
}

// Parses a decimal integer from raw bytes. Returns [ok, value].
func wideParseRaw(src, off, count) {
    let res = recNew(2)
    recSet(res, 0, 0)
    recSet(res, 1, intToFloat(0))
    if count <= 0 { emit res }
    let i = 0
    let neg = 0
    if bufGetByte(src, off) == 45 {
        neg = 1
        i = 1
        if count == 1 { emit res }
    }
    let limit = wideMax()
    let ten = intToFloat(10)
    let v = intToFloat(0)
    while i < count {
        let c = bufGetByte(src, off + i)
        if c < 48 || c > 57 { emit res }
        v = fadd(fmul(v, ten), intToFloat(c - 48))
        if fgt(v, limit) { emit res }
        i += 1
    }
    if neg { v = fsub(intToFloat(0), v) }
    recSet(res, 0, 1)
    recSet(res, 1, v)
    emit res
}

func wideParse(text) { emit wideParseRaw(text, 0, len(text)) }
func parseOk(res) { emit recGet(res, 0) }
func parseValue(res) { emit recGet(res, 1) }

// Parses a non-negative native integer no larger than max. Returns -1 on error.
func intParse(text, max) {
    let n = len(text)
    if n == 0 || n > 10 { emit -1 }
    let v = 0
    let i = 0
    while i < n {
        let c = bufGetByte(text, i)
        if c < 48 || c > 57 { emit -1 }
        let d = c - 48
        if v > (max - d) / 10 { emit -1 }
        v = v * 10 + d
        if v > max { emit -1 }
        i += 1
    }
    emit v
}

// ---------------------------------------------------------------------------
// Results: [ok, value, error]

func okResult(value) {
    let r = recNew(3)
    recSet(r, 0, 1)
    recSet(r, 1, value)
    recSet(r, 2, "")
    emit r
}

func errResult(message) {
    let r = recNew(3)
    recSet(r, 0, 0)
    recSet(r, 1, 0)
    recSet(r, 2, message)
    emit r
}

func resultOk(r) { emit recGet(r, 0) }
func resultValue(r) { emit recGet(r, 1) }
func resultError(r) { emit recGet(r, 2) }
