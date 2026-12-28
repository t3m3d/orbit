import "../core.k"
import "harness.k"
import "../sha1.k"
import "../bencode.k"
import "../metainfo.k"
import "../magnet.k"

func piecesFor(data, plen) {
    let out = binNew(20)
    let off = 0
    while off < binLen(data) {
        let n = plen
        if off + n > binLen(data) { n = binLen(data) - off }
        binAppendBytes(out, sha1Range(data, off, n))
        off += n
    }
    emit out
}

func singleInfo(data, plen) {
    let info = benDict()
    benSet(info, "length", benSmall(binLen(data)))
    benSet(info, "name", benText("sample.bin"))
    benSet(info, "piece length", benSmall(plen))
    benSet(info, "pieces", benStr(piecesFor(data, plen)))
    emit info
}

func wrap(info) {
    let root = benDict()
    benSet(root, "announce", benText("http://127.0.0.1:8000/announce"))
    benSet(root, "info", info)
    emit root
}

func parseInfo(info) { emit torrentParse(benEncode(wrap(info))) }

func fileEntry(length, a, b) {
    let path = benPush(benList(), benText(a))
    if !textEmpty(b) { benPush(path, benText(b)) }
    let f = benDict()
    benSet(f, "length", benSmall(length))
    benSet(f, "path", path)
    emit f
}

func multiInfo(data, files) {
    let info = benDict()
    benSet(info, "files", files)
    benSet(info, "name", benText("bundle"))
    benSet(info, "piece length", benSmall(1024))
    benSet(info, "pieces", benStr(piecesFor(data, 1024)))
    emit info
}

func testSingle(s) {
    let data = patternBytes(2500, 3)
    let info = singleInfo(data, 1024)
    let root = wrap(info)
    benSet(root, "comment", benText("hello"))
    benSet(root, "created by", benText("tests"))
    benSet(root, "creation date", benSmall(1700000000))
    let tiers = benList()
    benPush(tiers, benPush(benPush(benList(), benText("udp://127.0.0.1:6969/announce")), benText("ftp://ignored")))
    benPush(tiers, benPush(benList(), benText("http://127.0.0.1:8000/announce")))
    benSet(root, "announce-list", tiers)
    let r = torrentParse(benEncode(root))
    if !checkOk(s, "single file", r) { emit 0 }
    let t = resultValue(r)
    checkText(s, "name", torrentName(t), "sample.bin")
    checkInt(s, "piece length", torrentPieceLength(t), 1024)
    checkInt(s, "piece count", torrentPieceCount(t), 3)
    checkWide(s, "total", torrentTotal(t), lit("#2500"))
    check(s, "not multi", !torrentMultiFile(t))
    check(s, "not private", !torrentPrivate(t))
    checkText(s, "comment", torrentComment(t), "hello")
    checkText(s, "created by", torrentCreatedBy(t), "tests")
    checkWide(s, "created at", torrentCreatedAt(t), lit("#1700000000"))
    check(s, "info hash", binEqual(torrentInfoHash(t), sha1(benEncode(info))))
    checkInt(s, "hash hex length", len(torrentInfoHashHex(t)), 40)
    checkInt(s, "tracker count", vecLen(torrentTrackers(t)), 2)
    checkText(s, "first tracker", vecAt(torrentTrackers(t), 0), "udp://127.0.0.1:6969/announce")
    checkInt(s, "last piece size", torrentPieceSize(t, 2), 452)
    checkWide(s, "piece offset", torrentPieceOffset(t, 2), lit("#2048"))
    check(s, "verify piece", torrentVerifyPiece(t, 2, binSlice(data, 2048, 452)))
    check(s, "reject bad piece", !torrentVerifyPiece(t, 1, binSlice(data, 1, 1024)))
    check(s, "reject short piece", !torrentVerifyPiece(t, 0, binSlice(data, 0, 10)))
    check(s, "reject bad index", !torrentVerifyPiece(t, 3, binSlice(data, 0, 1024)))
    check(s, "piece hash", binEqual(torrentPieceHash(t, 0), sha1Range(data, 0, 1024)))
    let f = vecAt(torrentFiles(t), 0)
    checkText(s, "file path", filePath(f), "sample.bin")
    checkWide(s, "file length", fileLength(f), lit("#2500"))
    checkWide(s, "file offset", fileOffset(f), lit("#0"))

    let again = torrentParse(torrentEncode(t))
    if checkOk(s, "re-encoded", again) {
        let t2 = resultValue(again)
        check(s, "same hash", binEqual(torrentInfoHash(t), torrentInfoHash(t2)))
        checkInt(s, "same trackers", vecLen(torrentTrackers(t2)), 2)
    }
    let bare = torrentParseInfo(torrentInfoBytes(t))
    if checkOk(s, "bare info", bare) {
        check(s, "bare info hash", binEqual(torrentInfoHash(t), torrentInfoHash(resultValue(bare))))
    }
    emit 0
}

