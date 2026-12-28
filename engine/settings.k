module orbit_settings

import "core.k"
import "json.k"

// Application settings, transfer policies, and completion rules.
//
// Settings and policies are normalized JSON objects that use the same field
// names and enum spellings as native/src/settings.rs, so existing
// settings.json and transfer-policies.json files load unchanged.

// Schema field: [0 name, 1 type, 2 default node, 3 enum choices]
// Types: 1 bool, 2 u16, 3 u32, 4 u64, 5 string, 6 enum, 7 optional enum,
// 8 optional u64, 9 optional string.
func cfgField(schema, name, kind, def, choices) {
    let f = recNew(4)
    recSet(f, 0, name)
    recSet(f, 1, kind)
    recSet(f, 2, def)
    recSet(f, 3, choices)
    vecPush(schema, f)
    emit schema
}

func cfgChoices(list) { emit textSplit(list, 32) }

func cfgU32Max() { emit fsub(fmul(intToFloat(65536), intToFloat(65536)), intToFloat(1)) }

// Returns an error message, or "" when value fits the field.
func cfgCheck(f, v) {
    let kind = recGet(f, 1)
    if kind >= 7 && jsnIsNull(v) { emit "" }
    if kind == 1 {
        if !jsnIsBool(v) { emit "expected a boolean" }
        emit ""
    }
    if kind == 5 || kind == 9 {
        if !jsnIsStr(v) { emit "expected a string" }
        emit ""
    }
    if kind == 6 || kind == 7 {
        if !jsnIsStr(v) || !vecContainsText(recGet(f, 3), jsnValue(v)) { emit "unknown variant" }
        emit ""
    }
    let r = jsnWideOf(v)
    if !parseOk(r) { emit "expected an integer" }
    let w = parseValue(r)
    let max = wideMax()
    if kind == 2 { max = wide(65535) }
    if kind == 3 { max = cfgU32Max() }
    if wideIsNeg(w) || wideGt(w, max) { emit "integer out of range" }
    emit ""
}

func cfgDefaults(schema) {
    let obj = jsnObject()
    let i = 0
    while i < vecLen(schema) {
        let f = vecAt(schema, i)
        jsnSet(obj, recGet(f, 0), recGet(f, 2))
        i += 1
    }
    emit obj
}

// Fills missing fields with defaults and drops unknown ones.
func cfgNormalize(schema, src) {
    if !jsnIsObject(src) { emit errResult("settings: expected an object") }
    let obj = jsnObject()
    let i = 0
    while i < vecLen(schema) {
        let f = vecAt(schema, i)
        let name = recGet(f, 0)
        let v = jsnGet(src, name)
        if v == 0 {
            v = recGet(f, 2)
        } else {
            let problem = cfgCheck(f, v)
            if !textEmpty(problem) { emit errResult(textCat3(textCat("settings: ", name), ": ", problem)) }
        }
        jsnSet(obj, name, v)
        i += 1
    }
    emit okResult(obj)
}

func cfgCopy(obj) {
    let out = jsnObject()
    let i = 0
    while i < jsnCount(obj) {
        jsnSet(out, jsnKeyAt(obj, i), jsnItem(obj, i))
        i += 1
    }
    emit out
}

func cfgBlank(b) {
    let i = 0
    while i < binLen(b) {
        let c = binAt(b, i)
        if !isSpaceByte(c) && c != 12 { emit 0 }
        i += 1
    }
    emit 1
}

// Accessors shared by settings and policies.
func cfgBool(obj, name) { emit jsnValue(jsnGet(obj, name)) }
func cfgText(obj, name) {
    let v = jsnGet(obj, name)
    if !jsnIsStr(v) { emit "" }
    emit jsnValue(v)
}
func cfgHas(obj, name) {
    let v = jsnGet(obj, name)
    emit v != 0 && !jsnIsNull(v)
}
func cfgWide(obj, name) {
    let r = jsnWideOf(jsnGet(obj, name))
    if parseOk(r) { emit parseValue(r) }
    emit wideZero()
}
// Native integer view, capped at the native range.
func cfgInt(obj, name) {
    let w = cfgWide(obj, name)
    if !wideFitsInt(w) { emit 2000000000 }
    emit wideInt(w)
}
func cfgSetBool(obj, name, v) { emit jsnSet(obj, name, jsnBool(v)) }
func cfgSetInt(obj, name, v) { emit jsnSet(obj, name, jsnInt(v)) }
func cfgSetWide(obj, name, w) { emit jsnSet(obj, name, jsnWide(w)) }
func cfgSetText(obj, name, s) { emit jsnSet(obj, name, jsnStr(s)) }
func cfgClear(obj, name) { emit jsnSet(obj, name, jsnNull()) }

