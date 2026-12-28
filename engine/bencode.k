module orbit_bencode

import "core.k"

// Strict bencode decoding and canonical encoding.
//
// Node: [kind, start, end, value, keys]
// kind 1 integer (wide), 2 string (bytes), 3 list (vec), 4 dict (vec values, vec keys)
// start and end index the source buffer the node was decoded from.

func benIntKind() { emit 1 }
func benStrKind() { emit 2 }
func benListKind() { emit 3 }
func benDictKind() { emit 4 }

func benNode(kind, value) {
    let n = recNew(5)
    recSet(n, 0, kind)
    recSet(n, 3, value)
    emit n
}

func benKind(n) {
    if n == 0 { emit 0 }
    emit recGet(n, 0)
}
func benIsInt(n) { emit benKind(n) == 1 }
func benIsStr(n) { emit benKind(n) == 2 }
func benIsList(n) { emit benKind(n) == 3 }
func benIsDict(n) { emit benKind(n) == 4 }
func benStart(n) { emit recGet(n, 1) }
func benEnd(n) { emit recGet(n, 2) }
func benValue(n) { emit recGet(n, 3) }
func benKeys(n) { emit recGet(n, 4) }

func benInt(w) { emit benNode(1, w) }
func benSmall(i) { emit benNode(1, wide(i)) }
func benStr(b) { emit benNode(2, b) }
func benText(s) { emit benNode(2, binFromText(s)) }
func benList() { emit benNode(3, vecNew()) }
func benDict() {
    let n = benNode(4, vecNew())
    recSet(n, 4, vecNew())
    emit n
}

func benPush(list, item) {
    vecPush(recGet(list, 3), item)
    emit list
}

func benCount(n) {
    let k = benKind(n)
    if k == 3 || k == 4 { emit vecLen(recGet(n, 3)) }
    emit 0
}

func benItem(list, i) { emit vecAt(recGet(list, 3), i) }
func benKeyAt(dict, i) { emit vecAt(recGet(dict, 4), i) }

// Inserts or replaces a key, keeping keys in byte order.
func benSet(dict, key, value) {
    let kb = binFromText(key)
    let keys = recGet(dict, 4)
    let vals = recGet(dict, 3)
    let n = vecLen(keys)
    let at = 0
    while at < n {
        let c = binCompare(vecAt(keys, at), kb)
        if c == 0 {
            vecPut(vals, at, value)
            emit dict
        }
        if c > 0 { break }
        at += 1
    }
    vecPush(keys, kb)
    vecPush(vals, value)
    let i = n
    while i > at {
        vecPut(keys, i, vecAt(keys, i - 1))
        vecPut(vals, i, vecAt(vals, i - 1))
        i -= 1
    }
    vecPut(keys, at, kb)
    vecPut(vals, at, value)
    emit dict
}

// Returns the value for key, or 0 when absent or when dict is not a dict.
func benGet(dict, key) {
    if !benIsDict(dict) { emit 0 }
    let keys = recGet(dict, 4)
    let klen = len(key)
    let lo = 0
    let hi = vecLen(keys) - 1
    while lo <= hi {
        let mid = (lo + hi) / 2
        let k = vecAt(keys, mid)
        let c = rawCompare(binData(k), 0, binLen(k), key, 0, klen)
        if c == 0 { emit vecAt(recGet(dict, 3), mid) }
        if c < 0 { lo = mid + 1 } else { hi = mid - 1 }
    }
    emit 0
}

func benGetStr(dict, key) {
    let v = benGet(dict, key)
    if benIsStr(v) { emit recGet(v, 3) }
    emit 0
}

func benGetText(dict, key, fallback) {
    let v = benGetStr(dict, key)
    if v == 0 { emit fallback }
    emit binText(v)
}

func benGetInt(dict, key, fallback) {
    let v = benGet(dict, key)
    if benIsInt(v) { emit recGet(v, 3) }
    emit fallback
}

// Decoder context: [data, limit, pos, error, nodes, lenient]
func benFail(ctx, message) {
    if recGet(ctx, 3) == 0 { recSet(ctx, 3, message) }
    emit 0
}

func benFailed(ctx) { emit recGet(ctx, 3) != 0 }

