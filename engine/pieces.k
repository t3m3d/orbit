module orbit_pieces

import "core.k"
import "sha1.k"
import "bencode.k"
import "metainfo.k"
import "wire.k"

// Piece selection, block assembly, file layout, and resume state.

// Picker: [0 torrent, 1 have, 2 wanted, 3 availability (u16 per piece),
//          4 active vec, 5 haveCount, 6 wantedCount, 7 doneBytes wide,
//          8 cursor, 9 maxActive, 10 selected files]
func pickerNew(t) {
    let n = torrentPieceCount(t)
    let p = recNew(11)
    recSet(p, 0, t)
    recSet(p, 1, bitfieldNew(n))
    recSet(p, 2, bitfieldFill(n))
    recSet(p, 3, binZeroed(n * 2))
    recSet(p, 4, vecNew())
    recSet(p, 6, n)
    recSet(p, 7, wideZero())
    recSet(p, 9, 32)
    let files = torrentFiles(t)
    let sel = binZeroed(vecLen(files))
    let i = 0
    while i < vecLen(files) {
        binPut(sel, i, 1)
        i += 1
    }
    recSet(p, 10, sel)
    emit p
}

func pickerTorrent(p) { emit recGet(p, 0) }
func pickerHave(p) { emit recGet(p, 1) }
func pickerWanted(p) { emit recGet(p, 2) }
func pickerHaveCount(p) { emit recGet(p, 5) }
func pickerWantedCount(p) { emit recGet(p, 6) }
func pickerDoneBytes(p) { emit recGet(p, 7) }
func pickerActive(p) { emit recGet(p, 4) }
func pickerSetMaxActive(p, n) { emit recSet(p, 9, n) }
func pickerHas(p, i) { emit bitfieldHas(recGet(p, 1), i) }
func pickerWants(p, i) { emit bitfieldHas(recGet(p, 2), i) && !bitfieldHas(recGet(p, 1), i) }

func pickerFileSelected(p, i) { emit binAt(recGet(p, 10), i) }

func pickerComplete(p) {
    let n = torrentPieceCount(recGet(p, 0))
    let i = 0
    while i < n {
        if pickerWants(p, i) { emit 0 }
        i += 1
    }
    emit 1
}

func pickerWantedBytes(p) {
    let t = recGet(p, 0)
    let total = wideZero()
    let i = 0
    while i < torrentPieceCount(t) {
        if bitfieldHas(recGet(p, 2), i) { total = wideAdd(total, wide(torrentPieceSize(t, i))) }
        i += 1
    }
    emit total
}

func pickerLeftBytes(p) {
    let t = recGet(p, 0)
    let total = wideZero()
    let i = 0
    while i < torrentPieceCount(t) {
        if pickerWants(p, i) { total = wideAdd(total, wide(torrentPieceSize(t, i))) }
        i += 1
    }
    emit total
}

func pickerMarkHave(p, i) {
    if pickerHas(p, i) { emit p }
    bitfieldSet(recGet(p, 1), i)
    recSet(p, 5, recGet(p, 5) + 1)
    recSet(p, 7, wideAdd(recGet(p, 7), wide(torrentPieceSize(recGet(p, 0), i))))
    pickerDrop(p, i)
    emit p
}