// ---------------------------------------------------------------------------
// Enums

func netModes() { emit cfgChoices("offline download_only standard") }
func sharePolicies() { emit cfgChoices("seed stop_when_complete remove_when_complete") }
func startupPolicies() { emit cfgChoices("ask_every_start remember_choice follow_system") }

func netModeLabel(mode) {
    if textEqual(mode, "download_only") { emit "Download only - block all uploads" }
    if textEqual(mode, "standard") { emit "Standard - sharing policies apply" }
    emit "Offline - no torrent networking"
}

func sharePolicyLabel(policy) {
    if textEqual(policy, "seed") { emit "Seed after completion" }
    if textEqual(policy, "remove_when_complete") { emit "Remove from Orbit when complete" }
    emit "Stop when complete"
}

func startupPolicyLabel(policy) {
    if textEqual(policy, "remember_choice") { emit "Keep this choice until I change it" }
    if textEqual(policy, "follow_system") { emit "Follow the current network" }
    emit "Ask every time Orbit starts"
}

func netProfileLabel(profile) {
    if textEqual(profile, "disconnected") { emit "Disconnected" }
    if textEqual(profile, "metered") { emit "Metered or cellular" }
    if textEqual(profile, "public") { emit "Public network" }
    if textEqual(profile, "private") { emit "Private or domain network" }
    emit "Unclassified network"
}

// Reads the last line of a network profile probe.
func netProfileParse(output) {
    let lines = textSplit(textTrim(output), 10)
    let last = textTrim(vecAt(lines, vecLen(lines) - 1))
    if vecContainsText(cfgChoices("disconnected metered public private"), last) { emit last }
    emit "unknown"
}

// ---------------------------------------------------------------------------
// Paths

func pathJoin(dir, name) {
    if textEmpty(dir) { emit name }
    let last = textAt(dir, len(dir) - 1)
    if last == 47 || last == 92 { emit textCat(dir, name) }
    emit textCat3(dir, "/", name)
}

func pathParent(path) {
    let i = len(path) - 1
    while i > 0 && (textAt(path, i) == 47 || textAt(path, i) == 92) { i -= 1 }
    while i >= 0 && textAt(path, i) != 47 && textAt(path, i) != 92 { i -= 1 }
    if i < 0 { emit "" }
    if i == 0 { emit textSlice(path, 0, 1) }
    emit textSlice(path, 0, i)
}

func pathIsAbsolute(path) {
    let n = len(path)
    if n == 0 { emit 0 }
    if textAt(path, 0) == 47 { emit 1 }
    if n >= 3 && isAlphaByte(textAt(path, 0)) && textAt(path, 1) == 58 && (textAt(path, 2) == 92 || textAt(path, 2) == 47) { emit 1 }
    if n >= 2 && textAt(path, 0) == 92 && textAt(path, 1) == 92 { emit 1 }
    emit 0
}

// override is the ORBIT_DATA_DIR value, or "" when unset.
func orbitDataDir(override, localData) {
    if !textEmpty(override) { emit override }
    emit pathJoin(localData, "Orbit")
}

func orbitDownloadDir(downloads) { emit pathJoin(downloads, "Orbit") }
func prefsPath(dataDir) { emit pathJoin(dataDir, "settings.json") }
func policiesPath(dataDir) { emit pathJoin(dataDir, "transfer-policies.json") }
func sessionPath(dataDir) { emit pathJoin(dataDir, "session") }

// ---------------------------------------------------------------------------
// Application settings

