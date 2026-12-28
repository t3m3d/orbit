import "../core.k"
import "harness.k"
import "k:platform/all"
import "../sha1.k"
import "../sha256.k"
import "../bencode.k"
import "../metainfo.k"
import "../magnet.k"
import "../wire.k"
import "../extension.k"
import "../tracker.k"
import "../pex.k"
import "../pieces.k"
import "../store.k"
import "../json.k"
import "../settings.k"
import "../session.k"
import "../platform.k"
import "../disk.k"
import "../persist.k"
import "scratch.k"

func makeTorrent(data, plen, name) {
    let pieces = binNew(20)
    let off = 0
    while off < binLen(data) {
        let n = min(plen, binLen(data) - off)
        binAppendBytes(pieces, sha1Range(data, off, n))
        off += n
    }
    let info = benDict()
    benSet(info, "name", benText(name))
    benSet(info, "piece length", benSmall(plen))
    benSet(info, "pieces", benStr(pieces))
    benSet(info, "length", benSmall(binLen(data)))
    let root = benDict()
    benSet(root, "info", info)
    benSet(root, "announce", benText("http://127.0.0.1:1/announce"))
    emit resultValue(torrentParse(benEncode(root)))
}

func newSession() {
    emit sessionNew(peerIdFrom(patternBytes(12, 1)), prefsNetworkPlan(prefsNew("/dl")))
}

func testSettings(s, dir) {
    let data = scratchJoin(dir, "state/Orbit")
    let r = persistLoadPrefs(data, "/dl/Orbit")
    checkOk(s, "fresh settings", r)
    let p = resultValue(r)
    checkText(s, "fresh is offline", prefsEffectiveMode(p), "offline")
    checkInt(s, "state dir created", platKind(data), 2)
    prefsSetMode(p, "download_only", 1)
    cfgSetInt(p, "download_limit_kib", 512)
    checkOk(s, "save settings", persistSavePrefs(data, p))
    let q = resultValue(persistLoadPrefs(data, "/dl/Orbit"))
    checkText(s, "mode restored", prefsEffectiveMode(q), "download_only")
    checkInt(s, "limit restored", cfgInt(q, "download_limit_kib"), 512)

    let pols = policiesNew()
    jsnSet(pols, "abc", policyFromPrefs(p, wide(100)))
    checkOk(s, "save policies", persistSavePolicies(data, pols))
    let back = resultValue(persistLoadPolicies(data))
    checkWide(s, "policy restored", cfgWide(jsnGet(back, "abc"), "added_at_unix"), lit("#100"))

    platRename(prefsPath(data), scratchJoin(data, ".settings.json.1.2.bak"))
    q = resultValue(persistLoadPrefs(data, "/dl/Orbit"))
    checkInt(s, "backup recovered", cfgInt(q, "download_limit_kib"), 512)

    platWriteFile(prefsPath(data), binFromText("{oops"), 384)
    checkErr(s, "corrupt settings", persistLoadPrefs(data, "/dl/Orbit"), "failed to parse JSON")
    platWriteFile(policiesPath(data), binFromText("[]"), 384)
    checkErr(s, "corrupt policies", persistLoadPolicies(data), "policy map")

    let lock = persistLock(data)
    checkOk(s, "lock", lock)
    checkErr(s, "second lock", persistLock(data), "already running")
    platClose(resultValue(lock))
    lock = persistLock(data)
    checkOk(s, "relock", lock)
    platClose(resultValue(lock))

    check(s, "data dir", pathIsAbsolute(persistDataDir()))
    check(s, "download dir", textEnds(persistDownloadDir(), "/Orbit"))
    emit 0
}

func testPreflight(s, dir) {
    checkOk(s, "existing folder", persistPreflight(dir, wide(1)))
    checkOk(s, "missing folder", persistPreflight(scratchJoin(dir, "a/b/c"), wide(1)))
    checkErr(s, "too big", persistPreflight(dir, wideMax()), "Not enough free space")
    checkErr(s, "relative", persistPreflight("rel", wide(1)), "absolute")
    let f = scratchJoin(dir, "file")
    platWriteFile(f, binFromText("x"), 384)
    checkErr(s, "file", persistPreflight(f, wide(1)), "points to a file")
    emit 0
}

func testSource(s, dir) {
    let src = scratchJoin(dir, "thing.TORRENT")
    platWriteFile(src, binFromText("meta"), 384)
    checkText(s, "source path", persistSourcePath(src), src)
    checkText(s, "not a torrent", persistSourcePath(scratchJoin(dir, "file")), "")
    checkText(s, "missing source", persistSourcePath(scratchJoin(dir, "no.torrent")), "")
    let pol = policyNew()
    cfgSetText(pol, "source_torrent", src)
    cfgSetText(pol, "source_torrent_sha256", resultValue(persistFingerprint(src)))
    platWriteFile(src, binFromText("changed"), 384)
    checkErr(s, "changed source kept", persistDeleteSource(pol), "changed")
    checkInt(s, "still there", platKind(src), 1)
    platWriteFile(src, binFromText("meta"), 384)
    let r = persistDeleteSource(pol)
    checkInt(s, "deleted", resultValue(r), 1)
    checkInt(s, "gone", platKind(src), 0)
    check(s, "flagged", cfgBool(pol, "source_deleted"))
    r = persistDeleteSource(pol)
    checkInt(s, "already gone", resultValue(r), 0)
    emit 0
}

