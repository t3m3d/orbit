import "../core.k"
import "harness.k"
import "../sha1.k"
import "../bencode.k"
import "../wire.k"
import "../extension.k"

func body(frame) { emit binSlice(frame, 4, binLen(frame) - 4) }
func decodeFrame(frame) { emit wireDecode(body(frame)) }

func testHandshake(s) {
    let hash = patternBytes(20, 1)
    let pid = peerIdFrom(patternBytes(12, 5))
    checkInt(s, "peer id length", binLen(pid), 20)
    checkText(s, "peer id prefix", binTextRange(pid, 0, 8), "-OR0300-")
    let h = handshakeEncode(hash, pid, 1, 0)
    checkInt(s, "handshake length", binLen(h), 68)
    checkInt(s, "extension bit", binAt(h, 25), 16)
    let r = handshakeDecode(h)
    if checkOk(s, "handshake", r) {
        let d = resultValue(r)
        check(s, "handshake hash", binEqual(handshakeInfoHash(d), hash))
        check(s, "handshake peer", binEqual(handshakePeerId(d), pid))
        check(s, "extensions on", handshakeExtensions(d))
        check(s, "dht off", !handshakeDht(d))
    }
    r = handshakeDecode(handshakeEncode(hash, pid, 0, 1))
    check(s, "dht on", handshakeDht(resultValue(r)) && !handshakeExtensions(resultValue(r)))
    checkErr(s, "short handshake", handshakeDecode(binSlice(h, 0, 60)), "short")
    let bad = binSlice(h, 0, 68)
    binPut(bad, 3, 0)
    checkErr(s, "bad handshake", handshakeDecode(bad), "bad handshake")
    emit 0
}

func testMessages(s) {
    checkHex(s, "keepalive bytes", wireKeepAlive(), lit("#00000000"))
    checkInt(s, "keepalive", msgId(resultValue(decodeFrame(wireKeepAlive()))), -1)
    checkHex(s, "interested bytes", wireSimple(msgInterested()), lit("#0000000102"))
    let id = 0
    while id <= 3 {
        checkInt(s, "control", msgId(resultValue(decodeFrame(wireSimple(id)))), id)
        id += 1
    }
    let m = resultValue(decodeFrame(wireHave(70000)))
    checkInt(s, "have", msgIndex(m), 70000)
    checkHex(s, "request bytes", wireRequest(1, 16384, 16384), "0000000d06000000010000400000004000")
    m = resultValue(decodeFrame(wireRequest(7, 32768, 1000)))
    check(s, "request", msgId(m) == msgRequest() && msgIndex(m) == 7 && msgBegin(m) == 32768 && msgLength(m) == 1000)
    m = resultValue(decodeFrame(wireCancel(2, 0, 16)))
    checkInt(s, "cancel", msgId(m), msgCancel())
    let data = patternBytes(100, 4)
    m = resultValue(decodeFrame(wirePiece(3, 16384, data, 10, 50)))
    check(s, "piece header", msgId(m) == msgPiece() && msgIndex(m) == 3 && msgBegin(m) == 16384 && msgLength(m) == 50)
    check(s, "piece data", binEqual(msgPayload(m), binSlice(data, 10, 50)))
    let bits = bitfieldFill(10)
    m = resultValue(decodeFrame(wireBitfield(bits)))
    check(s, "bitfield", binEqual(msgPayload(m), bits))
    m = resultValue(decodeFrame(wirePort(6881)))
    checkInt(s, "port", msgIndex(m), 6881)
    m = resultValue(decodeFrame(wireExtended(3, binFromText("de"))))
    check(s, "extended", msgId(m) == msgExtended() && msgIndex(m) == 3 && binEqualText(msgPayload(m), "de"))

    checkErr(s, "control payload", wireDecode(binFromHex(lit("#0100"))), "bad control")
    checkErr(s, "short have", wireDecode(binFromHex(lit("#0400"))), "bad have")
    checkErr(s, "huge have", wireDecode(binFromHex("04ffffffff")), "out of range")
    checkErr(s, "short request", wireDecode(binFromHex(lit("#0600"))), "bad request")
    checkErr(s, "zero request", decodeFrame(wireRequest(0, 0, 0)), "out of range")
    checkErr(s, "huge request", decodeFrame(wireRequest(0, 0, 200000)), "out of range")
    checkErr(s, "empty piece", wireDecode(binFromHex(lit("#070000000000000000"))), "bad piece")
    checkErr(s, "bad port", wireDecode(binFromHex(lit("#0900"))), "bad port")
    checkErr(s, "bad extended", wireDecode(binFromHex(lit("#14"))), "bad extended")
    checkErr(s, "unknown", wireDecode(binFromHex(lit("#63"))), "unknown")
    emit 0
}

