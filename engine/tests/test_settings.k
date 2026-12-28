import "../core.k"
import "harness.k"
import "../json.k"
import "../settings.k"

func load(t) { emit prefsDecode(binFromText(t), "/home/u/Downloads/Orbit") }
func prefs(t) { emit resultValue(load(t)) }
func fresh() { emit prefsNew("/home/u/Downloads/Orbit") }

func consented(mode) {
    let p = fresh()
    cfgSetBool(p, "sharing_consent_recorded", 1)
    cfgSetText(p, "network_mode", mode)
    emit p
}

func testDefaults(s) {
    let p = fresh()
    check(s, "no consent", !cfgBool(p, "sharing_consent_recorded") && !cfgBool(p, "network_setup_completed"))
    checkText(s, "ask every start", cfgText(p, "startup_network_policy"), "ask_every_start")
    check(s, "uploads blocked", cfgBool(p, "block_all_uploads"))
    checkText(s, "offline", prefsEffectiveMode(p), "offline")
    checkText(s, "stop policy", cfgText(p, "default_share_policy"), "stop_when_complete")
    checkText(s, "watch folder", cfgText(p, "watch_folder"), "/home/u/Downloads/Orbit Watch")
    check(s, "opt-ins off", !cfgBool(p, "close_to_tray") && !cfgBool(p, "auto_delete_torrent"))
    checkText(s, "private", prefsModeForProfile(p, "private"), "standard")
    checkText(s, "public", prefsModeForProfile(p, "public"), "download_only")
    checkText(s, "metered", prefsModeForProfile(p, "metered"), "download_only")
    checkText(s, "unknown", prefsModeForProfile(p, "unknown"), "offline")
    checkText(s, "disconnected", prefsModeForProfile(p, "disconnected"), "offline")
    let plan = prefsNetworkPlan(p)
    check(s, "offline plan", !netPlanStart(plan) && netPlanNoUpload(plan) && netPlanNoDht(plan))
    check(s, "offline services", netPlanPortStart(plan) == 0 && !netPlanUpnp(plan))
    checkText(s, "blank file", prefsEffectiveMode(prefs("  \n")), "offline")
    emit 0
}

func testCodec(s) {
    let p = fresh()
    cfgSetBool(p, "sharing_consent_recorded", 1)
    cfgSetBool(p, "auto_delete_torrent", 1)
    cfgSetInt(p, "max_active_downloads", 2)
    cfgSetWide(p, "download_limit_kib", wideOf(lit("#4000000000")))
    let blob = prefsEncode(p)
    let r = prefsDecode(blob, "/other/Orbit")
    if checkOk(s, "round trip", r) {
        let q = resultValue(r)
        check(s, "same bytes", binEqual(blob, prefsEncode(q)))
        checkWide(s, "large u32", cfgWide(q, "download_limit_kib"), lit("#4000000000"))
        checkInt(s, "capped int", cfgInt(q, "download_limit_kib"), 2000000000)
        checkText(s, "dir kept", cfgText(q, "default_download_dir"), "/home/u/Downloads/Orbit")
    }
    checkText(s, "legacy", prefsEffectiveMode(prefs("{\"block_all_uploads\": false, \"default_share_policy\": \"seed\", \"watch_enabled\": false}")), "offline")
    checkText(s, "legacy download only", prefsEffectiveMode(prefs("{\"sharing_consent_recorded\":true,\"block_all_uploads\":true}")), "download_only")
    checkText(s, "legacy standard", prefsEffectiveMode(prefs("{\"sharing_consent_recorded\":true,\"block_all_uploads\":false}")), "standard")
    checkText(s, "null mode", prefsEffectiveMode(prefs("{\"sharing_consent_recorded\":true,\"network_mode\":null,\"extra\":1}")), "download_only")
    checkErr(s, "bad bool", load("{\"dht_enabled\":1}"), "dht_enabled")
    checkErr(s, "bad enum", load("{\"network_mode\":\"open\"}"), "network_mode")
    checkErr(s, "bad port", load("{\"listen_port_start\":70000}"), "out of range")
    checkErr(s, "negative", load("{\"upload_limit_kib\":-1}"), "out of range")
    checkErr(s, "fraction", load("{\"upload_limit_kib\":1.5}"), "integer")
    checkErr(s, "bad string", load("{\"watch_folder\":null}"), "watch_folder")
    checkErr(s, "not object", load("[]"), "object")
    checkErr(s, "bad json", load("{"), "json")
    emit 0
}

