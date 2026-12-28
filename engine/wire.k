module orbit_wire

import "core.k"
import "bencode.k"

// Peer wire protocol encoding and stream decoding.

func msgKeepAlive() { emit -1 }
func msgChoke() { emit 0 }
func msgUnchoke() { emit 1 }
func msgInterested() { emit 2 }
func msgNotInterested() { emit 3 }
func msgHave() { emit 4 }
func msgBitfield() { emit 5 }
func msgRequest() { emit 6 }
func msgPiece() { emit 7 }
func msgCancel() { emit 8 }
func msgPort() { emit 9 }
func msgExtended() { emit 20 }

func blockSize() { emit 16384 }
func wireMaxFrame() { emit 2097152 }

// ---------------------------------------------------------------------------
// Handshake

func handshakeEncode(infoHash, peerId, extensions, dht) {
    let out = binZeroed(68)
    binPut(out, 0, 19)
    rawCopy(binData(out), 1, "BitTorrent protocol", 0, 19)
    if extensions { binPut(out, 25, 16) }
    if dht { binPut(out, 27, 1) }
    rawCopy(binData(out), 28, binData(infoHash), 0, 20)
    rawCopy(binData(out), 48, binData(peerId), 0, 20)
    emit out
}

// Handshake: [0 infoHash, 1 peerId, 2 extensions, 3 dht]
func handshakeDecode(b) {
    if binLen(b) < 68 { emit errResult("wire: short handshake") }
    if binAt(b, 0) != 19 || !rawEqual(binData(b), 1, "BitTorrent protocol", 0, 19) {
        emit errResult("wire: bad handshake")
    }
    let h = recNew(4)
    recSet(h, 0, binSlice(b, 28, 20))
    recSet(h, 1, binSlice(b, 48, 20))
    recSet(h, 2, bitAnd(binAt(b, 25), 16) != 0)
    recSet(h, 3, bitAnd(binAt(b, 27), 1) != 0)
    emit okResult(h)
}

func handshakeInfoHash(h) { emit recGet(h, 0) }
func handshakePeerId(h) { emit recGet(h, 1) }
func handshakeExtensions(h) { emit recGet(h, 2) }
func handshakeDht(h) { emit recGet(h, 3) }

// Builds an Azureus-style peer id from 12 random bytes.
func peerIdFrom(random) {
    let out = binFromText("-OR0300-")
    let alphabet = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
    let i = 0
    while i < 12 {
        binAppend(out, textAt(alphabet, binAt(random, i) % 62))
        i += 1
    }
    emit out
}

// ---------------------------------------------------------------------------
// Message encoding

func wireFrame(id, payloadLen) {
    let out = binZeroed(5 + payloadLen)
    binPutU32(out, 0, wide(payloadLen + 1))
    binPut(out, 4, id)
    emit out
}

func wireKeepAlive() { emit binZeroed(4) }
func wireSimple(id) { emit wireFrame(id, 0) }

func wireHave(index) {
    let out = wireFrame(4, 4)
    emit binPutU32(out, 5, wide(index))
}

func wireBlock(id, index, begin, length) {
    let out = wireFrame(id, 12)
    binPutU32(out, 5, wide(index))
    binPutU32(out, 9, wide(begin))
    emit binPutU32(out, 13, wide(length))
}

func wireRequest(index, begin, length) { emit wireBlock(6, index, begin, length) }
func wireCancel(index, begin, length) { emit wireBlock(8, index, begin, length) }

func wirePiece(index, begin, data, off, count) {
    let out = wireFrame(7, 8 + count)
    binPutU32(out, 5, wide(index))
    binPutU32(out, 9, wide(begin))
    rawCopy(binData(out), 13, binData(data), off, count)
    emit out
}

func wireBitfield(bits) {
    let out = wireFrame(5, binLen(bits))
    rawCopy(binData(out), 5, binData(bits), 0, binLen(bits))
    emit out
}

func wirePort(port) {
    let out = wireFrame(9, 2)
    emit binPutU16(out, 5, port)
}

func wireExtended(extId, payload) {
    let out = wireFrame(20, 1 + binLen(payload))
    binPut(out, 5, extId)
    rawCopy(binData(out), 6, binData(payload), 0, binLen(payload))
    emit out
}

// ---------------------------------------------------------------------------
// Decoded message: [0 id, 1 index, 2 begin, 3 length, 4 payload]

func msgId(m) { emit recGet(m, 0) }
func msgIndex(m) { emit recGet(m, 1) }
func msgBegin(m) { emit recGet(m, 2) }
func msgLength(m) { emit recGet(m, 3) }
func msgPayload(m) { emit recGet(m, 4) }

func wireInt(b, off) {
    let v = binU32(b, off)
    if !wideFitsInt(v) { emit -1 }
    emit wideInt(v)
}

