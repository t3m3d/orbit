#!/usr/bin/env kr
// Orbit's macOS interface: KryptScript with obj-k, Socam, and KapsuleUI
// colour tokens. No Swift/Obj-C UI.
import "k:objk"
import "k:choc_macos"
import "k:objk_layout"
import "k:objc"
import "k:socam/app"
import "k:socam/window"
import "k:socam/events"
import "k:socam/delegate"
import "k:kapsuleui/geometry"
import "head:cocoa"
import "head:objc"

// Orbit's palette, expressed as KapsuleUI "r,g,b,a" colour tokens.
func tokenWindow() { emit colorRGB(22, 16, 31) }
func tokenField() { emit colorRGB(36, 25, 52) }
func tokenText() { emit colorRGB(242, 234, 255) }
func tokenAccent() { emit colorRGB(183, 255, 60) }
func themeColor(token) { emit okGlassColor(token) }

func purpleWindow(win) {
    okSetWindowBg(win, themeColor(tokenWindow()))
    socamWindowTransparentTitlebar(win)
    okAppearance(win, "NSAppearanceNameDarkAqua")
    let content = socamWindowContentView(win)
    okSend1(content, "setWantsLayer:", 1)
    okSend1(okSend(content, "layer"), "setBackgroundColor:", okSend(themeColor(tokenWindow()), "CGColor"))
    emit 1
}
func purpleField(control) {
    okBackground(control, 1)
    okSetBg(control, themeColor(tokenField()))
    okSetTextColor(control, themeColor(tokenText()))
    okSend1(control, "setFocusRingType:", 1)
    emit control
}
func inputH(win, x, y, w, h) {
    emit purpleField(okField(win, x, y, w, h))
}
func alertH() {
    let alert = allocInit("NSAlert")
    purpleWindow(okSend(alert, "window"))
    emit alert
}
func choosePath(title, folders) {
    let panel = okSend(okCls("NSOpenPanel"), "openPanel")
    okSend1(panel, "setTitle:", nsString(title))
    okSend1(panel, "setCanChooseFiles:", 1 - folders)
    okSend1(panel, "setCanChooseDirectories:", folders)
    okSend1(panel, "setAllowsMultipleSelection:", 0)
    purpleWindow(panel)
    if okSend(panel, "runModal") != 1 { emit "" }
    emit str(okSend(okSend(panel, "URL"), "path"))
}

func appH() { emit okSharedApp() }
func urlH(text) { emit okSend1(okCls("NSURL"), "URLWithString:", nsString(text)) }
func fileUrlH(path) { emit okSend1(okCls("NSURL"), "fileURLWithPath:", nsString(path)) }
func boolH(value) { emit okSend1(okCls("NSNumber"), "numberWithBool:", value) }
func isOn(value) { if value == 0 { emit 0 } emit okSend(value, "boolValue") }
func windowH(title, width, height) {
    let win = socamWindowCreate(0, 0, width, height, title)
    okSend1(win, "setReleasedWhenClosed:", 0)
    okSend1(win, "setRestorable:", 0)
    purpleWindow(win)
    okSend(win, "center")
    emit win
}
func get(key) { emit okGet(appH(), "orbit." + key) }
func put(key, value) { okSet(appH(), "orbit." + key, value) emit 1 }
func flag(key) { emit okNumberValue(get(key)) }
func setFlag(key, value) { put(key, okNumber(value)) emit 1 }
func dict() { emit okSend(okCls("NSMutableDictionary"), "dictionary") }
func set(d, key, value) { okSend2(d, "setObject:forKey:", value, nsString(key)) emit 1 }
func at(d, key) {
    let value = okSend1(d, "objectForKey:", nsString(key))
    if value == okSend(okCls("NSNull"), "null") { emit 0 }
    emit value
}
func str(o) { emit nsToStr(o) }
func field(key) { emit okText(get(key)) }
func jsonData(o) { emit okSend3(okCls("NSJSONSerialization"), "dataWithJSONObject:options:error:", o, 0, 0) }
func decode(data) { if data == 0 { emit 0 } emit okSend3(okCls("NSJSONSerialization"), "JSONObjectWithData:options:error:", data, 1, 0) }
func action(name) { let d = dict() set(d, "action", nsString(name)) emit d }
func send(d) {
    if okSend(get("task"), "isRunning") != 1 { okSetText(get("status"), "Torrent core stopped. Quit and reopen Orbit.") emit 0 }
    let data = jsonData(d)
    okSend1(get("input"), "writeData:", data)
    okSend1(get("input"), "writeData:", okSend1(nsString("\n"), "dataUsingEncoding:", 4))
    emit 1
}
func command(name) { send(action(name)) emit 1 }

