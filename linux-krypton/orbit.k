import "k:wayland"
import "k:socam_linux/app"
import "k:socam_linux/window"
import "k:smack/compositor"
import "k:smack/geometry"
import "k:smack/view"
import "k:objk_runtime"
import "k:url"
import "transfer.k"
import "pieces.k"

let orbitRuntime = 0
let orbitItemClass = 0
let orbitStateClass = 0
let orbitState = 0
let orbitInput = ""
let orbitInputActive = 0
let orbitPointerX = 0
let orbitPointerY = 0
let orbitMods = 0
let orbitQuit = 0
let orbitStatus = "Ready"
let orbitSelected = 0
let orbitFont = 0
let orbitApp = 0

func appendText(base, value) {
    let b = sbNew()
    b = sbAppend(b, base)
    b = sbAppend(b, value)
    emit sbToString(b)
}

func lower(s) { emit toLower(s) }

func basename(path) {
    let i = len(path) - 1
    while i >= 0 {
        if path[i] == "/" { emit substring(path, i + 1, len(path)) }
        i -= 1
    }
    emit path
}

func magnetValue(source, key) {
    let q = indexOf(lower(source), key)
    if q < 0 { emit "" }
    let start = q + len(key)
    let rest = substring(source, start, len(source))
    let amp = indexOf(rest, "&")
    if amp >= 0 { emit urlDecode(substring(rest, 0, amp)) }
    emit urlDecode(rest)
}

func magnetHash(source) {
    let q = indexOf(lower(source), "xt=urn:btih:")
    if q < 0 { emit "" }
    let start = q + 12
    let rest = substring(source, start, len(source))
    let amp = indexOf(rest, "&")
    if amp >= 0 { emit substring(rest, 0, amp) }
    emit rest
}

func torrentName(source) {
    if startsWith(lower(source), "magnet:") {
        let name = magnetValue(source, "dn=")
        if name != "" { emit name }
        let hash = magnetHash(source)
        if hash != "" { emit "Magnet " + hash }
        emit "Magnet link"
    }
    let name = basename(source)
    if name == "" { emit "Torrent" }
    emit name
}

func sourceAccepted(source) {
    let s = lower(trim(source))
    if startsWith(s, "magnet:") { emit 1 }
    if startsWith(s, "http://") || startsWith(s, "https://") { emit 1 }
    if endsWith(s, ".torrent") { emit 1 }
    emit 0
}

func itemName(runtime, self) { emit okKTextValue(runtime, okKGet(runtime, self, "name")) }
func itemSource(runtime, self) { emit okKTextValue(runtime, okKGet(runtime, self, "source")) }
func itemStatus(runtime, self) { emit okKTextValue(runtime, okKGet(runtime, self, "status")) }
func itemProgress(runtime, self) { emit okKGet(runtime, self, "progress") }
func itemPhase(runtime, self) { emit okKTextValue(runtime, okKGet(runtime, self, "phase")) }

func makeItem(runtime, name, source, hash) {
    let item = okKNew(runtime, orbitItemClass)
    let text = okKText(runtime, name)
    doKText(runtime, item, "name", text)
    doKReleaseText(runtime, text)
    text = okKText(runtime, source)
    doKText(runtime, item, "source", text)
    doKReleaseText(runtime, text)
    text = okKText(runtime, hash)
    doKText(runtime, item, "hash", text)
    doKReleaseText(runtime, text)
    text = okKText(runtime, "Queued")
    doKText(runtime, item, "status", text)
    doKReleaseText(runtime, text)
    doKSet(runtime, item, "progress", 0)
    text = okKText(runtime, "idle")
    doKText(runtime, item, "phase", text)
    doKReleaseText(runtime, text)
    emit item
}

