module orbit_persist

import "core.k"
import "sha1.k"
import "sha256.k"
import "bencode.k"
import "metainfo.k"
import "magnet.k"
import "wire.k"
import "extension.k"
import "tracker.k"
import "pieces.k"
import "store.k"
import "json.k"
import "settings.k"
import "session.k"
import "platform.k"
import "disk.k"

// On-disk state: settings, transfer policies, the data-directory lock, and
// the session database that restores transfers after a restart.

func persistMaxJson() { emit 16777216 }

// ---------------------------------------------------------------------------
// Locations

func persistDataDir() {
    let local = platEnv("XDG_DATA_HOME")
    if !pathIsAbsolute(local) {
        let home = platEnv("HOME")
        if pathIsAbsolute(home) { local = pathJoin(home, ".local/share") }
        else {
            local = platEnv("TMPDIR")
            if textEmpty(local) { local = "/tmp" }
        }
    }
    emit orbitDataDir(platEnv("ORBIT_DATA_DIR"), local)
}

func persistDownloadDir() {
    let home = platEnv("HOME")
    if pathIsAbsolute(home) { emit orbitDownloadDir(pathJoin(home, "Downloads")) }
    let cwd = platCwd()
    if textEmpty(cwd) { cwd = "." }
    emit orbitDownloadDir(cwd)
}

func persistName(path) {
    let i = len(path) - 1
    while i >= 0 && textAt(path, i) != 47 { i -= 1 }
    emit textSlice(path, i + 1, len(path))
}

func persistEnsureDir(dir) {
    if textEmpty(dir) { emit okResult(1) }
    let rc = platMkdirAll(dir, 448)
    if rc < 0 { emit platError("failed to create Orbit state directory", dir, rc) }
    emit okResult(1)
}

// ---------------------------------------------------------------------------
// JSON state files

// Newest backup left by the Rust engine's replace fallback, or "".
func persistBackup(path) {
    let dir = pathParent(path)
    let names = platList(dir)
    if names == 0 { emit "" }
    let prefix = textCat3(".", persistName(path), ".")
    let best = ""
    let bestTime = wide(-1)
    let i = 0
    while i < vecLen(names) {
        let n = vecAt(names, i)
        i += 1
        if !textStarts(n, prefix) || !textEnds(n, ".bak") { continue }
        let full = pathJoin(dir, n)
        let t = platMtime(full)
        if textEmpty(best) || wideGt(t, bestTime) {
            best = full
            bestTime = t
        }
    }
    emit best
}

// Reads a state file. A missing file reads as empty.
func persistRead(path) {
    let r = persistEnsureDir(pathParent(path))
    if !resultOk(r) { emit r }
    let src = path
    if platLinkKind(path) == 0 {
        src = persistBackup(path)
        if textEmpty(src) { emit okResult(binNew(1)) }
    }
    emit platReadFile(src, persistMaxJson())
}

func persistWrite(path, b) {
    let r = persistEnsureDir(pathParent(path))
    if !resultOk(r) { emit r }
    emit platWriteFile(path, b, 384)
}

func persistLoadPrefs(dataDir, downloadDir) {
    let path = prefsPath(dataDir)
    let r = persistRead(path)
    if !resultOk(r) { emit r }
    r = prefsDecode(resultValue(r), downloadDir)
    if !resultOk(r) { emit errResult(textCat3(textCat("failed to parse JSON from ", path), ": ", resultError(r))) }
    emit r
}

func persistSavePrefs(dataDir, prefs) { emit persistWrite(prefsPath(dataDir), prefsEncode(prefs)) }

func persistLoadPolicies(dataDir) {
    let path = policiesPath(dataDir)
    let r = persistRead(path)
    if !resultOk(r) { emit r }
    r = policiesDecode(resultValue(r))
    if !resultOk(r) { emit errResult(textCat3(textCat("failed to parse JSON from ", path), ": ", resultError(r))) }
    emit r
}