// ── Browser handoff ────────────────────────────────────────────────────
// macOS records the *path* of the app that claims a scheme/content type.
// A build-folder copy is therefore a trap: rebuilding replaces the bundle and
// the association silently rots. Detect that, and report what macOS actually
// resolved instead of assuming the request worked.
func bundlePath() { emit str(okSend(okSend(okCls("NSBundle"), "mainBundle"), "bundlePath")) }
func isInstalledPath() {
    let path = bundlePath()
    if indexOf(path, "/native/target/") >= 0 { emit 0 }
    if indexOf(path, "/var/folders/") >= 0 { emit 0 }
    if indexOf(path, "/private/tmp/") >= 0 { emit 0 }
    if indexOf(path, "/tmp/") >= 0 { emit 0 }
    emit 1
}
func samePath(a, b) {
    if a == "" || b == "" { emit 0 }
    let left = str(okSend(nsString(a), "stringByResolvingSymlinksInPath"))
    let right = str(okSend(nsString(b), "stringByResolvingSymlinksInPath"))
    if left == right { emit 1 }
    emit 0
}
func appPathForURL(url) {
    if url == 0 { emit "" }
    let application = okSend1(okSend(okCls("NSWorkspace"), "sharedWorkspace"), "URLForApplicationToOpenURL:", url)
    if application == 0 { emit "" }
    emit str(okSend(application, "path"))
}
func magnetSample() { emit "magnet:?xt=urn:btih:0000000000000000000000000000000000000000" }
func torrentProbe() {
    let path = str(get("directory")) + "/link-handler.torrent"
    let manager = okSend(okCls("NSFileManager"), "defaultManager")
    // An empty descriptor only identifies the .torrent file type to LaunchServices.
    if okSend1(manager, "fileExistsAtPath:", nsString(path)) != 1 {
        okSend2(okSend1(nsString(""), "dataUsingEncoding:", 4), "writeToFile:atomically:", nsString(path), 1)
    }
    emit path
}
func currentMagnetHandler() { emit appPathForURL(urlH(magnetSample())) }
func currentTorrentHandler() { emit appPathForURL(fileUrlH(torrentProbe())) }
func appName(path) {
    if path == "" { emit "no handler" }
    let name = okSend1(okSend(okCls("NSFileManager"), "defaultManager"), "displayNameAtPath:", nsString(path))
    if name == 0 { emit path }
    emit str(name)
}
func handlerPart(label, path) {
    if path == "" { emit label + ": no default app" }
    if samePath(path, bundlePath()) == 1 { emit label + ": this copy of Orbit" }
    emit label + ": " + appName(path) + " at " + path
}
func handlerReport() {
    emit handlerPart("Magnet links", currentMagnetHandler()) + "\n" + handlerPart(".torrent files", currentTorrentHandler())
}
func handlesBoth() {
    let ours = bundlePath()
    if samePath(currentMagnetHandler(), ours) == 0 { emit 0 }
    if samePath(currentTorrentHandler(), ours) == 0 { emit 0 }
    emit 1
}
func refreshHandler(announce) {
    let report = handlerReport()
    let ours = handlesBoth()
    okToolTip(get("browser"), report)
    if ours == 1 { okTitle(get("browser"), "Default Torrent App: Orbit") }
    else { okTitle(get("browser"), "Make Orbit Default…") }
    if get("defaultapp") != 0 {
        okToolTip(get("defaultapp"), report)
        okToolTip(get("defaultstatus"), report)
        if ours == 1 {
            okTitle(get("defaultapp"), "Orbit Is the Default — Check Again…")
            okSetText(get("defaultstatus"), "This copy of Orbit handles .torrent files and magnet links.")
        } else {
            okTitle(get("defaultapp"), "Make Orbit the Default Torrent App…")
            okSetText(get("defaultstatus"), "Choose Orbit for .torrent files and magnet links.")
        }
    }
    if announce == 1 && ours == 1 {
        let alert = alertH()
        okSend1(alert, "setMessageText:", nsString("Orbit is your default torrent app"))
        okSend1(alert, "setInformativeText:", nsString("Magnet links and .torrent files now open in this copy of Orbit.\n\n" + report))
        okSend(alert, "runModal")
    }
    emit 1
}
// The layout is a fixed 1120x800 design; pinning the header to the top and
// letting the transfers table take the extra height keeps resizing usable.
func layout() {
    let content = socamWindowContentView(get("window"))
    let width = okViewWidth(content)
    let height = okViewHeight(content)
    if width == okNumberValue(get("lastwidth")) && height == okNumberValue(get("lastheight")) { emit 0 }
    put("lastwidth", okNumber(width))
    put("lastheight", okNumber(height))
    okFrame(get("headericon"), 24, height - 52, 30, 30)
    okFrame(get("titlelabel"), 62, height - 54, 120, 34)
    okFrame(get("subtitle"), 190, height - 49, 410, 24)
    okFrame(get("status"), 620, height - 49, width - 644, 24)
    okFrame(get("addlink"), 24, height - 134, 160, 30)
    okFrame(get("opentorrent"), 196, height - 134, 170, 30)
    okFrame(get("browser"), 378, height - 134, 260, 30)
    okFrame(get("hint"), 660, height - 129, width - 684, 24)
    okFrame(get("tablescroll"), 24, 184, width - 48, height - 336)
    okFrame(get("modesummary"), 180, 106, width - 204, 22)
    okFrame(get("footnote1"), 24, 62, width - 48, 24)
    okFrame(get("footnote2"), 24, 28, width - 48, 24)
    emit 1
}
func labelH(win, title, x, y, w, h) {
    let v = okLabel(win, title, x, y, w, h)
    okSetTextColor(v, themeColor(tokenText()))
    emit v
}
// The app icon as a header badge: same artwork as the Dock icon.
func headerIcon(win, x, y, size) {
    let view = okImageView(win, x, y, size, size)
    let path = okBundledResource("orbit-icon.png")
    if path == "" { print("header icon: orbit-icon.png missing from Resources") }
    if path != "" {
        if okImageFromFile(view, path) == "0" { print("header icon: orbit-icon.png could not be decoded") }
    }
    emit view
}
func tableH(win, x, y, w, h) {
    let table = okTable(win, x, y, w, h)
    let scroll = okSend(table, "enclosingScrollView")
    okBackground(scroll, 1)
    okSetBg(scroll, themeColor(tokenField()))
    okSetBg(table, themeColor(tokenField()))
    emit table
}
func columnH(table, key, title, width) {
    let column = okColumn(table, key, title, width)
    okEditable(column, 0)
    okSetTextColor(okSend(column, "dataCell"), themeColor(tokenText()))
    emit column
}
func popup(win, x, y, w, values) {
    let control = okPopup(win, x, y, w, 28)
    okSend1(okSend(control, "cell"), "setArrowPosition:", 2)
    let i = 0
    while i < okArrayCount(values) {
        okPopupAdd(control, str(okArrayGet(values, i)))
        i += 1
    }
    emit control
}
func buttonH(win, title, x, y, w) {
    let b = okButton(win, title, x, y, w, 30)
    okSend1(b, "setBezelStyle:", 1)
    emit b
}
func settingsNow() { emit at(get("state"), "settings") }
func defaultFolder() { emit str(at(settingsNow(), "default_download_dir")) }
func revisionNow() { emit okNumberValue(at(get("state"), "revision")) }
// Mirrors the engine: no mode is active until the user has applied one.
func effectiveMode(settings) {
    if isOn(at(settings, "sharing_consent_recorded")) != 1 { emit "offline" }
    let mode = str(at(settings, "network_mode"))
    if mode == "" {
        if isOn(at(settings, "block_all_uploads")) == 1 { emit "download_only" }
        emit "standard"
    }
    emit mode
}
func rows() { emit at(get("state"), "torrents") }
func preview() { emit at(get("state"), "preview") }
func selected() {
    let index = okSend(get("table"), "selectedRow")
    if index < 0 || index >= okArrayCount(rows()) { emit 0 }
    emit okArrayGet(rows(), index)
}
func rowCommand(name) {
    let row = selected()
    if row == 0 { okSetText(get("status"), "Select a transfer first.") emit 0 }
    let d = action(name) set(d, "id", at(row, "id")) send(d) emit 1
}
func pauseSelected(self, cmd, sender) { rowCommand("pause") emit 1 }
func resumeSelected(self, cmd, sender) { rowCommand("resume") emit 1 }
func pauseAll(self, cmd, sender) { command("pause_all") emit 1 }
func resumeAll(self, cmd, sender) { command("resume_all") emit 1 }
func openFolder(self, cmd, sender) {
    let row = selected()
    if row != 0 { okOpenPath(str(at(row, "output_folder"))) }
    else { okOpenPath(defaultFolder()) }
    emit 1
}
func revealRow(table) {
    let row = selected()
    if row != 0 { okReveal(str(at(row, "output_folder"))) }
    emit 1
}
func copyMagnet(self, cmd, sender) {
    let row = selected()
    if row != 0 { okSetClipboard("magnet:?xt=urn:btih:" + str(at(row, "info_hash"))) }
    emit 1
}
func removeSelected(self, cmd, sender) {
    if selected() == 0 { emit 1 }
    let alert = alertH()
    okSend1(alert, "setMessageText:", nsString("Remove this transfer?"))
    okSend1(alert, "setInformativeText:", nsString("Keep Files removes it from Orbit. Delete Data permanently deletes its downloaded content."))
    okSend1(alert, "addButtonWithTitle:", nsString("Cancel"))
    okSend1(alert, "addButtonWithTitle:", nsString("Keep Files"))
    okSend1(alert, "addButtonWithTitle:", nsString("Delete Data"))
    let choice = okSend(alert, "runModal")
    if choice == 1001 { rowCommand("forget") }
    if choice == 1002 { rowCommand("delete_data") }
    emit 1
}
func requestPreview(source) {
    if len(trim(source)) == 0 { emit 0 }
    okArrayAdd(get("pending"), nsString(trim(source)))
    socamWindowShow(get("window"), appH())
    emit 1
}
func onPreview(self, cmd, sender) {
    let alert = alertH()
    okSend1(alert, "setMessageText:", nsString("Add Link"))
    okSend1(alert, "setInformativeText:", nsString("Paste a magnet link or HTTP(S) torrent URL. Orbit previews files before starting a transfer."))
    okSend1(alert, "addButtonWithTitle:", nsString("Preview"))
    okSend1(alert, "addButtonWithTitle:", nsString("Cancel"))
    okSend1(alert, "setAccessoryView:", get("source"))
    okSend1(okSend(alert, "window"), "setInitialFirstResponder:", get("source"))
    if okSend(alert, "runModal") == 1000 { requestPreview(field("source")) }
    emit 1
}
func useBrowserLinks(self, cmd, sender) {
    let installed = isInstalledPath()
    let path = bundlePath()
    let alert = alertH()
    okSend1(alert, "setMessageText:", nsString("Make Orbit your default torrent app?"))
    let detail = "Make this copy of Orbit the macOS handler for magnet links and .torrent files. Your browser or macOS may ask before opening Orbit. HTTP torrent links download a .torrent file first; open that file with Orbit.\n\nCurrent handlers\n" + handlerReport()
    if installed == 0 {
        detail = "Orbit is running from a build folder:\n" + path + "\n\nmacOS records this exact location as the link handler, so browser links stop working when the build is replaced. Move Orbit.app to /Applications (or another permanent folder), open it there, and choose this again.\n\nCurrent handlers\n" + handlerReport()
    }
    okSend1(alert, "setInformativeText:", nsString(detail))
    okSend1(alert, "addButtonWithTitle:", nsString("Cancel"))
    if installed == 1 {
        okSend1(alert, "addButtonWithTitle:", nsString("Use Orbit"))
        if okSend(alert, "runModal") != 1001 { emit 1 }
    } else {
        okSend1(alert, "addButtonWithTitle:", nsString("Reveal Orbit.app"))
        okSend1(alert, "addButtonWithTitle:", nsString("Use This Build Anyway"))
        let choice = okSend(alert, "runModal")
        if choice == 1001 { okReveal(path) emit 1 }
        if choice != 1002 { emit 1 }
    }
    let workspace = okSend(okCls("NSWorkspace"), "sharedWorkspace")
    let applicationURL = okSend(okSend(okCls("NSBundle"), "mainBundle"), "bundleURL")
    okSend3(workspace, "setDefaultApplicationAtURL:toOpenURLsWithScheme:completionHandler:", applicationURL, nsString("magnet"), 0)
    okSend3(workspace, "setDefaultApplicationAtURL:toOpenContentTypeOfFileAtURL:completionHandler:", applicationURL, fileUrlH(torrentProbe()), 0)
    put("handlerchecks", okNumber(0))
    put("handlerwait", okNumber(1))
    okToolTip(get("browser"), "Default torrent app requested. Waiting for macOS to confirm…")
    if get("defaultstatus") != 0 { okSetText(get("defaultstatus"), "Waiting for macOS confirmation…") }
    emit 1
}
func chooseTorrent(self, cmd, sender) {
    let path = choosePath("Open a .torrent file", 0)
    if path != "" { requestPreview(path) }
    emit 1
}
func chooseDestination(self, cmd, sender) {
    // Keep the folder panel above the floating preview window.
    okSend1(get("previewwin"), "setLevel:", 0)
    let path = choosePath("Orbit download folder", 1)
    okSend1(get("previewwin"), "setLevel:", 3)
    if path != "" { okSetText(get("destination"), path) }
    emit 1
}
func chooseDefaultFolder(self, cmd, sender) {
    let path = choosePath("Orbit default download folder", 1)
    if path != "" { okSetText(get("defaultfolder"), path) }
    emit 1
}
func applySettings(self, cmd, sender) {
    let index = okPopupIndex(get("mode"))
    let mode = "offline"
    if index == 1 { mode = "download_only" }
    if index == 2 { mode = "standard" }
    if index == 2 {
        let alert = alertH()
        okSend1(alert, "setMessageText:", nsString("Enable BitTorrent sharing?"))
        okSend1(alert, "setInformativeText:", nsString("Standard mode allows uploads. Trackers, peers, DHT and engine-managed PEX can reveal your IP address. This does not provide anonymity."))
        okSend1(alert, "addButtonWithTitle:", nsString("Cancel"))
        okSend1(alert, "addButtonWithTitle:", nsString("Enable Standard"))
        if okSend(alert, "runModal") != 1001 { emit 1 }
    }
    let d = action("configure")
    set(d, "mode", nsString(mode))
    set(d, "destination", nsString(trim(field("defaultfolder"))))
    set(d, "dht", boolH(okState(get("dht"))))
    set(d, "remember", boolH(okState(get("remember"))))
    set(d, "down_kib", okNumber(okSend(get("down"), "intValue")))
    set(d, "up_kib", okNumber(okSend(get("up"), "intValue")))
    // Reconfiguring restarts the core and drops any preview in flight.
    if send(d) == 1 { setFlag("resolving", 0) }
    emit 1
}
// Networking lives in its own window so the main window stays a transfer list.
// It uses the same purple theme as the rest of the app, title bar included.
// AppKit still writes window-restore state for the bundle and then fails reading
// it on the next launch. Orbit restores nothing, so that state is dropped first.
func preparePersistence() {
    // Rely on the delegate refusing to save/restore state, not on AppKit's
    // ignore flag (which redirects state writes to a temp bundle and then
    // fails to restore them next launch).
    let defaults = okSend(okCls("NSUserDefaults"), "standardUserDefaults")
    okSend2(defaults, "setBool:forKey:", 0, nsString("NSQuitAlwaysKeepsWindows"))
    emit 1
}
// Shown once per Mac: the two notes that used to sit at the bottom of the
// window, so they are read before the first download.
func showWelcome() {
    let win = get("welcomewin")
    if win == 0 {
        win = windowH("Orbit — Before You Start", 520, 330)
        let heading = labelH(win, "ORBIT", 24, 280, 200, 30)
        okSetTextColor(heading, themeColor(tokenAccent()))
        labelH(win, "Orbit stays Offline until you choose a network mode in Settings. Uploads stay blocked unless you enable Standard.", 24, 232, 470, 40)
        labelH(win, "DHT and PEX can expose your IP address.", 24, 206, 470, 24)
        labelH(win, "Closing this window quits Orbit and stops transfers.", 24, 164, 470, 24)
        labelH(win, "Settings and resume data stay on this Mac.", 24, 138, 470, 24)
        labelH(win, "Network mode, DHT and speed limits live in Settings (⌘,).", 24, 96, 470, 24)
        let choose = buttonH(win, "Choose Network Mode…", 24, 40, 210)
        socamOnActivateKeyed(choose, "welcomesettings", funcptr(welcomeSettings))
        let ok = buttonH(win, "Stay Offline", 366, 40, 130)
        socamOnActivateKeyed(ok, "welcomeok", funcptr(closeWelcome))
        put("welcomewin", win)
    }
    socamWindowShow(win, appH())
    emit 1
}
func closeWelcome(self, cmd, sender) { okSend1(get("welcomewin"), "orderOut:", 0) emit 1 }
func welcomeSettings(self, cmd, sender) {
    closeWelcome(0, 0, 0)
    openSettings(0, 0, 0)
    emit 1
}
func settingsControls(win) {
    labelH(win, "DEFAULT TORRENT APP", 24, 488, 470, 26)
    put("defaultapp", buttonH(win, "Make Orbit the Default Torrent App…", 24, 450, 472))
    socamOnActivateKeyed(get("defaultapp"), "defaulttorrent", funcptr(useBrowserLinks))
    put("defaultstatus", labelH(win, "Choose Orbit for .torrent files and magnet links.", 24, 420, 472, 24))
    labelH(win, "DOWNLOADS", 24, 376, 470, 26)
    put("defaultfolder", inputH(win, 24, 342, 340, 28))
    okToolTip(get("defaultfolder"), "Default download folder for new transfers")
    let folderButton = buttonH(win, "Choose…", 376, 341, 120)
    socamOnActivateKeyed(folderButton, "defaultfolder", funcptr(chooseDefaultFolder))
    labelH(win, "NETWORK", 24, 292, 300, 28)
    labelH(win, "Uploads stay blocked unless you choose Standard, which needs a confirmation.", 24, 262, 470, 22)
    let modes = okArray()
    okArrayAdd(modes, nsString("Offline"))
    okArrayAdd(modes, nsString("Download Only (recommended)"))
    okArrayAdd(modes, nsString("Standard (sharing)"))
    put("mode", popup(win, 24, 220, 300, modes))
    put("dht", okCheckbox(win, "Use DHT for peer discovery", 24, 184, 320, 26))
    put("remember", okCheckbox(win, "Remember this choice at startup", 24, 154, 320, 26))
    labelH(win, "Down / Up KiB/s (0 = unlimited)", 24, 116, 230, 22)
    put("down", inputH(win, 260, 112, 80, 26))
    put("up", inputH(win, 352, 112, 80, 26))
    let applyButton = buttonH(win, "Apply", 268, 58, 110)
    socamOnActivateKeyed(applyButton, "settingsapply", funcptr(applySettings))
    put("settingsapply", applyButton)
    let closeButton = buttonH(win, "Close", 386, 58, 110)
    socamOnActivateKeyed(closeButton, "settingsclose", funcptr(closeSettings))
    put("settingsclose", closeButton)
    emit 1
}
func openSettings(self, cmd, sender) {
    let win = get("settingswin")
    if win == 0 {
        win = windowH("Orbit Settings", 520, 540)
        settingsControls(win)
        put("settingswin", win)
    }
    if get("state") != 0 { syncSettingsControls(settingsNow()) }
    refreshHandler(0)
    socamWindowShow(win, appH())
    emit 1
}
func closeSettings(self, cmd, sender) {
    okSend1(get("settingswin"), "orderOut:", 0)
    emit 1
}
func syncSettingsControls(settings) {
    let mode = effectiveMode(settings)
    let index = 0
    if mode == "download_only" { index = 1 }
    if mode == "standard" { index = 2 }
    okPopupSelect(get("mode"), index)
    okSetText(get("defaultfolder"), str(at(settings, "default_download_dir")))
    okSetState(get("dht"), okSend(at(settings, "dht_enabled"), "boolValue"))
    okSetState(get("remember"), str(at(settings, "startup_network_policy")) == "remember_choice")
    okSetText(get("down"), str(at(settings, "download_limit_kib")))
    okSetText(get("up"), str(at(settings, "upload_limit_kib")))
    emit 1
}
func settingsSummary(state) {
    let settings = at(state, "settings")
    let mode = effectiveMode(settings)
    let label = "Offline"
    if mode == "download_only" { label = "Download Only" }
    if mode == "standard" { label = "Standard (sharing)" }
    let dht = "DHT off"
    if okSend(at(settings, "dht_enabled"), "boolValue") == 1 { dht = "DHT on" }
    emit "Mode: " + label + "  ·  " + dht + "  ·  " + str(at(settings, "download_limit_kib")) + "/" + str(at(settings, "upload_limit_kib")) + " KiB/s"
}
// BEP 47 padding files only align real files to piece boundaries. They are not
// user content, so they stay selected for the transfer but stay out of the picker.
func paddingFile(name) {
    if indexOf(name, "___padding_file") >= 0 { emit 1 }
    emit 0
}
// The picker counts and indexes only real files, derived from the current
// preview on each query; nothing is cached between snapshots.
func visibleFileCount() {
    let files = at(preview(), "files")
    let total = okArrayCount(files)
    let i = 0
    let n = 0
    while i < total {
        if paddingFile(str(at(okArrayGet(files, i), "name"))) == 0 { n += 1 }
        i += 1
    }
    emit n
}
func visibleFileAt(index) {
    let files = at(preview(), "files")
    let total = okArrayCount(files)
    let i = 0
    let seen = 0
    let found = 0
    while i < total {
        let file = okArrayGet(files, i)
        if paddingFile(str(at(file, "name"))) == 0 {
            if seen == index { found = file }
            seen += 1
        }
        i += 1
    }
    emit found
}
// The transfer table and the file picker use separate delegate classes, so the
// picker's rows can never be painted as transfer rows.
func dsRows(self, cmd, table) {
    emit okArrayCount(rows())
}
func fileRows(self, cmd, table) {
    emit visibleFileCount()
}
func fileValue(self, cmd, table, column, index) {
    let file = visibleFileAt(index)
    let text = ""
    if file != 0 {
        let marker = "[  ] "
        if okSend(at(file, "selected"), "boolValue") == 1 { marker = "[✓] " }
        text = marker + str(at(file, "name")) + "   ·   " + str(at(file, "length")) + " bytes"
    }
    emit nsString(text)
}
func dsValue(self, cmd, table, column, index) {
    if index >= okArrayCount(rows()) { emit nsString("") }
    let row = okArrayGet(rows(), index)
    let key = str(okSend(column, "identifier"))
    if key == "progress" {
        let total = okSend(at(row, "total"), "longLongValue")
        let percent = 0
        if total > 0 { percent = okSend(at(row, "downloaded"), "longLongValue") * 100 / total }
        emit nsString("" + percent + "%")
    }
    emit at(row, key)
}
func selectedFileCount() {
    let files = at(preview(), "files")
    let i = 0
    let n = 0
    while i < okArrayCount(files) {
        let file = okArrayGet(files, i)
        if paddingFile(str(at(file, "name"))) == 0 && isOn(at(file, "selected")) == 1 { n += 1 }
        i += 1
    }
    emit n
}
func previewMessage(text) {
    okSetText(get("previewstatus"), text)
    okToolTip(get("previewstatus"), text)
    emit 1
}
func refreshPreview() {
    let table = get("previewtable")
    let row = okSend(table, "selectedRow")
    okReload(table)
    if row >= 0 { okSelectRow(table, row, 0) }
    let chosen = selectedFileCount()
    previewMessage("" + chosen + " of " + visibleFileCount() + " files selected. Click a file to include or skip it.")
    let ready = 0
    if chosen > 0 && flag("adding") == 0 { ready = 1 }
    okEnabled(get("add"), ready)
    emit 1
}
func toggleFileAt(index) {
    if flag("adding") == 1 { emit 0 }
    let file = visibleFileAt(index)
    if file == 0 { emit 0 }
    set(file, "selected", boolH(1 - isOn(at(file, "selected"))))
    refreshPreview()
    emit 1
}
func previewTableClicked(table) {
    toggleFileAt(okSend(table, "clickedRow"))
    emit 0
}
func previewTableKey(table, event) {
    if okKeyCode(event) == 49 {
        toggleFileAt(okSend(table, "selectedRow"))
        emit 1
    }
    emit 0
}
func selectAllFiles(value) {
    if flag("adding") == 1 { emit 0 }
    let files = at(preview(), "files")
    let i = 0
    while i < okArrayCount(files) {
        let file = okArrayGet(files, i)
        if paddingFile(str(at(file, "name"))) == 0 { set(file, "selected", boolH(value)) }
        i += 1
    }
    refreshPreview()
    emit 1
}
func previewSelectAll(self, cmd, sender) { selectAllFiles(1) emit 1 }
func previewSelectNone(self, cmd, sender) { selectAllFiles(0) emit 1 }
func hidePreview() {
    if get("previewwin") != 0 { okSend1(get("previewwin"), "orderOut:", 0) }
    setFlag("previewshown", 0)
    setFlag("adding", 0)
    emit 1
}
func previewCancel(self, cmd, sender) {
    command("dismiss_preview")
    hidePreview()
    emit 1
}
func previewWindowClose(self, cmd, win) {
    previewCancel(0, 0, 0)
    emit 0
}
func buildPreviewWindow() {
    let win = windowH("Choose Files", 680, 580)
    okSend1(win, "setStyleMask:", 3)
    okSend1(win, "setLevel:", 3)
    socamWindowOnClose(win, funcptr(previewWindowClose))
    put("previewwin", win)
    put("previewtitle", labelH(win, "", 20, 540, 640, 24))
    okSetTextColor(get("previewtitle"), themeColor(tokenAccent()))
    let table = tableH(win, 20, 250, 640, 282)
    columnH(table, "c0", "File", 620)
    okRowHeight(table, 24)
    okSend1(table, "setHeaderView:", 0)
    okDataSource(table, get("filesDelegate"))
    okOnClick(table, funcptr(previewTableClicked))
    okOnKeyDown(table, funcptr(previewTableKey))
    put("previewtable", table)
    let all = buttonH(win, "Select All", 20, 210, 110)
    socamOnActivateKeyed(all, "previewall", funcptr(previewSelectAll))
    let none = buttonH(win, "Select None", 140, 210, 120)
    socamOnActivateKeyed(none, "previewnone", funcptr(previewSelectNone))
    put("previewnone", none)
    labelH(win, "Save to", 20, 172, 70, 24)
    put("destination", inputH(win, 96, 170, 420, 28))
    let folder = buttonH(win, "Choose Folder…", 526, 169, 134)
    socamOnActivateKeyed(folder, "destination", funcptr(chooseDestination))
    put("paused", okCheckbox(win, "Start paused", 20, 128, 150, 26))
    labelH(win, "When done", 190, 128, 90, 24)
    let policies = okArray()
    okArrayAdd(policies, nsString("Stop when complete"))
    okArrayAdd(policies, nsString("Keep seeding"))
    okArrayAdd(policies, nsString("Remove when complete (keep files)"))
    put("policy", popup(win, 286, 127, 374, policies))
    put("previewstatus", labelH(win, "", 20, 70, 640, 44))
    let cancel = buttonH(win, "Cancel", 430, 20, 110)
    socamOnActivateKeyed(cancel, "previewcancel", funcptr(previewCancel))
    put("previewcancel", cancel)
    let dl = buttonH(win, "Download", 550, 20, 110)
    socamOnActivateKeyed(dl, "previewdownload", funcptr(previewDownload))
    put("add", dl)
    emit win
}
func previewPopup() {
    let draft = preview()
    if draft == 0 { emit 0 }
    let win = get("previewwin")
    if win == 0 { win = buildPreviewWindow() }
    setFlag("adding", 0)
    let title = str(at(draft, "name")) + "   ·   " + str(at(draft, "total")) + " bytes"
    okSetText(get("previewtitle"), title)
    okToolTip(get("previewtitle"), title)
    let folder = str(at(draft, "output_folder"))
    if folder == "" { folder = defaultFolder() }
    okSetText(get("destination"), folder)
    okSetState(get("paused"), isOn(at(draft, "start_paused")))
    let policy = str(at(draft, "share_policy"))
    let choice = 0
    if policy == "seed" { choice = 1 }
    if policy == "remove_when_complete" { choice = 2 }
    okPopupSelect(get("policy"), choice)
    okSelectNone(get("previewtable"))
    refreshPreview()
    setFlag("previewshown", 1)
    socamWindowShow(win, appH())
    emit 1
}
// Builds the bridge's AddRequest from the draft and the preview controls.
func addRequest(draft) {
    let request = okSend(okSend(draft, "mutableCopy"), "autorelease")
    okSend1(request, "removeObjectForKey:", nsString("files"))
    okSend1(request, "removeObjectForKey:", nsString("total"))
    let files = at(draft, "files")
    let chosen = okArray()
    let i = 0
    while i < okArrayCount(files) {
        let file = okArrayGet(files, i)
        if isOn(at(file, "selected")) == 1 { okArrayAdd(chosen, at(file, "index")) }
        i += 1
    }
    set(request, "selected_files", chosen)
    set(request, "output_folder", nsString(trim(field("destination"))))
    set(request, "start_paused", boolH(okState(get("paused"))))
    let policy = "stop_when_complete"
    let choice = okPopupIndex(get("policy"))
    if choice == 1 { policy = "seed" }
    if choice == 2 { policy = "remove_when_complete" }
    set(request, "share_policy", nsString(policy))
    emit request
}
// The popup stays open until the core accepts the transfer.
func previewDownload(self, cmd, sender) {
    let draft = preview()
    if draft == 0 || flag("adding") == 1 { emit 1 }
    if selectedFileCount() == 0 { previewMessage("Choose at least one file.") emit 1 }
    let folder = trim(field("destination"))
    if len(folder) == 0 || indexOf(folder, "/") != 0 { previewMessage("Choose an absolute destination folder.") emit 1 }
    let d = action("add")
    set(d, "request", addRequest(draft))
    if send(d) != 1 { previewMessage("Torrent core stopped. Quit and reopen Orbit.") emit 1 }
    setFlag("adding", 1)
    setFlag("addingat", revisionNow())
    put("addingerror", nsString(str(at(get("state"), "error"))))
    okEnabled(get("add"), 0)
    previewMessage("Adding transfer…")
    emit 1
}
// True once the core has had time to answer a command sent at revision `since`.
func coreAnswered(since, before) {
    let state = get("state")
    let error = at(state, "error")
    if error == 0 { emit 0 }
    let now = revisionNow()
    if now <= since { emit 0 }
    if str(error) != before { emit 1 }
    if now >= since + 3 { emit 1 }
    emit 0
}
func syncPreview() {
    let draft = preview()
    if draft == 0 {
        if flag("previewshown") == 1 { hidePreview() }
        put("previewhash", nsString(""))
        emit 1
    }
    let hash = str(at(draft, "info_hash")) + "|" + str(at(draft, "source"))
    if str(get("previewhash")) != hash {
        put("previewhash", nsString(hash))
        previewPopup()
        emit 1
    }
    if flag("adding") == 1 {
        let since = flag("addingat")
        if coreAnswered(since, str(get("addingerror"))) == 1 {
            setFlag("adding", 0)
            refreshPreview()
            previewMessage(str(at(get("state"), "error")))
        } else {
            if revisionNow() >= since + 100 {
                setFlag("adding", 0)
                refreshPreview()
                previewMessage("The torrent core did not answer. Try again.")
            }
        }
    }
    emit 1
}
func onQuit(self, cmd, sender) { put("quitting", okNumber(1)) emit 1 }
func windowClose(self, cmd, sender) { onQuit(0, 0, 0) emit 0 }
func appTerminate(self, cmd, sender) { onQuit(0, 0, 0) emit 0 }
func appOpenFile(self, cmd, application, filename) { requestPreview(str(filename)) emit 1 }
func appOpenFiles(self, cmd, application, filenames) {
    let i = 0
    while i < okArrayCount(filenames) { requestPreview(str(okArrayGet(filenames, i))) i += 1 }
    okSend1(application, "replyToOpenOrPrint:", 0)
    emit 1
}
func appOpenURLs(self, cmd, application, urls) {
    let i = 0
    while i < okArrayCount(urls) {
        let url = okArrayGet(urls, i)
        if okSend(url, "isFileURL") == 1 { requestPreview(str(okSend(url, "path"))) }
        else { requestPreview(str(okSend(url, "absoluteString"))) }
        i += 1
    }
    emit 1
}
func appReopen(self, cmd, application, visible) { socamWindowShow(get("window"), appH()) emit 1 }
// Orbit has no window state worth restoring, and AppKit's restore prompt is what
// blocks launch behind "Reopen / Don't Reopen" after a crash.
func appNoRestore(self, cmd, application) { emit 0 }

