module orbit_engine

import "core.k"
import "sha1.k"
import "sha256.k"
import "bencode.k"
import "metainfo.k"
import "magnet.k"
import "wire.k"
import "extension.k"
import "tracker.k"
import "pex.k"
import "pieces.k"
import "store.k"
import "json.k"
import "settings.k"
import "session.k"
import "platform.k"
import "disk.k"
import "persist.k"
import "tls.k"
import "driver.k"
import "dht.k"
import "upnp.k"
import "discovery.k"

// The engine's command and event surface, matching native/src/engine.rs.
// Rows and drafts are JSON objects with the same field names.

// Engine: [0 data dir, 1 download dir, 2 settings, 3 session, 4 driver,
// 5 policies, 6 items, 7 events, 8 preview job, 9 last preview, 10 next save,
// 11 next check, 12 uploads blocked, 13 default share policy, 14 stopped,
// 15 dht, 16 upnp, 17 dirty]
// Item: [0 transfer, 1 folder, 2 down KiB, 3 up KiB, 4 pending selection]
// Event: [0 kind, 1 text, 2 payload]

func engineEvent(e, kind, text, payload) {
    let ev = recNew(3)
    recSet(ev, 0, kind)
    recSet(ev, 1, text)
    recSet(ev, 2, payload)
    vecPush(recGet(e, 7), ev)
    emit 0
}
func engineNextEvent(e) { emit vecRemoveAt(recGet(e, 7), 0) }
func eventKind(ev) { emit recGet(ev, 0) }
func eventText(ev) { emit recGet(ev, 1) }
func eventPayload(ev) { emit recGet(ev, 2) }
func engineNotice(e, text) { emit engineEvent(e, "notice", text, 0) }
func engineError(e, text) { emit engineEvent(e, "error", text, 0) }

func engineDriver(e) { emit recGet(e, 4) }
func engineOnline(e) { emit recGet(e, 4) != 0 && !recGet(e, 14) }
func enginePolicies(e) { emit recGet(e, 5) }
func engineUploadsBlocked(e) { emit recGet(e, 12) }
func engineListenPort(e) {
    if recGet(e, 4) == 0 { emit 0 }
    emit driverListenPort(recGet(e, 4))
}

// Options: [0 loopback only, 1 DHT bootstrap list, 2 UPnP target, 3 CA file]
func engineOptions() {
    let o = recNew(4)
    recSet(o, 1, discoveryBootstrapHosts())
    recSet(o, 3, "")
    emit o
}
func engineTestOptions() {
    let o = engineOptions()
    recSet(o, 0, 1)
    recSet(o, 1, vecNew())
    emit o
}

func engineStart(downloadDir, dataDir, settings, opts) {
    platInit()
    let e = recNew(18)
    recSet(e, 0, dataDir)
    recSet(e, 1, downloadDir)
    recSet(e, 2, settings)
    recSet(e, 5, policiesNew())
    recSet(e, 6, vecNew())
    recSet(e, 7, vecNew())
    recSet(e, 12, 1)
    recSet(e, 13, cfgText(settings, "default_share_policy"))
    let plan = prefsNetworkPlan(settings)
    if !netPlanStart(plan) {
        engineEvent(e, "network_locked", "", 0)
        emit e
    }
    engineEvent(e, "starting", downloadDir, 0)
    let rc = platMkdirAll(downloadDir, 493)
    if rc < 0 { emit engineFatal(e, resultError(platError("could not create download folder", downloadDir, rc))) }
    let r = persistEnsureDir(dataDir)
    if !resultOk(r) { emit engineFatal(e, resultError(r)) }
    r = persistEnsureDir(sessionPath(dataDir))
    if !resultOk(r) { emit engineFatal(e, resultError(r)) }
    r = persistLoadPolicies(dataDir)
    if resultOk(r) {
        recSet(e, 5, resultValue(r))
    } else {
        engineError(e, textCat("could not load transfer policies: ", resultError(r)))
        recSet(plan, 1, 1)
        recSet(e, 13, "stop_when_complete")
    }
    recSet(e, 12, netPlanNoUpload(plan))
    let db = sessionDbLoad(sessionPath(dataDir))
    if !resultOk(db) { emit engineFatal(e, textCat("torrent engine failed to start: ", resultError(db))) }
    let rnd = platRandom(12)
    if rnd == 0 { emit engineFatal(e, "torrent engine failed to start: no random source") }
    let s = sessionNew(peerIdFrom(rnd), plan)
    sessionSetLimits(s, cfgInt(settings, "download_limit_kib"), cfgInt(settings, "upload_limit_kib"))
    sessionSetMaxActive(s, cfgInt(settings, "max_active_downloads"))
    let d = driverNew(s)
    if recGet(opts, 0) { driverLoopbackOnly(d) }
    driverSetCaFile(d, recGet(opts, 3))
    driverStart(d)
    if !textEmpty(driverListenError(d)) { engineError(e, driverListenError(d)) }
    recSet(e, 3, s)
    recSet(e, 4, d)
    recSet(e, 15, discoveryStartDht(d, recGet(opts, 1)))
    if !recGet(opts, 0) || recGet(opts, 2) != 0 { recSet(e, 16, discoveryStartUpnp(d, recGet(opts, 2))) }
    let entries = sessionDbEntries(resultValue(db))
    let skipped = sessionDbSkipped(resultValue(db))
    if skipped > 0 { engineError(e, textCat3("skipped ", toStr(skipped), " unreadable saved transfers")) }
    let i = 0
    while i < vecLen(entries) {
        let en = vecAt(entries, i)
        i += 1
        r = entryRestore(s, en)
        if !resultOk(r) {
            engineError(e, textCat("could not restore a transfer: ", resultError(r)))
            continue
        }
        let it = engineItem(e, resultValue(r), entryFolder(en), entryDownLimit(en), entryUpLimit(en))
        if entryTorrent(en) == 0 { recSet(it, 4, entrySelected(en)) }
    }
    recSet(e, 10, 30000)
    engineEvent(e, "ready", "", 0)
    emit e
}