func makeClasses(runtime) {
    let item = okKClass(runtime, "OrbitTorrent", 0)
    okKMethod(runtime, item, "name", 0, funcptr(itemName))
    okKMethod(runtime, item, "source", 0, funcptr(itemSource))
    okKMethod(runtime, item, "status", 0, funcptr(itemStatus))
    okKMethod(runtime, item, "progress", 0, funcptr(itemProgress))
    okKMethod(runtime, item, "phase", 0, funcptr(itemPhase))
    orbitItemClass = doKRegister(runtime, item)

    let state = okKClass(runtime, "OrbitQueue", 0)
    orbitStateClass = doKRegister(runtime, state)
    emit 1
}

func modelAnnounce(index) {
    let item = modelAt(index)
    if item == 0 { emit 0 }
    let source = itemSource(orbitRuntime, item)
    let engine = btEngineNew()
    engine = btEngineStart(engine, source)
    let phase = getField(engine, "phase")
    let descriptor = 0
    if phase == "descriptor-needed" {
        descriptor = btLoadDescriptor(source)
        if descriptor != 0 {
            engine = setField(engine, "descriptor", descriptor)
            engine = setField(engine, "transfer", btTransferState(descriptor))
            engine = setField(engine, "phase", "descriptor-ready")
            let newHash = getField(descriptor, "infoHash")
            let hashText = okKText(orbitRuntime, newHash)
            doKText(orbitRuntime, item, "hash", hashText)
            doKReleaseText(orbitRuntime, hashText)
            let tracker = getField(descriptor, "announce")
            if tracker != "" {
                engine = setField(engine, "phase", "announcing")
                let peers = btTrackerAnnounce(tracker, newHash, btPeerId(), 47618)
                engine = setField(engine, "tracker", tracker)
                engine = setField(engine, "peers", peers)
                engine = setField(engine, "peerCount", btPeerCount(peers))
                if peers == "" { engine = setField(engine, "phase", "announce-failed") }
                else { engine = setField(engine, "phase", "peers-found") }
            }
        }
    }
    let peers = getField(engine, "peerCount")
    if hasField(engine, "descriptor") { descriptor = getField(engine, "descriptor") }
    if peers > 0 && (phase == "peers-found" || descriptor != 0) {
        let peerHash = magnetHash(source)
        if descriptor != 0 { peerHash = getField(descriptor, "infoHash") }
        let fd = btPeerConnect(split(getField(engine, "peers"), 0), peerHash, btPeerId())
        if fd >= 0 {
            if descriptor == 0 {
                let metadata = btPeerFetchMetadata(fd, magnetHash(source))
                if metadata != 0 {
                    descriptor = btTorrentDescriptor(btMetadataData(metadata), getField(metadata, "totalSize"))
                    if getField(descriptor, "valid") == 1 {
                        engine = setField(engine, "descriptor", descriptor)
                        engine = setField(engine, "transfer", btTransferState(descriptor))
                        let newHash = getField(descriptor, "infoHash")
                        let hashText = okKText(orbitRuntime, newHash)
                        doKText(orbitRuntime, item, "hash", hashText)
                        doKReleaseText(orbitRuntime, hashText)
                    }
                }
            }
            if descriptor != 0 && getField(descriptor, "valid") == 1 {
                let transfer = getField(engine, "transfer")
                let completed = btPeerDownload(fd, transfer)
                engine = setField(engine, "transfer", completed)
                if btStateComplete(completed) == 1 {
                    if btPersistTransfer(completed, btDownloadPath(descriptor)) == 1 { engine = setField(engine, "phase", "complete") }
                    else { engine = setField(engine, "phase", "verified") }
                } else { engine = setField(engine, "phase", "downloading") }
            }
            sockClose(fd)
        }
    }
    phase = getField(engine, "phase")
    peers = getField(engine, "peerCount")
    let text = okKText(orbitRuntime, phase)
    doKText(orbitRuntime, item, "phase", text)
    doKReleaseText(orbitRuntime, text)
    doKSet(orbitRuntime, item, "peerCount", peers)
    text = okKText(orbitRuntime, phase)
    doKText(orbitRuntime, item, "status", text)
    doKReleaseText(orbitRuntime, text)
    orbitStatus = phase + " " + itemName(orbitRuntime, item)
    emit 1
}

