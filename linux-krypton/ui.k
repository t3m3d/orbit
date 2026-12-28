module orbit_ui

import "../engine/core.k"
import "../engine/sha1.k"
import "../engine/sha256.k"
import "../engine/bencode.k"
import "../engine/metainfo.k"
import "../engine/magnet.k"
import "../engine/wire.k"
import "../engine/extension.k"
import "../engine/tracker.k"
import "../engine/pex.k"
import "../engine/pieces.k"
import "../engine/store.k"
import "../engine/json.k"
import "../engine/settings.k"
import "../engine/session.k"
import "../engine/platform.k"
import "../engine/disk.k"
import "../engine/persist.k"
import "../engine/tls.k"
import "../engine/driver.k"
import "../engine/dht.k"
import "../engine/upnp.k"
import "../engine/discovery.k"
import "../engine/engine.k"

import "k:kapsuleui/geometry"
import "k:kapsuleui/view"
import "k:kapsuleui/compositor"
import "canvas.k"
import "desktop.k"

// Orbit's desktop interface. The model and the drawing are independent of
// the window system so they can be exercised headlessly.

// UI: [0 data dir, 1 default download dir, 2 options, 3 stored settings,
// 4 runtime settings, 5 engine, 6 rows, 7 notice, 8 error, 9 core state,
// 10 engine status, 11 form, 12 previews, 13 modal, 14 editor, 15 selected id,
// 16 policy editor, 17 file editor, 18 filter, 19 sort, 20 turtle,
// 21 pending sources, 22 canvas, 23 hits, 24 focus, 25 pointer x, 26 pointer y,
// 27 scroll, 28 content height, 29 clock, 30 next snapshot, 31 next watch,
// 32 watch seen, 33 watch pending, 34 watch retry, 35 palette, 36 dirty,
// 37 quit, 38 remove id, 39 modifiers, 40 layout cursor, 41 clip top,
// 42 clip bottom, 43 modal scroll, 44 download dir, 45 activation fd,
// 46 preview in flight, 47 editor for, 48 fonts]
// Hit: [0 x, 1 y, 2 w, 3 h, 4 action, 5 arg, 6 object, 7 key]

func uiPalette() {
    let p = recNew(20)
    recSet(p, 0, ink(colorRGB(22, 16, 31)))
    recSet(p, 1, ink(colorRGB(30, 21, 48)))
    recSet(p, 2, ink(colorRGB(18, 11, 27)))
    recSet(p, 3, ink(colorRGB(36, 25, 52)))
    recSet(p, 4, ink(colorRGB(29, 20, 40)))
    recSet(p, 5, ink(colorRGB(50, 35, 74)))
    recSet(p, 6, ink(colorRGB(63, 43, 92)))
    recSet(p, 7, ink(colorRGB(85, 50, 168)))
    recSet(p, 8, ink(colorRGB(50, 32, 70)))
    recSet(p, 9, ink(colorRGB(37, 23, 53)))
    recSet(p, 10, ink(colorRGB(157, 124, 255)))
    recSet(p, 11, ink(colorRGB(181, 156, 255)))
    recSet(p, 12, ink(colorRGB(242, 234, 255)))
    recSet(p, 13, ink(colorRGB(192, 176, 218)))
    recSet(p, 14, ink(colorRGB(126, 108, 157)))
    recSet(p, 15, ink(colorRGB(183, 255, 60)))
    recSet(p, 16, ink(colorRGB(215, 255, 146)))
    recSet(p, 17, ink(colorRGB(24, 35, 8)))
    recSet(p, 18, ink(colorRGB(255, 107, 149)))
    recSet(p, 19, ink(colorRGB(255, 184, 76)))
    emit p
}
func uiInk(u, i) { emit recGet(recGet(u, 35), i) }

func uiDownloadDir(u, p) {
    let o = platEnv("ORBIT_DOWNLOAD_DIR")
    if !textEmpty(o) { emit o }
    let d = textTrim(cfgText(p, "default_download_dir"))
    if textEmpty(d) { emit recGet(u, 1) }
    emit d
}

func uiNew(dataDir, downloadDir, opts, sources, font) {
    let u = recNew(49)
    recSet(u, 0, dataDir)
    recSet(u, 1, downloadDir)
    recSet(u, 2, opts)
    let stored = prefsNew(downloadDir)
    let r = persistLoadPrefs(dataDir, downloadDir)
    recSet(u, 8, "")
    if resultOk(r) { stored = resultValue(r) }
    else { recSet(u, 8, resultError(r)) }
    recSet(u, 3, stored)
    recSet(u, 4, prefsStartup(stored, "unknown"))
    let form = jsnObject()
    jsnSet(form, "source", jsnStr(""))
    jsnSet(form, "search", jsnStr(""))
    recSet(u, 11, form)
    recSet(u, 12, vecNew())
    recSet(u, 13, "")
    recSet(u, 15, -1)
    recSet(u, 47, -1)
    recSet(u, 21, vecNew())
    recSet(u, 23, vecNew())
    recSet(u, 29, platClock())
    recSet(u, 35, uiPalette())
    recSet(u, 45, -1)
    recSet(u, 48, font)
    uiWatchReset(u)
    uiStartEngine(u)
    let p = recGet(u, 4)
    if prefsNeedsSetup(stored) {
        recSet(u, 7, "Complete Network Setup · torrent networking is off")
        recSet(u, 21, sources)
        uiOpenSettings(u, "setup")
    } else {
        recSet(u, 7, textCat(netModeLabel(prefsEffectiveMode(p)), " mode selected"))
        if textEqual(cfgText(p, "startup_network_policy"), "follow_system") {
            recSet(u, 7, textCat3(netProfileLabel("unknown"), " detected · ", netModeLabel(prefsEffectiveMode(p))))
        }
        recSet(u, 21, sources)
    }
    emit u
}

func uiStartEngine(u) {
    let p = recGet(u, 4)
    let dir = uiDownloadDir(u, p)
    recSet(u, 44, dir)
    recSet(u, 5, engineStart(dir, recGet(u, 0), p, recGet(u, 2)))
    recSet(u, 6, jsnArray())
    recSet(u, 12, vecNew())
    recSet(u, 9, "starting")
    recSet(u, 10, "Starting embedded engine…")
    recSet(u, 15, -1)
    recSet(u, 47, -1)
    recSet(u, 46, 0)
    recSet(u, 20, 0)
    recSet(u, 30, 0)
    emit 0
}

func uiRestart(u, p) {
    engineShutdown(recGet(u, 5))
    recSet(u, 4, p)
    uiStartEngine(u)
    uiDrain(u)
    emit 0
}

func uiClose(u) {
    engineShutdown(recGet(u, 5))
    if recGet(u, 45) >= 0 { platSockClose(recGet(u, 45)) }
    recSet(u, 45, -1)
    emit 0
}

func uiEngine(u) { emit recGet(u, 5) }
func uiRows(u) { emit recGet(u, 6) }
func uiModal(u) { emit recGet(u, 13) }
func uiCoreState(u) { emit recGet(u, 9) }
func uiNotice(u) { emit recGet(u, 7) }
func uiError(u) { emit recGet(u, 8) }
func uiSettings(u) { emit recGet(u, 4) }
func uiEditor(u) { emit recGet(u, 14) }
func uiForm(u) { emit recGet(u, 11) }
func uiCanvas(u) { emit recGet(u, 22) }
func uiDirty(u) { emit recGet(u, 36) }
func uiInvalidate(u) { emit recSet(u, 36, 1) }
func uiQuitting(u) { emit recGet(u, 37) }
func uiPointerX(u) { emit recGet(u, 25) }
func uiPointerY(u) { emit recGet(u, 26) }
func uiSetActivation(u, fd) { emit recSet(u, 45, fd) }

