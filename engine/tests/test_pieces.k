import "../core.k"
import "harness.k"
import "../sha1.k"
import "../bencode.k"
import "../metainfo.k"
import "../wire.k"
import "../pieces.k"

func content(n) {
    let b = binZeroed(n)
    let i = 0
    let x = 12345
    while i < n {
        x = bitAnd(x * 75 + 74, 65535)
        binPut(b, i, shr(x, 8))
        i += 1
    }
    emit b
}

func makeTorrent(data, plen, sizes) {
    let pieces = binNew(20)
    let off = 0
    while off < binLen(data) {
        let n = min(plen, binLen(data) - off)
        binAppendBytes(pieces, sha1Range(data, off, n))
        off += n
    }
    let info = benDict()
    benSet(info, "name", benText("t"))
    benSet(info, "piece length", benSmall(plen))
    benSet(info, "pieces", benStr(pieces))
    if sizes == 0 {
        benSet(info, "length", benSmall(binLen(data)))
    } else {
        let files = benList()
        let i = 0
        while i < vecLen(sizes) {
            let f = benDict()
            benSet(f, "length", benSmall(vecAt(sizes, i)))
            benSet(f, "path", benPush(benList(), benText(textCat("f", toStr(i)))))
            benPush(files, f)
            i += 1
        }
        benSet(info, "files", files)
    }
    emit resultValue(torrentParseInfo(benEncode(info)))
}

func sizes3(a, b, c) { emit vecPush(vecPush(vecPush(vecNew(), a), b), c) }

func feed(p, data, r) {
    let off = wideInt(torrentPieceOffset(pickerTorrent(p), reqIndex(r))) + reqBegin(r)
    emit pickerAccept(p, reqIndex(r), reqBegin(r), binSlice(data, off, reqLength(r)))
}

func testDownload(s) {
    let data = content(100000)
    let t = makeTorrent(data, 32768, 0)
    let p = pickerNew(t)
    let all = bitfieldFill(torrentPieceCount(t))
    pickerPeerBits(p, all, 1)
    checkInt(s, "availability", pickerAvail(p, 0), 1)
    check(s, "useful", pickerPeerUseful(p, all))
    check(s, "not complete", !pickerComplete(p))
    let verified = 0
    let r = pickerNext(p, all)
    while r != 0 {
        let res = feed(p, data, r)
        if res == 2 {
            let i = reqIndex(r)
            let off = wideInt(torrentPieceOffset(t, i))
            check(s, "assembled", binEqual(pickerPieceData(p, i), binSlice(data, off, torrentPieceSize(t, i))))
            pickerMarkHave(p, i)
            verified += 1
        }
        r = pickerNext(p, all)
    }
    checkInt(s, "all pieces", verified, 4)
    check(s, "complete", pickerComplete(p))
    checkWide(s, "done bytes", pickerDoneBytes(p), lit("#100000"))
    checkWide(s, "left", pickerLeftBytes(p), lit("#0"))
    check(s, "no longer useful", !pickerPeerUseful(p, all))
    pickerMarkHave(p, 0)
    checkInt(s, "mark twice", pickerHaveCount(p), 4)
    emit 0
}

func testRequests(s) {
    let data = content(65536)
    let t = makeTorrent(data, 32768, 0)
    let p = pickerNew(t)
    let only1 = bitfieldNew(2)
    bitfieldSet(only1, 1)
    let r1 = pickerNext(p, only1)
    check(s, "respects peer bits", reqIndex(r1) == 1 && reqBegin(r1) == 0 && reqLength(r1) == 16384)
    let r2 = pickerNext(p, only1)
    checkInt(s, "second block", reqBegin(r2), 16384)
    check(s, "nothing left", pickerNext(p, only1) == 0)
    pickerRelease(p, r1)
    let r3 = pickerNext(p, only1)
    checkInt(s, "released block reused", reqBegin(r3), 0)
    checkInt(s, "unaligned", pickerAccept(p, 1, 5, binZeroed(16384)), 0)
    checkInt(s, "wrong length", pickerAccept(p, 1, 0, binZeroed(10)), 0)
    checkInt(s, "inactive", pickerAccept(p, 0, 0, binZeroed(16384)), 0)
    checkInt(s, "past end", pickerAccept(p, 1, 32768, binZeroed(16384)), 0)
    checkInt(s, "store", pickerAccept(p, 1, 0, binZeroed(16384)), 1)
    checkInt(s, "duplicate", pickerAccept(p, 1, 0, binZeroed(16384)), 0)
    checkInt(s, "bad hash", pickerAccept(p, 1, 16384, binZeroed(16384)), -1)
    checkInt(s, "dropped", vecLen(pickerActive(p)), 0)
    check(s, "no data after drop", pickerPieceData(p, 1) == 0)
    check(s, "retry", pickerNext(p, only1) != 0)

    let q = pickerNew(t)
    pickerSetMaxActive(q, 1)
    let all = bitfieldFill(2)
    pickerNext(q, all)
    pickerNext(q, all)
    check(s, "active limit", pickerNext(q, all) == 0)
    emit 0
}

