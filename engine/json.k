module orbit_json

import "core.k"

// JSON reading and writing for settings, policies, and the engine bridge.
//
// Node: [kind, value, keys]
// kind 1 null, 2 bool (0/1), 3 number (decimal text), 4 string (text),
// 5 array (vec), 6 object (vec values, vec keys in insertion order).
// Strings cannot contain NUL because engine text is NUL-terminated.

func jsnNode(kind, value) {
    let n = recNew(3)
    recSet(n, 0, kind)
    recSet(n, 1, value)
    emit n
}

func jsnKind(n) {
    if n == 0 { emit 0 }
    emit recGet(n, 0)
}
func jsnIsNull(n) { emit jsnKind(n) == 1 }
func jsnIsBool(n) { emit jsnKind(n) == 2 }
func jsnIsNum(n) { emit jsnKind(n) == 3 }
func jsnIsStr(n) { emit jsnKind(n) == 4 }
func jsnIsArray(n) { emit jsnKind(n) == 5 }
func jsnIsObject(n) { emit jsnKind(n) == 6 }
func jsnValue(n) { emit recGet(n, 1) }

func jsnNull() { emit jsnNode(1, 0) }
func jsnBool(v) {
    if v { emit jsnNode(2, 1) }
    emit jsnNode(2, 0)
}
func jsnInt(i) { emit jsnNode(3, toStr(i)) }
func jsnWide(w) { emit jsnNode(3, wideText(w)) }
func jsnStr(s) { emit jsnNode(4, s) }
func jsnArray() { emit jsnNode(5, vecNew()) }
func jsnObject() {
    let n = jsnNode(6, vecNew())
    recSet(n, 2, vecNew())
    emit n
}

func jsnPush(arr, item) {
    vecPush(recGet(arr, 1), item)
    emit arr
}

func jsnCount(n) {
    let k = jsnKind(n)
    if k == 5 || k == 6 { emit vecLen(recGet(n, 1)) }
    emit 0
}

func jsnItem(n, i) { emit vecAt(recGet(n, 1), i) }
func jsnKeyAt(obj, i) { emit vecAt(recGet(obj, 2), i) }

func jsnIndex(obj, key) {
    if !jsnIsObject(obj) { emit -1 }
    let keys = recGet(obj, 2)
    let i = 0
    while i < vecLen(keys) {
        if textEqual(vecAt(keys, i), key) { emit i }
        i += 1
    }
    emit -1
}

func jsnSet(obj, key, value) {
    let i = jsnIndex(obj, key)
    if i >= 0 {
        vecPut(recGet(obj, 1), i, value)
    } else {
        vecPush(recGet(obj, 2), key)
        vecPush(recGet(obj, 1), value)
    }
    emit obj
}

func jsnRemove(obj, key) {
    let i = jsnIndex(obj, key)
    if i >= 0 {
        vecRemoveAt(recGet(obj, 2), i)
        vecRemoveAt(recGet(obj, 1), i)
    }
    emit obj
}

func jsnGet(obj, key) {
    let i = jsnIndex(obj, key)
    if i < 0 { emit 0 }
    emit vecAt(recGet(obj, 1), i)
}

// Returns [ok, value] for an integer number node.
func jsnWideOf(n) {
    if !jsnIsNum(n) { emit wideParse("") }
    emit wideParse(recGet(n, 1))
}

// ---------------------------------------------------------------------------
// Decoding. Context: [data, limit, pos, error, nodes]

func jsnFail(ctx, message) {
    if recGet(ctx, 3) == 0 { recSet(ctx, 3, textCat3("json: ", message, textCat(" at byte ", toStr(recGet(ctx, 2))))) }
    emit 0
}

func jsnFailed(ctx) { emit recGet(ctx, 3) != 0 }

func jsnDecode(b) {
    let ctx = recNew(5)
    recSet(ctx, 0, binData(b))
    recSet(ctx, 1, binLen(b))
    let node = jsnParse(ctx, 0)
    if jsnFailed(ctx) { emit errResult(recGet(ctx, 3)) }
    jsnSkipSpace(ctx)
    if recGet(ctx, 2) != recGet(ctx, 1) { emit errResult("json: trailing data") }
    emit okResult(node)
}

func jsnPeek(ctx) {
    let p = recGet(ctx, 2)
    if p >= recGet(ctx, 1) { emit -1 }
    emit bufGetByte(recGet(ctx, 0), p)
}

func jsnNext(ctx) {
    let c = jsnPeek(ctx)
    if c >= 0 { recSet(ctx, 2, recGet(ctx, 2) + 1) }
    emit c
}

func jsnSkipSpace(ctx) {
    let d = recGet(ctx, 0)
    let lim = recGet(ctx, 1)
    let p = recGet(ctx, 2)
    while p < lim && isSpaceByte(bufGetByte(d, p)) { p += 1 }
    recSet(ctx, 2, p)
    emit ctx
}