func uiSay(u, text) {
    recSet(u, 7, text)
    recSet(u, 8, "")
    recSet(u, 36, 1)
    emit 0
}
func uiFail(u, text) {
    recSet(u, 8, text)
    recSet(u, 36, 1)
    emit 0
}

// ---------------------------------------------------------------------------
// Engine events

func uiDrain(u) {
    let e = recGet(u, 5)
    let ev = engineNextEvent(e)
    while ev != 0 {
        let k = eventKind(ev)
        let t = eventText(ev)
        recSet(u, 36, 1)
        recSet(u, 30, 0)
        if textEqual(k, "starting") {
            recSet(u, 9, "starting")
            recSet(u, 10, textCat("Starting · ", t))
        } else if textEqual(k, "network_locked") {
            recSet(u, 9, "locked")
            recSet(u, 10, "Offline mode · no torrent network activity")
            uiSay(u, "Choose a network mode in Settings when you are ready")
        } else if textEqual(k, "ready") {
            recSet(u, 9, "online")
            let mode = "Standard"
            if engineUploadsBlocked(e) { mode = "Download Only" }
            let conn = " · outbound connections only"
            if engineListenPort(e) > 0 { conn = textCat(" · listening on ", toStr(engineListenPort(e))) }
            recSet(u, 10, textCat3("Embedded core ready · ", mode, conn))
            if cfgBool(recGet(u, 4), "sharing_consent_recorded") { uiSay(u, "Listening for magnets and torrent files") }
            else { uiSay(u, "Choose sharing behavior · uploads remain blocked") }
        } else if textEqual(k, "preview_ready") {
            recSet(u, 46, 0)
            let d = eventPayload(ev)
            let local = persistSourcePath(t)
            if !textEmpty(local) {
                jsnRemove(recGet(u, 33), local)
                jsnRemove(recGet(u, 34), local)
                jsnSet(recGet(u, 32), local, jsnBool(1))
            }
            vecPush(recGet(u, 12), d)
            uiSay(u, "Review the transfer before starting")
        } else if textEqual(k, "preview_failed") {
            recSet(u, 46, 0)
            let src = persistStr(eventPayload(ev))
            jsnRemove(recGet(u, 33), src)
            if persistIsTorrentName(src) { jsnSet(recGet(u, 34), src, jsnInt(platNow(recGet(u, 29)) + 60000)) }
            uiFail(u, t)
        } else if textEqual(k, "completion") {
            uiSay(u, textCat3(t, " complete · ", persistStr(eventPayload(ev))))
        } else if textEqual(k, "notice") {
            uiSay(u, t)
        } else if textEqual(k, "error") {
            uiFail(u, t)
        } else if textEqual(k, "fatal") {
            recSet(u, 9, "offline")
            recSet(u, 10, "Embedded core unavailable")
            uiFail(u, t)
        } else if textEqual(k, "stopped") {
            recSet(u, 9, "offline")
            recSet(u, 10, "Embedded core stopped")
        }
        ev = engineNextEvent(e)
    }
    emit 0
}

func uiRequestPreview(u, source) {
    source = textTrim(source)
    if textEmpty(source) { emit uiFail(u, "Choose a .torrent file or paste a magnet link first.") }
    let s = desktopNormalize(source)
    if !desktopSupported(s) { emit uiFail(u, "Orbit accepts magnet links, torrent URLs, and local .torrent files.") }
    let local = persistSourcePath(s)
    if !textEmpty(local) { s = local }
    if !engineOnline(recGet(u, 5)) {
        enginePreview(recGet(u, 5), s)
        emit uiDrain(u)
    }
    uiSay(u, "Reading torrent metadata…")
    recSet(u, 46, 1)
    enginePreview(recGet(u, 5), s)
    emit uiDrain(u)
}

func uiQueueSource(u, source) {
    vecPush(recGet(u, 21), source)
    emit 0
}

// ---------------------------------------------------------------------------
// Watch folder

func uiWatchReset(u) {
    recSet(u, 32, jsnObject())
    recSet(u, 33, jsnObject())
    recSet(u, 34, jsnObject())
    emit 0
}

func uiWatchScan(u) {
    let p = recGet(u, 4)
    let now = platNow(recGet(u, 29))
    if !cfgBool(p, "watch_enabled") || now < recGet(u, 31) || !engineOnline(recGet(u, 5)) { emit 0 }
    recSet(u, 31, now + 3000)
    let folder = cfgText(p, "watch_folder")
    if !pathIsAbsolute(folder) { emit 0 }
    let files = watchCollect(folder, 0, vecNew())
    let i = 0
    while i < vecLen(files) {
        let f = vecAt(files, i)
        i += 1
        if jsnGet(recGet(u, 32), f) != 0 || jsnGet(recGet(u, 33), f) != 0 { continue }
        if persistInt(jsnGet(recGet(u, 34), f), 0) > now { continue }
        jsnSet(recGet(u, 33), f, jsnBool(1))
        uiQueueSource(u, f)
    }
    emit 0
}

// Advances the engine and refreshes the model.
func uiTick(u, waitMs) {
    let e = recGet(u, 5)
    engineStep(e, waitMs)
    uiDrain(u)
    let fwd = activationPoll(recGet(u, 45))
    let i = 0
    while i < vecLen(fwd) {
        uiQueueSource(u, vecAt(fwd, i))
        i += 1
    }
    if !textEqual(recGet(u, 13), "setup") {
        uiWatchScan(u)
        let q = recGet(u, 21)
        if vecLen(q) > 0 && !recGet(u, 46) && vecLen(recGet(u, 12)) == 0 && textEmpty(recGet(u, 13)) {
            uiRequestPreview(u, vecRemoveAt(q, 0))
        }
        if textEmpty(recGet(u, 13)) && vecLen(recGet(u, 12)) > 0 { uiOpenModal(u, "preview") }
    }
    let now = platNow(recGet(u, 29))
    if now >= recGet(u, 30) {
        recSet(u, 30, now + 500)
        uiRefresh(u)
        if !engineOnline(e) { platCollect() }
    }
    emit 0
}

func uiRefresh(u) {
    let rows = engineSnapshot(recGet(u, 5))
    let before = recGet(u, 6)
    recSet(u, 6, rows)
    if jsnCount(rows) > 0 || jsnCount(before) > 0 { recSet(u, 36, 1) }
    if uiSelected(u) == 0 {
        recSet(u, 15, -1)
        if jsnCount(rows) > 0 { recSet(u, 15, cfgInt(jsnItem(rows, 0), "id")) }
    }
    uiSyncEditors(u)
    emit 0
}

func uiSelected(u) {
    let rows = recGet(u, 6)
    let i = 0
    while i < jsnCount(rows) {
        let r = jsnItem(rows, i)
        if cfgInt(r, "id") == recGet(u, 15) { emit r }
        i += 1
    }
    emit 0
}