// Restricts the wanted pieces to those overlapping the selected files.
func pickerSelectFiles(p, selected) {
    let t = recGet(p, 0)
    let files = torrentFiles(t)
    let n = torrentPieceCount(t)
    let plen = wide(torrentPieceLength(t))
    let wanted = bitfieldNew(n)
    let sel = binZeroed(vecLen(files))
    let k = 0
    while k < vecLen(selected) {
        let fi = vecAt(selected, k)
        k += 1
        if fi < 0 || fi >= vecLen(files) { continue }
        binPut(sel, fi, 1)
        let f = vecAt(files, fi)
        let flen = fileLength(f)
        if wideIsZero(flen) { continue }
        let first = wideInt(wideDiv(fileOffset(f), plen))
        let last = wideInt(wideDiv(wideSub(wideAdd(fileOffset(f), flen), wide(1)), plen))
        let i = first
        while i <= last {
            bitfieldSet(wanted, i)
            i += 1
        }
    }
    recSet(p, 2, wanted)
    recSet(p, 6, bitfieldCount(wanted, n))
    recSet(p, 10, sel)
    let active = recGet(p, 4)
    let j = vecLen(active) - 1
    while j >= 0 {
        if !bitfieldHas(wanted, activeIndex(vecAt(active, j))) { vecRemoveAt(active, j) }
        j -= 1
    }
    emit p
}

// ---------------------------------------------------------------------------
// Availability

func pickerAvail(p, i) {
    let a = recGet(p, 3)
    emit bufGetWordAt(binData(a), i * 2)
}

func pickerAvailAdd(p, i, delta) {
    let a = binData(recGet(p, 3))
    let v = bufGetWordAt(a, i * 2) + delta
    if v < 0 { v = 0 }
    if v > 65535 { v = 65535 }
    bufSetWordAt(a, i * 2, v)
    emit p
}

func pickerPeerBits(p, bits, delta) {
    let n = torrentPieceCount(recGet(p, 0))
    let i = 0
    while i < n {
        if bitfieldHas(bits, i) { pickerAvailAdd(p, i, delta) }
        i += 1
    }
    emit p
}

// ---------------------------------------------------------------------------
// Active pieces: [0 index, 1 data, 2 block states, 3 received]
// Block state: 0 free, 1 requested, 2 received.

func activeIndex(a) { emit recGet(a, 0) }
func activeData(a) { emit recGet(a, 1) }
func activeBlocks(a) { emit binLen(recGet(a, 2)) }

func activeNew(t, i) {
    let size = torrentPieceSize(t, i)
    let a = recNew(4)
    recSet(a, 0, i)
    recSet(a, 1, binZeroed(size))
    recSet(a, 2, binZeroed((size + 16383) / 16384))
    emit a
}

func activeBlockLen(a, b) {
    let left = binLen(recGet(a, 1)) - b * 16384
    if left > 16384 { emit 16384 }
    emit left
}

func pickerFindActive(p, i) {
    let active = recGet(p, 4)
    let j = 0
    while j < vecLen(active) {
        if activeIndex(vecAt(active, j)) == i { emit j }
        j += 1
    }
    emit -1
}

func pickerDrop(p, i) {
    let j = pickerFindActive(p, i)
    if j >= 0 { vecRemoveAt(recGet(p, 4), j) }
    emit p
}

// Block request: [0 index, 1 begin, 2 length]
func blockReq(i, begin, length) {
    let r = recNew(3)
    recSet(r, 0, i)
    recSet(r, 1, begin)
    recSet(r, 2, length)
    emit r
}
func reqIndex(r) { emit recGet(r, 0) }
func reqBegin(r) { emit recGet(r, 1) }
func reqLength(r) { emit recGet(r, 2) }

func activeClaim(a) {
    let st = recGet(a, 2)
    let b = 0
    while b < binLen(st) {
        if binAt(st, b) == 0 {
            binPut(st, b, 1)
            emit blockReq(recGet(a, 0), b * 16384, activeBlockLen(a, b))
        }
        b += 1
    }
    emit 0
}

// Chooses the next block to ask a peer for, or returns 0.
func pickerNext(p, peerBits) {
    let active = recGet(p, 4)
    let j = 0
    while j < vecLen(active) {
        let a = vecAt(active, j)
        if bitfieldHas(peerBits, activeIndex(a)) {
            let r = activeClaim(a)
            if r != 0 { emit r }
        }
        j += 1
    }
    if vecLen(active) >= recGet(p, 9) { emit 0 }
    let best = pickerChoose(p, peerBits)
    if best < 0 { emit 0 }
    let a = activeNew(recGet(p, 0), best)
    vecPush(active, a)
    emit activeClaim(a)
}