func engineFatal(e, text) {
    engineEvent(e, "fatal", text, 0)
    recSet(e, 14, 1)
    emit e
}

func engineItem(e, x, folder, down, up) {
    let it = recNew(5)
    recSet(it, 0, x)
    recSet(it, 1, folder)
    recSet(it, 2, down)
    recSet(it, 3, up)
    vecPush(recGet(e, 6), it)
    emit it
}

func engineFind(e, id) {
    let items = recGet(e, 6)
    let i = 0
    while i < vecLen(items) {
        if xferId(recGet(vecAt(items, i), 0)) == id { emit vecAt(items, i) }
        i += 1
    }
    emit 0
}

func engineSave(e) {
    if recGet(e, 4) == 0 { emit 0 }
    let items = recGet(e, 6)
    let entries = vecNew()
    let i = 0
    while i < vecLen(items) {
        let it = vecAt(items, i)
        let en = entryFromXfer(recGet(it, 0), recGet(it, 1), recGet(it, 2), recGet(it, 3))
        if entryTorrent(en) == 0 { recSet(en, 5, recGet(it, 4)) }
        vecPush(entries, en)
        i += 1
    }
    let r = sessionDbSave(sessionPath(recGet(e, 0)), entries)
    if !resultOk(r) { engineError(e, textCat("could not save session: ", resultError(r))) }
    recSet(e, 17, 0)
    emit 0
}

func engineSavePolicies(e, what) {
    let r = persistSavePolicies(recGet(e, 0), recGet(e, 5))
    if !resultOk(r) {
        engineError(e, textCat(what, resultError(r)))
        emit 0
    }
    emit 1
}

func enginePolicy(e, x) {
    let pols = recGet(e, 5)
    let hex = binHex(xferInfoHash(x))
    let pol = jsnGet(pols, hex)
    if pol == 0 {
        pol = policyFromPrefs(recGet(e, 2), platWallSec())
        cfgSetText(pol, "share_policy", recGet(e, 13))
        jsnSet(pols, hex, pol)
        engineSavePolicies(e, "could not save transfer policies: ")
    }
    if wideIsZero(cfgWide(pol, "added_at_unix")) { cfgSetWide(pol, "added_at_unix", platWallSec()) }
    emit pol
}

// ---------------------------------------------------------------------------
// Previews

func engineDefaultFolder(e, t) {
    let base = recGet(e, 1)
    if vecLen(torrentFiles(t)) >= 2 { emit pathJoin(base, torrentName(t)) }
    emit base
}