func startCore() {
    let fm = okSend(okCls("NSFileManager"), "defaultManager")
    let temporary = okTemporaryDirectory()
    let unique = okSend(okSend(okCls("NSUUID"), "UUID"), "UUIDString")
    let directory = temporary + "/orbit-" + str(unique)
    let attrs = dict() set(attrs, "NSFilePosixPermissions", okNumber(448))
    if msg_4(fm, "createDirectoryAtPath:withIntermediateDirectories:attributes:error:", nsString(directory), 1, attrs, 0) != 1 { emit 0 }
    put("directory", nsString(directory))
    put("statepath", nsString(directory + "/state.json"))
    let executable = environ("ORBIT_ENGINE_PATH")
    if executable == "" {
        executable = okBundledExecutable("orbit-engine")
    }
    let task = allocInit("NSTask")
    okSend1(task, "setExecutableURL:", fileUrlH(executable))
    let args = okArray() okArrayAdd(args, get("statepath"))
    okSend1(task, "setArguments:", args)
    let pipe = okSend(okCls("NSPipe"), "pipe")
    okSend1(task, "setStandardInput:", pipe)
    let log = directory + "/engine.log"
    okSend3(fm, "createFileAtPath:contents:attributes:", nsString(log), 0, attrs)
    let output = okSend1(okCls("NSFileHandle"), "fileHandleForWritingAtPath:", nsString(log))
    okSend1(task, "setStandardOutput:", output)
    okSend1(task, "setStandardError:", output)
    if okSend1(task, "launchAndReturnError:", 0) == 0 { emit 0 }
    put("task", task)
    put("input", okSend(pipe, "fileHandleForWriting"))
    emit 1
}
func pollCore() {
    let data = okSend1(okCls("NSData"), "dataWithContentsOfFile:", get("statepath"))
    let state = decode(data)
    if state == 0 { emit 0 }
    // Smoke runs inject a local draft so the preview UI is tested while Offline.
    if get("smokepreview") != 0 { set(state, "preview", get("smokepreview")) }
    let oldPreview = preview()
    let nextPreview = at(state, "preview")
    if oldPreview != 0 && nextPreview != 0 {
        if str(at(oldPreview, "info_hash")) == str(at(nextPreview, "info_hash")) && str(at(oldPreview, "source")) == str(at(nextPreview, "source")) { set(state, "preview", oldPreview) }
    }
    let selectedID = at(selected(), "id")
    put("state", state)
    let status = str(at(state, "status"))
    if at(state, "error") != 0 { status = str(at(state, "error")) }
    if flag("resolving") == 1 {
        if preview() != 0 || coreAnswered(flag("resolvingat"), str(get("resolvingerror"))) == 1 { setFlag("resolving", 0) }
    }
    if okArrayCount(get("pending")) > 0 {
        if effectiveMode(settingsNow()) == "offline" {
            status = "Link received — Orbit is in Offline mode. Open Settings to allow downloading."
        } else {
            if preview() == 0 && flag("resolving") == 0 {
                let source = str(okArrayGet(get("pending"), 0))
                let d = action("preview") set(d, "source", nsString(source))
                if send(d) == 1 {
                    okArrayRemove(get("pending"), 0)
                    setFlag("resolving", 1)
                    setFlag("resolvingat", revisionNow())
                    put("resolvingerror", nsString(str(at(state, "error"))))
                }
            }
        }
    }
    okSetText(get("status"), status)
    okToolTip(get("status"), status)
    okSetText(get("modesummary"), settingsSummary(state))
    okReload(get("table"))
    if selectedID != 0 {
        let i = 0
        while i < okArrayCount(rows()) {
            if str(at(okArrayGet(rows(), i), "id")) == str(selectedID) { okSelectRow(get("table"), i, 0) }
            i += 1
        }
    }
    syncPreview()
    // Networking is never enabled here: the core starts Offline until the
    // user applies a mode in Settings.
    if get("loaded") == 0 {
        if get("settingswin") != 0 { syncSettingsControls(settingsNow()) }
        put("loaded", okNumber(1))
    }
    if get("loaded") != 0 && get("welcomed") == 0 {
        put("welcomed", okNumber(1))
        let defaults = okSend(okCls("NSUserDefaults"), "standardUserDefaults")
        if flag("smoke") != 1 && okSend1(defaults, "boolForKey:", nsString("OrbitFirstRunSeen")) != 1 {
            okSend2(defaults, "setBool:forKey:", 1, nsString("OrbitFirstRunSeen"))
            if effectiveMode(settingsNow()) == "offline" { showWelcome() }
        }
    }
    if get("loaded") != 0 && get("handlerready") == 0 {
        refreshHandler(0)
        put("handlerready", okNumber(1))
    }
    if flag("handlerwait") == 1 {
        let checks = flag("handlerchecks") + 1
        setFlag("handlerchecks", checks)
        if handlesBoth() == 1 {
            setFlag("handlerwait", 0)
            refreshHandler(1)
        } else {
            // Allow time to read and accept macOS's asynchronous consent prompt.
            if checks >= 750 {
                setFlag("handlerwait", 0)
                refreshHandler(0)
                okToolTip(get("browser"), handlerReport() + "\n\nmacOS did not confirm this copy as the handler. Move Orbit.app to /Applications, open it there, and try again.")
                if get("defaultstatus") != 0 {
                    okSetText(get("defaultstatus"), "macOS has not confirmed both defaults. Hover for details.")
                    okToolTip(get("defaultstatus"), handlerReport() + "\n\nAccept any macOS confirmation, or retry from the permanent copy of Orbit.")
                }
            }
        }
    }
    layout()
    emit 1
}

