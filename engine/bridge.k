module orbit_bridge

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
import "engine.k"

// The orbit-engine bridge protocol: one JSON command per line in, and a
// state snapshot out.

// Bridge: [0 data dir, 1 options, 2 engine, 3 settings, 4 status, 5 error,
// 6 preview, 7 revision, 8 running, 9 torrents]
func bridgeNew(dataDir, downloadDir, opts) {
    let r = persistLoadPrefs(dataDir, downloadDir)
    if !resultOk(r) { emit errResult(textCat("could not read Orbit settings: ", resultError(r))) }
    let saved = resultValue(r)
    if !cfgBool(saved, "network_setup_completed") || !textEqual(cfgText(saved, "startup_network_policy"), "remember_choice") {
        prefsSetMode(saved, "offline", 0)
    }
    let b = recNew(10)
    recSet(b, 0, dataDir)
    recSet(b, 1, opts)
    recSet(b, 3, saved)
    recSet(b, 4, "Starting torrent core")
    recSet(b, 8, 1)
    recSet(b, 9, jsnArray())
    bridgeStartEngine(b)
    emit okResult(b)
}

func bridgeStartEngine(b) {
    let s = recGet(b, 3)
    recSet(b, 2, engineStart(cfgText(s, "default_download_dir"), recGet(b, 0), s, recGet(b, 1)))
    emit 0
}

func bridgeRunning(b) { emit recGet(b, 8) }
func bridgeEngine(b) { emit recGet(b, 2) }

func bridgeEvents(b) {
    let e = recGet(b, 2)
    let ev = engineNextEvent(e)
    while ev != 0 {
        let k = eventKind(ev)
        if textEqual(k, "starting") { recSet(b, 4, "Starting torrent core") }
        else if textEqual(k, "network_locked") { recSet(b, 4, "Offline — torrent networking is off") }
        else if textEqual(k, "ready") {
            if engineUploadsBlocked(e) { recSet(b, 4, "Download Only — piece uploads blocked") }
            else { recSet(b, 4, "Standard — sharing enabled") }
        }
        else if textEqual(k, "preview_ready") {
            recSet(b, 6, eventPayload(ev))
            recSet(b, 5, 0)
        }
        else if textEqual(k, "notice") { recSet(b, 4, eventText(ev)) }
        else if textEqual(k, "completion") { recSet(b, 4, textCat3(eventText(ev), ": ", jsnValue(eventPayload(ev)))) }
        else if textEqual(k, "error") || textEqual(k, "fatal") || textEqual(k, "preview_failed") { recSet(b, 5, jsnStr(eventText(ev))) }
        ev = engineNextEvent(e)
    }
    emit 0
}

func bridgeSupportedSource(source) {
    let l = textLower(source)
    if textStarts(l, "magnet:") || textStarts(l, "https://") || textStarts(l, "http://") { emit 1 }
    emit textFind(l, "://", 0) < 0 && persistIsTorrentName(source)
}

// Checks that cmd has exactly the named fields besides action.
func bridgeFields(cmd, names) {
    let want = vecNew()
    if !textEmpty(names) { want = textSplit(names, 32) }
    let i = 0
    while i < jsnCount(cmd) {
        let k = jsnKeyAt(cmd, i)
        if !textEqual(k, "action") && !vecContainsText(want, k) { emit errResult(textCat("unknown field ", k)) }
        i += 1
    }
    i = 0
    while i < vecLen(want) {
        if jsnGet(cmd, vecAt(want, i)) == 0 { emit errResult(textCat("missing field ", vecAt(want, i))) }
        i += 1
    }
    emit okResult(1)
}

func bridgeU32(cmd, name) {
    let r = jsnWideOf(jsnGet(cmd, name))
    if !parseOk(r) { emit errResult(textCat(name, ": expected an integer")) }
    let w = parseValue(r)
    if wideIsNeg(w) || wideGt(w, cfgU32Max()) { emit errResult(textCat(name, ": integer out of range")) }
    emit okResult(w)
}