func engineDraft(e, source, t) {
    let p = recGet(e, 2)
    let o = jsnObject()
    jsnSet(o, "source", jsnStr(source))
    jsnSet(o, "info_hash", jsnStr(torrentInfoHashHex(t)))
    jsnSet(o, "name", jsnStr(torrentName(t)))
    jsnSet(o, "output_folder", jsnStr(engineDefaultFolder(e, t)))
    let files = jsnArray()
    let fs = torrentFiles(t)
    let i = 0
    while i < vecLen(fs) {
        let f = vecAt(fs, i)
        let row = jsnObject()
        jsnSet(row, "index", jsnInt(i))
        jsnSet(row, "name", jsnStr(filePath(f)))
        jsnSet(row, "length", jsnWide(fileLength(f)))
        jsnSet(row, "selected", jsnBool(1))
        jsnPush(files, row)
        i += 1
    }
    jsnSet(o, "total", jsnWide(torrentTotal(t)))
    jsnSet(o, "files", files)
    jsnSet(o, "start_paused", jsnGet(p, "start_paused"))
    jsnSet(o, "share_policy", jsnGet(p, "default_share_policy"))
    jsnSet(o, "seed_ratio_percent", jsnGet(p, "default_seed_ratio_percent"))
    jsnSet(o, "seed_time_minutes", jsnGet(p, "default_seed_time_minutes"))
    jsnSet(o, "delete_source_when_complete", jsnBool(cfgBool(p, "auto_delete_torrent") && !textEmpty(persistSourcePath(source))))
    jsnSet(o, "upload_limit_kib", jsnInt(0))
    jsnSet(o, "download_limit_kib", jsnInt(0))
    jsnSet(o, "tag", jsnStr(""))
    emit o
}

func enginePreviewDone(e, source, t) {
    let last = recNew(2)
    recSet(last, 0, source)
    recSet(last, 1, t)
    recSet(e, 9, last)
    engineEvent(e, "preview_ready", source, engineDraft(e, source, t))
    emit 0
}

func enginePreviewFail(e, source, message) {
    engineEvent(e, "preview_failed", textCat3(textCat("could not preview ", source), ": ", message), jsnStr(source))
    emit 0
}

func engineReadLocal(source) {
    let r = platReadFile(source, torrentMaxSize())
    if !resultOk(r) { emit r }
    emit torrentParse(resultValue(r))
}

func engineIsHttp(source) { emit textStartsFold(source, "http://") || textStartsFold(source, "https://") }

// Preview job: [0 source, 1 fetch, 2 magnet transfer, 3 deadline, 4 redirects]
func engineCancelPreview(e) {
    let j = recGet(e, 8)
    if j == 0 { emit 0 }
    if recGet(j, 2) != 0 { sessionRemove(recGet(e, 3), recGet(j, 2)) }
    recSet(e, 8, 0)
    emit 0
}

func engineFetchTorrent(e, j, text) {
    let r = urlParse(text)
    if !resultOk(r) { emit r }
    let u = resultValue(r)
    recSet(j, 1, driverFetch(recGet(e, 4), u, httpGetRequest(u), torrentMaxSize() + 65536, 30000))
    emit okResult(1)
}

func enginePreview(e, source) {
    if !engineGuard(e) { emit 0 }
    engineCancelPreview(e)
    source = textTrim(source)
    let j = recNew(5)
    recSet(j, 0, source)
    recSet(j, 3, driverNow(recGet(e, 4)) + 120000)
    if isMagnet(source) {
        let r = magnetParse(source)
        if !resultOk(r) { emit enginePreviewFail(e, source, resultError(r)) }
        r = sessionAddMagnet(recGet(e, 3), resultValue(r))
        if !resultOk(r) { emit enginePreviewFail(e, source, "this torrent is already managed by Orbit") }
        let x = resultValue(r)
        xferSetMetadataOnly(x, 1)
        recSet(j, 2, x)
        recSet(e, 8, j)
        emit 0
    }
    if engineIsHttp(source) {
        let r = engineFetchTorrent(e, j, source)
        if !resultOk(r) { emit enginePreviewFail(e, source, resultError(r)) }
        recSet(e, 8, j)
        emit 0
    }
    let r = engineReadLocal(source)
    if !resultOk(r) { emit enginePreviewFail(e, source, resultError(r)) }
    emit enginePreviewDone(e, source, resultValue(r))
}