// downloadDir is the default download folder, normally orbitDownloadDir().
func prefsSchema(downloadDir) {
    let s = vecNew()
    let modes = netModes()
    let parent = pathParent(downloadDir)
    if textEmpty(parent) { parent = downloadDir }
    cfgField(s, "sharing_consent_recorded", 1, jsnBool(0), 0)
    cfgField(s, "network_mode", 7, jsnNull(), modes)
    cfgField(s, "block_all_uploads", 1, jsnBool(1), 0)
    cfgField(s, "default_share_policy", 6, jsnStr("stop_when_complete"), sharePolicies())
    cfgField(s, "dht_enabled", 1, jsnBool(1), 0)
    cfgField(s, "incoming_connections_enabled", 1, jsnBool(0), 0)
    cfgField(s, "listen_port_start", 2, jsnInt(49152), 0)
    cfgField(s, "listen_port_end", 2, jsnInt(49162), 0)
    cfgField(s, "upnp_enabled", 1, jsnBool(0), 0)
    cfgField(s, "auto_delete_torrent", 1, jsnBool(0), 0)
    cfgField(s, "start_paused", 1, jsnBool(0), 0)
    cfgField(s, "network_setup_completed", 1, jsnBool(0), 0)
    cfgField(s, "startup_network_policy", 6, jsnStr("ask_every_start"), startupPolicies())
    cfgField(s, "system_private_mode", 6, jsnStr("standard"), modes)
    cfgField(s, "system_public_mode", 6, jsnStr("download_only"), modes)
    cfgField(s, "system_metered_mode", 6, jsnStr("download_only"), modes)
    cfgField(s, "system_unknown_mode", 6, jsnStr("offline"), modes)
    cfgField(s, "default_download_dir", 5, jsnStr(downloadDir), 0)
    cfgField(s, "default_seed_ratio_percent", 3, jsnInt(200), 0)
    cfgField(s, "default_seed_time_minutes", 3, jsnInt(0), 0)
    cfgField(s, "download_limit_kib", 3, jsnInt(0), 0)
    cfgField(s, "upload_limit_kib", 3, jsnInt(0), 0)
    cfgField(s, "turtle_download_kib", 3, jsnInt(1024), 0)
    cfgField(s, "turtle_upload_kib", 3, jsnInt(128), 0)
    cfgField(s, "max_active_downloads", 4, jsnInt(3), 0)
    cfgField(s, "watch_folder", 5, jsnStr(pathJoin(parent, "Orbit Watch")), 0)
    cfgField(s, "watch_enabled", 1, jsnBool(0), 0)
    cfgField(s, "close_to_tray", 1, jsnBool(0), 0)
    emit s
}

func prefsNew(downloadDir) { emit cfgDefaults(prefsSchema(downloadDir)) }

func prefsDecode(b, downloadDir) {
    let schema = prefsSchema(downloadDir)
    if cfgBlank(b) { emit okResult(cfgDefaults(schema)) }
    let r = jsnDecode(b)
    if !resultOk(r) { emit r }
    emit cfgNormalize(schema, resultValue(r))
}

func prefsEncode(p) { emit jsnPretty(p) }

func prefsConfiguredMode(p) {
    if cfgHas(p, "network_mode") { emit cfgText(p, "network_mode") }
    if !cfgBool(p, "sharing_consent_recorded") { emit "offline" }
    if cfgBool(p, "block_all_uploads") { emit "download_only" }
    emit "standard"
}

func prefsEffectiveMode(p) {
    if cfgBool(p, "sharing_consent_recorded") { emit prefsConfiguredMode(p) }
    emit "offline"
}

func prefsModeForProfile(p, profile) {
    if textEqual(profile, "disconnected") { emit "offline" }
    if textEqual(profile, "metered") { emit cfgText(p, "system_metered_mode") }
    if textEqual(profile, "public") { emit cfgText(p, "system_public_mode") }
    if textEqual(profile, "private") { emit cfgText(p, "system_private_mode") }
    emit cfgText(p, "system_unknown_mode")
}

func cfgClamp(v, lo, hi) {
    if v < lo { emit lo }
    if v > hi { emit hi }
    emit v
}

// Network plan: [0 start session, 1 disable upload, 2 disable dht,
// 3 first port, 4 end port (exclusive), 5 enable upnp]. Ports are 0 when
// incoming connections are off.
func prefsNetworkPlan(p) {
    let mode = prefsEffectiveMode(p)
    let start = !textEqual(mode, "offline")
    let plan = recNew(6)
    recSet(plan, 0, start)
    recSet(plan, 1, !textEqual(mode, "standard"))
    recSet(plan, 2, !start || !cfgBool(p, "dht_enabled"))
    if start && cfgBool(p, "incoming_connections_enabled") {
        let first = cfgClamp(cfgInt(p, "listen_port_start"), 1024, 65534)
        let last = cfgClamp(cfgInt(p, "listen_port_end"), first, 65534)
        recSet(plan, 3, first)
        recSet(plan, 4, last + 1)
        recSet(plan, 5, cfgBool(p, "upnp_enabled"))
    }
    emit plan
}