func uiSyncEditors(u) {
    let r = uiSelected(u)
    if r == 0 {
        recSet(u, 47, -1)
        emit 0
    }
    let files = jsnGet(r, "files")
    if recGet(u, 47) == recGet(u, 15) && jsnCount(recGet(u, 17)) == jsnCount(files) { emit 0 }
    recSet(u, 47, recGet(u, 15))
    recSet(u, 16, cfgCopy(jsnGet(r, "policy")))
    let ed = jsnArray()
    let i = 0
    while i < jsnCount(files) {
        jsnPush(ed, cfgCopy(jsnItem(files, i)))
        i += 1
    }
    recSet(u, 17, ed)
    emit 0
}

// ---------------------------------------------------------------------------
// Filtering and sorting

func uiPaused(r) { emit textEqualFold(cfgText(r, "state"), "paused") }

// Decimal text as an integer in units of 1/10000.
func uiFixed(node) {
    if node == 0 { emit 0 }
    let s = jsnValue(node)
    let dot = textFindByte(s, 46, 0)
    if dot < 0 { emit max(0, intParse(s, 100000)) * 10000 }
    let whole = max(0, intParse(textSlice(s, 0, dot), 100000))
    let frac = 0
    let k = 1
    while k <= 4 {
        frac = frac * 10
        if dot + k < len(s) { frac += textAt(s, dot + k) - 48 }
        k += 1
    }
    emit whole * 10000 + frac
}

func uiMatches(u, r) {
    let f = recGet(u, 18)
    let done = cfgBool(r, "finished")
    if f == 1 && (done || uiPaused(r)) { emit 0 }
    if f == 2 && !done { emit 0 }
    if f == 3 && !uiPaused(r) { emit 0 }
    let q = textLower(textTrim(cfgText(recGet(u, 11), "search")))
    if textEmpty(q) { emit 1 }
    if textFind(textLower(cfgText(r, "name")), q, 0) >= 0 { emit 1 }
    if textFind(textLower(cfgText(jsnGet(r, "policy"), "tag")), q, 0) >= 0 { emit 1 }
    emit textFind(textLower(cfgText(r, "info_hash")), q, 0) >= 0
}

func uiSpeed(r) { emit max(uiFixed(jsnGet(r, "down_speed_mib")), uiFixed(jsnGet(r, "up_speed_mib"))) }

// 1 when a should come before b.
func uiBefore(mode, a, b) {
    if mode == 1 { emit binCompare(binFromText(textLower(cfgText(a, "name"))), binFromText(textLower(cfgText(b, "name")))) < 0 }
    if mode == 2 { emit uiFixed(jsnGet(a, "progress")) > uiFixed(jsnGet(b, "progress")) }
    if mode == 3 { emit wideGt(cfgWide(a, "total"), cfgWide(b, "total")) }
    if mode == 4 { emit uiSpeed(a) > uiSpeed(b) }
    let ta = cfgWide(jsnGet(a, "policy"), "added_at_unix")
    let tb = cfgWide(jsnGet(b, "policy"), "added_at_unix")
    if wideEq(ta, tb) { emit cfgInt(a, "id") > cfgInt(b, "id") }
    emit wideGt(ta, tb)
}

func uiVisible(u) {
    let rows = recGet(u, 6)
    let out = vecNew()
    let i = 0
    while i < jsnCount(rows) {
        let r = jsnItem(rows, i)
        i += 1
        if !uiMatches(u, r) { continue }
        vecPush(out, r)
        let j = vecLen(out) - 1
        while j > 0 && uiBefore(recGet(u, 19), r, vecAt(out, j - 1)) {
            vecPut(out, j, vecAt(out, j - 1))
            j -= 1
        }
        vecPut(out, j, r)
    }
    emit out
}

func uiFilterName(i) { emit vecAt(textSplit("All|Downloading|Completed|Paused", 124), i) }
func uiSortName(i) { emit vecAt(textSplit("Added|Name|Progress|Size|Speed", 124), i) }

// ---------------------------------------------------------------------------
// Modals and settings

func uiOpenModal(u, name) {
    recSet(u, 13, name)
    recSet(u, 24, 0)
    recSet(u, 43, 0)
    recSet(u, 36, 1)
    emit 0
}
func uiCloseModal(u) { emit uiOpenModal(u, "") }

func uiOpenSettings(u, name) {
    let ed = cfgCopy(recGet(u, 3))
    cfgSetText(ed, "network_mode", prefsConfiguredMode(ed))
    recSet(u, 14, ed)
    emit uiOpenModal(u, name)
}

func uiSaveSettings(u) {
    let ed = recGet(u, 14)
    let setup = textEqual(recGet(u, 13), "setup")
    if cfgBool(ed, "incoming_connections_enabled") && cfgInt(ed, "listen_port_end") < cfgInt(ed, "listen_port_start") {
        emit uiFail(u, "The last listen port must not be below the first.")
    }
    if textEmpty(textTrim(cfgText(ed, "default_download_dir"))) {
        if setup { emit uiFail(u, "Choose a download folder before continuing.") }
        cfgSetText(ed, "default_download_dir", recGet(u, 1))
    }
    let dir = cfgText(ed, "default_download_dir")
    let rc = platMkdirAll(dir, 493)
    if rc < 0 { emit uiFail(u, resultError(platError("Could not create the download folder", dir, rc))) }
    let old = recGet(u, 4)
    let persisted = prefsConsent(ed)
    let r = persistSavePrefs(recGet(u, 0), persisted)
    if !resultOk(r) { emit uiFail(u, textCat("Could not save settings: ", resultError(r))) }
    recSet(u, 3, persisted)
    let p = prefsAfterConsent(persisted, "unknown")
    let restart = setup || !textEqual(prefsEffectiveMode(old), prefsEffectiveMode(p)) || !textEqual(recGet(u, 9), "online")
    let keys = textSplit("dht_enabled incoming_connections_enabled listen_port_start listen_port_end upnp_enabled default_download_dir", 32)
    let i = 0
    while i < vecLen(keys) {
        let k = vecAt(keys, i)
        i += 1
        if !binEqual(jsnEncode(jsnGet(old, k)), jsnEncode(jsnGet(p, k))) { restart = 1 }
    }
    if cfgBool(old, "watch_enabled") != cfgBool(p, "watch_enabled") || !textEqual(cfgText(old, "watch_folder"), cfgText(p, "watch_folder")) {
        uiWatchReset(u)
    }
    uiCloseModal(u)
    if restart {
        uiRestart(u, p)
    } else {
        recSet(u, 4, p)
        recSet(recGet(u, 5), 2, p)
        recSet(u, 20, 0)
        engineSetLimits(recGet(u, 5), cfgInt(p, "download_limit_kib"), cfgInt(p, "upload_limit_kib"))
        engineSetMaxActive(recGet(u, 5), cfgInt(p, "max_active_downloads"))
        uiDrain(u)
    }
    if setup { emit uiSay(u, textCat("Network Setup saved · ", netModeLabel(prefsEffectiveMode(p)))) }
    emit uiSay(u, "Settings saved and applied")
}

func uiDraft(u) {
    let ps = recGet(u, 12)
    if vecLen(ps) == 0 { emit 0 }
    emit vecAt(ps, 0)
}

func uiSelectedSize(d) {
    let files = jsnGet(d, "files")
    let total = wideZero()
    let i = 0
    while i < jsnCount(files) {
        let f = jsnItem(files, i)
        if cfgBool(f, "selected") { total = wideAdd(total, cfgWide(f, "length")) }
        i += 1
    }
    emit total
}