func enginePreviewStep(e) {
    let j = recGet(e, 8)
    if j == 0 { emit 0 }
    let source = recGet(j, 0)
    let x = recGet(j, 2)
    if x != 0 {
        let t = xferTorrent(x)
        if t != 0 {
            engineCancelPreview(e)
            emit enginePreviewDone(e, source, t)
        }
        if !textEmpty(xferError(x)) {
            engineCancelPreview(e)
            emit enginePreviewFail(e, source, xferError(x))
        }
        if driverNow(recGet(e, 4)) > recGet(j, 3) {
            engineCancelPreview(e)
            emit enginePreviewFail(e, source, "timed out fetching metadata")
        }
        emit 0
    }
    let h = recGet(j, 1)
    if !httpxDone(h) { emit 0 }
    let r = httpxResult(h)
    if resultOk(r) { r = httpParseMax(resultValue(r), torrentMaxSize() + 65536) }
    if !resultOk(r) {
        engineCancelPreview(e)
        emit enginePreviewFail(e, source, resultError(r))
    }
    let resp = resultValue(r)
    let code = httpStatusCode(resp)
    if code >= 300 && code < 400 && recGet(j, 4) < 5 {
        let loc = httpHeader(httpHead(resp), "location")
        let from = httpxUrl(h)
        if textStarts(loc, "/") && !textStarts(loc, "//") {
            let host = urlHost(from)
            if textFindByte(host, 58, 0) >= 0 { host = textCat3("[", host, "]") }
            loc = textCat(textCat3(textCat3(urlScheme(from), "://", host), ":", toStr(urlPort(from))), loc)
        }
        if engineIsHttp(loc) && !(textEqual(urlScheme(from), "https") && !textStartsFold(loc, "https://")) {
            recSet(j, 4, recGet(j, 4) + 1)
            r = engineFetchTorrent(e, j, loc)
            if resultOk(r) { emit 0 }
        }
    }
    engineCancelPreview(e)
    if code != 200 { emit enginePreviewFail(e, source, textCat("server answered ", toStr(code))) }
    r = torrentParse(httpBody(resp))
    if !resultOk(r) { emit enginePreviewFail(e, source, resultError(r)) }
    emit enginePreviewDone(e, source, resultValue(r))
}

// ---------------------------------------------------------------------------
// Commands

func engineGuard(e) {
    if recGet(e, 14) { emit 0 }
    if recGet(e, 4) == 0 {
        engineError(e, "Orbit is in Offline mode. Choose a network mode in Settings and restart Orbit.")
        emit 0
    }
    emit 1
}

func addRequestSchema() {
    let s = vecNew()
    cfgField(s, "source", 5, jsnStr(""), 0)
    cfgField(s, "info_hash", 5, jsnStr(""), 0)
    cfgField(s, "name", 5, jsnStr(""), 0)
    cfgField(s, "output_folder", 5, jsnStr(""), 0)
    cfgField(s, "start_paused", 1, jsnBool(0), 0)
    cfgField(s, "share_policy", 6, jsnStr("stop_when_complete"), sharePolicies())
    cfgField(s, "seed_ratio_percent", 3, jsnInt(0), 0)
    cfgField(s, "seed_time_minutes", 3, jsnInt(0), 0)
    cfgField(s, "delete_source_when_complete", 1, jsnBool(0), 0)
    cfgField(s, "upload_limit_kib", 3, jsnInt(0), 0)
    cfgField(s, "download_limit_kib", 3, jsnInt(0), 0)
    cfgField(s, "tag", 5, jsnStr(""), 0)
    emit s
}

// Validates an AddRequest object and returns a normalized copy.
func addRequestParse(src) {
    let schema = addRequestSchema()
    let r = cfgNormalize(schema, src)
    if !resultOk(r) { emit r }
    let i = 0
    while i < vecLen(schema) {
        let name = recGet(vecAt(schema, i), 0)
        if jsnGet(src, name) == 0 { emit errResult(textCat("missing field ", name)) }
        i += 1
    }
    let sel = jsnGet(src, "selected_files")
    if !jsnIsArray(sel) { emit errResult("missing field selected_files") }
    i = 0
    while i < jsnCount(sel) {
        if persistInt(jsnItem(sel, i), -1) < 0 { emit errResult("selected_files: expected an index") }
        i += 1
    }
    jsnSet(resultValue(r), "selected_files", sel)
    emit r
}

func engineAdd(e, request) {
    if !engineGuard(e) { emit 0 }
    let r = engineAddChecked(e, request)
    if resultOk(r) { emit engineNotice(e, resultValue(r)) }
    emit engineError(e, resultError(r))
}