func modelInit() {
    orbitRuntime = okKRuntime(65536)
    makeClasses(orbitRuntime)
    orbitState = okKNew(orbitRuntime, orbitStateClass)
    doKSet(orbitRuntime, orbitState, "count", 0)
    emit orbitState
}

func modelHead() {
    if !okKHas(orbitRuntime, orbitState, "head") { emit 0 }
    emit okKGet(orbitRuntime, orbitState, "head")
}

func modelAdd(source) {
    let clean = trim(source)
    if sourceAccepted(clean) == 0 { emit 0 }
    let hash = magnetHash(clean)
    if hash == "" { hash = "local:" + basename(clean) }
    let item = makeItem(orbitRuntime, torrentName(clean), clean, hash)
    let head = modelHead()
    if head != 0 { doKOwn(orbitRuntime, item, "next", head) }
    doKOwn(orbitRuntime, orbitState, "head", item)
    doKRelease(orbitRuntime, item)
    doKSet(orbitRuntime, orbitState, "count", modelCount() + 1)
    emit item
}

func modelAt(index) {
    let current = modelHead()
    let i = 0
    while current != 0 {
        if i == index { emit current }
        if !okKHas(orbitRuntime, current, "next") { emit 0 }
        current = okKGet(orbitRuntime, current, "next")
        i += 1
    }
    emit 0
}

func modelCount() {
    if !okKHas(orbitRuntime, orbitState, "count") { emit 0 }
    emit okKGet(orbitRuntime, orbitState, "count")
}

func modelToggle(index) {
    let item = modelAt(index)
    if item == 0 { emit 0 }
    let status = itemStatus(orbitRuntime, item)
    let next = "Paused"
    if status == "Paused" { next = "Queued" }
    let text = okKText(orbitRuntime, next)
    doKText(orbitRuntime, item, "status", text)
    doKReleaseText(orbitRuntime, text)
    orbitStatus = next + " " + itemName(orbitRuntime, item)
    emit 1
}

func modelRemove(index) {
    let current = modelHead()
    let previous = 0
    let i = 0
    while current != 0 && i < index {
        previous = current
        current = okKGet(orbitRuntime, current, "next")
        i += 1
    }
    if current == 0 { emit 0 }
    let next = 0
    if okKHas(orbitRuntime, current, "next") { next = okKGet(orbitRuntime, current, "next") }
    if previous == 0 { doKOwn(orbitRuntime, orbitState, "head", next) }
    else { doKOwn(orbitRuntime, previous, "next", next) }
    doKSet(orbitRuntime, orbitState, "count", modelCount() - 1)
    if orbitSelected >= modelCount() { orbitSelected = modelCount() - 1 }
    emit 1
}

func dataPath() {
    let home = environ("HOME")
    if home == "" { emit "/tmp/orbit-krypton-state.txt" }
    emit home + "/.local/share/orbit-krypton/state.txt"
}

func ensureDataDir() {
    let path = dataPath()
    let slash = indexOf(path, "/.local/")
    if slash >= 0 { exec("mkdir -p " + substring(path, 0, slash + 17)) }
    emit path
}

func modelSave() {
    let out = sbNew()
    let item = modelHead()
    while item != 0 {
        out = sbAppend(out, itemSource(orbitRuntime, item))
        out = sbAppend(out, fromCharCode(10))
        if !okKHas(orbitRuntime, item, "next") { item = 0 }
        else { item = okKGet(orbitRuntime, item, "next") }
    }
    writeFile(ensureDataDir(), sbToString(out))
    emit 1
}