func uiSelectedFiles(files, key) {
    let out = vecNew()
    let i = 0
    while i < jsnCount(files) {
        let f = jsnItem(files, i)
        if cfgBool(f, key) { vecPush(out, cfgInt(f, "index")) }
        i += 1
    }
    emit out
}

func uiAddDraft(u) {
    let d = uiDraft(u)
    if d == 0 { emit uiCloseModal(u) }
    let sel = uiSelectedFiles(jsnGet(d, "files"), "selected")
    if vecLen(sel) == 0 { emit uiFail(u, "Select at least one file.") }
    let r = persistPreflight(cfgText(d, "output_folder"), uiSelectedSize(d))
    if !resultOk(r) { emit uiFail(u, resultError(r)) }
    let q = cfgCopy(d)
    let arr = jsnArray()
    let i = 0
    while i < vecLen(sel) {
        jsnPush(arr, jsnInt(vecAt(sel, i)))
        i += 1
    }
    jsnSet(q, "selected_files", arr)
    vecRemoveAt(recGet(u, 12), 0)
    uiCloseModal(u)
    engineAdd(recGet(u, 5), q)
    emit uiDrain(u)
}

func uiDiagnostics(r) {
    let out = binFromText("Orbit transfer diagnostics\n")
    let keys = textSplit("name info_hash status state progress downloaded uploaded down_speed up_speed connected_peers connecting_peers queued_peers discovered_peers failed_peers output_folder error", 32)
    let i = 0
    while i < vecLen(keys) {
        let k = vecAt(keys, i)
        i += 1
        let v = jsnGet(r, k)
        binAppendText(out, textCat(k, ": "))
        if v != 0 && !jsnIsNull(v) { binAppendText(out, jsnValue(v)) }
        binAppend(out, 10)
    }
    emit binText(out)
}

func uiCycle(obj, key, choices) {
    let cur = cfgText(obj, key)
    let i = 0
    while i < vecLen(choices) {
        if textEqual(vecAt(choices, i), cur) { break }
        i += 1
    }
    let next = (i + 1) % vecLen(choices)
    cfgSetText(obj, key, vecAt(choices, next))
    emit 0
}

func uiSetAll(files, key, v) {
    let i = 0
    while i < jsnCount(files) {
        cfgSetBool(jsnItem(files, i), key, v)
        i += 1
    }
    emit 0
}

// ---------------------------------------------------------------------------
// Actions

func uiAct(u, h) {
    let a = recGet(h, 4)
    let arg = recGet(h, 5)
    let obj = recGet(h, 6)
    let key = recGet(h, 7)
    let e = recGet(u, 5)
    let r = uiSelected(u)
    recSet(u, 36, 1)
    if textEqual(a, "field") {
        recSet(u, 24, h)
        emit 0
    }
    recSet(u, 24, 0)
    if textEqual(a, "toggle") { cfgSetBool(obj, key, !cfgBool(obj, key)) }
    else if textEqual(a, "mode") { uiCycle(obj, key, netModes()) }
    else if textEqual(a, "share") { uiCycle(obj, key, sharePolicies()) }
    else if textEqual(a, "startup") { uiCycle(obj, key, startupPolicies()) }
    else if textEqual(a, "all") { uiSetAll(obj, key, arg) }
    else if textEqual(a, "preview") {
        let f = recGet(u, 11)
        uiRequestPreview(u, cfgText(f, "source"))
        if textEmpty(recGet(u, 8)) { cfgSetText(f, "source", "") }
    }
    else if textEqual(a, "filter") {
        recSet(u, 18, arg)
        recSet(u, 27, 0)
    }
    else if textEqual(a, "sort") { recSet(u, 19, (recGet(u, 19) + 1) % 5) }
    else if textEqual(a, "select") {
        recSet(u, 15, arg)
        uiSyncEditors(u)
    }
    else if textEqual(a, "pause") { enginePause(e, arg) }
    else if textEqual(a, "resume") { engineResume(e, arg) }
    else if textEqual(a, "remove") {
        recSet(u, 38, arg)
        uiOpenModal(u, "remove")
    }
    else if textEqual(a, "forget") || textEqual(a, "delete") {
        uiCloseModal(u)
        engineRemove(e, recGet(u, 38), textEqual(a, "delete"))
    }
    else if textEqual(a, "pause_all") { enginePauseAll(e) }
    else if textEqual(a, "resume_all") { engineResumeAll(e) }
    else if textEqual(a, "turtle") {
        let p = recGet(u, 4)
        recSet(u, 20, !recGet(u, 20))
        if recGet(u, 20) { engineSetLimits(e, cfgInt(p, "turtle_download_kib"), cfgInt(p, "turtle_upload_kib")) }
        else { engineSetLimits(e, cfgInt(p, "download_limit_kib"), cfgInt(p, "upload_limit_kib")) }
    }
    else if textEqual(a, "settings") { uiOpenSettings(u, "settings") }
    else if textEqual(a, "about") { uiOpenModal(u, "about") }
    else if textEqual(a, "save") { uiSaveSettings(u) }
    else if textEqual(a, "cancel") {
        if textEqual(recGet(u, 13), "preview") { vecRemoveAt(recGet(u, 12), 0) }
        uiCloseModal(u)
    }
    else if textEqual(a, "add") { uiAddDraft(u) }
    else if textEqual(a, "quit") { recSet(u, 37, 1) }
    else if textEqual(a, "dismiss") { recSet(u, 8, "") }
    else if textEqual(a, "default_app") {
        let res = desktopMakeDefault()
        if resultOk(res) { uiSay(u, "Orbit handles .torrent files and magnet links") }
        else { uiFail(u, resultError(res)) }
    }
    else if textEqual(a, "open_downloads") { uiOpenFolder(u, recGet(u, 44)) }
    else if r != 0 {
        if textEqual(a, "open") { uiOpenFolder(u, cfgText(r, "output_folder")) }
        else if textEqual(a, "magnet") { uiCopy(u, textCat("magnet:?xt=urn:btih:", cfgText(r, "info_hash")), "Magnet link copied") }
        else if textEqual(a, "diagnostics") { uiCopy(u, uiDiagnostics(r), "Diagnostics copied") }
        else if textEqual(a, "policy") {
            engineUpdatePolicy(e, cfgText(r, "info_hash"), recGet(u, 16))
            recSet(u, 47, -1)
        }
        else if textEqual(a, "files") {
            let sel = uiSelectedFiles(recGet(u, 17), "included")
            if vecLen(sel) == 0 { uiFail(u, "Select at least one file.") }
            else { engineUpdateFiles(e, cfgInt(r, "id"), sel) }
        }
    }
    emit uiDrain(u)
}

func uiOpenFolder(u, path) {
    let r = desktopOpen(path)
    if !resultOk(r) { emit uiFail(u, textCat("Could not open folder: ", resultError(r))) }
    emit 0
}

func uiCopy(u, text, done) {
    if desktopCopy(text) { emit uiSay(u, done) }
    emit uiFail(u, "Copying needs wl-copy from wl-clipboard.")
}

// ---------------------------------------------------------------------------
// Input

func uiHitAt(u, x, y) {
    let hits = recGet(u, 23)
    let i = vecLen(hits) - 1
    while i >= 0 {
        let h = vecAt(hits, i)
        i -= 1
        if x >= recGet(h, 0) && y >= recGet(h, 1) && x < recGet(h, 0) + recGet(h, 2) && y < recGet(h, 1) + recGet(h, 3) { emit h }
    }
    emit 0
}