func engineAddChecked(e, request) {
    let r = addRequestParse(request)
    if !resultOk(r) { emit r }
    let q = resultValue(r)
    let sel = persistInts(jsnGet(q, "selected_files"))
    if vecLen(sel) == 0 { emit errResult("select at least one file before starting the transfer") }
    let source = cfgText(q, "source")
    let hex = cfgText(q, "info_hash")
    let hash = infoHashParse(hex)
    if hash == 0 { emit errResult("invalid info hash") }
    let s = recGet(e, 3)
    if sessionFind(s, hash) != 0 { emit errResult("this torrent is already managed by Orbit") }
    let t = 0
    if isMagnet(source) || engineIsHttp(source) {
        let last = recGet(e, 9)
        if last == 0 || !textEqual(recGet(last, 0), source) { emit errResult("Preview this torrent before adding it") }
        t = recGet(last, 1)
    } else {
        r = engineReadLocal(source)
        if !resultOk(r) { emit errResult(textCat3(textCat("could not re-read torrent source ", source), ": ", resultError(r))) }
        t = resultValue(r)
    }
    if !binEqual(torrentInfoHash(t), hash) { emit errResult("torrent changed after preview; review it again before adding") }
    let n = vecLen(torrentFiles(t))
    let i = 0
    while i < vecLen(sel) {
        if vecAt(sel, i) >= n { emit errResult("Choose at least one valid file.") }
        i += 1
    }
    let folder = textTrim(cfgText(q, "output_folder"))
    if textEmpty(folder) { folder = engineDefaultFolder(e, t) }
    let srcPath = persistSourcePath(source)
    let fp = ""
    if !textEmpty(srcPath) {
        r = persistFingerprint(srcPath)
        if !resultOk(r) { emit r }
        fp = resultValue(r)
    }
    r = storeDiskAt(t, folder, 0, 1)
    if !resultOk(r) { emit errResult(textCat3(textCat("could not add ", source), ": ", resultError(r))) }
    let st = resultValue(r)
    let x = resultValue(sessionAddTorrent(s, t, st))
    xferSelectFiles(x, sel)
    let down = cfgInt(q, "download_limit_kib")
    let up = cfgInt(q, "upload_limit_kib")
    xferSetLimits(x, down, up)
    if cfgBool(q, "start_paused") { xferPause(x) }
    engineItem(e, x, folder, down, up)
    let pol = policyNew()
    jsnSet(pol, "share_policy", jsnGet(q, "share_policy"))
    jsnSet(pol, "seed_ratio_percent", jsnGet(q, "seed_ratio_percent"))
    jsnSet(pol, "seed_time_minutes", jsnGet(q, "seed_time_minutes"))
    cfgSetWide(pol, "added_at_unix", platWallSec())
    cfgSetBool(pol, "delete_source_when_complete", cfgBool(q, "delete_source_when_complete") && !textEmpty(srcPath))
    if !textEmpty(srcPath) {
        cfgSetText(pol, "source_torrent", srcPath)
        cfgSetText(pol, "source_torrent_sha256", fp)
    }
    jsnSet(pol, "tag", jsnGet(q, "tag"))
    jsnSet(recGet(e, 5), torrentInfoHashHex(t), pol)
    engineSave(e)
    r = persistSavePolicies(recGet(e, 0), recGet(e, 5))
    if !resultOk(r) {
        xferPause(x)
        emit errResult(textCat("transfer was added but its policy could not be saved; transfer paused: ", resultError(r)))
    }
    emit okResult(textCat("Added ", torrentName(t)))
}

func enginePause(e, id) {
    if !engineGuard(e) { emit 0 }
    let it = engineFind(e, id)
    if it == 0 { emit engineError(e, textCat3("could not pause transfer ", toStr(id), ": no such transfer")) }
    xferPause(recGet(it, 0))
    recSet(e, 17, 1)
    emit engineNotice(e, "Transfer paused")
}

func engineSharingBlocked(e, x) {
    if !xferComplete(x) { emit 0 }
    let pol = enginePolicy(e, x)
    emit textEqual(cfgText(pol, "share_policy"), "stop_when_complete") || cfgBool(pol, "seed_limit_reached")
}

func engineResume(e, id) {
    if !engineGuard(e) { emit 0 }
    let it = engineFind(e, id)
    if it == 0 { emit engineError(e, textCat3("could not resume transfer ", toStr(id), ": no such transfer")) }
    let x = recGet(it, 0)
    if engineSharingBlocked(e, x) { emit engineError(e, "Change the completion policy or raise its seeding limit before resuming it.") }
    xferResume(x)
    recSet(e, 17, 1)
    emit engineNotice(e, "Transfer resumed")
}