func bridgeCommand(b, line) {
    let r = jsnDecode(line)
    if resultOk(r) { r = bridgeRun(b, resultValue(r)) }
    if resultOk(r) { recSet(b, 5, 0) }
    else { recSet(b, 5, jsnStr(resultError(r))) }
    emit 0
}

func bridgeRun(b, cmd) {
    if !jsnIsObject(cmd) { emit errResult("expected a command object") }
    let a = jsnGet(cmd, "action")
    if !jsnIsStr(a) { emit errResult("missing field action") }
    let action = jsnValue(a)
    let e = recGet(b, 2)
    let r = 0
    if vecContainsText(textSplit("shutdown dismiss_preview pause_all resume_all", 32), action) {
        r = bridgeFields(cmd, "")
        if !resultOk(r) { emit r }
        if textEqual(action, "shutdown") { recSet(b, 8, 0) }
        else if textEqual(action, "dismiss_preview") {
            recSet(b, 6, 0)
            if engineOnline(e) { engineCancelPreview(e) }
        }
        else if textEqual(action, "pause_all") { enginePauseAll(e) }
        else { engineResumeAll(e) }
        emit okResult(1)
    }
    if vecContainsText(textSplit("pause resume forget delete_data", 32), action) {
        r = bridgeFields(cmd, "id")
        if !resultOk(r) { emit r }
        let id = persistInt(jsnGet(cmd, "id"), -1)
        if id < 0 { emit errResult("id: expected an integer") }
        if textEqual(action, "pause") { enginePause(e, id) }
        else if textEqual(action, "resume") { engineResume(e, id) }
        else { engineRemove(e, id, textEqual(action, "delete_data")) }
        emit okResult(1)
    }
    if textEqual(action, "preview") {
        r = bridgeFields(cmd, "source")
        if !resultOk(r) { emit r }
        let src = jsnGet(cmd, "source")
        if !jsnIsStr(src) { emit errResult("source: expected a string") }
        if textEqual(prefsEffectiveMode(recGet(b, 3)), "offline") { emit errResult("Choose Download Only or Standard before importing a torrent.") }
        let source = textTrim(jsnValue(src))
        if !bridgeSupportedSource(source) { emit errResult("Choose a .torrent file, magnet link, or HTTP(S) torrent URL.") }
        recSet(b, 6, 0)
        recSet(b, 4, "Reading torrent metadata…")
        enginePreview(e, source)
        emit okResult(1)
    }
    if textEqual(action, "add") {
        r = bridgeFields(cmd, "request")
        if !resultOk(r) { emit r }
        r = addRequestParse(jsnGet(cmd, "request"))
        if !resultOk(r) { emit r }
        let q = resultValue(r)
        let draft = recGet(b, 6)
        if draft == 0 { emit errResult("Preview this torrent before adding it") }
        if !textEqual(cfgText(q, "info_hash"), cfgText(draft, "info_hash")) || !textEqual(cfgText(q, "source"), cfgText(draft, "source")) {
            emit errResult("The torrent preview changed. Preview it again.")
        }
        let sel = persistInts(jsnGet(q, "selected_files"))
        let files = jsnGet(draft, "files")
        if vecLen(sel) == 0 { emit errResult("Choose at least one valid file.") }
        let bytes = wideZero()
        let i = 0
        while i < vecLen(sel) {
            let idx = vecAt(sel, i)
            if idx >= jsnCount(files) { emit errResult("Choose at least one valid file.") }
            bytes = wideAdd(bytes, cfgWide(jsnItem(files, idx), "length"))
            i += 1
        }
        r = persistPreflight(cfgText(q, "output_folder"), bytes)
        if !resultOk(r) { emit r }
        engineAdd(e, q)
        recSet(b, 6, 0)
        emit okResult(1)
    }
    if textEqual(action, "configure") { emit bridgeConfigure(b, cmd) }
    emit errResult(textCat("unknown variant ", action))
}