func modelLoad() {
    let raw = readFile(dataPath())
    let start = 0
    let i = 0
    while i <= len(raw) {
        if i == len(raw) || raw[i] == fromCharCode(10) {
            let source = trim(substring(raw, start, i))
            if source != "" { modelAdd(source) }
            start = i + 1
        }
        i += 1
    }
    emit modelCount()
}

func keyChar(key, mods) {
    let shifted = bitAnd(mods, 1) != 0
    if key >= 30 && key <= 38 {
        let c = fromCharCode(97 + key - 30)
        if shifted { c = toUpper(c) }
        emit c
    }
    if key == 39 { if shifted { emit ":" } emit ";" }
    if key == 40 { if shifted { emit "'" } emit fromCharCode(34) }
    if key == 41 { if shifted { emit "~" } emit "`" }
    if key == 42 { if shifted { emit "|" } emit fromCharCode(92) }
    if key == 43 { if shifted { emit "{" } emit "[" }
    if key == 44 { if shifted { emit "}" } emit "]" }
    if key == 45 { if shifted { emit "Z" } emit "z" }
    if key == 46 { if shifted { emit "X" } emit "x" }
    if key == 47 { if shifted { emit "C" } emit "c" }
    if key == 48 { if shifted { emit "V" } emit "v" }
    if key == 49 { if shifted { emit "B" } emit "b" }
    if key == 50 { if shifted { emit "N" } emit "n" }
    if key == 51 { if shifted { emit "M" } emit "m" }
    if key == 52 { if shifted { emit ">" } emit "." }
    if key == 53 { if shifted { emit "?" } emit "/" }
    if key == 12 { if shifted { emit "_" } emit "-" }
    if key == 57 { emit " " }
    if key >= 2 && key <= 10 {
        let digits = "123456789"
        if shifted { emit substring("!@#$%^&*", key - 2, key - 1) }
        emit substring(digits, key - 2, key - 1)
    }
    if key == 11 { if shifted { emit ")" } emit "0" }
    emit ""
}

func submitInput() {
    if trim(orbitInput) == "" { orbitStatus = "Enter a magnet link or .torrent path" emit 0 }
    if modelAdd(orbitInput) == 0 { orbitStatus = "Unsupported source" emit 0 }
    orbitStatus = "Added " + torrentName(orbitInput)
    orbitInput = ""
    orbitInputActive = 0
    modelSave()
    emit 1
}

func handleKey(key, mods) {
    orbitMods = mods
    if key == 1 { orbitQuit = 1 emit 0 }
    if key == 28 { submitInput() emit 0 }
    if key == 14 && orbitInputActive == 1 {
        if len(orbitInput) > 0 { orbitInput = substring(orbitInput, 0, len(orbitInput) - 1) }
        emit 0
    }
    if key == 103 { if orbitSelected > 0 { orbitSelected -= 1 } emit 0 }
    if key == 108 { if orbitSelected + 1 < modelCount() { orbitSelected += 1 } emit 0 }
    if key == 30 && orbitInputActive == 0 { modelAnnounce(orbitSelected) emit 0 }
    if orbitInputActive == 1 {
        let c = keyChar(key, mods)
        if c != "" { orbitInput = appendText(orbitInput, c) }
    }
    emit 0
}

func handleClick(x, y) {
    if x >= 32 && x <= 852 && y >= 92 && y <= 140 { orbitInputActive = 1 emit 0 }
    if x >= 868 && x <= 1040 && y >= 92 && y <= 140 { submitInput() emit 0 }
    if y >= 188 && y < 188 + modelCount() * 64 {
        let index = (y - 188) / 64
        orbitSelected = index
        if x >= 880 { modelAnnounce(index) }
        else { modelToggle(index) }
    }
    emit 0
}