func persistSavePolicies(dataDir, policies) { emit persistWrite(policiesPath(dataDir), policiesEncode(policies)) }

// Takes the exclusive lock on a data directory. Returns an fd to close on exit.
func persistLock(dataDir) {
    let r = persistEnsureDir(dataDir)
    if !resultOk(r) { emit r }
    let path = pathJoin(dataDir, "engine.lock")
    let fd = platOpenWriteNoFollow(path, 384)
    if fd < 0 { emit platError("cannot open", path, fd) }
    if platLock(fd) < 0 {
        platClose(fd)
        emit errResult("Orbit is already running with this data directory.")
    }
    emit okResult(fd)
}

// ---------------------------------------------------------------------------
// Storage preflight

func persistPreflight(destination, required) {
    let r = preflightPath(destination)
    if !resultOk(r) { emit r }
    let path = resultValue(r)
    let kind = platKind(path)
    if kind != 0 && kind != 2 { emit preflightSpace(1, required, wide(-1)) }
    let probe = path
    while platKind(probe) == 0 {
        let up = pathParent(probe)
        if textEmpty(up) || textEqual(up, probe) { emit errResult("The destination volume or parent folder does not exist.") }
        probe = up
    }
    let free = platDiskFree(probe)
    if wideIsNeg(free) { emit errResult(textCat("Could not read free space for ", probe)) }
    emit preflightSpace(0, required, free)
}

// ---------------------------------------------------------------------------
// Source .torrent files

func persistIsTorrentName(path) {
    let name = textLower(persistName(path))
    emit len(name) > 8 && textEnds(name, ".torrent")
}

// The absolute path of a local .torrent source, or "".
func persistSourcePath(source) {
    if !persistIsTorrentName(source) || platKind(source) != 1 { emit "" }
    if pathIsAbsolute(source) { emit source }
    let cwd = platCwd()
    if textEmpty(cwd) { emit "" }
    emit pathJoin(cwd, source)
}

func persistFingerprint(path) {
    let r = platReadFile(path, torrentMaxSize())
    if !resultOk(r) { emit errResult(textCat3(textCat("could not fingerprint source ", path), ": ", resultError(r))) }
    emit okResult(digest256Hex(resultValue(r)))
}

// Deletes the recorded source .torrent if it is unchanged. Returns 1 when
// deleted and 0 when it was already gone.
func persistDeleteSource(pol) {
    let r = sourceDeleteCheck(pol, "")
    if !resultOk(r) { emit r }
    let path = resultValue(r)
    if platKind(path) == 0 {
        cfgSetBool(pol, "source_deleted", 1)
        emit okResult(0)
    }
    let fp = persistFingerprint(path)
    if !resultOk(fp) { emit fp }
    r = sourceDeleteCheck(pol, resultValue(fp))
    if !resultOk(r) { emit r }
    let rc = platRemove(path)
    if rc < 0 && !platMissing(rc) { emit platError("could not delete", path, rc) }
    cfgSetBool(pol, "source_deleted", 1)
    emit okResult(1)
}

// ---------------------------------------------------------------------------
// Session database
//
// session/orbit-session.json lists transfers. Each one keeps its metadata in
// orbit-<hash>.torrent and its resume state in orbit-<hash>.resume. The Rust
// engine's session.json is only read, once, to carry transfers over.

// Entry: [0 info hash, 1 torrent or 0, 2 magnet text, 3 folder, 4 paused,
// 5 selected files or 0 for all, 6 down limit KiB, 7 up limit KiB,
// 8 resume state or 0, 9 legacy bitfield or 0]
func entryNew(infoHash, folder) {
    let e = recNew(10)
    recSet(e, 0, infoHash)
    recSet(e, 2, "")
    recSet(e, 3, folder)
    emit e
}
func entryInfoHash(e) { emit recGet(e, 0) }
func entryTorrent(e) { emit recGet(e, 1) }
func entryMagnet(e) { emit recGet(e, 2) }
func entryFolder(e) { emit recGet(e, 3) }
func entryPaused(e) { emit recGet(e, 4) }
func entrySelected(e) { emit recGet(e, 5) }
func entryDownLimit(e) { emit recGet(e, 6) }
func entryUpLimit(e) { emit recGet(e, 7) }