func testStream(s) {
    let all = binNew(64)
    binAppendBytes(all, wireSimple(msgUnchoke()))
    binAppendBytes(all, wireKeepAlive())
    binAppendBytes(all, wireHave(9))
    binAppendBytes(all, wirePiece(0, 0, patternBytes(300, 2), 0, 300))
    let st = streamNew()
    let seen = vecNew()
    let i = 0
    while i < binLen(all) {
        streamFeed(st, binData(all), i, 1)
        let m = streamNext(st)
        while m != 0 {
            vecPush(seen, msgId(m))
            m = streamNext(st)
        }
        i += 1
    }
    checkInt(s, "bytewise stream count", vecLen(seen), 4)
    check(s, "bytewise stream order", vecAt(seen, 0) == 1 && vecAt(seen, 1) == -1 && vecAt(seen, 2) == 4 && vecAt(seen, 3) == 7)
    checkInt(s, "stream drained", streamPending(st), 0)

    st = streamNew()
    streamFeedBytes(st, all)
    let n = 0
    while streamNext(st) != 0 { n += 1 }
    checkInt(s, "batched stream", n, 4)

    st = streamNew()
    streamFeedBytes(st, binFromHex("ffffffff00"))
    check(s, "oversize stops", streamNext(st) == 0 && streamFailed(st))
    checkText(s, "oversize error", streamError(st), "wire: frame too large")
    st = streamNew()
    streamFeedBytes(st, binFromHex(lit("#0000000163")))
    check(s, "bad message stops", streamNext(st) == 0 && streamFailed(st))

    st = streamNew()
    streamFeedBytes(st, binFromText("abcdef"))
    checkText(s, "take", binText(streamTake(st, 4)), "abcd")
    check(s, "take short", streamTake(st, 3) == 0)
    streamFeedBytes(st, binFromText("gh"))
    checkText(s, "take after compact", binText(streamTake(st, 4)), "efgh")
    emit 0
}

func testBitfield(s) {
    let b = bitfieldNew(10)
    checkInt(s, "bitfield size", binLen(b), 2)
    bitfieldSet(b, 0)
    bitfieldSet(b, 9)
    checkHex(s, "bit order", b, lit("#8040"))
    check(s, "has", bitfieldHas(b, 9) && !bitfieldHas(b, 8))
    checkInt(s, "count", bitfieldCount(b, 10), 2)
    bitfieldClear(b, 0)
    check(s, "clear", !bitfieldHas(b, 0))
    check(s, "valid", bitfieldValid(b, 10))
    check(s, "spare bit", !bitfieldValid(binFromHex(lit("#0001")), 10))
    check(s, "wrong size", !bitfieldValid(b, 20))
    check(s, "aligned", bitfieldValid(bitfieldFill(16), 16))
    checkInt(s, "fill", bitfieldCount(bitfieldFill(13), 13), 13)
    emit 0
}

func extPayload(frame) { emit msgPayload(resultValue(decodeFrame(frame))) }