func engineDrop(e, it, deleteData) {
    let x = recGet(it, 0)
    sessionRemove(recGet(e, 3), x)
    let items = recGet(e, 6)
    let i = 0
    while i < vecLen(items) {
        if recSame(vecAt(items, i), it) {
            vecRemoveAt(items, i)
            break
        }
        i += 1
    }
    recSet(e, 17, 1)
    let st = xferStore(x)
    if st == 0 { emit okResult(1) }
    if deleteData {
        let r = diskDelete(st)
        let folder = recGet(it, 1)
        if !textEqual(folder, recGet(e, 1)) && platLinkKind(folder) == 2 { platRmdir(folder) }
        emit r
    }
    diskSync(st)
    diskClose(st)
    emit okResult(1)
}

func engineRemove(e, id, deleteData) {
    if !engineGuard(e) { emit 0 }
    let it = engineFind(e, id)
    if it == 0 { emit engineError(e, textCat3("could not remove transfer ", toStr(id), ": no such transfer")) }
    let hex = binHex(xferInfoHash(recGet(it, 0)))
    let r = engineDrop(e, it, deleteData)
    jsnRemove(recGet(e, 5), hex)
    engineSavePolicies(e, "transfer removed, but policy cleanup failed: ")
    engineSave(e)
    if !resultOk(r) { emit engineError(e, textCat3(textCat3("could not remove transfer ", toStr(id), ": "), resultError(r), "")) }
    if deleteData { emit engineNotice(e, "Transfer and downloaded data deleted") }
    emit engineNotice(e, "Transfer removed; downloaded files kept")
}

func engineUpdateFiles(e, id, only) {
    if !engineGuard(e) { emit 0 }
    let it = engineFind(e, id)
    if it == 0 || xferTorrent(recGet(it, 0)) == 0 { emit engineError(e, textCat3("could not update files for transfer ", toStr(id), ": no metadata")) }
    xferSelectFiles(recGet(it, 0), only)
    recSet(e, 17, 1)
    emit engineNotice(e, "File selection updated")
}

func engineUpdatePolicy(e, hex, policy) {
    if !engineGuard(e) { emit 0 }
    let r = cfgNormalize(policySchema(), policy)
    if !resultOk(r) { emit engineError(e, textCat("could not save transfer policy: ", resultError(r))) }
    let pol = resultValue(r)
    let prev = jsnGet(recGet(e, 5), hex)
    if prev != 0 { pol = policyMerge(prev, pol) }
    jsnSet(recGet(e, 5), hex, pol)
    if engineSavePolicies(e, "could not save transfer policy: ") { engineNotice(e, "Transfer policy updated") }
    emit 0
}

func engineSetLimits(e, down, up) {
    if !engineOnline(e) { emit 0 }
    sessionSetLimits(recGet(e, 3), down, up)
    emit engineNotice(e, "Global speed limits updated")
}

func engineSetMaxActive(e, n) {
    if !engineOnline(e) { emit 0 }
    sessionSetMaxActive(recGet(e, 3), n)
    if n == 0 { emit engineNotice(e, "Download queue limit disabled") }
    emit engineNotice(e, textCat3("Download queue limited to ", toStr(n), " active transfers"))
}

func enginePauseAll(e) {
    if !engineGuard(e) { emit 0 }
    let items = recGet(e, 6)
    let i = 0
    while i < vecLen(items) {
        xferPause(recGet(vecAt(items, i), 0))
        i += 1
    }
    recSet(e, 17, 1)
    emit engineNotice(e, textCat3("Paused ", toStr(i), " transfers"))
}

func engineResumeAll(e) {
    if !engineGuard(e) { emit 0 }
    let items = recGet(e, 6)
    let i = 0
    let n = 0
    while i < vecLen(items) {
        let x = recGet(vecAt(items, i), 0)
        i += 1
        if engineSharingBlocked(e, x) { continue }
        xferResume(x)
        n += 1
    }
    recSet(e, 17, 1)
    emit engineNotice(e, textCat3("Resumed ", toStr(n), " transfers"))
}

// ---------------------------------------------------------------------------
// Loop

func engineStep(e, waitMs) {
    if !engineOnline(e) {
        if waitMs > 0 { platSleep(waitMs) }
        emit 0
    }
    let d = recGet(e, 4)
    driverStep(d, waitMs)
    enginePreviewStep(e)
    let now = driverNow(d)
    if now >= recGet(e, 11) {
        recSet(e, 11, now + 500)
        engineMaintain(e)
    }
    if recGet(e, 17) || now >= recGet(e, 10) {
        recSet(e, 10, now + 30000)
        engineSave(e)
    }
    emit 1
}

