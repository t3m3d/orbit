module orbit_store

import "core.k"
import "sha1.k"
import "bencode.k"
import "metainfo.k"
import "wire.k"
import "pieces.k"

// Piece storage. Each backend maps torrent offsets onto files.
// Store: [0 kind, 1 torrent, 2 backend state, 3 error, 4 segment writer,
// 5 segment reader]
// Kind 1 keeps every file in memory. Other backends supply a writer and a
// reader for one segment: func(store, segment, buffer, offset) -> 1 or 0.

func storeMemory(t) {
    let st = recNew(6)
    recSet(st, 0, 1)
    recSet(st, 1, t)
    recSet(st, 3, "")
    let files = torrentFiles(t)
    let bufs = vecNew()
    let i = 0
    while i < vecLen(files) {
        let n = fileLength(vecAt(files, i))
        if !wideFitsInt(n) { emit 0 }
        vecPush(bufs, binZeroed(wideInt(n)))
        i += 1
    }
    recSet(st, 2, bufs)
    emit st
}

func storeCustom(t, state, writer, reader) {
    let st = recNew(6)
    recSet(st, 0, 2)
    recSet(st, 1, t)
    recSet(st, 2, state)
    recSet(st, 3, "")
    recSet(st, 4, writer)
    recSet(st, 5, reader)
    emit st
}

func storeState(st) { emit recGet(st, 2) }
func storeTorrent(st) { emit recGet(st, 1) }
func storeError(st) { emit recGet(st, 3) }
func storeMemoryFile(st, fi) { emit vecAt(recGet(st, 2), fi) }

func storeFail(st, message) {
    recSet(st, 3, message)
    emit 0
}

// Writes count bytes of data starting at off to torrent offset pos.
func storeWrite(st, pos, data, off, count) {
    let segs = layoutSegments(recGet(st, 1), pos, count)
    let done = 0
    let i = 0
    while i < vecLen(segs) {
        let sg = vecAt(segs, i)
        if recGet(st, 0) == 1 {
            let f = storeMemoryFile(st, segFile(sg))
            rawCopy(binData(f), wideInt(segOffset(sg)), binData(data), off + segBuffer(sg), segLength(sg))
        } else {
            if !callPtr(recGet(st, 4), st, sg, binData(data), off + segBuffer(sg)) { emit 0 }
        }
        done += segLength(sg)
        i += 1
    }
    if done != count { emit storeFail(st, "store: write out of range") }
    emit 1
}

// Reads count bytes at torrent offset pos, or returns 0.
func storeRead(st, pos, count) {
    let out = binZeroed(count)
    let segs = layoutSegments(recGet(st, 1), pos, count)
    let done = 0
    let i = 0
    while i < vecLen(segs) {
        let sg = vecAt(segs, i)
        if recGet(st, 0) == 1 {
            let f = storeMemoryFile(st, segFile(sg))
            rawCopy(binData(out), segBuffer(sg), binData(f), wideInt(segOffset(sg)), segLength(sg))
        } else {
            if !callPtr(recGet(st, 5), st, sg, binData(out), segBuffer(sg)) { emit 0 }
        }
        done += segLength(sg)
        i += 1
    }
    if done != count { emit storeFail(st, "store: read out of range") }
    emit out
}

func storeWritePiece(st, i, data) {
    let t = recGet(st, 1)
    emit storeWrite(st, torrentPieceOffset(t, i), data, 0, torrentPieceSize(t, i))
}

func storeReadPiece(st, i) {
    let t = recGet(st, 1)
    emit storeRead(st, torrentPieceOffset(t, i), torrentPieceSize(t, i))
}

// Marks every stored piece that verifies. Returns the number found.
func storeRecheck(st, picker) {
    let t = recGet(st, 1)
    let found = 0
    let i = 0
    while i < torrentPieceCount(t) {
        let data = storeReadPiece(st, i)
        if data != 0 && torrentVerifyPiece(t, i, data) {
            pickerMarkHave(picker, i)
            found += 1
        }
        i += 1
    }
    emit found
}
