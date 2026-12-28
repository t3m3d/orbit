module orbit_extension

import "core.k"
import "sha1.k"
import "bencode.k"
import "wire.k"

// BEP 10 extension handshake and BEP 9 metadata exchange.

func localMetadataId() { emit 1 }
func localPexId() { emit 2 }
func metadataPieceSize() { emit 16384 }
func metadataMaxSize() { emit 16777216 }

func extHandshakeEncode(metadataSize, pex) { emit extHandshakeEncodePort(metadataSize, pex, 0) }

func extHandshakeEncodePort(metadataSize, pex, port) {
    let m = benDict()
    benSet(m, "ut_metadata", benSmall(localMetadataId()))
    if pex { benSet(m, "ut_pex", benSmall(localPexId())) }
    let d = benDict()
    benSet(d, "m", m)
    if metadataSize > 0 { benSet(d, "metadata_size", benSmall(metadataSize)) }
    if port > 0 { benSet(d, "p", benSmall(port)) }
    benSet(d, "reqq", benSmall(250))
    benSet(d, "v", benText("Orbit 0.3.0"))
    emit wireExtended(0, benEncode(d))
}

// Extension info: [0 metadataId, 1 pexId, 2 metadataSize, 3 reqq, 4 client, 5 listen port]
func extHandshakeDecode(payload) {
    let r = benDecodeRange(payload, 0, binLen(payload), 1)
    if !resultOk(r) { emit r }
    let d = resultValue(r)
    if !benIsDict(d) { emit errResult("extension: handshake is not a dict") }
    let m = benGet(d, "m")
    let e = recNew(6)
    recSet(e, 0, extInt(m, "ut_metadata", 255))
    recSet(e, 1, extInt(m, "ut_pex", 255))
    recSet(e, 2, extInt(d, "metadata_size", metadataMaxSize()))
    recSet(e, 3, extInt(d, "reqq", 100000))
    recSet(e, 4, benGetText(d, "v", ""))
    recSet(e, 5, extInt(d, "p", 65535))
    emit okResult(e)
}

func extInt(d, key, max) {
    let v = benGetInt(d, key, wideZero())
    if wideLt(v, wideZero()) || wideGt(v, wide(max)) { emit 0 }
    emit wideInt(v)
}

func extMetadataId(e) { emit recGet(e, 0) }
func extPexId(e) { emit recGet(e, 1) }
func extMetadataSize(e) { emit recGet(e, 2) }
func extReqq(e) { emit recGet(e, 3) }
func extClient(e) { emit recGet(e, 4) }
func extPort(e) { emit recGet(e, 5) }

func metadataHeader(kind, piece, total) {
    let d = benDict()
    benSet(d, "msg_type", benSmall(kind))
    benSet(d, "piece", benSmall(piece))
    if total > 0 { benSet(d, "total_size", benSmall(total)) }
    emit benEncode(d)
}

func metadataRequest(remoteId, piece) { emit wireExtended(remoteId, metadataHeader(0, piece, 0)) }
func metadataReject(remoteId, piece) { emit wireExtended(remoteId, metadataHeader(2, piece, 0)) }

func metadataPieceCount(total) { emit (total + 16383) / 16384 }

func metadataPieceLen(total, piece) {
    let left = total - piece * 16384
    if left > 16384 { emit 16384 }
    emit left
}

// Answers a metadata request from a peer using our info bytes.
func metadataServe(remoteId, info, piece) {
    let total = binLen(info)
    if piece < 0 || piece >= metadataPieceCount(total) { emit metadataReject(remoteId, piece) }
    let payload = metadataHeader(1, piece, total)
    binAppendRange(payload, info, piece * 16384, metadataPieceLen(total, piece))
    emit wireExtended(remoteId, payload)
}