func sessionDbPath(dir) { emit pathJoin(dir, "orbit-session.json") }
func sessionDbTorrent(dir, hash) { emit pathJoin(dir, textCat3("orbit-", binHex(hash), ".torrent")) }
func sessionDbResume(dir, hash) { emit pathJoin(dir, textCat3("orbit-", binHex(hash), ".resume")) }

func persistInt(node, fallback) {
    if node == 0 { emit fallback }
    let r = jsnWideOf(node)
    if !parseOk(r) { emit fallback }
    let w = parseValue(r)
    if wideIsNeg(w) || !wideFitsInt(w) { emit fallback }
    emit wideInt(w)
}
func persistStr(node) {
    if node == 0 || !jsnIsStr(node) { emit "" }
    emit jsnValue(node)
}
func persistBool(node) {
    if node == 0 || !jsnIsBool(node) { emit 0 }
    emit jsnValue(node)
}
func persistInts(node) {
    if node == 0 || !jsnIsArray(node) { emit 0 }
    let out = vecNew()
    let i = 0
    while i < jsnCount(node) {
        let v = persistInt(jsnItem(node, i), -1)
        if v >= 0 { vecPush(out, v) }
        i += 1
    }
    emit out
}

// Captures a transfer. folder is the directory holding its files.
func entryFromXfer(x, folder, downKib, upKib) {
    let e = entryNew(xferInfoHash(x), folder)
    recSet(e, 4, xferPaused(x))
    recSet(e, 6, downKib)
    recSet(e, 7, upKib)
    let t = xferTorrent(x)
    if t == 0 {
        let trackers = vecNew()
        let ts = xferTrackers(x)
        let i = 0
        while i < vecLen(ts) {
            vecPush(trackers, trackerUrl(vecAt(ts, i)))
            i += 1
        }
        recSet(e, 2, magnetBuild(xferInfoHash(x), xferName(x), trackers))
        emit e
    }
    recSet(e, 1, t)
    let p = xferPicker(x)
    let sel = vecNew()
    let n = vecLen(torrentFiles(t))
    let i = 0
    while i < n {
        if pickerFileSelected(p, i) { vecPush(sel, i) }
        i += 1
    }
    if vecLen(sel) < n { recSet(e, 5, sel) }
    let st = xferStore(x)
    if st != 0 {
        diskSync(st)
        recSet(e, 8, xferResumeState(x))
    }
    emit e
}