func netPlanStart(plan) { emit recGet(plan, 0) }
func netPlanNoUpload(plan) { emit recGet(plan, 1) }
func netPlanNoDht(plan) { emit recGet(plan, 2) }
func netPlanPortStart(plan) { emit recGet(plan, 3) }
func netPlanPortEnd(plan) { emit recGet(plan, 4) }
func netPlanUpnp(plan) { emit recGet(plan, 5) }

func prefsSetMode(p, mode, consent) {
    cfgSetText(p, "network_mode", mode)
    cfgSetBool(p, "sharing_consent_recorded", consent)
    cfgSetBool(p, "block_all_uploads", !textEqual(mode, "standard"))
    emit p
}

func prefsNeedsSetup(p) {
    emit !cfgBool(p, "network_setup_completed") || textEqual(cfgText(p, "startup_network_policy"), "ask_every_start")
}

// Returns the settings to run with at launch. Stored settings are not changed.
func prefsStartup(stored, profile) {
    let p = cfgCopy(stored)
    if prefsNeedsSetup(p) {
        prefsSetMode(p, "offline", 0)
    } else if textEqual(cfgText(p, "startup_network_policy"), "follow_system") {
        prefsSetMode(p, prefsModeForProfile(p, profile), 1)
    }
    if !cfgBool(p, "sharing_consent_recorded") {
        cfgSetBool(p, "block_all_uploads", 1)
        cfgSetText(p, "default_share_policy", "stop_when_complete")
    }
    emit p
}

// Records the user's Network Setup choice. Returns the settings to persist.
func prefsConsent(edited) {
    let p = cfgCopy(edited)
    cfgSetBool(p, "network_setup_completed", 1)
    cfgSetBool(p, "sharing_consent_recorded", 1)
    cfgSetBool(p, "block_all_uploads", !textEqual(prefsConfiguredMode(p), "standard"))
    emit p
}

// Returns the settings to run with right after prefsConsent.
func prefsAfterConsent(persisted, profile) {
    let p = cfgCopy(persisted)
    let mode = prefsConfiguredMode(p)
    if textEqual(cfgText(p, "startup_network_policy"), "follow_system") { mode = prefsModeForProfile(p, profile) }
    emit prefsSetMode(p, mode, 1)
}

// ---------------------------------------------------------------------------
// Transfer policies

func policySchema() {
    let s = vecNew()
    cfgField(s, "share_policy", 6, jsnStr("stop_when_complete"), sharePolicies())
    cfgField(s, "seed_ratio_percent", 3, jsnInt(0), 0)
    cfgField(s, "seed_time_minutes", 3, jsnInt(0), 0)
    cfgField(s, "completed_at_unix", 8, jsnNull(), 0)
    cfgField(s, "seed_limit_reached", 1, jsnBool(0), 0)
    cfgField(s, "added_at_unix", 4, jsnInt(0), 0)
    cfgField(s, "source_torrent", 9, jsnNull(), 0)
    cfgField(s, "source_torrent_sha256", 9, jsnNull(), 0)
    cfgField(s, "delete_source_when_complete", 1, jsnBool(0), 0)
    cfgField(s, "completion_notified", 1, jsnBool(0), 0)
    cfgField(s, "source_deleted", 1, jsnBool(0), 0)
    cfgField(s, "tag", 5, jsnStr(""), 0)
    emit s
}

func policyNew() { emit cfgDefaults(policySchema()) }

// Policy for a transfer that has none yet.
func policyFromPrefs(p, now) {
    let pol = policyNew()
    jsnSet(pol, "share_policy", jsnGet(p, "default_share_policy"))
    jsnSet(pol, "seed_ratio_percent", jsnGet(p, "default_seed_ratio_percent"))
    jsnSet(pol, "seed_time_minutes", jsnGet(p, "default_seed_time_minutes"))
    cfgSetWide(pol, "added_at_unix", now)
    emit pol
}

// The store maps info-hash hex to policies.
func policiesNew() { emit jsnObject() }