func testMulti(s) {
    let data = patternBytes(3000, 9)
    let files = benList()
    benPush(files, fileEntry(1000, "docs", "a.txt"))
    benPush(files, fileEntry(0, "empty", ""))
    benPush(files, fileEntry(2000, "b.bin", ""))
    let info = multiInfo(data, files)
    benSet(info, "private", benSmall(1))
    let r = parseInfo(info)
    if !checkOk(s, "multi file", r) { emit 0 }
    let t = resultValue(r)
    check(s, "multi", torrentMultiFile(t))
    check(s, "private", torrentPrivate(t))
    let fs = torrentFiles(t)
    checkInt(s, "file count", vecLen(fs), 3)
    checkText(s, "nested path", filePath(vecAt(fs, 0)), "docs/a.txt")
    checkWide(s, "third offset", fileOffset(vecAt(fs, 2)), lit("#1000"))
    checkWide(s, "multi total", torrentTotal(t), lit("#3000"))

    let big = benDict()
    benSet(big, "length", benInt(wideOf(lit("#10737418240"))))
    benSet(big, "name", benText("big.iso"))
    benSet(big, "piece length", benSmall(16777216))
    benSet(big, "pieces", benStr(binZeroed(640 * 20)))
    r = parseInfo(big)
    if checkOk(s, "10 GiB torrent", r) {
        let bt = resultValue(r)
        checkWide(s, "big total", torrentTotal(bt), lit("#10737418240"))
        checkWide(s, "big offset", torrentPieceOffset(bt, 639), lit("#10720641024"))
        checkInt(s, "big piece", torrentPieceSize(bt, 639), 16777216)
    }
    emit 0
}