func smokeCheck(name, ok) {
    if ok != 1 { print("FAIL: " + name) exit(1) }
    emit 1
}
func smokeDraft() {
    let json = "{\"source\":\"/tmp/orbit-smoke.torrent\",\"info_hash\":\"0000000000000000000000000000000000000000\",\"name\":\"Smoke\",\"output_folder\":\"/tmp\",\"total\":3,\"files\":[{\"index\":0,\"name\":\"a.bin\",\"length\":1,\"selected\":true},{\"index\":1,\"name\":\"b.bin\",\"length\":1,\"selected\":true},{\"index\":2,\"name\":\".pad/___padding_file\",\"length\":1,\"selected\":true}],\"start_paused\":true,\"share_policy\":\"seed\",\"seed_ratio_percent\":100,\"seed_time_minutes\":0,\"delete_source_when_complete\":false,\"upload_limit_kib\":0,\"download_limit_kib\":0,\"tag\":\"\"}"
    emit decode(okSend1(nsString(json), "dataUsingEncoding:", 4))
}
func smokePreviewControls() {
    let draft = smokeDraft()
    smokeCheck("preview fixture", draft != 0)
    put("smokepreview", draft)
    pollCore()
    smokeCheck("preview window", flag("previewshown") == 1 && okSend(get("previewwin"), "isVisible") == 1)
    smokeCheck("preview file rows", okSend(get("previewtable"), "numberOfRows") == 2)
    smokeCheck("preview destination", field("destination") == "/tmp" && okSend(get("destination"), "isHidden") == 0)
    smokeCheck("preview start paused", okState(get("paused")) == 1 && okSend(get("paused"), "isHidden") == 0)
    smokeCheck("preview policy", okPopupIndex(get("policy")) == 1 && okSend(get("policy"), "isHidden") == 0)
    okSend1(get("previewnone"), "performClick:", 0)
    smokeCheck("empty selection blocks download", selectedFileCount() == 0 && okSend(get("add"), "isEnabled") == 0)
    toggleFileAt(1)
    smokeCheck("file toggle", selectedFileCount() == 1 && okSend(get("add"), "isEnabled") == 1)
    okSetText(get("destination"), "relative")
    okSend1(get("add"), "performClick:", 0)
    smokeCheck("invalid destination keeps preview", flag("adding") == 0 && flag("previewshown") == 1)
    okSetText(get("destination"), "/tmp/orbit-smoke")
    okSetState(get("paused"), 0)
    okPopupSelect(get("policy"), 2)
    let request = addRequest(preview())
    smokeCheck("add request destination", str(at(request, "output_folder")) == "/tmp/orbit-smoke")
    smokeCheck("add request paused", isOn(at(request, "start_paused")) == 0)
    smokeCheck("add request policy", str(at(request, "share_policy")) == "remove_when_complete")
    smokeCheck("add request files", okArrayCount(at(request, "selected_files")) == 2)
    smokeCheck("add request shape", at(request, "files") == 0 && at(request, "total") == 0)
    okSend1(get("add"), "performClick:", 0)
    smokeCheck("download waits for core", flag("adding") == 1 && flag("previewshown") == 1)
    emit 1
}