func testPlans(s) {
    let p = consented("offline")
    cfgSetBool(p, "block_all_uploads", 0)
    checkText(s, "explicit offline", prefsEffectiveMode(p), "offline")
    check(s, "explicit offline uploads", netPlanNoUpload(prefsNetworkPlan(p)))

    p = consented("download_only")
    cfgSetBool(p, "incoming_connections_enabled", 1)
    cfgSetBool(p, "upnp_enabled", 1)
    let plan = prefsNetworkPlan(p)
    check(s, "download only", netPlanStart(plan) && netPlanNoUpload(plan) && !netPlanNoDht(plan))
    check(s, "inclusive range", netPlanPortStart(plan) == 49152 && netPlanPortEnd(plan) == 49163)
    check(s, "upnp", netPlanUpnp(plan))
    cfgSetInt(p, "listen_port_start", 80)
    cfgSetInt(p, "listen_port_end", 65535)
    plan = prefsNetworkPlan(p)
    check(s, "clamped range", netPlanPortStart(plan) == 1024 && netPlanPortEnd(plan) == 65535)

    p = consented("standard")
    cfgSetBool(p, "dht_enabled", 0)
    cfgSetBool(p, "upnp_enabled", 1)
    plan = prefsNetworkPlan(p)
    check(s, "standard", netPlanStart(plan) && !netPlanNoUpload(plan) && netPlanNoDht(plan))
    check(s, "no upnp without listener", netPlanPortStart(plan) == 0 && !netPlanUpnp(plan))

    p = fresh()
    cfgSetText(p, "network_mode", "standard")
    check(s, "mode without consent", !netPlanStart(prefsNetworkPlan(p)))
    emit 0
}

func testStartup(s) {
    let stored = consented("standard")
    cfgSetBool(stored, "network_setup_completed", 1)
    cfgSetText(stored, "default_share_policy", "seed")
    let run = prefsStartup(stored, "private")
    checkText(s, "ask resets", prefsEffectiveMode(run), "offline")
    checkText(s, "ask resets sharing", cfgText(run, "default_share_policy"), "stop_when_complete")
    checkText(s, "stored untouched", prefsEffectiveMode(stored), "standard")

    cfgSetText(stored, "startup_network_policy", "remember_choice")
    checkText(s, "remembered", prefsEffectiveMode(prefsStartup(stored, "unknown")), "standard")
    cfgSetText(stored, "startup_network_policy", "follow_system")
    checkText(s, "follow system", prefsEffectiveMode(prefsStartup(stored, "public")), "download_only")
    cfgSetBool(stored, "network_setup_completed", 0)
    checkText(s, "first run", prefsEffectiveMode(prefsStartup(stored, "private")), "offline")

    let edited = fresh()
    cfgSetText(edited, "network_mode", "standard")
    let saved = prefsConsent(edited)
    check(s, "consent saved", cfgBool(saved, "sharing_consent_recorded") && cfgBool(saved, "network_setup_completed"))
    check(s, "consent unblocks", !cfgBool(saved, "block_all_uploads"))
    checkText(s, "after consent", prefsEffectiveMode(prefsAfterConsent(saved, "unknown")), "standard")
    cfgSetText(saved, "startup_network_policy", "follow_system")
    checkText(s, "after consent follow", prefsEffectiveMode(prefsAfterConsent(saved, "metered")), "download_only")

    checkText(s, "probe", netProfileParse("noise\r\nmetered\r\n"), "metered")
    checkText(s, "probe junk", netProfileParse("what"), "unknown")
    checkText(s, "mode label", netModeLabel("download_only"), "Download only - block all uploads")
    checkText(s, "share label", sharePolicyLabel("seed"), "Seed after completion")
    checkText(s, "startup label", startupPolicyLabel("follow_system"), "Follow the current network")
    checkText(s, "profile label", netProfileLabel("public"), "Public network")
    emit 0
}