func policiesDecode(b) {
    if cfgBlank(b) { emit okResult(policiesNew()) }
    let r = jsnDecode(b)
    if !resultOk(r) { emit r }
    let src = resultValue(r)
    if !jsnIsObject(src) { emit errResult("settings: expected a policy map") }
    let schema = policySchema()
    let out = policiesNew()
    let i = 0
    while i < jsnCount(src) {
        let one = cfgNormalize(schema, jsnItem(src, i))
        if !resultOk(one) { emit one }
        jsnSet(out, jsnKeyAt(src, i), resultValue(one))
        i += 1
    }
    emit okResult(out)
}

func policiesEncode(store) { emit jsnPretty(store) }

// Applies a user edit while keeping the engine-owned history.
func policyMerge(previous, edited) {
    let pol = cfgCopy(edited)
    let actionChanged = !textEqual(cfgText(previous, "share_policy"), cfgText(pol, "share_policy")) || cfgBool(previous, "delete_source_when_complete") != cfgBool(pol, "delete_source_when_complete")
    let limitsChanged = !wideEq(cfgWide(previous, "seed_ratio_percent"), cfgWide(pol, "seed_ratio_percent")) || !wideEq(cfgWide(previous, "seed_time_minutes"), cfgWide(pol, "seed_time_minutes"))
    if actionChanged { cfgSetBool(pol, "completion_notified", 0) }
    if actionChanged || limitsChanged { cfgSetBool(pol, "seed_limit_reached", 0) }
    jsnSet(pol, "source_torrent", jsnGet(previous, "source_torrent"))
    jsnSet(pol, "source_torrent_sha256", jsnGet(previous, "source_torrent_sha256"))
    jsnSet(pol, "completed_at_unix", jsnGet(previous, "completed_at_unix"))
    jsnSet(pol, "added_at_unix", jsnGet(previous, "added_at_unix"))
    if cfgBool(previous, "source_deleted") { cfgSetBool(pol, "source_deleted", 1) }
    emit pol
}

// ---------------------------------------------------------------------------
// Completion

// Returns the reason seeding should stop, or "".
func seedLimitReason(uploaded, downloaded, completedAt, ratio, minutes, now) {
    if wideGt(ratio, wideZero()) && wideGt(downloaded, wideZero()) {
        if wideGe(wideMul(uploaded, wide(100)), wideMul(downloaded, ratio)) { emit "ratio target reached" }
    }
    if wideGt(minutes, wideZero()) {
        let elapsed = wideMaxOf(wideSub(now, completedAt), wideZero())
        if wideGe(elapsed, wideMul(minutes, wide(60))) { emit "time target reached" }
    }
    emit ""
}

// Completion decision: [0 pause, 1 seed-limit notice, 2 delete source,
// 3 remove, 4 completion action, 5 changed, 6 error]
func completionPause(c) { emit recGet(c, 0) }
func completionSeedNotice(c) { emit recGet(c, 1) }
func completionDeleteSource(c) { emit recGet(c, 2) }
func completionRemove(c) { emit recGet(c, 3) }
func completionAction(c) { emit recGet(c, 4) }
func completionChanged(c) { emit recGet(c, 5) }
func completionError(c) { emit recGet(c, 6) }

// Checks whether a recorded source .torrent may be deleted. actual is the
// file's current SHA-256 hex, or "" when the file no longer exists.
func sourceDeleteCheck(pol, actual) {
    if !cfgHas(pol, "source_torrent") { emit errResult("no local source .torrent was recorded") }
    let path = cfgText(pol, "source_torrent")
    let lower = textLower(path)
    let stem = len(lower) - 9
    if !textEnds(lower, ".torrent") || stem < 0 || textAt(lower, stem) == 47 || textAt(lower, stem) == 92 {
        emit errResult(textCat("refused to delete non-.torrent source ", path))
    }
    if !cfgHas(pol, "source_torrent_sha256") { emit errResult(textCat3("refused to delete ", path, " because its original fingerprint is unavailable")) }
    if !textEmpty(actual) && !textEqual(actual, cfgText(pol, "source_torrent_sha256")) {
        emit errResult(textCat3("refused to delete ", path, " because the file changed after it was added"))
    }
    emit okResult(path)
}