just run {
    let smoke = arg("0") == "--smoke"
    if smoke && environ("ORBIT_DATA_DIR") == "" { print("FAIL: smoke requires isolated ORBIT_DATA_DIR") exit(1) }
    if smoke { put("smoke", okNumber(1)) }
    // Orbit keeps no document or window state to restore. Without this, a past
    // crash makes macOS block launch behind its "reopen windows?" crash prompt.
    preparePersistence()
    let socamApp = socamAppShared()
    socamAppSetPolicy(socamApp, 0)
    let app = getField(socamApp, "ptr")
    okSend1(app, "activateIgnoringOtherApps:", 1)
    let win = windowH("Orbit · Krypton Torrent Manager", 1120, 800)
    put("window", win)
    okMinSize(win, 1080, 660)
    let bar = okMenuBar(app)
    let menu = okMenuAdd(bar, "Orbit")
    okMenuAction(menu, "Settings…", ",", funcptr(openSettings))
    okMenuAction(menu, "Quit Orbit", "q", funcptr(onQuit))
    let file = okMenuAdd(bar, "File")
    okMenuAction(file, "Open Torrent…", "o", funcptr(chooseTorrent))
    okMenuAction(file, "Add Link…", "l", funcptr(onPreview))
    okMenuAction(file, "Make Orbit Default Torrent App…", "", funcptr(useBrowserLinks))
    let edit = okMenuAdd(bar, "Edit")
    okMenuSelector(edit, "Cut", "x", "cut:")
    okMenuSelector(edit, "Copy", "c", "copy:")
    okMenuSelector(edit, "Paste", "v", "paste:")
    okMenuSelector(edit, "Select All", "a", "selectAll:")
    let delegateClass = okClass("OrbitDelegate")
    okMethod(delegateClass, "windowShouldClose:", funcptr(windowClose), "c@:@")
    okMethod(delegateClass, "applicationShouldTerminate:", funcptr(appTerminate), "q@:@")
    okMethod(delegateClass, "application:openFile:", funcptr(appOpenFile), "c@:@@")
    okMethod(delegateClass, "application:openFiles:", funcptr(appOpenFiles), "v@:@@")
    okMethod(delegateClass, "application:openURLs:", funcptr(appOpenURLs), "v@:@@")
    okMethod(delegateClass, "applicationShouldHandleReopen:hasVisibleWindows:", funcptr(appReopen), "c@:@c")
    okMethod(delegateClass, "applicationShouldRestoreApplicationState:", funcptr(appNoRestore), "c@:@")
    okMethod(delegateClass, "applicationShouldSaveApplicationState:", funcptr(appNoRestore), "c@:@")
    okMethod(delegateClass, "numberOfRowsInTableView:", funcptr(dsRows), "q@:@")
    okMethod(delegateClass, "tableView:objectValueForTableColumn:row:", funcptr(dsValue), "@@:@@q")
    okRegister(delegateClass)
    let delegate = okNew(delegateClass)
    put("delegate", delegate)
    let filesClass = okClass("OrbitFilesDelegate")
    okMethod(filesClass, "numberOfRowsInTableView:", funcptr(fileRows), "q@:@")
    okMethod(filesClass, "tableView:objectValueForTableColumn:row:", funcptr(fileValue), "@@:@@q")
    okRegister(filesClass)
    let filesDelegate = okNew(filesClass)
    put("filesDelegate", filesDelegate)
    okSend1(win, "setDelegate:", delegate)
    okSend1(app, "setDelegate:", delegate)
    put("headericon", headerIcon(win, 24, 748, 30))
    put("titlelabel", labelH(win, "ORBIT", 62, 746, 120, 34))
    put("subtitle", labelH(win, "Local transfers. Native Krypton.", 190, 751, 410, 24))
    put("status", labelH(win, "Starting…", 620, 751, 470, 24))
    okSetTextColor(get("status"), themeColor(tokenAccent()))
    // Paste field belongs to the Add Link dialog, never the main window.
    put("source", msg_frame(okSend(okCls("NSTextField"), "alloc"), "initWithFrame:", 0, 0, 470, 28))
    purpleField(get("source"))
    okPlaceholder(get("source"), "magnet:?xt=… or https://…/download.torrent")
    put("pending", okArray())
    let previewButton = buttonH(win, "Add Link…", 24, 666, 160)
    socamOnActivateKeyed(previewButton, "preview", funcptr(onPreview))
    put("addlink", previewButton)
    let openButton = buttonH(win, "Open Torrent…", 196, 666, 170)
    socamOnActivateKeyed(openButton, "open", funcptr(chooseTorrent))
    put("opentorrent", openButton)
    let browserButton = buttonH(win, "Make Orbit Default…", 378, 666, 260)
    socamOnActivateKeyed(browserButton, "browser", funcptr(useBrowserLinks))
    put("browser", browserButton)
    put("hint", labelH(win, "Preview first. Choose files. Download.", 660, 671, 430, 24))
    put("table", tableH(win, 24, 184, 1066, 464))
    put("tablescroll", okSend(get("table"), "enclosingScrollView"))
    let table = get("table")
    okSend1(table, "removeTableColumn:", okArrayGet(okSend(table, "tableColumns"), 0))
    columnH(table, "name", "Transfer", 440)
    columnH(table, "status", "State", 130)
    columnH(table, "progress", "Progress", 100)
    columnH(table, "down_speed", "Download", 120)
    columnH(table, "up_speed", "Upload", 120)
    columnH(table, "eta", "ETA", 100)
    okDataSource(table, delegate)
    okRowHeight(table, 30)
    okOnDoubleClick(table, funcptr(revealRow))
    let pauseButton = buttonH(win, "Pause", 24, 144, 90)
    socamOnActivateKeyed(pauseButton, "pause", funcptr(pauseSelected))
    let resumeButton = buttonH(win, "Resume", 122, 144, 90)
    socamOnActivateKeyed(resumeButton, "resume", funcptr(resumeSelected))
    let pauseallButton = buttonH(win, "Pause All", 220, 144, 100)
    socamOnActivateKeyed(pauseallButton, "pauseall", funcptr(pauseAll))
    let resumeallButton = buttonH(win, "Resume All", 328, 144, 100)
    socamOnActivateKeyed(resumeallButton, "resumeall", funcptr(resumeAll))
    let folderButton = buttonH(win, "Show in Finder", 436, 144, 150)
    socamOnActivateKeyed(folderButton, "folder", funcptr(openFolder))
    let magnetButton = buttonH(win, "Copy Magnet", 594, 144, 140)
    socamOnActivateKeyed(magnetButton, "magnet", funcptr(copyMagnet))
    let removeButton = buttonH(win, "Remove…", 742, 144, 120)
    socamOnActivateKeyed(removeButton, "remove", funcptr(removeSelected))
    let settingsButton = buttonH(win, "Settings…", 24, 101, 140)
    socamOnActivateKeyed(settingsButton, "opensettings", funcptr(openSettings))
    put("settingsbutton", settingsButton)
    put("modesummary", labelH(win, "Mode: Offline", 180, 106, 700, 22))
    put("footnote1", labelH(win, "Orbit stays Offline until you choose a network mode in Settings. Uploads stay blocked unless you enable Standard. DHT / PEX expose your IP.", 24, 62, 1066, 24))
    put("footnote2", labelH(win, "Closing this window quits Orbit and stops transfers. Settings and resume data stay on this Mac.", 24, 28, 1066, 24))
    layout()
    if startCore() != 1 { okAlert("Orbit could not start", "The bundled torrent engine could not launch.") exit(1) }
    socamWindowShow(win, app)
    socamAppFinishLaunching(socamApp)
    let frames = 0
    let smokeStage = 0
    let smokeMark = 0
    while okNumberValue(get("quitting")) != 1 {
        let pool = okAutoreleasePool()
        socamAppPumpEvents(socamApp)
        okSend(app, "updateWindows")
        if frames % 20 == 0 { pollCore() }
        if okSend(get("task"), "isRunning") != 1 {
            okSetText(get("status"), "Torrent core stopped. Quit and reopen Orbit.")
            if smoke { print("FAIL: core stopped") exit(1) }
        }
        if smoke && get("loaded") != 0 {
            if str(at(get("state"), "protocol")) != "1" { print("FAIL: bridge protocol") exit(1) }
            if smokeStage == 0 {
                smokeCheck("fresh smoke profile", isOn(at(settingsNow(), "network_setup_completed")) == 0)
                smokeCheck("starts Offline", effectiveMode(settingsNow()) == "offline")
                smokeCheck("header icon", okSend(get("headericon"), "image") != 0 && okSend(get("headericon"), "imageScaling") == 3)
                smokeCheck("palette token", tokenWindow() == "22,16,31,255")
                if okSend(get("source"), "superview") != 0 { print("FAIL: paste field visible in main window") exit(1) }
                okSend1(pauseButton, "performClick:", 0)
                if field("status") != "Select a transfer first." { print("FAIL: native button callback") exit(1) }
                let urls = okArray()
                okArrayAdd(urls, urlH("magnet:?xt=urn:btih:0000000000000000000000000000000000000000"))
                okSend2(delegate, "application:openURLs:", app, urls)
                if okArrayCount(get("pending")) != 1 { print("FAIL: magnet Apple event intake") exit(1) }
                pollCore()
                smokeCheck("links wait while Offline", okArrayCount(get("pending")) == 1 && flag("resolving") == 0)
                okArrayRemove(get("pending"), 0)
                if indexOf(bundlePath(), "Orbit.app") < 0 { print("FAIL: bundle path detection") exit(1) }
                if len(handlerReport()) == 0 { print("FAIL: browser handler report") exit(1) }
                if handlesBoth() == 1 && str(okSend(get("browser"), "title")) != "Default Torrent App: Orbit" { print("FAIL: handler state label") exit(1) }
                if handlesBoth() == 0 && str(okSend(get("browser"), "title")) == "Default Torrent App: Orbit" { print("FAIL: handler state label") exit(1) }
                setFlag("handlerwait", 1)
                setFlag("handlerchecks", 749)
                if handlesBoth() == 0 {
                    pollCore()
                    smokeCheck("handler recheck stops", flag("handlerwait") == 0)
                    pollCore()
                    smokeCheck("handler recheck stays stopped", flag("handlerchecks") == 750)
                }
                setFlag("handlerwait", 0)
                // Shrink first so a display that clamps the window still shows a change.
                let content = socamWindowContentView(win)
                let startWidth = okViewWidth(content)
                let startHeight = okViewHeight(content)
                let tableHeight = okViewHeight(get("tablescroll"))
                msg_d2(win, "setContentSize:", startWidth, startHeight - 100)
                layout()
                let shrunk = okViewHeight(content)
                smokeCheck("resize layout", shrunk < startHeight && okViewHeight(get("tablescroll")) == tableHeight - (startHeight - shrunk))
                msg_d2(win, "setContentSize:", startWidth, startHeight)
                layout()
                smokeCheck("resize restores layout", okViewHeight(get("tablescroll")) == tableHeight)
                smokeMark = revisionNow()
                smokeStage = 1
            } else if smokeStage == 1 {
                if revisionNow() >= smokeMark + 5 {
                    smokeCheck("no automatic network setup", isOn(at(settingsNow(), "network_setup_completed")) == 0 && effectiveMode(settingsNow()) == "offline")
                    smokePreviewControls()
                    smokeStage = 2
                }
            } else if smokeStage == 2 {
                if flag("adding") == 0 {
                    smokeCheck("rejected add keeps preview", flag("previewshown") == 1 && okSend(get("previewwin"), "isVisible") == 1)
                    smokeCheck("rejected add shows error", at(get("state"), "error") != 0 && field("previewstatus") == str(at(get("state"), "error")))
                    okSend1(get("previewcancel"), "performClick:", 0)
                    smokeCheck("cancel hides preview", flag("previewshown") == 0 && okSend(get("previewwin"), "isVisible") == 0)
                    smokeStage = 3
                }
            } else if smokeStage == 3 {
                // The core clears its error when it accepts dismiss_preview.
                if at(get("state"), "error") == 0 {
                    smokeCheck("cancelled preview stays closed", flag("previewshown") == 0)
                    put("smokepreview", 0)
                    pollCore()
                    okSend1(settingsButton, "performClick:", 0)
                    if get("settingswin") == 0 { print("FAIL: settings window") exit(1) }
                    if get("defaultapp") == 0 { print("FAIL: default torrent app control") exit(1) }
                    if handlesBoth() == 0 && str(okSend(get("defaultapp"), "title")) != "Make Orbit the Default Torrent App…" { print("FAIL: default app settings label") exit(1) }
                    smokeCheck("settings default folder", field("defaultfolder") == defaultFolder())
                    smokeCheck("settings mode Offline", okPopupIndex(get("mode")) == 0)
                    okSetText(get("down"), "321")
                    okSend1(get("settingsapply"), "performClick:", 0)
                    smokeStage = 4
                }
            } else {
                if isOn(at(settingsNow(), "network_setup_completed")) == 1 {
                    smokeCheck("Apply reaches the core", okNumberValue(at(settingsNow(), "download_limit_kib")) == 321)
                    smokeCheck("Apply keeps Offline", effectiveMode(settingsNow()) == "offline")
                    print("PASS: obj-k callbacks, Offline until consent, magnet intake, preview controls, settings bridge")
                    put("quitting", okNumber(1))
                }
            }
        }
        if smoke && frames > 3000 { print("FAIL: smoke timeout at stage " + smokeStage) exit(1) }
        okDrainPool(pool)
        sleepUs(0, 8000)
        frames += 1
    }
    command("shutdown")
    okSend(get("input"), "closeFile")
    let waits = 0
    while okSend(get("task"), "isRunning") == 1 && waits < 800 {
        sleepUs(0, 10000)
        waits += 1
    }
    if okSend(get("task"), "isRunning") == 1 { okSend(get("task"), "terminate") }
    okSend2(okSend(okCls("NSFileManager"), "defaultManager"), "removeItemAtPath:error:", get("directory"), 0)
    exit(0)
}