func testSession(s, dir) {
    let db = scratchJoin(dir, "session")
    let empty = resultValue(sessionDbLoad(db))
    checkInt(s, "empty db", vecLen(sessionDbEntries(empty)), 0)

    let data = patternBytes(65536, 3)
    let t = makeTorrent(data, 16384, "blob")
    let folder = scratchJoin(dir, "out")
    let sess = newSession()
    let st = resultValue(storeDiskAt(t, folder, 0, 1))
    let x = resultValue(sessionAddTorrent(sess, t, st))
    storeWritePiece(st, 0, binSlice(data, 0, 16384))
    pickerMarkHave(xferPicker(x), 0)
    xferPause(x)
    let m = resultValue(magnetParse(magnetBuild(patternBytes(20, 9), "mag", vecPush(vecNew(), "udp://127.0.0.1:2/announce"))))
    let y = resultValue(sessionAddMagnet(sess, m))
    let entries = vecNew()
    vecPush(entries, entryFromXfer(x, folder, 100, 50))
    vecPush(entries, entryFromXfer(y, folder, 0, 0))
    checkOk(s, "save db", sessionDbSave(db, entries))
    diskClose(st)

    let loaded = resultValue(sessionDbLoad(db))
    let es = sessionDbEntries(loaded)
    checkInt(s, "two entries", vecLen(es), 2)
    let e = vecAt(es, 0)
    checkText(s, "folder", entryFolder(e), folder)
    checkInt(s, "down limit", entryDownLimit(e), 100)
    checkInt(s, "up limit", entryUpLimit(e), 50)
    let s2 = newSession()
    let x2 = resultValue(entryRestore(s2, e))
    check(s, "paused restored", xferPaused(x2))
    checkInt(s, "piece restored", pickerHaveCount(xferPicker(x2)), 1)
    let y2 = resultValue(entryRestore(s2, vecAt(es, 1)))
    checkText(s, "magnet restored", xferName(y2), "mag")
    checkInt(s, "magnet tracker", vecLen(xferTrackers(y2)), 1)
    diskClose(xferStore(x2))

    // Data changed on disk forces a recheck.
    platWriteFile(scratchJoin(folder, "blob"), data, 384)
    let s3 = newSession()
    platWriteFile(sessionDbResume(db, torrentInfoHash(t)), binFromText("junk"), 384)
    e = vecAt(sessionDbEntries(resultValue(sessionDbLoad(db))), 0)
    let x3 = resultValue(entryRestore(s3, e))
    check(s, "recheck finds all", xferComplete(x3))
    diskClose(xferStore(x3))

    checkOk(s, "save fewer", sessionDbSave(db, vecNew()))
    checkInt(s, "metadata pruned", platKind(sessionDbTorrent(db, torrentInfoHash(t))), 0)
    checkInt(s, "resume pruned", platKind(sessionDbResume(db, torrentInfoHash(t))), 0)

    platWriteFile(sessionDbPath(db), binFromText("{\"version\":1,\"torrents\":[{\"info_hash\":\"zz\"}]}"), 384)
    checkInt(s, "bad entry skipped", sessionDbSkipped(resultValue(sessionDbLoad(db))), 1)
    platWriteFile(sessionDbPath(db), binFromText("{\"version\":2,\"torrents\":[]}"), 384)
    checkErr(s, "future version", sessionDbLoad(db), "unsupported")
    platWriteFile(sessionDbPath(db), binFromText("nope"), 384)
    checkErr(s, "corrupt db", sessionDbLoad(db), "could not read session")
    emit 0
}

func testLegacy(s, dir) {
    let db = scratchJoin(dir, "legacy")
    platMkdir(db, 448)
    let data = patternBytes(32768, 4)
    let t = makeTorrent(data, 16384, "old")
    let hex = torrentInfoHashHex(t)
    let folder = scratchJoin(dir, "oldout")
    platMkdir(folder, 448)
    platWriteFile(scratchJoin(folder, "old"), data, 384)
    platWriteFile(scratchJoin(db, textCat(hex, ".torrent")), torrentEncode(t), 384)
    platWriteFile(scratchJoin(db, textCat(hex, ".bitv")), bitfieldFill(2), 384)
    let json = binFromText("{\"torrents\":{\"0\":{\"info_hash\":\"")
    binAppendText(json, hex)
    binAppendText(json, "\",\"trackers\":[\"udp://127.0.0.1:3/announce\"],\"output_folder\":\"")
    binAppendText(json, folder)
    binAppendText(json, "\",\"only_files\":[0],\"is_paused\":true}}}")
    platWriteFile(scratchJoin(db, "session.json"), json, 384)
    let loaded = resultValue(sessionDbLoad(db))
    let es = sessionDbEntries(loaded)
    checkInt(s, "legacy imported", vecLen(es), 1)
    let x = resultValue(entryRestore(newSession(), vecAt(es, 0)))
    check(s, "legacy complete", xferComplete(x))
    check(s, "legacy paused", xferPaused(x))
    checkInt(s, "legacy trackers", vecLen(xferTrackers(x)), 2)
    diskClose(xferStore(x))
    checkOk(s, "save after import", sessionDbSave(db, vecNew()))
    checkInt(s, "legacy left alone", platKind(scratchJoin(db, textCat(hex, ".torrent"))), 1)
    checkInt(s, "import happens once", vecLen(sessionDbEntries(resultValue(sessionDbLoad(db)))), 0)
    emit 0
}

just run {
    platInit()
    let s = suiteNew("persist")
    let dir = scratchDir()
    testSettings(s, dir)
    testPreflight(s, dir)
    testSource(s, dir)
    testSession(s, dir)
    testLegacy(s, dir)
    scratchRemove(dir)
    suiteDone(s)
}