func engineMaintain(e) {
    let items = recGet(e, 6)
    let changed = 0
    let i = vecLen(items) - 1
    while i >= 0 {
        let it = vecAt(items, i)
        i -= 1
        let x = recGet(it, 0)
        let t = xferTorrent(x)
        if t == 0 { continue }
        if xferStore(x) == 0 {
            let r = storeDiskAt(t, recGet(it, 1), 1, 1)
            if !resultOk(r) {
                xferFail(x, resultError(r))
                continue
            }
            let st = resultValue(r)
            diskRecheck(st, xferPicker(x))
            xferSetStore(x, st)
            if recGet(it, 4) != 0 { xferSelectFiles(x, recGet(it, 4)) }
            xferRefresh(x)
            recSet(e, 17, 1)
        }
        let pol = enginePolicy(e, x)
        if !xferComplete(x) { continue }
        diskCreateEmpty(xferStore(x), xferPicker(x))
        let c = completionEvaluate(pol, xferUploaded(x), engineDone(x), xferPaused(x), platWallSec())
        if completionChanged(c) { changed = 1 }
        if completionPause(c) {
            xferPause(x)
            recSet(e, 17, 1)
        }
        let name = xferName(x)
        if !textEmpty(completionSeedNotice(c)) { engineNotice(e, textCat3(name, " · seeding stopped: ", completionSeedNotice(c))) }
        if !textEmpty(completionError(c)) {
            engineError(e, textCat3(name, " finished, but ", completionError(c)))
            continue
        }
        if textEmpty(completionAction(c)) { continue }
        if completionDeleteSource(c) {
            let r = persistDeleteSource(pol)
            if !resultOk(r) {
                engineError(e, resultError(r))
                continue
            }
            changed = 1
            if resultValue(r) == 0 { engineNotice(e, textCat3("Source .torrent for ", name, " was already removed")) }
        }
        if completionRemove(c) { engineDrop(e, it, 0) }
        let action = completionFinish(pol, c)
        changed = 1
        engineEvent(e, "completion", name, jsnStr(action))
    }
    if changed { engineSavePolicies(e, "could not save transfer policies: ") }
    emit 0
}

func engineDone(x) {
    let p = xferPicker(x)
    if p == 0 { emit wideZero() }
    emit wideSub(pickerWantedBytes(p), pickerLeftBytes(p))
}

func engineShutdown(e) {
    if recGet(e, 4) != 0 && !recGet(e, 14) {
        engineCancelPreview(e)
        engineSave(e)
        driverClose(recGet(e, 4), 1000)
        let items = recGet(e, 6)
        let i = 0
        while i < vecLen(items) {
            let st = xferStore(recGet(vecAt(items, i), 0))
            if st != 0 { diskClose(st) }
            i += 1
        }
    }
    recSet(e, 14, 1)
    emit engineEvent(e, "stopped", "", 0)
}

// ---------------------------------------------------------------------------
// Snapshots

// Fixed-point decimal text for value / scale.
func engineDecimal(value, scale, digits) {
    let whole = wideDiv(value, scale)
    let rest = wideSub(value, wideMul(whole, scale))
    let out = binFromText(wideText(whole))
    binAppend(out, 46)
    let k = 0
    while k < digits {
        rest = wideMul(rest, wide(10))
        let dgt = wideDiv(rest, scale)
        rest = wideSub(rest, wideMul(dgt, scale))
        binAppend(out, 48 + wideInt(dgt))
        k += 1
    }
    emit binText(out)
}

func engineSpeed(rate) { emit textCat(engineDecimal(wide(rate), wide(1048576), 2), " MiB/s") }

func engineEta(left, rate) {
    if rate <= 0 || wideIsZero(left) { emit "" }
    let secs = wideDiv(left, wide(rate))
    if wideGt(secs, wide(8640000)) { emit "" }
    let n = wideInt(secs)
    if n >= 3600 { emit textCat(textCat3(toStr(n / 3600), "h ", toStr((n % 3600) / 60)), "m") }
    if n >= 60 { emit textCat(textCat3(toStr(n / 60), "m ", toStr(n % 60)), "s") }
    emit textCat(toStr(n), "s")
}

func engineStatus(state, finished, failed, share, blocked) {
    if failed || textEqual(state, "error") { emit "Error" }
    if textEqual(state, "initializing") { emit "Starting" }
    if finished {
        if textEqual(share, "seed") && !blocked && !textEqual(state, "paused") { emit "Seeding" }
        emit "Complete"
    }
    if textEqual(state, "paused") { emit "Paused" }
    emit "Downloading"
}

