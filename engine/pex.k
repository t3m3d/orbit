module orbit_pex

import "core.k"
import "sha1.k"
import "bencode.k"
import "metainfo.k"
import "magnet.k"
import "wire.k"
import "tracker.k"

// BEP 11 peer exchange

func pexMaxPeers() { emit 50 }

func pexEncode(remoteId, peers) {
    let v4 = binNew(6)
    let v6 = binNew(18)
    let i = 0
    let n = 0
    while i < vecLen(peers) && n < pexMaxPeers() {
        let p = vecAt(peers, i)
        let a = peerAddr(p)
        let out = v4
        if binLen(a) == 16 { out = v6 }
        binAppendBytes(out, a)
        binAppendU16(out, peerPort(p))
        n += 1
        i += 1
    }
    let d = benDict()
    benSet(d, "added", benStr(v4))
    benSet(d, "added.f", benStr(binZeroed(binLen(v4) / 6)))
    if binLen(v6) > 0 {
        benSet(d, "added6", benStr(v6))
        benSet(d, "added6.f", benStr(binZeroed(binLen(v6) / 18)))
    }
    benSet(d, "dropped", benStr(binNew(1)))
    emit wireExtended(remoteId, benEncode(d))
}

// Returns the added peers of a PEX message, or 0 when it is malformed.
func pexDecode(payload) {
    let r = benDecodeRange(payload, 0, binLen(payload), 1)
    if !resultOk(r) { emit 0 }
    let d = resultValue(r)
    if !benIsDict(d) { emit 0 }
    let out = vecNew()
    if !pexTake(out, benGetStr(d, "added"), 4) { emit 0 }
    if !pexTake(out, benGetStr(d, "added6"), 16) { emit 0 }
    emit out
}

func pexTake(out, b, width) {
    if b == 0 { emit 1 }
    let stride = width + 2
    if binLen(b) % stride != 0 { emit 0 }
    let i = 0
    while i < binLen(b) && vecLen(out) < pexMaxPeers() {
        vecPush(out, peerNew(binSlice(b, i, width), binU16(b, i + width)))
        i += stride
    }
    emit 1
}