func jsnLiteral(ctx, word, node) {
    let p = recGet(ctx, 2)
    let n = len(word)
    if p + n > recGet(ctx, 1) || !rawEqual(recGet(ctx, 0), p, word, 0, n) { emit jsnFail(ctx, "bad literal") }
    recSet(ctx, 2, p + n)
    emit node
}

func jsnParse(ctx, depth) {
    if depth > 64 { emit jsnFail(ctx, "nesting too deep") }
    let nodes = recGet(ctx, 4) + 1
    if nodes > 1000000 { emit jsnFail(ctx, "too many values") }
    recSet(ctx, 4, nodes)
    jsnSkipSpace(ctx)
    let c = jsnPeek(ctx)
    if c < 0 { emit jsnFail(ctx, "unexpected end") }
    if c == 123 { emit jsnParseObject(ctx, depth) }
    if c == 91 { emit jsnParseArray(ctx, depth) }
    if c == 34 { emit jsnStr(jsnParseString(ctx)) }
    if c == 116 { emit jsnLiteral(ctx, "true", jsnBool(1)) }
    if c == 102 { emit jsnLiteral(ctx, "false", jsnBool(0)) }
    if c == 110 { emit jsnLiteral(ctx, "null", jsnNull()) }
    if c == 45 || isDigitByte(c) { emit jsnParseNumber(ctx) }
    emit jsnFail(ctx, "unexpected character")
}

func jsnDigits(ctx) {
    let start = recGet(ctx, 2)
    while isDigitByte(jsnPeek(ctx)) { jsnNext(ctx) }
    emit recGet(ctx, 2) - start
}

func jsnParseNumber(ctx) {
    let start = recGet(ctx, 2)
    if jsnPeek(ctx) == 45 { jsnNext(ctx) }
    let c = jsnPeek(ctx)
    if c == 48 {
        jsnNext(ctx)
    } else if jsnDigits(ctx) == 0 {
        emit jsnFail(ctx, "bad number")
    }
    if jsnPeek(ctx) == 46 {
        jsnNext(ctx)
        if jsnDigits(ctx) == 0 { emit jsnFail(ctx, "bad fraction") }
    }
    c = jsnPeek(ctx)
    if c == 101 || c == 69 {
        jsnNext(ctx)
        c = jsnPeek(ctx)
        if c == 43 || c == 45 { jsnNext(ctx) }
        if jsnDigits(ctx) == 0 { emit jsnFail(ctx, "bad exponent") }
    }
    emit jsnNode(3, rawText(recGet(ctx, 0), start, recGet(ctx, 2) - start))
}

func jsnHex4(ctx) {
    let v = 0
    let i = 0
    while i < 4 {
        let h = hexValue(jsnNext(ctx))
        if h < 0 {
            jsnFail(ctx, "bad unicode escape")
            emit 0
        }
        v = v * 16 + h
        i += 1
    }
    emit v
}

func jsnUtf8(out, cp) {
    if cp < 128 {
        binAppend(out, cp)
    } else if cp < 2048 {
        binAppend(out, 192 + shr(cp, 6))
        binAppend(out, 128 + bitAnd(cp, 63))
    } else if cp < 65536 {
        binAppend(out, 224 + shr(cp, 12))
        binAppend(out, 128 + bitAnd(shr(cp, 6), 63))
        binAppend(out, 128 + bitAnd(cp, 63))
    } else {
        binAppend(out, 240 + shr(cp, 18))
        binAppend(out, 128 + bitAnd(shr(cp, 12), 63))
        binAppend(out, 128 + bitAnd(shr(cp, 6), 63))
        binAppend(out, 128 + bitAnd(cp, 63))
    }
    emit out
}

func jsnParseString(ctx) {
    jsnNext(ctx)
    let out = binNew(16)
    while 1 {
        let c = jsnNext(ctx)
        if c < 0 {
            jsnFail(ctx, "unterminated string")
            emit ""
        }
        if c == 34 { emit binText(out) }
        if c < 32 {
            jsnFail(ctx, "control character in string")
            emit ""
        }
        if c != 92 {
            binAppend(out, c)
            continue
        }
        let e = jsnNext(ctx)
        if e == 34 || e == 92 || e == 47 { binAppend(out, e) }
        else if e == 98 { binAppend(out, 8) }
        else if e == 102 { binAppend(out, 12) }
        else if e == 110 { binAppend(out, 10) }
        else if e == 114 { binAppend(out, 13) }
        else if e == 116 { binAppend(out, 9) }
        else if e == 117 {
            let cp = jsnHex4(ctx)
            if jsnFailed(ctx) { emit "" }
            if cp >= 55296 && cp <= 56319 {
                if jsnNext(ctx) != 92 || jsnNext(ctx) != 117 {
                    jsnFail(ctx, "unpaired surrogate")
                    emit ""
                }
                let lo = jsnHex4(ctx)
                if jsnFailed(ctx) { emit "" }
                if lo < 56320 || lo > 57343 {
                    jsnFail(ctx, "unpaired surrogate")
                    emit ""
                }
                cp = 65536 + shl(cp - 55296, 10) + (lo - 56320)
            } else if cp >= 56320 && cp <= 57343 {
                jsnFail(ctx, "unpaired surrogate")
                emit ""
            }
            if cp == 0 {
                jsnFail(ctx, "NUL in string")
                emit ""
            }
            jsnUtf8(out, cp)
        } else {
            jsnFail(ctx, "bad escape")
            emit ""
        }
    }
    emit ""
}