func benDecode(b) { emit benDecodeRange(b, 0, binLen(b), 0) }

// Decodes exactly one value occupying [off, off + count).
func benDecodeRange(b, off, count, lenient) {
    let r = benDecodePrefix(b, off, off + count, lenient)
    if !resultOk(r) { emit r }
    if benEnd(resultValue(r)) != off + count { emit errResult("bencode: trailing data") }
    emit r
}

// Decodes one value starting at off. The node's end marks where it stopped.
// With lenient set, unsorted dictionary keys are accepted and reordered.
func benDecodePrefix(b, off, limit, lenient) {
    if off < 0 || limit > binLen(b) || off > limit { emit errResult("bencode: bad range") }
    let ctx = recNew(6)
    recSet(ctx, 0, binData(b))
    recSet(ctx, 1, limit)
    recSet(ctx, 2, off)
    recSet(ctx, 5, lenient)
    let node = benParse(ctx, 0)
    if benFailed(ctx) { emit errResult(recGet(ctx, 3)) }
    emit okResult(node)
}

func benPeek(ctx) {
    let p = recGet(ctx, 2)
    if p >= recGet(ctx, 1) { emit -1 }
    emit bufGetByte(recGet(ctx, 0), p)
}

func benParse(ctx, depth) {
    if depth > 64 { emit benFail(ctx, "bencode: nesting too deep") }
    let nodes = recGet(ctx, 4) + 1
    if nodes > 1000000 { emit benFail(ctx, "bencode: too many values") }
    recSet(ctx, 4, nodes)
    let start = recGet(ctx, 2)
    let c = benPeek(ctx)
    if c < 0 { emit benFail(ctx, "bencode: unexpected end") }
    let node = 0
    if c == 105 {
        node = benParseInt(ctx)
    } else if c == 108 {
        node = benParseList(ctx, depth)
    } else if c == 100 {
        node = benParseDict(ctx, depth)
    } else if isDigitByte(c) {
        let s = benParseStr(ctx)
        if s != 0 { node = benStr(s) }
    } else {
        emit benFail(ctx, "bencode: unexpected byte")
    }
    if node == 0 { emit 0 }
    recSet(node, 1, start)
    recSet(node, 2, recGet(ctx, 2))
    emit node
}

func benParseInt(ctx) {
    let d = recGet(ctx, 0)
    let limit = recGet(ctx, 1)
    let start = recGet(ctx, 2) + 1
    let p = start
    while p < limit && bufGetByte(d, p) != 101 { p += 1 }
    if p >= limit { emit benFail(ctx, "bencode: unterminated integer") }
    let n = p - start
    if n == 0 { emit benFail(ctx, "bencode: empty integer") }
    let first = start
    if bufGetByte(d, first) == 45 { first += 1 }
    let digits = p - first
    if digits == 0 { emit benFail(ctx, "bencode: empty integer") }
    if bufGetByte(d, first) == 48 && (digits > 1 || first != start) {
        emit benFail(ctx, "bencode: non-canonical integer")
    }
    let parsed = wideParseRaw(d, start, n)
    if !parseOk(parsed) { emit benFail(ctx, "bencode: invalid integer") }
    recSet(ctx, 2, p + 1)
    emit benInt(parseValue(parsed))
}

func benParseStr(ctx) {
    let d = recGet(ctx, 0)
    let limit = recGet(ctx, 1)
    let start = recGet(ctx, 2)
    let p = start
    let n = 0
    while p < limit && isDigitByte(bufGetByte(d, p)) {
        n = n * 10 + bufGetByte(d, p) - 48
        if n > limit { emit benFail(ctx, "bencode: string too long") }
        p += 1
    }
    if p == start { emit benFail(ctx, "bencode: expected string") }
    if p >= limit || bufGetByte(d, p) != 58 { emit benFail(ctx, "bencode: bad string length") }
    if p - start > 1 && bufGetByte(d, start) == 48 { emit benFail(ctx, "bencode: non-canonical string length") }
    p += 1
    if n > limit - p { emit benFail(ctx, "bencode: truncated string") }
    let s = binZeroed(n)
    rawCopy(binData(s), 0, d, p, n)
    recSet(ctx, 2, p + n)
    emit s
}