func engineRow(e, it) {
    let x = recGet(it, 0)
    let t = xferTorrent(x)
    let p = xferPicker(x)
    let pol = enginePolicy(e, x)
    let total = wideZero()
    let done = wideZero()
    let left = wideZero()
    if p != 0 {
        total = pickerWantedBytes(p)
        left = pickerLeftBytes(p)
        done = wideSub(total, left)
    }
    let finished = xferComplete(x)
    let err = xferError(x)
    let state = "live"
    if !textEmpty(err) { state = "error" }
    else if xferPaused(x) || xferQueued(x) { state = "paused" }
    else if t == 0 { state = "initializing" }
    let live = textEqual(state, "live")
    let down = 0
    let up = 0
    if live {
        down = xferDownRate(x)
        up = xferUpRate(x)
    }
    let progress = "0"
    if wideGt(total, wideZero()) { progress = engineDecimal(done, total, 4) }
    else if finished { progress = "1" }
    let o = jsnObject()
    jsnSet(o, "id", jsnInt(xferId(x)))
    jsnSet(o, "info_hash", jsnStr(binHex(xferInfoHash(x))))
    jsnSet(o, "name", jsnStr(xferName(x)))
    jsnSet(o, "output_folder", jsnStr(recGet(it, 1)))
    jsnSet(o, "progress", jsnNode(3, progress))
    jsnSet(o, "downloaded", jsnWide(done))
    jsnSet(o, "uploaded", jsnWide(xferUploaded(x)))
    jsnSet(o, "total", jsnWide(total))
    jsnSet(o, "down_speed", jsnStr(engineSpeed(down)))
    jsnSet(o, "up_speed", jsnStr(engineSpeed(up)))
    jsnSet(o, "down_speed_mib", jsnNode(3, engineDecimal(wide(down), wide(1048576), 3)))
    jsnSet(o, "up_speed_mib", jsnNode(3, engineDecimal(wide(up), wide(1048576), 3)))
    jsnSet(o, "eta", jsnStr(engineEta(left, down)))
    jsnSet(o, "state", jsnStr(state))
    jsnSet(o, "status", jsnStr(engineStatus(state, finished, !textEmpty(err), cfgText(pol, "share_policy"), recGet(e, 12))))
    let connected = 0
    let discovered = 0
    let connecting = 0
    let queued = 0
    let failed = 0
    if live {
        connected = xferPeerCount(x)
        connecting = vecLen(xferConns(x)) - connected
        let cands = recGet(x, 8)
        discovered = vecLen(cands)
        let k = 0
        while k < discovered {
            let st = recGet(vecAt(cands, k), 1)
            if st == 0 { queued += 1 }
            if st == 2 { failed += 1 }
            k += 1
        }
    }
    jsnSet(o, "connected_peers", jsnInt(connected))
    jsnSet(o, "discovered_peers", jsnInt(discovered))
    jsnSet(o, "connecting_peers", jsnInt(connecting))
    jsnSet(o, "queued_peers", jsnInt(queued))
    jsnSet(o, "failed_peers", jsnInt(failed))
    jsnSet(o, "finished", jsnBool(finished))
    if textEmpty(err) { jsnSet(o, "error", jsnNull()) }
    else { jsnSet(o, "error", jsnStr(err)) }
    let files = jsnArray()
    if t != 0 {
        let fs = torrentFiles(t)
        let i = 0
        while i < vecLen(fs) {
            let f = vecAt(fs, i)
            let row = jsnObject()
            jsnSet(row, "index", jsnInt(i))
            jsnSet(row, "name", jsnStr(filePath(f)))
            jsnSet(row, "length", jsnWide(fileLength(f)))
            jsnSet(row, "included", jsnBool(pickerFileSelected(p, i)))
            jsnSet(row, "downloaded", jsnWide(pickerFileDone(p, i)))
            jsnPush(files, row)
            i += 1
        }
    }
    jsnSet(o, "files", files)
    jsnSet(o, "policy", pol)
    emit o
}

func engineSnapshot(e) {
    let rows = jsnArray()
    if !engineOnline(e) { emit rows }
    let items = recGet(e, 6)
    let i = 0
    while i < vecLen(items) {
        jsnPush(rows, engineRow(e, vecAt(items, i)))
        i += 1
    }
    emit rows
}