// Finds a hit region by action and optional key, for tests.
func uiFindHit(u, action, key) {
    let hits = recGet(u, 23)
    let i = 0
    while i < vecLen(hits) {
        let h = vecAt(hits, i)
        i += 1
        if textEqual(recGet(h, 4), action) && (textEmpty(key) || textEqual(recGet(h, 7), key)) { emit h }
    }
    emit 0
}
func uiHitX(h) { emit recGet(h, 0) + recGet(h, 2) / 2 }
func uiHitY(h) { emit recGet(h, 1) + recGet(h, 3) / 2 }

func uiPointer(u, x, y) {
    let before = uiHitAt(u, recGet(u, 25), recGet(u, 26))
    recSet(u, 25, x)
    recSet(u, 26, y)
    let after = uiHitAt(u, x, y)
    if before == 0 && after == 0 { emit 0 }
    if before == 0 || after == 0 || !recSame(before, after) { recSet(u, 36, 1) }
    emit 0
}

func uiClick(u, x, y) {
    recSet(u, 25, x)
    recSet(u, 26, y)
    let h = uiHitAt(u, x, y)
    recSet(u, 36, 1)
    if h == 0 {
        recSet(u, 24, 0)
        emit 0
    }
    emit uiAct(u, h)
}

func uiScroll(u, delta) {
    let slot = 27
    if !textEmpty(recGet(u, 13)) { slot = 43 }
    recSet(u, slot, max(0, min(recGet(u, slot) + delta, recGet(u, 28))))
    recSet(u, 36, 1)
    emit 0
}

func uiSetMods(u, mods) { emit recSet(u, 39, mods) }

// US layout for evdev key codes.
func uiKeyChar(code, shift) {
    let plain = "  1234567890-=  qwertyuiop[]  asdfghjkl;'` \\zxcvbnm,./"
    let upper = "  !@#$%^&*()_+  QWERTYUIOP{}  ASDFGHJKL:\"~ |ZXCVBNM<>?"
    if code == 57 { emit 32 }
    if code < 2 || code >= len(plain) { emit 0 }
    let c = textAt(plain, code)
    if shift { c = textAt(upper, code) }
    if c == 32 { emit 0 }
    emit c
}

func uiFieldText(h) {
    let v = jsnGet(recGet(h, 6), recGet(h, 7))
    if v == 0 || jsnIsNull(v) { emit "" }
    emit jsnValue(v)
}

func uiFieldSet(h, text) {
    let obj = recGet(h, 6)
    let key = recGet(h, 7)
    let limit = recGet(h, 5)
    if limit > 0 {
        if textEmpty(text) { emit cfgSetInt(obj, key, 0) }
        let n = intParse(text, limit)
        if n >= 0 { cfgSetInt(obj, key, n) }
        emit 0
    }
    emit cfgSetText(obj, key, text)
}

func uiType(u, text) {
    let h = recGet(u, 24)
    if h == 0 { emit 0 }
    let cur = uiFieldText(h)
    if recGet(h, 5) > 0 && textEqual(cur, toStr(0)) { cur = "" }
    let next = textCat(cur, text)
    if len(next) > 8192 { emit 0 }
    uiFieldSet(h, next)
    recSet(u, 36, 1)
    emit 0
}

func uiKey(u, code) {
    let mods = recGet(u, 39)
    let shift = bitAnd(mods, 1) != 0
    let ctrl = bitAnd(mods, 4) != 0
    let h = recGet(u, 24)
    let modal = recGet(u, 13)
    recSet(u, 36, 1)
    if code == 1 {
        if h != 0 { recSet(u, 24, 0) }
        else if !textEmpty(modal) && !textEqual(modal, "setup") {
            if textEqual(modal, "preview") { vecRemoveAt(recGet(u, 12), 0) }
            uiCloseModal(u)
        }
        emit 0
    }
    if code == 104 { emit uiScroll(u, -300) }
    if code == 109 { emit uiScroll(u, 300) }
    if h == 0 {
        if code == 103 { uiScroll(u, -40) }
        if code == 108 { uiScroll(u, 40) }
        emit 0
    }
    if code == 28 || code == 96 {
        recSet(u, 24, 0)
        if textEqual(recGet(h, 7), "source") && textEmpty(modal) {
            let b = uiFindHit(u, "preview", "")
            if b != 0 { uiAct(u, b) }
        }
        emit 0
    }
    if code == 14 {
        let cur = uiFieldText(h)
        let n = len(cur)
        if n == 0 { emit 0 }
        n -= 1
        while n > 0 && textAt(cur, n) >= 128 && textAt(cur, n) < 192 { n -= 1 }
        uiFieldSet(h, textSlice(cur, 0, n))
        emit 0
    }
    if ctrl {
        if code == 47 {
            let clip = textTrim(desktopClipboard())
            if !textEmpty(clip) { uiType(u, clip) }
        }
        if code == 22 { uiFieldSet(h, "") }
        emit 0
    }
    let c = uiKeyChar(code, shift)
    if c != 0 { uiType(u, fromCharCode(c)) }
    emit 0
}

// ---------------------------------------------------------------------------
// Drawing primitives

func uiResize(u, w, h) {
    let c = recGet(u, 22)
    if c != 0 && canvasWidth(c) == w && canvasHeight(c) == h { emit c }
    c = canvasNew(w, h, recGet(u, 48))
    recSet(u, 22, c)
    recSet(u, 36, 1)
    emit c
}

func uiClip(u, top, bottom) {
    recSet(u, 41, top)
    recSet(u, 42, bottom)
    emit canvasClip(recGet(u, 22), top, bottom)
}
func uiBox(u, x, y, w, h, i) { emit canvasFill(recGet(u, 22), x, y, w, h, uiInk(u, i)) }
func uiFrame(u, x, y, w, h, i) { emit canvasStroke(recGet(u, 22), x, y, w, h, uiInk(u, i)) }
func uiLabel(u, x, y, s, i, maxW) { emit canvasText(recGet(u, 22), x, y, s, uiInk(u, i), maxW) }

func uiHit(u, x, y, w, h, action, arg, obj, key) {
    let top = recGet(u, 41)
    let bottom = recGet(u, 42)
    if y < top {
        h -= top - y
        y = top
    }
    if y + h > bottom { h = bottom - y }
    if h <= 0 { emit 0 }
    let r = recNew(8)
    recSet(r, 0, x)
    recSet(r, 1, y)
    recSet(r, 2, w)
    recSet(r, 3, h)
    recSet(r, 4, action)
    recSet(r, 5, arg)
    recSet(r, 6, obj)
    recSet(r, 7, key)
    vecPush(recGet(u, 23), r)
    emit r
}

func uiHover(u, x, y, w, h) {
    let px = recGet(u, 25)
    let py = recGet(u, 26)
    emit px >= x && py >= y && px < x + w && py < y + h
}

// style 0 plain, 1 primary, 2 danger
func uiButton(u, x, y, label, action, arg, style) {
    let w = canvasTextWidth(label) + 20
    let bg = 3
    let fg = 12
    if style == 1 { bg = 7 }
    if style == 2 { fg = 18 }
    if uiHover(u, x, y, w, 26) {
        bg = 5
        if style == 1 { bg = 6 }
    }
    uiBox(u, x, y, w, 26, bg)
    uiFrame(u, x, y, w, 26, 8)
    uiLabel(u, x + 10, y + 5, label, fg, w)
    uiHit(u, x, y, w, 26, action, arg, 0, "")
    emit x + w + 8
}