// Metadata message: [0 kind, 1 piece, 2 total, 3 data]
func metadataDecode(payload) {
    let r = benDecodePrefix(payload, 0, binLen(payload), 1)
    if !resultOk(r) { emit r }
    let d = resultValue(r)
    if !benIsDict(d) { emit errResult("metadata: header is not a dict") }
    let kindNode = benGet(d, "msg_type")
    let pieceNode = benGet(d, "piece")
    if !benIsInt(kindNode) || !benIsInt(pieceNode) { emit errResult("metadata: missing fields") }
    let kind = benValue(kindNode)
    let piece = benValue(pieceNode)
    if wideLt(kind, wideZero()) || wideGt(kind, wide(2)) { emit errResult("metadata: unknown type") }
    if !wideFitsInt(piece) { emit errResult("metadata: bad piece") }
    let m = recNew(4)
    recSet(m, 0, wideInt(kind))
    recSet(m, 1, wideInt(piece))
    recSet(m, 2, extInt(d, "total_size", metadataMaxSize()))
    let end = benEnd(d)
    recSet(m, 3, binSlice(payload, end, binLen(payload) - end))
    emit okResult(m)
}

func metaMsgKind(m) { emit recGet(m, 0) }
func metaMsgPiece(m) { emit recGet(m, 1) }
func metaMsgTotal(m) { emit recGet(m, 2) }
func metaMsgData(m) { emit recGet(m, 3) }

// Metadata download: [0 infoHash, 1 total, 2 data, 3 state per piece, 4 received, 5 status]
// Piece state: 0 missing, 1 requested, 2 received.
// Status: 0 active, 1 complete, 2 failed.
func metaFetchNew(infoHash, total) {
    if total <= 0 || total > metadataMaxSize() { emit 0 }
    let f = recNew(6)
    recSet(f, 0, infoHash)
    recSet(f, 1, total)
    recSet(f, 2, binZeroed(total))
    recSet(f, 3, binZeroed(metadataPieceCount(total)))
    emit f
}

func metaFetchStatus(f) { emit recGet(f, 5) }
func metaFetchDone(f) { emit recGet(f, 5) == 1 }
func metaFetchFailed(f) { emit recGet(f, 5) == 2 }
func metaFetchData(f) { emit recGet(f, 2) }
func metaFetchTotal(f) { emit recGet(f, 1) }
func metaFetchReceived(f) { emit recGet(f, 4) }

// Claims the next missing piece, or returns -1.
func metaFetchNext(f) {
    if recGet(f, 5) != 0 { emit -1 }
    let st = recGet(f, 3)
    let i = 0
    while i < binLen(st) {
        if binAt(st, i) == 0 {
            binPut(st, i, 1)
            emit i
        }
        i += 1
    }
    emit -1
}

func metaFetchRelease(f, piece) {
    let st = recGet(f, 3)
    if piece >= 0 && piece < binLen(st) && binAt(st, piece) == 1 { binPut(st, piece, 0) }
    emit f
}

// Applies a decoded metadata message. Returns 1 when it was usable.
func metaFetchAccept(f, m) {
    if recGet(f, 5) != 0 { emit 0 }
    let st = recGet(f, 3)
    let piece = metaMsgPiece(m)
    if piece >= binLen(st) { emit 0 }
    let kind = metaMsgKind(m)
    if kind == 2 {
        metaFetchRelease(f, piece)
        emit 1
    }
    if kind != 1 { emit 0 }
    let total = recGet(f, 1)
    if metaMsgTotal(m) != total { emit 0 }
    let data = metaMsgData(m)
    let want = metadataPieceLen(total, piece)
    if binLen(data) != want { emit 0 }
    if binAt(st, piece) == 2 { emit 1 }
    rawCopy(binData(recGet(f, 2)), piece * 16384, binData(data), 0, want)
    binPut(st, piece, 2)
    let got = recGet(f, 4) + 1
    recSet(f, 4, got)
    if got == binLen(st) {
        if binEqual(sha1(recGet(f, 2)), recGet(f, 0)) { recSet(f, 5, 1) } else { recSet(f, 5, 2) }
    }
    emit 1
}