func testRarest(s) {
    let data = content(8192)
    let t = makeTorrent(data, 1024, 0)
    let p = pickerNew(t)
    let all = bitfieldFill(8)
    pickerPeerBits(p, all, 3)
    pickerAvailAdd(p, 5, -2)
    checkInt(s, "rarest", reqIndex(pickerNext(p, all)), 5)
    pickerPeerBits(p, all, -10)
    checkInt(s, "floor", pickerAvail(p, 0), 0)
    emit 0
}

func testSelection(s) {
    let data = content(4096)
    let t = makeTorrent(data, 1024, sizes3(1500, 0, 2596))
    let p = pickerNew(t)
    pickerSelectFiles(p, vecPush(vecNew(), 0))
    checkInt(s, "wanted for first", pickerWantedCount(p), 2)
    check(s, "selected flags", pickerFileSelected(p, 0) && !pickerFileSelected(p, 2))
    checkWide(s, "wanted bytes", pickerWantedBytes(p), lit("#2048"))
    pickerMarkHave(p, 1)
    checkWide(s, "file 0 done", pickerFileDone(p, 0), lit("#476"))
    checkWide(s, "file 1 done", pickerFileDone(p, 1), lit("#0"))
    checkWide(s, "file 2 done", pickerFileDone(p, 2), lit("#548"))
    pickerMarkHave(p, 0)
    check(s, "selection complete", pickerComplete(p))
    pickerSelectFiles(p, vecPush(vecPush(vecNew(), 2), 99))
    check(s, "reselect", !pickerComplete(p) && pickerWants(p, 3))
    let r = pickerNext(p, bitfieldFill(4))
    check(s, "next from selection", reqIndex(r) >= 2)
    pickerSelectFiles(p, vecPush(vecNew(), 0))
    checkInt(s, "deselected active dropped", vecLen(pickerActive(p)), 0)
    emit 0
}

func testLayout(s) {
    let data = content(4096)
    let t = makeTorrent(data, 1024, sizes3(1500, 0, 2596))
    let segs = layoutPiece(t, 1)
    checkInt(s, "two segments", vecLen(segs), 2)
    let a = vecAt(segs, 0)
    let b = vecAt(segs, 1)
    check(s, "first segment", segFile(a) == 0 && segBuffer(a) == 0 && segLength(a) == 476)
    checkWide(s, "first offset", segOffset(a), lit("#1024"))
    check(s, "second segment", segFile(b) == 2 && segBuffer(b) == 476 && segLength(b) == 548)
    checkWide(s, "second offset", segOffset(b), lit("#0"))
    checkInt(s, "boundary file", layoutFileAt(t, wide(1500)), 2)
    checkInt(s, "start file", layoutFileAt(t, wideZero()), 0)
    checkText(s, "multi path", layoutPath(t, "/dl", 2), "/dl/t/f2")
    let single = makeTorrent(data, 1024, 0)
    checkText(s, "single path", layoutPath(single, "/dl/", 0), "/dl/t")
    emit 0
}

func testResume(s) {
    let data = content(4096)
    let t = makeTorrent(data, 1024, sizes3(2048, 1024, 1024))
    let p = pickerNew(t)
    pickerSelectFiles(p, vecPush(vecPush(vecNew(), 0), 2))
    pickerMarkHave(p, 1)
    let blob = resumeEncode(p, wide(11), wide(1024))
    let q = pickerNew(t)
    let r = resumeApply(q, blob)
    if checkOk(s, "resume", r) {
        checkWide(s, "uploaded", recGet(resultValue(r), 0), lit("#11"))
        checkWide(s, "downloaded", recGet(resultValue(r), 1), lit("#1024"))
        check(s, "have restored", pickerHas(q, 1) && !pickerHas(q, 0))
        check(s, "selection restored", pickerFileSelected(q, 2) && !pickerFileSelected(q, 1))
    }
    let other = pickerNew(makeTorrent(content(2048), 1024, 0))
    checkErr(s, "mismatch", resumeApply(other, blob), "mismatch")
    checkErr(s, "version", resumeApply(q, binFromText("de")), "version")
    let d = resultValue(benDecode(blob))
    benSet(d, "have", benStr(binZeroed(3)))
    checkErr(s, "bitfield", resumeApply(q, benEncode(d)), "bitfield")
    d = resultValue(benDecode(blob))
    benSet(d, "files", benStr(binZeroed(1)))
    checkErr(s, "files", resumeApply(q, benEncode(d)), "file selection")
    emit 0
}

just run {
    let s = suiteNew("pieces")
    testDownload(s)
    testRequests(s)
    testRarest(s)
    testSelection(s)
    testLayout(s)
    testResume(s)
    suiteDone(s)
}