// Decodes one frame body (id and payload, without the length prefix).
func wireDecode(body) {
    let m = recNew(5)
    let n = binLen(body)
    if n == 0 {
        recSet(m, 0, -1)
        emit okResult(m)
    }
    let id = binAt(body, 0)
    let p = n - 1
    recSet(m, 0, id)
    if id <= 3 {
        if p != 0 { emit errResult("wire: bad control message") }
    } else if id == 4 {
        if p != 4 { emit errResult("wire: bad have") }
        let idx = wireInt(body, 1)
        if idx < 0 { emit errResult("wire: index out of range") }
        recSet(m, 1, idx)
    } else if id == 5 {
        recSet(m, 4, binSlice(body, 1, p))
    } else if id == 6 || id == 8 {
        if p != 12 { emit errResult("wire: bad request") }
        let idx = wireInt(body, 1)
        let begin = wireInt(body, 5)
        let length = wireInt(body, 9)
        if idx < 0 || begin < 0 || length <= 0 || length > 131072 { emit errResult("wire: request out of range") }
        recSet(m, 1, idx)
        recSet(m, 2, begin)
        recSet(m, 3, length)
    } else if id == 7 {
        if p < 9 || p - 8 > 131072 { emit errResult("wire: bad piece") }
        let idx = wireInt(body, 1)
        let begin = wireInt(body, 5)
        if idx < 0 || begin < 0 { emit errResult("wire: piece out of range") }
        recSet(m, 1, idx)
        recSet(m, 2, begin)
        recSet(m, 3, p - 8)
        recSet(m, 4, binSlice(body, 9, p - 8))
    } else if id == 9 {
        if p != 2 { emit errResult("wire: bad port") }
        recSet(m, 1, binU16(body, 1))
    } else if id == 20 {
        if p < 1 { emit errResult("wire: bad extended message") }
        recSet(m, 1, binAt(body, 1))
        recSet(m, 4, binSlice(body, 2, p - 1))
    } else {
        emit errResult("wire: unknown message")
    }
    emit okResult(m)
}

// ---------------------------------------------------------------------------
// Stream reader: [0 buffer, 1 consumed, 2 error]

func streamNew() {
    let st = recNew(3)
    recSet(st, 0, binNew(32768))
    emit st
}

func streamError(st) { emit recGet(st, 2) }
func streamFailed(st) { emit recGet(st, 2) != 0 }
func streamPending(st) { emit binLen(recGet(st, 0)) - recGet(st, 1) }

func streamFeed(st, src, off, count) {
    let b = recGet(st, 0)
    let used = recGet(st, 1)
    if used > 0 {
        let left = binLen(b) - used
        rawCopy(binData(b), 0, binData(b), used, left)
        recSet(b, 0, left)
        recSet(st, 1, 0)
    }
    binAppendRaw(b, src, off, count)
    emit st
}

func streamFeedBytes(st, data) { emit streamFeed(st, binData(data), 0, binLen(data)) }

// Takes exactly count bytes, or returns 0 if fewer are buffered.
func streamTake(st, count) {
    if streamPending(st) < count { emit 0 }
    let used = recGet(st, 1)
    let out = binSlice(recGet(st, 0), used, count)
    recSet(st, 1, used + count)
    emit out
}

// Returns the next decoded message, or 0 when more data is needed or the
// stream has failed.
func streamNext(st) {
    if streamFailed(st) || streamPending(st) < 4 { emit 0 }
    let b = recGet(st, 0)
    let used = recGet(st, 1)
    let n = wireInt(b, used)
    if n < 0 || n > wireMaxFrame() {
        recSet(st, 2, "wire: frame too large")
        emit 0
    }
    if streamPending(st) < 4 + n { emit 0 }
    let r = wireDecode(binSlice(b, used + 4, n))
    recSet(st, 1, used + 4 + n)
    if !resultOk(r) {
        recSet(st, 2, resultError(r))
        emit 0
    }
    emit resultValue(r)
}

// ---------------------------------------------------------------------------
// Bitfields

func bitfieldNew(count) { emit binZeroed((count + 7) / 8) }

func bitfieldHas(bits, i) {
    emit bitAnd(binAt(bits, i / 8), shl(1, 7 - i % 8)) != 0
}

func bitfieldSet(bits, i) {
    let at = i / 8
    emit binPut(bits, at, bitOr(binAt(bits, at), shl(1, 7 - i % 8)))
}

func bitfieldClear(bits, i) {
    let at = i / 8
    emit binPut(bits, at, bitAnd(binAt(bits, at), bitXor(shl(1, 7 - i % 8), 255)))
}

func bitfieldValid(bits, count) {
    if binLen(bits) != (count + 7) / 8 { emit 0 }
    let spare = count % 8
    if spare == 0 { emit 1 }
    let mask = shl(1, 8 - spare) - 1
    emit bitAnd(binAt(bits, binLen(bits) - 1), mask) == 0
}

func bitfieldCount(bits, count) {
    let total = 0
    let i = 0
    while i < count {
        if bitfieldHas(bits, i) { total += 1 }
        i += 1
    }
    emit total
}

func bitfieldFill(count) {
    let bits = bitfieldNew(count)
    let i = 0
    while i < count {
        bitfieldSet(bits, i)
        i += 1
    }
    emit bits
}