func testRejects(s) {
    let data = patternBytes(100, 1)
    checkErr(s, "not bencode", torrentParse(binFromText("hello")), "bencode")
    checkErr(s, "list root", torrentParse(binFromText("le")), "root is not a dict")
    checkErr(s, "no info", torrentParse(binFromText("de")), "missing info")
    checkErr(s, "bare list", torrentParseInfo(binFromText("le")), "info is not a dict")

    let info = benDict()
    benSet(info, "meta version", benSmall(2))
    checkErr(s, "v2 only", parseInfo(info), "v2-only")
    checkErr(s, "no pieces", parseInfo(benDict()), "missing pieces")

    info = singleInfo(data, 64)
    benSet(info, "pieces", benStr(binZeroed(21)))
    checkErr(s, "bad pieces", parseInfo(info), "bad pieces length")
    info = singleInfo(data, 64)
    benSet(info, "piece length", benSmall(0))
    checkErr(s, "zero piece length", parseInfo(info), "bad piece length")
    info = singleInfo(data, 64)
    benSet(info, "piece length", benText("x"))
    checkErr(s, "text piece length", parseInfo(info), "missing piece length")
    info = singleInfo(data, 64)
    benSet(info, "name", benText(".."))
    checkErr(s, "dotdot name", parseInfo(info), "unsafe name")
    info = singleInfo(data, 64)
    benSet(info, "name", benText("a/b"))
    checkErr(s, "slash name", parseInfo(info), "unsafe name")
    info = singleInfo(data, 64)
    benSet(info, "name", benStr(binFromHex("6100")))
    checkErr(s, "nul name", parseInfo(info), "unsafe name")
    info = singleInfo(data, 64)
    benSet(info, "name", benSmall(1))
    checkErr(s, "int name", parseInfo(info), "missing name")
    info = singleInfo(data, 64)
    benSet(info, "length", benSmall(-1))
    checkErr(s, "negative length", parseInfo(info), "bad length")
    info = singleInfo(data, 64)
    benSet(info, "length", benSmall(0))
    checkErr(s, "empty", parseInfo(info), "empty content")
    info = singleInfo(data, 64)
    benSet(info, "length", benSmall(1000))
    checkErr(s, "count mismatch", parseInfo(info), "piece count mismatch")
    info = singleInfo(data, 64)
    benSet(info, "files", benList())
    checkErr(s, "both", parseInfo(info), "both length and files")

    let d = patternBytes(2048, 2)
    checkErr(s, "empty files", parseInfo(multiInfo(d, benList())), "bad file list")
    checkErr(s, "traversal", parseInfo(multiInfo(d, benPush(benList(), fileEntry(2048, "..", "x")))), "unsafe file path")
    checkErr(s, "backslash", parseInfo(multiInfo(d, benPush(benList(), fileEntry(2048, "a\\b", "")))), "unsafe file path")
    checkErr(s, "bad entry", parseInfo(multiInfo(d, benPush(benList(), benSmall(1)))), "bad file entry")
    checkErr(s, "bad file length", parseInfo(multiInfo(d, benPush(benList(), fileEntry(-5, "a", "")))), "bad file length")
    let nopath = benSet(benDict(), "length", benSmall(2048))
    checkErr(s, "no path", parseInfo(multiInfo(d, benPush(benList(), nopath))), "bad file path")
    let dup = benPush(benPush(benList(), fileEntry(1024, "a", "")), fileEntry(1024, "a", ""))
    checkErr(s, "duplicate", parseInfo(multiInfo(d, dup)), "duplicate file path")
    let clash = benPush(benPush(benList(), fileEntry(1024, "a", "b")), fileEntry(1024, "a", ""))
    checkErr(s, "file as dir", parseInfo(multiInfo(d, clash)), "duplicate file path")
    emit 0
}

func testLenientInfo(s) {
    // An info dict with unsorted keys keeps the hash of its original bytes.
    let raw = binFromText("d4:name1:x6:lengthi4e12:piece lengthi4e6:pieces20:")
    binAppendBytes(raw, sha1Text("abcd"))
    binAppend(raw, 101)
    checkErr(s, "fixture is unsorted", benDecode(raw), "out of order")
    let file = binFromText("d4:info")
    binAppendBytes(file, raw)
    binAppend(file, 101)
    let r = torrentParse(file)
    if checkOk(s, "unsorted info", r) {
        check(s, "original bytes hashed", binEqual(torrentInfoHash(resultValue(r)), sha1(raw)))
    }
    emit 0
}

func testSort(s) {
    let v = vecNew()
    let i = 0
    while i < 257 {
        vecPush(v, textCat("p", toStr((i * 97) % 257)))
        i += 1
    }
    textSort(v)
    let ok = 1
    i = 1
    while i < 257 {
        if textCompare(vecAt(v, i - 1), vecAt(v, i)) >= 0 { ok = 0 }
        i += 1
    }
    check(s, "merge sort", ok)
    check(s, "sorted has", textSortedHas(v, "p100"))
    check(s, "sorted lacks", !textSortedHas(v, "q"))
    emit 0
}