func uiCheck(u, x, y, label, obj, key, maxW) {
    uiBox(u, x, y + 2, 14, 14, 2)
    uiFrame(u, x, y + 2, 14, 14, 10)
    if cfgBool(obj, key) { uiBox(u, x + 3, y + 5, 8, 8, 15) }
    let end = uiLabel(u, x + 22, y + 1, label, 12, maxW - 22)
    uiHit(u, x, y, max(end - x, 14), 20, "toggle", 0, obj, key)
    emit end + 16
}

func uiChoice(u, x, y, w, label, action, obj, key) {
    let bg = 3
    if uiHover(u, x, y, w, 26) { bg = 5 }
    uiBox(u, x, y, w, 26, bg)
    uiFrame(u, x, y, w, 26, 8)
    uiLabel(u, x + 8, y + 5, label, 12, w - 28)
    uiLabel(u, x + w - 16, y + 5, ">", 10, 8)
    uiHit(u, x, y, w, 26, action, 0, obj, key)
    emit x + w + 8
}

func uiField(u, x, y, w, obj, key, limit, hint) {
    let f = recGet(u, 24)
    let on = f != 0 && recSame(recGet(f, 6), obj) && textEqual(recGet(f, 7), key)
    uiBox(u, x, y, w, 26, 2)
    if on { uiFrame(u, x, y, w, 26, 10) }
    else { uiFrame(u, x, y, w, 26, 8) }
    let v = jsnGet(obj, key)
    let s = ""
    if v != 0 && !jsnIsNull(v) { s = jsnValue(v) }
    if on {
        let end = canvasTail(recGet(u, 22), x + 8, y + 5, s, uiInk(u, 12), w - 20)
        uiBox(u, end + 1, y + 5, 2, 16, 15)
    } else if textEmpty(s) { uiLabel(u, x + 8, y + 5, hint, 14, w - 16) }
    else { uiLabel(u, x + 8, y + 5, s, 12, w - 16) }
    uiHit(u, x, y, w, 26, "field", limit, obj, key)
    emit x + w + 8
}

// Form rows advance the layout cursor.
func uiRowY(u) { emit recGet(u, 40) }
func uiNext(u, dy) { emit recSet(u, 40, recGet(u, 40) + dy) }
func uiInView(u, h) {
    let y = recGet(u, 40)
    emit y + h >= recGet(u, 41) && y < recGet(u, 42)
}

func uiFormText(u, x, w, label, obj, key, limit) {
    let y = uiRowY(u)
    if uiInView(u, 30) {
        uiLabel(u, x, y + 5, label, 13, 200)
        let fw = w - 210
        if limit > 0 { fw = 120 }
        uiField(u, x + 210, y, fw, obj, key, limit, "")
    }
    emit uiNext(u, 32)
}
func uiFormCheck(u, x, w, label, obj, key) {
    if uiInView(u, 24) { uiCheck(u, x, uiRowY(u), label, obj, key, w) }
    emit uiNext(u, 26)
}
func uiFormChoice(u, x, w, label, action, obj, key) {
    let y = uiRowY(u)
    if uiInView(u, 30) {
        uiLabel(u, x, y + 5, label, 13, 200)
        let v = cfgText(obj, key)
        let t = netModeLabel(v)
        if textEqual(action, "share") { t = sharePolicyLabel(v) }
        if textEqual(action, "startup") { t = startupPolicyLabel(v) }
        uiChoice(u, x + 210, y, min(w - 210, 340), t, action, obj, key)
    }
    emit uiNext(u, 32)
}
func uiFormNote(u, x, w, text, i) {
    if uiInView(u, 20) { uiLabel(u, x, uiRowY(u), text, i, w) }
    emit uiNext(u, 22)
}

func uiFileList(u, x, w, files, key) {
    let y = uiRowY(u)
    if uiInView(u, 30) {
        let b = uiButton(u, x, y, "Select all", "none", 0, 0)
        uiHit(u, x, y, b - x - 8, 26, "all", 1, files, key)
        let e = uiButton(u, b, y, "Select none", "none", 0, 0)
        uiHit(u, b, y, e - b - 8, 26, "all", 0, files, key)
    }
    uiNext(u, 34)
    let i = 0
    while i < jsnCount(files) {
        let f = jsnItem(files, i)
        i += 1
        if uiInView(u, 22) {
            y = uiRowY(u)
            uiCheck(u, x, y, cfgText(f, "name"), f, key, w - 110)
            uiLabel(u, x + w - 100, y + 1, sizeText(cfgWide(f, "length")), 14, 100)
        }
        uiNext(u, 22)
    }
    emit uiNext(u, 8)
}

// ---------------------------------------------------------------------------
// Screens

func uiDraw(u) {
    let c = recGet(u, 22)
    let w = canvasWidth(c)
    let h = canvasHeight(c)
    recSet(u, 23, vecNew())
    recSet(u, 36, 0)
    uiBox(u, 0, 0, w, h, 0)
    let side = 190
    let top = 56
    let bottom = h - 28
    let x = side + 20
    let cw = w - x - 20

    // Scrolling content is drawn first and covered by the fixed chrome.
    uiClip(u, top + 84, bottom)
    let start = top + 84 - recGet(u, 27)
    recSet(u, 40, start)
    uiContent(u, x, cw)
    let used = uiRowY(u) - start
    recSet(u, 28, max(0, used - (bottom - top - 84) + 20))
    if recGet(u, 27) > recGet(u, 28) { recSet(u, 27, recGet(u, 28)) }

    uiClip(u, 0, h)
    uiBox(u, side, top, w - side, 84, 0)
    uiField(u, x, top + 12, cw - 90, recGet(u, 11), "source", 0, "Paste magnet, torrent URL, or local .torrent path")
    uiButton(u, x + cw - 80, top + 12, "Preview", "preview", 0, 1)
    uiField(u, x, top + 46, min(320, cw - 160), recGet(u, 11), "search", 0, "Search name, tag, or hash")
    uiButton(u, x + min(320, cw - 160) + 8, top + 46, textCat("Sort: ", uiSortName(recGet(u, 19))), "sort", 0, 0)

    uiBox(u, 0, 0, side, h, 1)
    uiLabel(u, 20, 20, "ORBIT", 15, side)
    let i = 0
    while i < 4 {
        let y = 70 + i * 34
        let bg = 1
        if recGet(u, 18) == i { bg = 7 }
        else if uiHover(u, 10, y, side - 20, 30) { bg = 5 }
        uiBox(u, 10, y, side - 20, 30, bg)
        uiLabel(u, 22, y + 7, uiFilterName(i), 12, side - 40)
        uiHit(u, 10, y, side - 20, 30, "filter", i, 0, "")
        i += 1
    }
    uiButton(u, 20, h - 110, "Settings", "settings", 0, 0)
    uiButton(u, 20, h - 76, "About", "about", 0, 0)
    uiButton(u, 20, h - 42, "Quit", "quit", 0, 0)

    uiBox(u, side, 0, w - side, top, 1)
    uiBox(u, side, top - 1, w - side, 1, 8)
    let bx = w - 20 - 3 * 110
    uiLabel(u, x, 20, recGet(u, 10), 13, bx - x - 10)
    if engineOnline(recGet(u, 5)) {
        let t = "Turtle off"
        if recGet(u, 20) { t = "Turtle on" }
        bx = uiButton(u, bx, 15, t, "turtle", 0, recGet(u, 20))
        bx = uiButton(u, bx, 15, "Pause all", "pause_all", 0, 0)
        uiButton(u, bx, 15, "Resume all", "resume_all", 0, 0)
    }

    uiBox(u, side, bottom, w - side, 28, 2)
    if textEmpty(recGet(u, 8)) { uiLabel(u, x, bottom + 6, recGet(u, 7), 13, cw) }
    else {
        uiLabel(u, x, bottom + 6, recGet(u, 8), 18, cw)
        uiHit(u, side, bottom, w - side, 28, "dismiss", 0, 0, "")
    }

    if !textEmpty(recGet(u, 13)) {
        recSet(u, 23, vecNew())
        uiDrawModal(u, w, h)
    }
    emit c
}