// Rarest-first among pieces the peer has. The scan start rotates so ties
// do not always favour the same piece.
func pickerChoose(p, peerBits) {
    let n = torrentPieceCount(recGet(p, 0))
    let start = recGet(p, 8) % n
    let best = -1
    let bestAvail = 65536
    let k = 0
    while k < n {
        let i = (start + k) % n
        k += 1
        if !bitfieldHas(peerBits, i) || !pickerWants(p, i) { continue }
        let av = pickerAvail(p, i)
        if av >= bestAvail { continue }
        if pickerFindActive(p, i) >= 0 { continue }
        best = i
        bestAvail = av
        if av <= 1 { break }
    }
    if best >= 0 { recSet(p, 8, (best + 7919) % n) }
    emit best
}

func pickerRelease(p, r) {
    let j = pickerFindActive(p, reqIndex(r))
    if j < 0 { emit p }
    let st = recGet(vecAt(recGet(p, 4), j), 2)
    let b = reqBegin(r) / 16384
    if b < binLen(st) && binAt(st, b) == 1 { binPut(st, b, 0) }
    emit p
}

// Accepts a block. Returns 0 ignored, 1 stored, 2 piece verified,
// -1 piece failed verification. On 2, read pickerPieceData and then call
// pickerMarkHave once the data is stored.
func pickerAccept(p, i, begin, data) {
    let j = pickerFindActive(p, i)
    if j < 0 { emit 0 }
    let a = vecAt(recGet(p, 4), j)
    if begin % 16384 != 0 { emit 0 }
    let b = begin / 16384
    let st = recGet(a, 2)
    if b >= binLen(st) || binAt(st, b) == 2 { emit 0 }
    let want = activeBlockLen(a, b)
    if binLen(data) != want { emit 0 }
    rawCopy(binData(recGet(a, 1)), begin, binData(data), 0, want)
    binPut(st, b, 2)
    let got = recGet(a, 3) + 1
    recSet(a, 3, got)
    if got < binLen(st) { emit 1 }
    if !torrentVerifyPiece(recGet(p, 0), i, recGet(a, 1)) {
        vecRemoveAt(recGet(p, 4), j)
        emit -1
    }
    emit 2
}

// Returns the assembled data of an active piece.
func pickerPieceData(p, i) {
    let j = pickerFindActive(p, i)
    if j < 0 { emit 0 }
    emit activeData(vecAt(recGet(p, 4), j))
}

func pickerPeerUseful(p, peerBits) {
    let n = torrentPieceCount(recGet(p, 0))
    let i = 0
    while i < n {
        if bitfieldHas(peerBits, i) && pickerWants(p, i) { emit 1 }
        i += 1
    }
    emit 0
}

// ---------------------------------------------------------------------------
// File layout

// Segment: [0 file index, 1 file offset wide, 2 buffer offset, 3 length]
func segFile(s) { emit recGet(s, 0) }
func segOffset(s) { emit recGet(s, 1) }
func segBuffer(s) { emit recGet(s, 2) }
func segLength(s) { emit recGet(s, 3) }

func layoutFileAt(t, pos) {
    let files = torrentFiles(t)
    let lo = 0
    let hi = vecLen(files) - 1
    while lo < hi {
        let mid = (lo + hi + 1) / 2
        if wideLe(fileOffset(vecAt(files, mid)), pos) { lo = mid } else { hi = mid - 1 }
    }
    emit lo
}