func testPolicies(s) {
    let r = policiesDecode(binFromText("{\"abc\":{\"share_policy\":\"stop_when_complete\",\"source_torrent\":\"C:\\\\Downloads\\\\legal.torrent\",\"delete_source_when_complete\":true,\"completion_notified\":false,\"source_deleted\":false,\"tag\":\"linux\"}}"))
    if checkOk(s, "legacy policy", r) {
        let store = resultValue(r)
        let pol = jsnGet(store, "abc")
        checkText(s, "source path", cfgText(pol, "source_torrent"), "C:\\Downloads\\legal.torrent")
        check(s, "no fingerprint", !cfgHas(pol, "source_torrent_sha256"))
        let blob = policiesEncode(store)
        check(s, "policy round trip", binEqual(blob, policiesEncode(resultValue(policiesDecode(blob)))))
    }
    checkErr(s, "bad policy", policiesDecode(binFromText("{\"a\":{\"tag\":3}}")), "tag")
    checkErr(s, "bad map", policiesDecode(binFromText("[]")), "policy map")
    checkInt(s, "blank map", jsnCount(resultValue(policiesDecode(binFromText("")))), 0)

    let pol = policyFromPrefs(fresh(), wide(100))
    checkInt(s, "default ratio", cfgInt(pol, "seed_ratio_percent"), 200)
    cfgSetText(pol, "source_torrent", "/a.torrent")
    cfgSetBool(pol, "completion_notified", 1)
    cfgSetBool(pol, "seed_limit_reached", 1)
    let edit = cfgCopy(pol)
    cfgClear(edit, "source_torrent")
    cfgSetText(edit, "tag", "x")
    let m = policyMerge(pol, edit)
    check(s, "history kept", cfgHas(m, "source_torrent") && cfgBool(m, "completion_notified"))
    cfgSetInt(edit, "seed_ratio_percent", 300)
    m = policyMerge(pol, edit)
    check(s, "limit change", !cfgBool(m, "seed_limit_reached") && cfgBool(m, "completion_notified"))
    cfgSetText(edit, "share_policy", "seed")
    m = policyMerge(pol, edit)
    check(s, "action change", !cfgBool(m, "completion_notified"))
    emit 0
}