// Writes the session database and removes files of transfers no longer in it.
func sessionDbSave(dir, entries) {
    let r = persistEnsureDir(dir)
    if !resultOk(r) { emit r }
    let list = jsnArray()
    let keep = vecNew()
    let i = 0
    while i < vecLen(entries) {
        let e = vecAt(entries, i)
        i += 1
        let hash = recGet(e, 0)
        let o = jsnObject()
        jsnSet(o, "info_hash", jsnStr(binHex(hash)))
        jsnSet(o, "output_folder", jsnStr(recGet(e, 3)))
        jsnSet(o, "is_paused", jsnBool(recGet(e, 4)))
        jsnSet(o, "download_limit_kib", jsnInt(recGet(e, 6)))
        jsnSet(o, "upload_limit_kib", jsnInt(recGet(e, 7)))
        let sel = recGet(e, 5)
        if sel != 0 {
            let arr = jsnArray()
            let k = 0
            while k < vecLen(sel) {
                jsnPush(arr, jsnInt(vecAt(sel, k)))
                k += 1
            }
            jsnSet(o, "only_files", arr)
        } else {
            jsnSet(o, "only_files", jsnNull())
        }
        let t = recGet(e, 1)
        if t != 0 {
            let tp = sessionDbTorrent(dir, hash)
            vecPush(keep, persistName(tp))
            if platLinkKind(tp) != 1 {
                r = platWriteFile(tp, torrentEncode(t), 384)
                if !resultOk(r) { emit r }
            }
            if recGet(e, 8) != 0 {
                let rp = sessionDbResume(dir, hash)
                vecPush(keep, persistName(rp))
                r = platWriteFile(rp, recGet(e, 8), 384)
                if !resultOk(r) { emit r }
            }
        } else {
            jsnSet(o, "magnet", jsnStr(recGet(e, 2)))
        }
        jsnPush(list, o)
    }
    let root = jsnObject()
    jsnSet(root, "version", jsnInt(1))
    jsnSet(root, "torrents", list)
    r = platWriteFile(sessionDbPath(dir), jsnPretty(root), 384)
    if !resultOk(r) { emit r }
    let names = platList(dir)
    i = 0
    while names != 0 && i < vecLen(names) {
        let n = vecAt(names, i)
        i += 1
        if !textStarts(n, "orbit-") { continue }
        if !textEnds(n, ".torrent") && !textEnds(n, ".resume") { continue }
        if !vecContainsText(keep, n) { platRemove(pathJoin(dir, n)) }
    }
    emit okResult(1)
}

func sessionDbLoadTorrent(path, hash) {
    if platLinkKind(path) != 1 { emit 0 }
    let r = platReadFile(path, torrentMaxSize())
    if !resultOk(r) { emit 0 }
    r = torrentParse(resultValue(r))
    if !resultOk(r) { emit 0 }
    let t = resultValue(r)
    if !binEqual(torrentInfoHash(t), hash) { emit 0 }
    emit t
}

func sessionDbEntry(dir, o, legacy) {
    if !jsnIsObject(o) { emit 0 }
    let hex = persistStr(jsnGet(o, "info_hash"))
    if len(hex) != 40 { emit 0 }
    let hash = binFromHex(hex)
    if hash == 0 { emit 0 }
    let folder = persistStr(jsnGet(o, "output_folder"))
    if !pathIsAbsolute(folder) { emit 0 }
    let e = entryNew(hash, folder)
    recSet(e, 4, persistBool(jsnGet(o, "is_paused")))
    recSet(e, 5, persistInts(jsnGet(o, "only_files")))
    if legacy {
        let base = pathJoin(dir, binHex(hash))
        let t = sessionDbLoadTorrent(textCat(base, ".torrent"), hash)
        let trackers = vecNew()
        let arr = jsnGet(o, "trackers")
        if arr != 0 && jsnIsArray(arr) {
            let i = 0
            while i < jsnCount(arr) {
                let u = persistStr(jsnItem(arr, i))
                if trackerUrlSupported(u) { vecPush(trackers, u) }
                i += 1
            }
        }
        if t == 0 {
            recSet(e, 2, magnetBuild(hash, "", trackers))
            emit e
        }
        let have = torrentTrackers(t)
        let i = 0
        while i < vecLen(trackers) && vecLen(have) < torrentMaxTrackers() {
            if !vecContainsText(have, vecAt(trackers, i)) { vecPush(have, vecAt(trackers, i)) }
            i += 1
        }
        recSet(e, 1, t)
        let bits = platReadFile(textCat(base, ".bitv"), (torrentPieceCount(t) + 7) / 8)
        if resultOk(bits) { recSet(e, 9, resultValue(bits)) }
        emit e
    }
    recSet(e, 6, persistInt(jsnGet(o, "download_limit_kib"), 0))
    recSet(e, 7, persistInt(jsnGet(o, "upload_limit_kib"), 0))
    let magnet = persistStr(jsnGet(o, "magnet"))
    if !textEmpty(magnet) {
        let m = magnetParse(magnet)
        if !resultOk(m) || !binEqual(magnetInfoHash(resultValue(m)), hash) { emit 0 }
        recSet(e, 2, magnet)
        emit e
    }
    let t = sessionDbLoadTorrent(sessionDbTorrent(dir, hash), hash)
    if t == 0 { emit 0 }
    recSet(e, 1, t)
    let rp = sessionDbResume(dir, hash)
    if platLinkKind(rp) == 1 {
        let blob = platReadFile(rp, persistMaxJson())
        if resultOk(blob) { recSet(e, 8, resultValue(blob)) }
    }
    emit e
}