// Maps a byte range of the torrent onto files.
func layoutSegments(t, pos, count) {
    let out = vecNew()
    let files = torrentFiles(t)
    let fi = layoutFileAt(t, pos)
    let done = 0
    while done < count && fi < vecLen(files) {
        let f = vecAt(files, fi)
        let here = wideAdd(pos, wide(done))
        let inFile = wideSub(here, fileOffset(f))
        let room = wideSub(fileLength(f), inFile)
        if wideGt(room, wideZero()) {
            let take = wideInt(wideMin(room, wide(count - done)))
            let s = recNew(4)
            recSet(s, 0, fi)
            recSet(s, 1, inFile)
            recSet(s, 2, done)
            recSet(s, 3, take)
            vecPush(out, s)
            done += take
        }
        fi += 1
    }
    emit out
}

func layoutPiece(t, i) { emit layoutSegments(t, torrentPieceOffset(t, i), torrentPieceSize(t, i)) }

func layoutPath(t, root, fi) {
    let rel = filePath(vecAt(torrentFiles(t), fi))
    let base = root
    if !textEnds(base, "/") { base = textCat(base, "/") }
    if torrentMultiFile(t) { base = textCat3(base, torrentName(t), "/") }
    emit textCat(base, rel)
}

// Bytes of file fi covered by pieces we have.
func pickerFileDone(p, fi) {
    let t = recGet(p, 0)
    let f = vecAt(torrentFiles(t), fi)
    let flen = fileLength(f)
    if wideIsZero(flen) { emit wideZero() }
    let plen = wide(torrentPieceLength(t))
    let start = fileOffset(f)
    let end = wideAdd(start, flen)
    let i = wideInt(wideDiv(start, plen))
    let last = wideInt(wideDiv(wideSub(end, wide(1)), plen))
    let done = wideZero()
    while i <= last {
        if pickerHas(p, i) {
            let ps = torrentPieceOffset(t, i)
            let pe = wideAdd(ps, wide(torrentPieceSize(t, i)))
            done = wideAdd(done, wideSub(wideMin(pe, end), wideMaxOf(ps, start)))
        }
        i += 1
    }
    emit done
}

// ---------------------------------------------------------------------------
// Resume state

func resumeEncode(p, uploaded, downloaded) {
    let t = recGet(p, 0)
    let d = benDict()
    benSet(d, "version", benSmall(1))
    benSet(d, "info_hash", benStr(torrentInfoHash(t)))
    benSet(d, "have", benStr(recGet(p, 1)))
    benSet(d, "files", benStr(recGet(p, 10)))
    benSet(d, "uploaded", benInt(uploaded))
    benSet(d, "downloaded", benInt(downloaded))
    emit benEncode(d)
}

// Restores a picker. Returns [uploaded, downloaded].
func resumeApply(p, b) {
    let r = benDecode(b)
    if !resultOk(r) { emit r }
    let d = resultValue(r)
    let t = recGet(p, 0)
    if !wideEq(benGetInt(d, "version", wideZero()), wide(1)) { emit errResult("resume: unsupported version") }
    let h = benGetStr(d, "info_hash")
    if h == 0 || !binEqual(h, torrentInfoHash(t)) { emit errResult("resume: info hash mismatch") }
    let have = benGetStr(d, "have")
    let n = torrentPieceCount(t)
    if have == 0 || !bitfieldValid(have, n) { emit errResult("resume: bad bitfield") }
    let files = benGetStr(d, "files")
    if files == 0 || binLen(files) != vecLen(torrentFiles(t)) { emit errResult("resume: bad file selection") }
    let sel = vecNew()
    let i = 0
    while i < binLen(files) {
        if binAt(files, i) { vecPush(sel, i) }
        i += 1
    }
    pickerSelectFiles(p, sel)
    i = 0
    while i < n {
        if bitfieldHas(have, i) { pickerMarkHave(p, i) }
        i += 1
    }
    let out = recNew(2)
    recSet(out, 0, wideMaxOf(benGetInt(d, "uploaded", wideZero()), wideZero()))
    recSet(out, 1, wideMaxOf(benGetInt(d, "downloaded", wideZero()), wideZero()))
    emit okResult(out)
}