func bridgeConfigure(b, cmd) {
    let r = bridgeFields(cmd, "mode destination dht remember down_kib up_kib")
    if !resultOk(r) { emit r }
    let mode = jsnGet(cmd, "mode")
    if !jsnIsStr(mode) || !vecContainsText(netModes(), jsnValue(mode)) { emit errResult("mode: unknown variant") }
    let dest = jsnGet(cmd, "destination")
    if !jsnIsStr(dest) { emit errResult("destination: expected a string") }
    if !jsnIsBool(jsnGet(cmd, "dht")) || !jsnIsBool(jsnGet(cmd, "remember")) { emit errResult("expected a boolean") }
    let down = bridgeU32(cmd, "down_kib")
    if !resultOk(down) { emit down }
    let up = bridgeU32(cmd, "up_kib")
    if !resultOk(up) { emit up }
    r = persistPreflight(jsnValue(dest), wideZero())
    if !resultOk(r) { emit r }
    let s = cfgCopy(recGet(b, 3))
    prefsSetMode(s, jsnValue(mode), 1)
    cfgSetBool(s, "network_setup_completed", 1)
    if jsnValue(jsnGet(cmd, "remember")) { cfgSetText(s, "startup_network_policy", "remember_choice") }
    else { cfgSetText(s, "startup_network_policy", "ask_every_start") }
    jsnSet(s, "default_download_dir", dest)
    jsnSet(s, "dht_enabled", jsnGet(cmd, "dht"))
    cfgSetWide(s, "download_limit_kib", resultValue(down))
    cfgSetWide(s, "upload_limit_kib", resultValue(up))
    cfgSetBool(s, "close_to_tray", 0)
    engineShutdown(recGet(b, 2))
    r = persistSavePrefs(recGet(b, 0), s)
    if !resultOk(r) { emit r }
    recSet(b, 3, s)
    bridgeStartEngine(b)
    recSet(b, 9, jsnArray())
    recSet(b, 6, 0)
    recSet(b, 4, "Applying network settings…")
    emit okResult(1)
}

func bridgeStep(b, waitMs) {
    bridgeEvents(b)
    engineStep(recGet(b, 2), waitMs)
    emit 0
}

// Builds the next state snapshot.
func bridgeState(b) {
    bridgeEvents(b)
    recSet(b, 9, engineSnapshot(recGet(b, 2)))
    bridgeEvents(b)
    recSet(b, 7, recGet(b, 7) + 1)
    let o = jsnObject()
    jsnSet(o, "protocol", jsnInt(1))
    jsnSet(o, "revision", jsnInt(recGet(b, 7)))
    jsnSet(o, "status", jsnStr(recGet(b, 4)))
    let err = recGet(b, 5)
    if err == 0 { err = jsnNull() }
    jsnSet(o, "error", err)
    jsnSet(o, "settings", recGet(b, 3))
    jsnSet(o, "torrents", recGet(b, 9))
    let pv = recGet(b, 6)
    if pv == 0 { pv = jsnNull() }
    jsnSet(o, "preview", pv)
    emit o
}

func bridgeClose(b) {
    engineShutdown(recGet(b, 2))
    recSet(b, 8, 0)
    emit 0
}

// Splits input into command lines. Reader: [0 buffer]
func bridgeReader() {
    let rd = recNew(1)
    recSet(rd, 0, binNew(1024))
    emit rd
}

// Feeds bytes. Returns 0 when a line is too long.
func bridgeFeed(b, rd, src, n) {
    let buf = recGet(rd, 0)
    let start = 0
    let i = 0
    while i < n {
        if bufGetByte(src, i) == 10 {
            binAppendRaw(buf, src, start, i - start)
            if binLen(buf) > 1048576 { emit 0 }
            if binLen(buf) > 0 && binAt(buf, binLen(buf) - 1) == 13 { recSet(buf, 0, binLen(buf) - 1) }
            bridgeCommand(b, buf)
            buf = binNew(1024)
            recSet(rd, 0, buf)
            start = i + 1
            if !bridgeRunning(b) { emit 1 }
        }
        i += 1
    }
    binAppendRaw(buf, src, start, n - start)
    emit binLen(buf) <= 1048576
}