func testExtension(s) {
    let r = extHandshakeDecode(extPayload(extHandshakeEncode(40000, 1)))
    if checkOk(s, "ext handshake", r) {
        let e = resultValue(r)
        checkInt(s, "metadata id", extMetadataId(e), localMetadataId())
        checkInt(s, "pex id", extPexId(e), localPexId())
        checkInt(s, "metadata size", extMetadataSize(e), 40000)
        checkInt(s, "reqq", extReqq(e), 250)
        checkText(s, "client", extClient(e), "Orbit 0.3.0")
    }
    let e = resultValue(extHandshakeDecode(extPayload(extHandshakeEncode(0, 0))))
    check(s, "no pex or size", extPexId(e) == 0 && extMetadataSize(e) == 0)
    e = resultValue(extHandshakeDecode(binFromText("d1:md11:ut_metadatai300ee13:metadata_sizei99999999ee")))
    check(s, "out of range ignored", extMetadataId(e) == 0 && extMetadataSize(e) == 0)
    checkErr(s, "ext list", extHandshakeDecode(binFromText("le")), "not a dict")
    checkErr(s, "ext junk", extHandshakeDecode(binFromText("zz")), "bencode")
    emit 0
}

func testMetadata(s) {
    let info = patternBytes(40000, 11)
    let f = metaFetchNew(sha1(info), 40000)
    let remote = 7
    let piece = metaFetchNext(f)
    let served = 0
    while piece >= 0 {
        let req = resultValue(decodeFrame(metadataRequest(remote, piece)))
        checkInt(s, "request uses remote id", msgIndex(req), remote)
        let rm = resultValue(metadataDecode(msgPayload(req)))
        check(s, "request decoded", metaMsgKind(rm) == 0 && metaMsgPiece(rm) == piece)
        let reply = resultValue(decodeFrame(metadataServe(localMetadataId(), info, piece)))
        checkInt(s, "reply uses local id", msgIndex(reply), localMetadataId())
        let dm = resultValue(metadataDecode(msgPayload(reply)))
        check(s, "accept", metaFetchAccept(f, dm))
        check(s, "duplicate accept", metaFetchAccept(f, dm) || metaFetchDone(f))
        served += 1
        piece = metaFetchNext(f)
    }
    checkInt(s, "three pieces", served, 3)
    check(s, "done", metaFetchDone(f))
    check(s, "data matches", binEqual(metaFetchData(f), info))

    let g = metaFetchNew(sha1Text("other"), 40000)
    piece = metaFetchNext(g)
    let rej = resultValue(metadataDecode(extPayload(metadataReject(1, piece))))
    check(s, "reject", metaFetchAccept(g, rej))
    checkInt(s, "released", metaFetchNext(g), piece)
    let i = 0
    while i < 3 {
        metaFetchAccept(g, resultValue(metadataDecode(extPayload(metadataServe(1, info, i)))))
        i += 1
    }
    check(s, "hash mismatch", metaFetchFailed(g))
    checkInt(s, "no more after failure", metaFetchNext(g), -1)

    let h = metaFetchNew(sha1(info), 40000)
    let short = metadataHeader(1, 0, 40000)
    binAppendText(short, "xx")
    check(s, "short data", !metaFetchAccept(h, resultValue(metadataDecode(short))))
    let wrong = resultValue(metadataDecode(extPayload(metadataServe(1, patternBytes(100, 0), 0))))
    check(s, "wrong total", !metaFetchAccept(h, wrong))
    check(s, "out of range piece", !metaFetchAccept(h, resultValue(metadataDecode(metadataHeader(1, 9, 40000)))))
    checkInt(s, "serve out of range rejects", metaMsgKind(resultValue(metadataDecode(extPayload(metadataServe(1, info, 5))))), 2)
    check(s, "zero size", metaFetchNew(sha1(info), 0) == 0)
    check(s, "huge size", metaFetchNew(sha1(info), metadataMaxSize() + 1) == 0)
    checkErr(s, "missing fields", metadataDecode(binFromText("de")), "missing fields")
    checkErr(s, "unknown type", metadataDecode(metadataHeader(5, 0, 0)), "unknown type")
    checkErr(s, "negative piece", metadataDecode(metadataHeader(0, -1, 0)), "bad piece")
    emit 0
}

just run {
    let s = suiteNew("wire")
    testHandshake(s)
    testMessages(s)
    testStream(s)
    testBitfield(s)
    testExtension(s)
    testMetadata(s)
    suiteDone(s)
}
