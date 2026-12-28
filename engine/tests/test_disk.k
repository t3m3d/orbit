import "../core.k"
import "harness.k"
import "k:platform/all"
import "../sha1.k"
import "../bencode.k"
import "../metainfo.k"
import "../wire.k"
import "../pieces.k"
import "../store.k"
import "../platform.k"
import "../disk.k"
import "scratch.k"

func content(n) {
    let b = binZeroed(n)
    let i = 0
    let x = 4321
    while i < n {
        x = bitAnd(x * 75 + 74, 65535)
        binPut(b, i, shr(x, 8))
        i += 1
    }
    emit b
}

// files is a vector of [path, size] records, or 0 for a single file.
func makeTorrent(data, plen, files) {
    let pieces = binNew(20)
    let off = 0
    while off < binLen(data) {
        let n = min(plen, binLen(data) - off)
        binAppendBytes(pieces, sha1Range(data, off, n))
        off += n
    }
    let info = benDict()
    benSet(info, "name", benText("pack"))
    benSet(info, "piece length", benSmall(plen))
    benSet(info, "pieces", benStr(pieces))
    if files == 0 {
        benSet(info, "length", benSmall(binLen(data)))
    } else {
        let list = benList()
        let i = 0
        while i < vecLen(files) {
            let spec = vecAt(files, i)
            let f = benDict()
            benSet(f, "length", benSmall(recGet(spec, 1)))
            let parts = textSplit(recGet(spec, 0), 47)
            let path = benList()
            let k = 0
            while k < vecLen(parts) {
                benPush(path, benText(vecAt(parts, k)))
                k += 1
            }
            benSet(f, "path", path)
            benPush(list, f)
            i += 1
        }
        benSet(info, "files", list)
    }
    emit resultValue(torrentParseInfo(benEncode(info)))
}

func spec(path, size) {
    let r = recNew(2)
    recSet(r, 0, path)
    recSet(r, 1, size)
    emit r
}

func writeAll(st, data) {
    let t = storeTorrent(st)
    let i = 0
    while i < torrentPieceCount(t) {
        let off = wideInt(torrentPieceOffset(t, i))
        if !storeWritePiece(st, i, binSlice(data, off, torrentPieceSize(t, i))) { emit 0 }
        i += 1
    }
    emit 1
}

func linkTo(target, link) { shellRun(textCat3(textCat("ln -s ", target), " ", link)) emit 0 }

func testSingle(s, dir) {
    let data = content(70000)
    let t = makeTorrent(data, 16384, 0)
    let root = scratchJoin(dir, "single")
    checkErr(s, "relative root", storeDisk(t, "relative", 0), "absolute")
    let r = storeDisk(t, root, 0)
    checkOk(s, "open", r)
    let st = resultValue(r)
    check(s, "read before write fails", storeReadPiece(st, 0) == 0)
    check(s, "write all", writeAll(st, data))
    check(s, "read back", binEqual(storeRead(st, wideZero(), binLen(data)), data))
    check(s, "file contents", binEqual(resultValue(platReadFile(scratchJoin(root, "pack"), 100000)), data))
    check(s, "sync", diskSync(st))
    let p = pickerNew(t)
    checkInt(s, "recheck", storeRecheck(st, p), torrentPieceCount(t))
    check(s, "resume valid", diskResumeValid(st, p))
    diskClose(st)
    checkErr(s, "no overwrite", storeDisk(t, root, 0), "already exists")
    r = storeDisk(t, root, 1)
    checkOk(s, "reuse", r)
    st = resultValue(r)
    check(s, "reused resume valid", diskResumeValid(st, p))
    let fd = platOpenExisting(scratchJoin(root, "pack"))
    let bad = binFromText("XXXX")
    platPwrite(fd, binData(bad), 0, 4, wideZero())
    check(s, "corrupt resume rejected", !diskResumeValid(st, p))
    platPwrite(fd, binData(data), 0, 4, wideZero())
    check(s, "repaired resume valid", diskResumeValid(st, p))
    platTruncate(fd, wide(100))
    platClose(fd)
    check(s, "truncated resume rejected", !diskResumeValid(st, p))
    check(s, "short read fails", storeReadPiece(st, 0) == 0)
    check(s, "short read error", textFind(storeError(st), "shorter", 0) >= 0)
    checkOk(s, "delete", diskDelete(st))
    checkInt(s, "file deleted", platKind(scratchJoin(root, "pack")), 0)
    checkInt(s, "root kept", platKind(root), 2)
    emit 0
}