func orbitPump(app, win) {
    let eb = bufNew(16384)
    let en = wlRecvInto(getField(app, "fd"), eb, 16384)
    if en <= 0 { orbitQuit = 1 emit win }
    let off = 0
    while off + 8 <= en {
        let obj = wlObject(eb, off)
        let op = wlOpcode(eb, off)
        let sizeB = wlSize(eb, off)
        if sizeB < 8 { off = en }
        else {
            let fd = getField(app, "fd")
            if obj == getField(app, "wm") && op == 0 { wlPong(fd, obj, wlU32(eb, off + 8)) }
            else if obj == getField(win, "xdgS") && op == 0 { wlAckConfigure(fd, obj, wlU32(eb, off + 8)) }
            else if obj == getField(win, "top") && op == 0 {
                let width = wlU32(eb, off + 8)
                let height = wlU32(eb, off + 12)
                if width > 0 { win = setField(win, "w", width) }
                if height > 0 { win = setField(win, "h", height) }
            }
            else if obj == getField(win, "top") && op == 1 { orbitQuit = 1 }
            else if obj == getField(app, "kb") && op == 3 {
                if wlU32(eb, off + 20) == 1 { handleKey(wlU32(eb, off + 16), orbitMods) }
            }
            else if obj == getField(app, "kb") && op == 4 { orbitMods = wlU32(eb, off + 12) }
            else if obj == getField(app, "ptr") && op == 2 {
                orbitPointerX = wlFixed(eb, off + 12)
                orbitPointerY = wlFixed(eb, off + 16)
            }
            else if obj == getField(app, "ptr") && op == 3 {
                if wlU32(eb, off + 20) == 1 && wlU32(eb, off + 16) == 272 {
                    handleClick(orbitPointerX, orbitPointerY)
                }
            }
            off = off + sizeB
        }
        if off > en { off = en }
    }
    emit win
}

func drawText(surface, text, x, y, color) {
    fbDrawText(smackSurfaceBuffer(surface), smackSurfaceWidth(surface), smackSurfaceHeight(surface), orbitFont, x, y, text, color)
    emit 0
}

func drawWindow(win) {
    let width = getField(win, "w")
    let height = getField(win, "h")
    if width < 720 { width = 720 }
    if height < 520 { height = 520 }
    let surface = smackSurface(width, height)
    let background = colorRGB(19, 14, 27)
    let purple = colorRGB(105, 71, 180)
    let purpleDark = colorRGB(48, 29, 77)
    let panel = colorRGB(31, 23, 45)
    let field = colorRGB(48, 35, 69)
    let text = colorRGB(244, 237, 255)
    let muted = colorRGB(184, 169, 208)
    let green = colorRGB(183, 255, 60)
    let root = smackView(0, 0, width, height, background)
    let header = smackView(0, 0, width, 76, purpleDark)
    let inputPanel = smackView(24, 88, width - 48, 62, panel)
    let listPanel = smackView(24, 170, width - 48, height - 250, panel)
    root = smackAddSubview(root, header)
    root = smackAddSubview(root, inputPanel)
    root = smackAddSubview(root, listPanel)
    smackViewDisplayRect(root, surface, 0, 0)
    let px = smackSurfaceBuffer(surface)
    fbRoundRect(px, width, height, 32, 96, width - 224, 46, 8, field)
    fbRoundRect(px, width, height, width - 160, 96, 128, 46, 8, purple)
    drawText(surface, "ORBIT", 32, 34, text)
    drawText(surface, "KRYPTON / LINUX AARCH64", 132, 34, muted)
    drawText(surface, "Pure Krypton torrent workspace", 32, 60, muted)
    let inputLabel = orbitInput
    if inputLabel == "" && orbitInputActive == 0 { inputLabel = "magnet link or .torrent path" }
    if inputLabel == "" { inputLabel = "Type a magnet link…" }
    let inputColor = muted
    if orbitInputActive == 1 { inputColor = text }
    drawText(surface, inputLabel, 48, 125, inputColor)
    drawText(surface, "ADD", width - 122, 125, text)
    drawText(surface, "TRANSFERS", 40, 198, text)
    drawText(surface, orbitStatus, width - 420, 198, muted)
    let item = modelHead()
    let row = 0
    while item != 0 && row < 8 {
        let y = 218 + row * 64
        let rowColor = colorRGB(39, 29, 55)
        if row == orbitSelected { rowColor = colorRGB(61, 42, 91) }
        fbRoundRect(px, width, height, 36, y, width - 72, 52, 6, rowColor)
        drawText(surface, itemName(orbitRuntime, item), 52, y + 22, text)
        drawText(surface, itemStatus(orbitRuntime, item) + "  " + itemPhase(orbitRuntime, item), 52, y + 43, muted)
        drawText(surface, itemProgress(orbitRuntime, item) + "%", width - 100, y + 32, green)
        if !okKHas(orbitRuntime, item, "next") { item = 0 }
        else { item = okKGet(orbitRuntime, item, "next") }
        row += 1
    }
    if modelCount() == 0 { drawText(surface, "No transfers yet. Add a magnet link or .torrent file.", 52, 252, muted) }
    drawText(surface, "Enter add  •  ↑/↓ select  •  click left pause  •  click right announce", 32, height - 24, muted)
    emit surface
}