func jsnParseArray(ctx, depth) {
    jsnNext(ctx)
    let arr = jsnArray()
    jsnSkipSpace(ctx)
    if jsnPeek(ctx) == 93 {
        jsnNext(ctx)
        emit arr
    }
    while 1 {
        let item = jsnParse(ctx, depth + 1)
        if jsnFailed(ctx) { emit 0 }
        jsnPush(arr, item)
        jsnSkipSpace(ctx)
        let c = jsnNext(ctx)
        if c == 93 { emit arr }
        if c != 44 { emit jsnFail(ctx, "expected , or ]") }
    }
    emit arr
}

func jsnParseObject(ctx, depth) {
    jsnNext(ctx)
    let obj = jsnObject()
    jsnSkipSpace(ctx)
    if jsnPeek(ctx) == 125 {
        jsnNext(ctx)
        emit obj
    }
    while 1 {
        jsnSkipSpace(ctx)
        if jsnPeek(ctx) != 34 { emit jsnFail(ctx, "expected key") }
        let key = jsnParseString(ctx)
        if jsnFailed(ctx) { emit 0 }
        if jsnIndex(obj, key) >= 0 { emit jsnFail(ctx, "duplicate key") }
        jsnSkipSpace(ctx)
        if jsnNext(ctx) != 58 { emit jsnFail(ctx, "expected :") }
        let v = jsnParse(ctx, depth + 1)
        if jsnFailed(ctx) { emit 0 }
        vecPush(recGet(obj, 2), key)
        vecPush(recGet(obj, 1), v)
        jsnSkipSpace(ctx)
        let c = jsnNext(ctx)
        if c == 125 { emit obj }
        if c != 44 { emit jsnFail(ctx, "expected , or }") }
    }
    emit obj
}

// ---------------------------------------------------------------------------
// Encoding

func jsnEncode(node) {
    let out = binNew(64)
    jsnWrite(out, node, -1)
    emit out
}

// Two-space indented output ending in a newline, as the Rust engine writes.
func jsnPretty(node) {
    let out = binNew(64)
    jsnWrite(out, node, 0)
    binAppend(out, 10)
    emit out
}

func jsnWriteString(out, s) {
    binAppend(out, 34)
    let n = len(s)
    let i = 0
    while i < n {
        let c = bufGetByte(s, i)
        i += 1
        if c == 34 || c == 92 {
            binAppend(out, 92)
            binAppend(out, c)
        } else if c == 10 { binAppendText(out, "\\n") }
        else if c == 13 { binAppendText(out, "\\r") }
        else if c == 9 { binAppendText(out, "\\t") }
        else if c == 8 { binAppendText(out, "\\b") }
        else if c == 12 { binAppendText(out, "\\f") }
        else if c < 32 {
            binAppendText(out, "\\u00")
            binAppend(out, hexDigit(shr(c, 4)))
            binAppend(out, hexDigit(bitAnd(c, 15)))
        } else {
            binAppend(out, c)
        }
    }
    binAppend(out, 34)
    emit out
}

func jsnIndent(out, level) {
    if level < 0 { emit out }
    binAppend(out, 10)
    let i = 0
    while i < level * 2 {
        binAppend(out, 32)
        i += 1
    }
    emit out
}

func jsnWrite(out, node, level) {
    let k = jsnKind(node)
    if k == 2 {
        if recGet(node, 1) { binAppendText(out, "true") } else { binAppendText(out, "false") }
    } else if k == 3 {
        binAppendText(out, recGet(node, 1))
    } else if k == 4 {
        jsnWriteString(out, recGet(node, 1))
    } else if k == 5 || k == 6 {
        let open = 91
        let close = 93
        if k == 6 {
            open = 123
            close = 125
        }
        binAppend(out, open)
        let n = jsnCount(node)
        let inner = level
        if level >= 0 { inner = level + 1 }
        let i = 0
        while i < n {
            if i > 0 { binAppend(out, 44) }
            jsnIndent(out, inner)
            if k == 6 {
                jsnWriteString(out, jsnKeyAt(node, i))
                binAppend(out, 58)
                if level >= 0 { binAppend(out, 32) }
            }
            jsnWrite(out, jsnItem(node, i), inner)
            i += 1
        }
        if n > 0 { jsnIndent(out, level) }
        binAppend(out, close)
    } else {
        binAppendText(out, "null")
    }
    emit out
}