func uiContent(u, x, w) {
    let rows = uiVisible(u)
    if vecLen(rows) == 0 {
        let msg = "No transfers yet. Add a magnet link or .torrent file above."
        if jsnCount(recGet(u, 6)) > 0 { msg = "No transfers match this filter." }
        if !engineOnline(recGet(u, 5)) { msg = "Torrent networking is off. Open Settings to choose a network mode." }
        uiFormNote(u, x, w, msg, 14)
        emit 0
    }
    let i = 0
    while i < vecLen(rows) {
        let r = vecAt(rows, i)
        i += 1
        if uiInView(u, 64) { uiTransfer(u, x, uiRowY(u), w, r) }
        uiNext(u, 70)
    }
    uiNext(u, 10)
    let r = uiSelected(u)
    if r != 0 { uiDetails(u, x, w, r) }
    emit 0
}

func uiBarInk(r) {
    if cfgHas(r, "error") { emit 18 }
    if cfgBool(r, "finished") { emit 15 }
    if uiPaused(r) { emit 7 }
    emit 10
}

func uiTransfer(u, x, y, w, r) {
    let id = cfgInt(r, "id")
    let bg = 3
    if id == recGet(u, 15) { bg = 5 }
    uiBox(u, x, y, w, 64, bg)
    uiFrame(u, x, y, w, 64, 8)
    uiHit(u, x, y, w, 64, "select", id, 0, "")
    uiLabel(u, x + 12, y + 8, cfgText(r, "name"), 12, w - 200)
    let prog = uiFixed(jsnGet(r, "progress"))
    let info = binFromText(cfgText(r, "status"))
    binAppendText(info, textCat3(" · ", toStr(prog / 100), "% · "))
    binAppendText(info, textCat3(sizeText(cfgWide(r, "downloaded")), " of ", sizeText(cfgWide(r, "total"))))
    binAppendText(info, textCat3(" · down ", cfgText(r, "down_speed"), " · up "))
    binAppendText(info, cfgText(r, "up_speed"))
    if !textEmpty(cfgText(r, "eta")) { binAppendText(info, textCat(" · ", cfgText(r, "eta"))) }
    uiLabel(u, x + 12, y + 28, binText(info), 13, w - 200)
    uiBox(u, x + 12, y + 50, w - 200, 6, 2)
    uiBox(u, x + 12, y + 50, (w - 200) * min(prog, 10000) / 10000, 6, uiBarInk(r))
    let bx = x + w - 176
    if uiPaused(r) { bx = uiButton(u, bx, y + 19, "Resume", "resume", id, 0) }
    else { bx = uiButton(u, bx, y + 19, "Pause", "pause", id, 0) }
    uiButton(u, bx, y + 19, "Remove", "remove", id, 2)
    emit 0
}

func uiDetails(u, x, w, r) {
    uiFormNote(u, x, w, cfgText(r, "name"), 15)
    uiFormNote(u, x, w, textCat("Info hash: ", cfgText(r, "info_hash")), 13)
    uiFormNote(u, x, w, textCat("Folder: ", cfgText(r, "output_folder")), 13)
    let peers = binFromText(textCat3("Peers: ", toStr(cfgInt(r, "connected_peers")), " connected, "))
    binAppendText(peers, textCat3(toStr(cfgInt(r, "connecting_peers")), " connecting, ", toStr(cfgInt(r, "queued_peers"))))
    binAppendText(peers, textCat3(" queued, ", toStr(cfgInt(r, "discovered_peers")), " seen, "))
    binAppendText(peers, textCat(toStr(cfgInt(r, "failed_peers")), " failed"))
    uiFormNote(u, x, w, binText(peers), 13)
    uiFormNote(u, x, w, textCat("Uploaded: ", sizeText(cfgWide(r, "uploaded"))), 13)
    if cfgHas(r, "error") { uiFormNote(u, x, w, cfgText(r, "error"), 18) }
    if uiInView(u, 30) {
        let y = uiRowY(u)
        let b = uiButton(u, x, y, "Open folder", "open", 0, 0)
        b = uiButton(u, b, y, "Copy magnet", "magnet", 0, 0)
        uiButton(u, b, y, "Copy diagnostics", "diagnostics", 0, 0)
    }
    uiNext(u, 38)
    let p = recGet(u, 16)
    uiFormChoice(u, x, w, "Completion", "share", p, "share_policy")
    if textEqual(cfgText(p, "share_policy"), "seed") {
        uiFormText(u, x, w, "Seed ratio % (0 none)", p, "seed_ratio_percent", 1000000)
        uiFormText(u, x, w, "Seed minutes (0 none)", p, "seed_time_minutes", 1000000)
    }
    uiFormText(u, x, w, "Tag", p, "tag", 0)
    if cfgHas(p, "source_torrent") { uiFormCheck(u, x, w, "Delete the source .torrent when complete", p, "delete_source_when_complete") }
    if uiInView(u, 30) { uiButton(u, x, uiRowY(u), "Apply policy", "policy", 0, 1) }
    uiNext(u, 40)
    let files = recGet(u, 17)
    if jsnCount(files) > 0 {
        uiFormNote(u, x, w, "Files", 15)
        if uiInView(u, 30) { uiButton(u, x, uiRowY(u), "Apply file selection", "files", 0, 1) }
        uiNext(u, 34)
        uiFileList(u, x, w, files, "included")
    }
    emit 0
}