func testMulti(s, dir) {
    let data = content(50000)
    let files = vecNew()
    vecPush(files, spec("a.bin", 10000))
    vecPush(files, spec("sub/deep/b.bin", 30000))
    vecPush(files, spec("empty", 0))
    vecPush(files, spec("c.bin", 10000))
    let t = makeTorrent(data, 16384, files)
    let root = scratchJoin(dir, "multi")
    let st = resultValue(storeDisk(t, root, 0))
    check(s, "multi write", writeAll(st, data))
    check(s, "multi read", binEqual(storeRead(st, wideZero(), 50000), data))
    check(s, "nested file", binEqual(resultValue(platReadFile(scratchJoin(root, "pack/sub/deep/b.bin"), 100000)), binSlice(data, 10000, 30000)))
    let p = pickerNew(t)
    check(s, "empty files", diskCreateEmpty(st, p))
    checkInt(s, "empty file exists", platKind(scratchJoin(root, "pack/empty")), 1)
    platWriteFile(scratchJoin(root, "pack/keep"), binFromText("mine"), 384)
    checkOk(s, "multi delete", diskDelete(st))
    checkInt(s, "nested removed", platKind(scratchJoin(root, "pack/sub")), 0)
    checkInt(s, "unrelated file kept", platKind(scratchJoin(root, "pack/keep")), 1)
    emit 0
}

func testSafety(s, dir) {
    let data = content(20000)
    let files = vecNew()
    vecPush(files, spec("sub/a", 20000))
    let t = makeTorrent(data, 16384, files)
    let outside = scratchJoin(dir, "outside")
    platMkdir(outside, 448)

    let root = scratchJoin(dir, "linkdir")
    platMkdirAll(scratchJoin(root, "pack"), 448)
    linkTo(outside, scratchJoin(root, "pack/sub"))
    checkErr(s, "symlinked folder", storeDisk(t, root, 1), "unsafe folder")

    root = scratchJoin(dir, "linkfile")
    platMkdirAll(scratchJoin(root, "pack/sub"), 448)
    linkTo(scratchJoin(outside, "target"), scratchJoin(root, "pack/sub/a"))
    checkErr(s, "symlinked file", storeDisk(t, root, 1), "not a regular file")

    root = scratchJoin(dir, "late")
    let st = resultValue(storeDisk(t, root, 0))
    platMkdir(scratchJoin(root, "pack"), 448)
    linkTo(outside, scratchJoin(root, "pack/sub"))
    check(s, "late symlinked folder", !writeAll(st, data))
    checkInt(s, "nothing written outside", vecLen(platList(outside)), 0)

    root = scratchJoin(dir, "race")
    st = resultValue(storeDisk(t, root, 0))
    platMkdirAll(scratchJoin(root, "pack/sub"), 448)
    platWriteFile(scratchJoin(root, "pack/sub/a"), binFromText("user"), 384)
    check(s, "file that appeared later", !writeAll(st, data))
    diskDelete(st)
    checkText(s, "user file untouched", binText(resultValue(platReadFile(scratchJoin(root, "pack/sub/a"), 100))), "user")
    emit 0
}

func testMany(s, dir) {
    let files = vecNew()
    let i = 0
    while i < 80 {
        vecPush(files, spec(textCat("f", toStr(i)), 100))
        i += 1
    }
    let data = content(8000)
    let t = makeTorrent(data, 4096, files)
    let st = resultValue(storeDisk(t, scratchJoin(dir, "many"), 0))
    check(s, "many write", writeAll(st, data))
    check(s, "open files bounded", vecLen(recGet(storeState(st), 2)) <= diskMaxOpen())
    check(s, "many read", binEqual(storeRead(st, wideZero(), 8000), data))
    diskClose(st)
    checkInt(s, "all closed", vecLen(recGet(storeState(st), 2)), 0)
    emit 0
}

just run {
    platInit()
    let s = suiteNew("disk")
    let dir = scratchDir()
    testSingle(s, dir)
    testMulti(s, dir)
    testSafety(s, dir)
    testMany(s, dir)
    scratchRemove(dir)
    suiteDone(s)
}