// Evaluates a finished transfer. Updates completed_at_unix and
// seed_limit_reached in place. The caller performs the returned actions and
// then calls completionFinish.
func completionEvaluate(pol, uploaded, downloaded, paused, now) {
    let c = recNew(7)
    recSet(c, 1, "")
    recSet(c, 4, "")
    recSet(c, 6, "")
    if !cfgHas(pol, "completed_at_unix") {
        cfgSetWide(pol, "completed_at_unix", now)
        recSet(c, 5, 1)
    }
    let share = cfgText(pol, "share_policy")
    if textEqual(share, "stop_when_complete") && !paused { recSet(c, 0, 1) }
    if textEqual(share, "seed") {
        let reason = seedLimitReason(uploaded, downloaded, cfgWide(pol, "completed_at_unix"), cfgWide(pol, "seed_ratio_percent"), cfgWide(pol, "seed_time_minutes"), now)
        if !textEmpty(reason) {
            if !paused { recSet(c, 0, 1) }
            if !cfgBool(pol, "seed_limit_reached") {
                cfgSetBool(pol, "seed_limit_reached", 1)
                recSet(c, 1, reason)
                recSet(c, 5, 1)
            }
        }
    }
    if cfgBool(pol, "completion_notified") { emit c }
    if cfgBool(pol, "delete_source_when_complete") && !cfgBool(pol, "source_deleted") {
        let ok = sourceDeleteCheck(pol, "")
        if !resultOk(ok) {
            recSet(c, 6, resultError(ok))
            emit c
        }
        recSet(c, 2, 1)
    }
    let action = "kept in Orbit"
    if textEqual(share, "stop_when_complete") { action = "sharing stopped" }
    if textEqual(share, "remove_when_complete") {
        if !paused { recSet(c, 0, 1) }
        recSet(c, 3, 1)
        action = "removed from Orbit; downloaded files kept"
    }
    recSet(c, 4, action)
    emit c
}

// Marks completion handled and returns the text for the completion event.
func completionFinish(pol, c) {
    cfgSetBool(pol, "completion_notified", 1)
    let action = completionAction(c)
    if cfgBool(pol, "source_deleted") && cfgBool(pol, "delete_source_when_complete") {
        let out = binFromText(action)
        binAppend(out, 32)
        jsnUtf8(out, 183)
        binAppendText(out, " source .torrent deleted")
        emit binText(out)
    }
    emit action
}

// ---------------------------------------------------------------------------
// Storage preflight

func sizeUnit(i) {
    if i == 0 { emit "B" }
    if i == 1 { emit "KiB" }
    if i == 2 { emit "MiB" }
    if i == 3 { emit "GiB" }
    emit "TiB"
}

// Rounds half to even, matching Rust's float formatting.
func sizeRound(x) {
    let f = ffloor(x)
    let d = fsub(x, f)
    let half = fdiv(intToFloat(1), intToFloat(2))
    if fgt(d, half) { emit fadd(f, intToFloat(1)) }
    if flt(d, half) { emit f }
    if wideIsZero(wideMod(f, wide(2))) { emit f }
    emit fadd(f, intToFloat(1))
}

func sizeText(bytes) {
    if !wideGt(bytes, wideZero()) { emit "0 B" }
    let unit = 0
    let scale = wide(1)
    let k = wide(1024)
    while unit < 4 && wideGe(bytes, wideMul(scale, k)) {
        scale = wideMul(scale, k)
        unit += 1
    }
    let value = fdiv(bytes, scale)
    let body = ""
    if unit == 0 || wideGe(value, wide(10)) {
        body = wideText(sizeRound(value))
    } else {
        let tenths = wideInt(sizeRound(fmul(value, intToFloat(10))))
        body = textCat3(toStr(tenths / 10), ".", toStr(tenths % 10))
    }
    emit textCat3(body, " ", sizeUnit(unit))
}

// Validates a destination path before any disk access.
func preflightPath(destination) {
    let d = textTrim(destination)
    if textEmpty(d) { emit errResult("Choose a destination folder.") }
    if !pathIsAbsolute(d) { emit errResult("The destination must be an absolute path.") }
    emit okResult(d)
}

// Checks the facts gathered about a destination. isFile is set when the
// path exists and is not a folder. A negative available means unknown.
func preflightSpace(isFile, required, available) {
    if isFile { emit errResult("The destination points to a file, not a folder.") }
    if !wideIsNeg(available) && wideGt(required, available) {
        emit errResult(textCat3(textCat3("Not enough free space: ", sizeText(required), " required, "), sizeText(available), " available."))
    }
    emit okResult(available)
}