func uiDrawModal(u, w, h) {
    let m = recGet(u, 13)
    let mw = min(w - 60, 820)
    let mh = h - 80
    if textEqual(m, "remove") || textEqual(m, "about") { mh = 260 }
    let mx = (w - mw) / 2
    let my = (h - mh) / 2
    uiBox(u, mx, my, mw, mh, 1)
    let x = mx + 20
    let cw = mw - 40
    let top = my + 50
    let bottom = my + mh - 70
    uiClip(u, top, bottom)
    let start = top - recGet(u, 43)
    recSet(u, 40, start)
    let title = ""
    if textEqual(m, "setup") || textEqual(m, "settings") {
        title = "Settings"
        if textEqual(m, "setup") { title = "Network Setup" }
        uiSettingsForm(u, x, cw, textEqual(m, "setup"))
    } else if textEqual(m, "preview") {
        title = "Review transfer"
        uiPreviewForm(u, x, cw)
    } else if textEqual(m, "remove") {
        title = "Remove transfer"
        let rows = recGet(u, 6)
        let i = 0
        while i < jsnCount(rows) {
            let r = jsnItem(rows, i)
            i += 1
            if cfgInt(r, "id") == recGet(u, 38) {
                uiFormNote(u, x, cw, cfgText(r, "name"), 12)
                uiFormNote(u, x, cw, cfgText(r, "output_folder"), 13)
            }
        }
        uiFormNote(u, x, cw, "Choose carefully. Deleting data cannot be undone by Orbit.", 19)
    } else {
        title = "About Orbit"
        uiFormNote(u, x, cw, "Orbit is a local-first BitTorrent client written in Krypton.", 12)
        uiFormNote(u, x, cw, textCat("Data folder: ", recGet(u, 0)), 13)
        uiFormNote(u, x, cw, "Ctrl+V pastes into a field. Ctrl+U clears it.", 13)
    }
    recSet(u, 28, max(0, uiRowY(u) - start - (bottom - top) + 10))
    if recGet(u, 43) > recGet(u, 28) { recSet(u, 43, recGet(u, 28)) }
    uiClip(u, 0, h)
    uiBox(u, mx, my, mw, 50, 1)
    uiLabel(u, x, my + 18, title, 15, cw)
    uiBox(u, mx, bottom, mw, 70, 1)
    if !textEmpty(recGet(u, 8)) { uiLabel(u, x, bottom + 6, recGet(u, 8), 18, cw) }
    let by = my + mh - 40
    let b = x
    if textEqual(m, "setup") {
        b = uiButton(u, b, by, "Save and start", "save", 0, 1)
        uiButton(u, b, by, "Quit", "quit", 0, 0)
    } else if textEqual(m, "settings") {
        b = uiButton(u, b, by, "Save settings", "save", 0, 1)
        b = uiButton(u, b, by, "Cancel", "cancel", 0, 0)
        b = uiButton(u, b, by, "Make default app", "default_app", 0, 0)
        uiButton(u, b, by, "Open download folder", "open_downloads", 0, 0)
    } else if textEqual(m, "preview") {
        b = uiButton(u, b, by, "Start transfer", "add", 0, 1)
        uiButton(u, b, by, "Cancel", "cancel", 0, 0)
    } else if textEqual(m, "remove") {
        b = uiButton(u, b, by, "Remove, keep files", "forget", 0, 1)
        b = uiButton(u, b, by, "Delete data", "delete", 0, 2)
        uiButton(u, b, by, "Cancel", "cancel", 0, 0)
    } else {
        uiButton(u, b, by, "Close", "cancel", 0, 0)
    }
    uiFrame(u, mx, my, mw, mh, 10)
    emit 0
}

func uiSettingsForm(u, x, w, setup) {
    let p = recGet(u, 14)
    if setup { uiFormNote(u, x, w, "Orbit remains offline until you confirm these settings.", 13) }
    uiFormChoice(u, x, w, "Torrent network mode", "mode", p, "network_mode")
    uiFormChoice(u, x, w, "At startup", "startup", p, "startup_network_policy")
    if textEqual(cfgText(p, "startup_network_policy"), "follow_system") {
        uiFormNote(u, x, w, "Linux reports an unknown network profile.", 14)
        uiFormChoice(u, x, w, "Private network", "mode", p, "system_private_mode")
        uiFormChoice(u, x, w, "Public network", "mode", p, "system_public_mode")
        uiFormChoice(u, x, w, "Metered network", "mode", p, "system_metered_mode")
        uiFormChoice(u, x, w, "Unknown network", "mode", p, "system_unknown_mode")
    }
    uiFormText(u, x, w, "Save downloads to", p, "default_download_dir", 0)
    uiFormCheck(u, x, w, "Delete source .torrent files when complete", p, "auto_delete_torrent")
    if setup { emit 0 }
    uiFormCheck(u, x, w, "Start new transfers paused", p, "start_paused")
    uiFormCheck(u, x, w, "Use DHT for peer discovery", p, "dht_enabled")
    uiFormCheck(u, x, w, "Accept incoming connections", p, "incoming_connections_enabled")
    if cfgBool(p, "incoming_connections_enabled") {
        uiFormText(u, x, w, "First listen port", p, "listen_port_start", 65535)
        uiFormText(u, x, w, "Last listen port", p, "listen_port_end", 65535)
        uiFormCheck(u, x, w, "Map the port with UPnP", p, "upnp_enabled")
    }
    uiFormChoice(u, x, w, "Default completion", "share", p, "default_share_policy")
    if textEqual(cfgText(p, "default_share_policy"), "seed") {
        uiFormText(u, x, w, "Seed ratio %", p, "default_seed_ratio_percent", 1000000)
        uiFormText(u, x, w, "Seed minutes", p, "default_seed_time_minutes", 1000000)
    }
    uiFormText(u, x, w, "Download KiB/s (0 max)", p, "download_limit_kib", 10000000)
    uiFormText(u, x, w, "Upload KiB/s (0 max)", p, "upload_limit_kib", 10000000)
    uiFormText(u, x, w, "Turtle download KiB/s", p, "turtle_download_kib", 10000000)
    uiFormText(u, x, w, "Turtle upload KiB/s", p, "turtle_upload_kib", 10000000)
    uiFormText(u, x, w, "Active downloads (0 all)", p, "max_active_downloads", 1000)
    uiFormCheck(u, x, w, "Watch a folder for .torrent files", p, "watch_enabled")
    if cfgBool(p, "watch_enabled") { uiFormText(u, x, w, "Watched folder", p, "watch_folder", 0) }
    uiFormNote(u, x, w, "Linux: closing the window quits Orbit; tray operation is unavailable.", 14)
    emit 0
}

func uiPreviewForm(u, x, w) {
    let d = uiDraft(u)
    if d == 0 { emit 0 }
    uiFormNote(u, x, w, cfgText(d, "name"), 12)
    uiFormNote(u, x, w, textCat("Info hash: ", cfgText(d, "info_hash")), 14)
    uiFormText(u, x, w, "Destination", d, "output_folder", 0)
    uiFormCheck(u, x, w, "Start paused", d, "start_paused")
    uiFormChoice(u, x, w, "Completion", "share", d, "share_policy")
    if textEqual(cfgText(d, "share_policy"), "seed") {
        uiFormText(u, x, w, "Seed ratio %", d, "seed_ratio_percent", 1000000)
        uiFormText(u, x, w, "Seed minutes", d, "seed_time_minutes", 1000000)
    }
    if !textEmpty(persistSourcePath(cfgText(d, "source"))) {
        uiFormCheck(u, x, w, "Delete the source .torrent when complete", d, "delete_source_when_complete")
    }
    uiFormText(u, x, w, "Download KiB/s (0 max)", d, "download_limit_kib", 10000000)
    uiFormText(u, x, w, "Upload KiB/s (0 max)", d, "upload_limit_kib", 10000000)
    uiFormText(u, x, w, "Tag", d, "tag", 0)
    let files = jsnGet(d, "files")
    let size = uiSelectedSize(d)
    uiFormNote(u, x, w, textCat3(toStr(vecLen(uiSelectedFiles(files, "selected"))), " selected · ", sizeText(size)), 15)
    let r = persistPreflight(cfgText(d, "output_folder"), size)
    if resultOk(r) { uiFormNote(u, x, w, textCat("Storage preflight passed · ", textCat(sizeText(wideSub(resultValue(r), size)), " available afterwards")), 16) }
    else { uiFormNote(u, x, w, resultError(r), 18) }
    uiFormNote(u, x, w, "Start only content you are authorized to download and share.", 13)
    uiFormNote(u, x, w, "Peer Exchange (PEX) may be used for public torrents.", 14)
    uiFileList(u, x, w, files, "selected")
    emit 0
}