func smoke() {
    modelInit()
    if btTransferSmoke() != 1 { print("[FAIL] pure Krypton transfer primitives") exit(1) }
    if btPieceSmoke() != 1 { print("[FAIL] pure Krypton piece engine") exit(1) }
    if magnetHash("magnet:?xt=urn:btih:ABC123&dn=Orbit%20Test") != "ABC123" { print("[FAIL] magnet hash") exit(1) }
    if torrentName("magnet:?xt=urn:btih:ABC123&dn=Orbit%20Test") != "Orbit Test" { print("[FAIL] magnet name") exit(1) }
    if modelAdd("magnet:?xt=urn:btih:ABC123&dn=Orbit%20Test") == 0 { print("[FAIL] model add") exit(1) }
    if modelCount() != 1 { print("[FAIL] model count") exit(1) }
    if itemStatus(orbitRuntime, modelAt(0)) != "Queued" { print("[FAIL] model status") exit(1) }
    modelToggle(0)
    if itemStatus(orbitRuntime, modelAt(0)) != "Paused" { print("[FAIL] model toggle") exit(1) }
    modelSave()
    print("[PASS] Orbit Krypton AArch64 model")
    print("[PASS] Orbit Krypton transfer primitives")
    print("[PASS] Orbit Krypton piece engine")
    exit(0)
}

func loadArguments() {
    let n = argCount()
    let i = 0
    while i < n {
        let source = arg(i)
        let announce = 0
        if source == "--announce" && i + 1 < n {
            i += 1
            source = arg(i)
            announce = 1
        }
        if source != "--smoke" && source != "" {
            if modelAdd(source) != 0 {
                orbitStatus = "Added " + torrentName(source)
                if announce == 1 { modelAnnounce(modelCount() - 1) }
            }
        }
        i += 1
    }
    emit 0
}

just run {
    if arg("0") == "--smoke" { smoke() }
    modelInit()
    modelLoad()
    loadArguments()
    orbitApp = socamLinuxAppConnect()
    if orbitApp == 0 { print("Orbit Krypton: Wayland connection failed") exit(1) }
    let win = socamLinuxWindowCreate(orbitApp, 1120, 720, "Orbit — Krypton")
    if win == 0 { print("Orbit Krypton: window creation failed") exit(1) }
    if socamLinuxAppDrain(orbitApp, win) == 0 { print("Orbit Krypton: compositor did not configure the window") exit(1) }
    orbitFont = wlFontLoad()
    let current = win
    while orbitQuit == 0 {
        let frame = drawWindow(current)
        let next = socamLinuxAppRepaint(orbitApp, current, frame)
        if next == 0 { orbitQuit = 1 }
        else { current = orbitPump(orbitApp, next) }
    }
    modelSave()
    socamLinuxAppQuit(orbitApp)
    exit(0)
}