func benParseList(ctx, depth) {
    recSet(ctx, 2, recGet(ctx, 2) + 1)
    let list = benList()
    while 1 {
        let c = benPeek(ctx)
        if c < 0 { emit benFail(ctx, "bencode: unterminated list") }
        if c == 101 {
            recSet(ctx, 2, recGet(ctx, 2) + 1)
            emit list
        }
        let item = benParse(ctx, depth + 1)
        if item == 0 { emit 0 }
        benPush(list, item)
    }
    emit list
}

func benParseDict(ctx, depth) {
    recSet(ctx, 2, recGet(ctx, 2) + 1)
    let dict = benDict()
    let keys = recGet(dict, 4)
    let vals = recGet(dict, 3)
    let lenient = recGet(ctx, 5)
    let prev = 0
    let unsorted = 0
    while 1 {
        let c = benPeek(ctx)
        if c < 0 { emit benFail(ctx, "bencode: unterminated dict") }
        if c == 101 {
            recSet(ctx, 2, recGet(ctx, 2) + 1)
            if unsorted && !benSortDict(dict) { emit benFail(ctx, "bencode: duplicate dict key") }
            emit dict
        }
        let key = benParseStr(ctx)
        if key == 0 { emit 0 }
        let value = benParse(ctx, depth + 1)
        if value == 0 { emit 0 }
        if prev != 0 && binCompare(prev, key) >= 0 {
            if !lenient { emit benFail(ctx, "bencode: dict keys out of order") }
            unsorted = 1
        }
        vecPush(keys, key)
        vecPush(vals, value)
        prev = key
    }
    emit dict
}

// Merge-sorts a dictionary's entries. Returns 0 when a key repeats.
func benSortDict(dict) {
    let keys = recGet(dict, 4)
    let vals = recGet(dict, 3)
    let n = vecLen(keys)
    let tk = bufNew(n * 8)
    let tv = bufNew(n * 8)
    let width = 1
    while width < n {
        let lo = 0
        while lo < n {
            let mid = lo + width
            if mid > n { mid = n }
            let hi = lo + width * 2
            if hi > n { hi = n }
            let a = lo
            let b = mid
            let k = lo
            while k < hi {
                let from = b
                if a < mid && (b >= hi || binCompare(vecAt(keys, a), vecAt(keys, b)) <= 0) {
                    from = a
                    a += 1
                } else {
                    b += 1
                }
                bufSetQwordAt(tk, k * 8, vecAt(keys, from))
                bufSetQwordAt(tv, k * 8, vecAt(vals, from))
                k += 1
            }
            lo = hi
        }
        let i = 0
        while i < n {
            vecPut(keys, i, bufGetQwordAt(tk, i * 8))
            vecPut(vals, i, bufGetQwordAt(tv, i * 8))
            i += 1
        }
        width = width * 2
    }
    let j = 1
    while j < n {
        if binEqual(vecAt(keys, j - 1), vecAt(keys, j)) { emit 0 }
        j += 1
    }
    emit 1
}

func benEncode(node) {
    let out = binNew(64)
    benWrite(out, node)
    emit out
}

func benWriteStr(out, s) {
    binAppendText(out, toStr(binLen(s)))
    binAppend(out, 58)
    emit binAppendBytes(out, s)
}

func benWrite(out, node) {
    let k = recGet(node, 0)
    let v = recGet(node, 3)
    if k == 1 {
        binAppend(out, 105)
        binAppendText(out, wideText(v))
        binAppend(out, 101)
    } else if k == 2 {
        benWriteStr(out, v)
    } else if k == 3 {
        binAppend(out, 108)
        let i = 0
        while i < vecLen(v) {
            benWrite(out, vecAt(v, i))
            i += 1
        }
        binAppend(out, 101)
    } else if k == 4 {
        let keys = recGet(node, 4)
        binAppend(out, 100)
        let i = 0
        while i < vecLen(v) {
            benWriteStr(out, vecAt(keys, i))
            benWrite(out, vecAt(v, i))
            i += 1
        }
        binAppend(out, 101)
    }
    emit out
}