func testMagnet(s) {
    let hex = "000102030405060708090a0b0c0d0e0f10111213"
    let link = `magnet:?xt=urn:btih:{hex}&dn=My+File%21&tr=http%3A%2F%2F127.0.0.1%3A8000%2Fannounce&tr=udp://127.0.0.1:6969&tr=udp://127.0.0.1:6969&x.pe=127.0.0.1:6881&xl=12345`
    check(s, "is magnet", isMagnet(link))
    let r = magnetParse(link)
    if checkOk(s, "magnet", r) {
        let m = resultValue(r)
        checkText(s, "magnet hash", magnetInfoHashHex(m), hex)
        checkText(s, "magnet name", magnetName(m), "My File!")
        checkInt(s, "magnet trackers", vecLen(magnetTrackers(m)), 2)
        checkText(s, "magnet tracker", vecAt(magnetTrackers(m), 0), "http://127.0.0.1:8000/announce")
        checkText(s, "magnet peer", vecAt(magnetPeers(m), 0), "127.0.0.1:6881")
        checkWide(s, "magnet size", magnetSize(m), lit("#12345"))
        let built = magnetBuild(magnetInfoHash(m), magnetName(m), magnetTrackers(m))
        let back = magnetParse(built)
        if checkOk(s, "magnet round trip", back) {
            let m2 = resultValue(back)
            checkText(s, "round trip name", magnetName(m2), "My File!")
            checkInt(s, "round trip trackers", vecLen(magnetTrackers(m2)), 2)
        }
    }
    r = magnetParse("  MAGNET:?xt=urn:btih:AAAQEAYEAUDAOCAJBIFQYDIOB4IBCEQT  ")
    if checkOk(s, "base32 magnet", r) { checkText(s, "base32 magnet hash", magnetInfoHashHex(resultValue(r)), hex) }
    r = magnetParse(`magnet:?xt=urn:btmh:1220abcd&xt.1=urn:btih:{textUpper(hex)}#frag`)
    if checkOk(s, "hybrid magnet", r) { checkText(s, "hybrid hash", magnetInfoHashHex(resultValue(r)), hex) }
    checkErr(s, "not magnet", magnetParse("http://x"), "not a magnet")
    checkErr(s, "no hash", magnetParse("magnet:?dn=x"), "missing info hash")
    checkErr(s, "v2 magnet", magnetParse("magnet:?xt=urn:btmh:1220abcd"), "v2-only")
    checkErr(s, "bad hash", magnetParse("magnet:?xt=urn:btih:abc"), "bad info hash")
    checkErr(s, "bad escape", magnetParse(`magnet:?xt=urn:btih:{hex}&dn=%zz`), "bad escape")
    checkErr(s, "short escape", magnetParse(`magnet:?xt=urn:btih:{hex}&dn=%4`), "bad escape")
    checkErr(s, "nul escape", magnetParse(`magnet:?xt=urn:btih:{hex}&dn=%00`), "NUL")
    checkErr(s, "conflict", magnetParse(`magnet:?xt=urn:btih:{hex}&xt=urn:btih:ffffffffffffffffffffffffffffffffffffffff`), "conflicting")
    checkText(s, "url encode", urlEncode("a b/c~"), "a%20b%2Fc~")
    checkText(s, "url decode", urlDecode("a%20b+c"), "a b c")
    checkHex(s, "binary escape", urlDecodeBytes("%00%FF+", 0), "00ff2b")
    let t = resultValue(parseInfo(singleInfo(patternBytes(10, 0), 16)))
    r = magnetParse(torrentMagnet(t))
    if checkOk(s, "torrent magnet", r) {
        check(s, "torrent magnet hash", binEqual(magnetInfoHash(resultValue(r)), torrentInfoHash(t)))
    }
    let root = wrap(singleInfo(patternBytes(10, 0), 16))
    let tier = benList()
    let k = 0
    while k < 100 {
        benPush(tier, benText(textCat3("http://127.0.0.1/announce?", toStr(k), "/a/b/c/d/e/f/g/h/i/j/k/l/m/n/o/p/q/r/s/t/u/v/w/x/y/z/a/b/c/d/e/f/g/h/i/j/k/l/m/n/o/p/q/r/s/t/u/v/w/x/y/z/a/b/c/d/e/f/g/h/i/j/k/l/m/n/o/p/q/r/s/t/u/v/w/x/y/z")))
        k += 1
    }
    benSet(root, "announce-list", benPush(benList(), tier))
    let many = resultValue(torrentParse(benEncode(root)))
    checkInt(s, "tracker cap", vecLen(torrentTrackers(many)), torrentMaxTrackers())
    let link = torrentMagnet(many)
    check(s, "magnet within limit", len(link) <= magnetMaxLength())
    r = magnetParse(link)
    if checkOk(s, "long magnet parses", r) {
        let got = vecLen(magnetTrackers(resultValue(r)))
        check(s, "some trackers kept", got > 0 && got < torrentMaxTrackers())
    }
    emit 0
}

just run {
    let s = suiteNew("metainfo")
    testSingle(s)
    testMulti(s)
    testRejects(s)
    testLenientInfo(s)
    testSort(s)
    testMagnet(s)
    suiteDone(s)
}