func testCompletion(s) {
    let z = wideZero()
    checkText(s, "ratio", seedLimitReason(wide(2000), wide(1000), wide(10), wide(200), z, wide(20)), "ratio target reached")
    checkText(s, "ratio short", seedLimitReason(wide(1999), wide(1000), wide(10), wide(200), z, wide(20)), "")
    checkText(s, "time", seedLimitReason(z, wide(1000), wide(100), z, wide(10), wide(700)), "time target reached")
    checkText(s, "time short", seedLimitReason(z, wide(1000), wide(100), z, wide(10), wide(699)), "")

    let pol = policyNew()
    let c = completionEvaluate(pol, z, wide(10), 0, wide(50))
    check(s, "stop pauses", completionPause(c) && completionChanged(c))
    checkInt(s, "completed at", cfgInt(pol, "completed_at_unix"), 50)
    checkText(s, "stop action", completionFinish(pol, c), "sharing stopped")
    c = completionEvaluate(pol, z, wide(10), 0, wide(60))
    check(s, "stop enforced again", completionPause(c) && textEmpty(completionAction(c)) && !completionChanged(c))

    pol = policyNew()
    cfgSetText(pol, "share_policy", "seed")
    cfgSetInt(pol, "seed_ratio_percent", 100)
    c = completionEvaluate(pol, z, wide(10), 0, wide(50))
    check(s, "seeding", !completionPause(c))
    checkText(s, "seed action", completionFinish(pol, c), "kept in Orbit")
    c = completionEvaluate(pol, wide(10), wide(10), 0, wide(60))
    check(s, "limit pauses", completionPause(c))
    checkText(s, "limit notice", completionSeedNotice(c), "ratio target reached")
    c = completionEvaluate(pol, wide(10), wide(10), 1, wide(70))
    check(s, "notice once", textEmpty(completionSeedNotice(c)) && !completionPause(c))

    pol = policyNew()
    cfgSetText(pol, "share_policy", "remove_when_complete")
    cfgSetBool(pol, "delete_source_when_complete", 1)
    c = completionEvaluate(pol, z, wide(10), 0, wide(50))
    check(s, "missing source", !textEmpty(completionError(c)) && !completionRemove(c))
    cfgSetText(pol, "source_torrent", "/d/x.txt")
    checkErr(s, "not torrent", sourceDeleteCheck(pol, ""), "non-.torrent")
    cfgSetText(pol, "source_torrent", "/d/.torrent")
    checkErr(s, "bare extension", sourceDeleteCheck(pol, ""), "non-.torrent")
    cfgSetText(pol, "source_torrent", "/d/x.TORRENT")
    checkErr(s, "no fingerprint", sourceDeleteCheck(pol, ""), "fingerprint")
    cfgSetText(pol, "source_torrent_sha256", "aa")
    checkErr(s, "changed", sourceDeleteCheck(pol, "bb"), "changed")
    checkOk(s, "matches", sourceDeleteCheck(pol, "aa"))
    checkOk(s, "already gone", sourceDeleteCheck(pol, ""))
    c = completionEvaluate(pol, z, wide(10), 0, wide(50))
    check(s, "remove flow", completionDeleteSource(c) && completionRemove(c) && completionPause(c))
    cfgSetBool(pol, "source_deleted", 1)
    check(s, "deleted suffix", textEnds(completionFinish(pol, c), "source .torrent deleted"))
    emit 0
}

func testStorage(s) {
    checkText(s, "zero", sizeText(wideZero()), "0 B")
    checkText(s, "bytes", sizeText(wide(512)), "512 B")
    checkText(s, "kib", sizeText(wide(1536)), "1.5 KiB")
    checkText(s, "mib", sizeText(wide(20971520)), "20 MiB")
    checkText(s, "gib", sizeText(wideOf(lit("#2684354560"))), "2.5 GiB")
    checkText(s, "tib", sizeText(wideOf(lit("#1099511627776000"))), "1000 TiB")
    checkErr(s, "empty dest", preflightPath("  "), "Choose")
    checkErr(s, "relative", preflightPath("dl"), "absolute")
    checkOk(s, "unix", preflightPath(" /dl "))
    checkOk(s, "windows", preflightPath("C:\\dl"))
    checkErr(s, "file", preflightSpace(1, wide(1), wide(10)), "file")
    checkErr(s, "space", preflightSpace(0, wide(2048), wide(1024)), "Not enough free space: 2.0 KiB required, 1.0 KiB available.")
    checkOk(s, "fits", preflightSpace(0, wide(1), wide(1)))
    checkOk(s, "unknown space", preflightSpace(0, wide(1), wideSub(wideZero(), wide(1))))
    checkText(s, "data dir", orbitDataDir("", "/d"), "/d/Orbit")
    checkText(s, "override", orbitDataDir("/o", "/d"), "/o")
    checkText(s, "prefs path", prefsPath("/o"), "/o/settings.json")
    checkText(s, "policies path", policiesPath("/o/"), "/o/transfer-policies.json")
    checkText(s, "session path", sessionPath("/o"), "/o/session")
    checkText(s, "download dir", orbitDownloadDir("/dl"), "/dl/Orbit")
    checkText(s, "root parent", pathParent("/x"), "/")
    emit 0
}

just run {
    let s = suiteNew("settings")
    testDefaults(s)
    testCodec(s)
    testPlans(s)
    testStartup(s)
    testPolicies(s)
    testCompletion(s)
    testStorage(s)
    suiteDone(s)
}