// Loads the session database. Returns [entries, skipped count].
func sessionDbLoad(dir) {
    let r = persistEnsureDir(dir)
    if !resultOk(r) { emit r }
    let out = recNew(2)
    let entries = vecNew()
    recSet(out, 0, entries)
    let path = sessionDbPath(dir)
    let legacy = 0
    if platLinkKind(path) == 0 {
        path = pathJoin(dir, "session.json")
        if platLinkKind(path) == 0 { emit okResult(out) }
        legacy = 1
    }
    r = platReadFile(path, persistMaxJson())
    if !resultOk(r) { emit r }
    r = jsnDecode(resultValue(r))
    if !resultOk(r) { emit errResult(textCat3(textCat("could not read session ", path), ": ", resultError(r))) }
    let root = resultValue(r)
    if !jsnIsObject(root) { emit errResult(textCat("could not read session ", path)) }
    if !legacy && persistInt(jsnGet(root, "version"), 0) != 1 { emit errResult("unsupported session version") }
    let list = jsnGet(root, "torrents")
    if list == 0 || (legacy && !jsnIsObject(list)) || (!legacy && !jsnIsArray(list)) { emit errResult(textCat("could not read session ", path)) }
    let i = 0
    while i < jsnCount(list) {
        let e = sessionDbEntry(dir, jsnItem(list, i), legacy)
        if e == 0 { recSet(out, 1, recGet(out, 1) + 1) }
        else { vecPush(entries, e) }
        i += 1
    }
    emit okResult(out)
}
func sessionDbEntries(db) { emit recGet(db, 0) }
func sessionDbSkipped(db) { emit recGet(db, 1) }

// Adds a saved transfer back to session s. Its files are reused in place.
func entryRestore(s, e) {
    let t = recGet(e, 1)
    let x = 0
    if t == 0 {
        let m = magnetParse(recGet(e, 2))
        if !resultOk(m) { emit m }
        let r = sessionAddMagnet(s, resultValue(m))
        if !resultOk(r) { emit r }
        x = resultValue(r)
    } else {
        let r = storeDiskAt(t, recGet(e, 3), 1, 1)
        if !resultOk(r) { emit r }
        let st = resultValue(r)
        r = sessionAddTorrent(s, t, st)
        if !resultOk(r) { emit r }
        x = resultValue(r)
        let p = xferPicker(x)
        let restored = 0
        if recGet(e, 8) != 0 && resultOk(xferRestore(x, recGet(e, 8))) { restored = 1 }
        let bits = recGet(e, 9)
        if !restored && bits != 0 && bitfieldValid(bits, torrentPieceCount(t)) {
            let i = 0
            while i < torrentPieceCount(t) {
                if bitfieldHas(bits, i) { pickerMarkHave(p, i) }
                i += 1
            }
            restored = 1
        }
        if !restored || !diskResumeValid(st, p) {
            p = pickerNew(t)
            recSet(x, 5, p)
            recSet(st, 3, "")
            diskRecheck(st, p)
        }
        if recGet(e, 5) != 0 { pickerSelectFiles(p, recGet(e, 5)) }
        recSet(x, 19, pickerComplete(p))
    }
    xferSetLimits(x, recGet(e, 6), recGet(e, 7))
    if recGet(e, 4) { xferPause(x) }
    emit okResult(x)
}
