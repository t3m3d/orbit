module orbit_desktop

import "../engine/core.k"
import "../engine/sha1.k"
import "../engine/bencode.k"
import "../engine/metainfo.k"
import "../engine/magnet.k"
import "../engine/tracker.k"
import "../engine/json.k"
import "../engine/settings.k"
import "../engine/platform.k"
import "../engine/persist.k"
import "k:platform/sys"
import "k:platform/file"

// Linux desktop integration: file URLs, launcher installation, single
// instance activation, and the watch folder.

func desktopId() { emit "org.krypton-lang.orbit.desktop" }

// Turns a file:// URL into a local path. Returns "" for unusable URLs.
func desktopNormalize(source) {
    if !textStartsFold(source, "file:") { emit source }
    if !textStartsFold(source, "file://") { emit "" }
    let rest = textSlice(source, 7, len(source))
    let slash = textFindByte(rest, 47, 0)
    if slash < 0 { emit "" }
    let host = textLower(textSlice(rest, 0, slash))
    if !textEmpty(host) && !textEqual(host, "localhost") { emit "" }
    let path = textSlice(rest, slash, len(rest))
    let q = textFindByte(path, 63, 0)
    if q >= 0 { path = textSlice(path, 0, q) }
    q = textFindByte(path, 35, 0)
    if q >= 0 { path = textSlice(path, 0, q) }
    let b = urlDecodeBytes(path, 0)
    if b == 0 || binHasNul(b) { emit "" }
    emit binText(b)
}

func desktopSupported(source) {
    let l = textLower(source)
    if textStarts(l, "magnet:") || textStarts(l, "http://") || textStarts(l, "https://") { emit 1 }
    emit textFind(l, "://", 0) < 0 && persistIsTorrentName(source)
}

// Quotes a path for a desktop entry Exec line.
func desktopExecPath(path) {
    if textFindByte(path, 10, 0) >= 0 || textFindByte(path, 13, 0) >= 0 { emit errResult("desktop path cannot contain newlines") }
    let out = binFromText("\"")
    let i = 0
    while i < len(path) {
        let c = textAt(path, i)
        i += 1
        if c == 37 { binAppendText(out, "%%") }
        else if c == 92 { binAppendText(out, "\\\\\\\\") }
        else if c == 34 || c == 36 || c == 96 {
            binAppendText(out, "\\\\")
            binAppend(out, c)
        }
        else { binAppend(out, c) }
    }
    binAppend(out, 34)
    emit okResult(binText(out))
}

func desktopEntry(exe) {
    let r = desktopExecPath(exe)
    if !resultOk(r) { emit r }
    let out = binFromText("[Desktop Entry]\nVersion=1.0\nType=Application\nName=Orbit Torrent Manager\nComment=Local-first BitTorrent transfers\nExec=")
    binAppendText(out, resultValue(r))
    binAppendText(out, " %U\nIcon=org.krypton-lang.orbit\nTerminal=false\nCategories=Network;FileTransfer;P2P;\nMimeType=application/x-bittorrent;x-scheme-handler/magnet;\nStartupWMClass=Orbit\n")
    emit okResult(binText(out))
}

// ---------------------------------------------------------------------------
// Running desktop tools with the user's environment.

func desktopEnv() {
    let fd = platOpenRead("/proc/self/environ")
    let vars = vecNew()
    if fd < 0 { emit bufNew(8) }
    let all = binNew(4096)
    let chunk = bufNew(4096)
    let n = platRead(fd, chunk, 0, 4096)
    while n > 0 {
        binAppendRaw(all, chunk, 0, n)
        n = platRead(fd, chunk, 0, 4096)
    }
    platClose(fd)
    let start = 0
    let i = 0
    while i < binLen(all) {
        if binAt(all, i) == 0 {
            if i > start { vecPush(vars, binTextRange(all, start, i - start)) }
            start = i + 1
        }
        i += 1
    }
    let envp = bufNew((vecLen(vars) + 1) * 8)
    i = 0
    while i < vecLen(vars) {
        bufSetQwordAt(envp, i * 8, vecAt(vars, i))
        i += 1
    }
    emit envp
}

func desktopWhich(name) {
    let dirs = textSplit(platEnv("PATH"), 58)
    let i = 0
    while i < vecLen(dirs) {
        let d = vecAt(dirs, i)
        i += 1
        if !pathIsAbsolute(d) { continue }
        let p = pathJoin(d, name)
        if platKind(p) == 1 { emit p }
    }
    emit ""
}

// Runs a tool and returns its output. wait 0 leaves it running.
func desktopRun(name, args, wait) {
    let path = desktopWhich(name)
    if textEmpty(path) { emit errResult(textCat(name, " is not installed")) }
    let pair = bufNew(8)
    let rc = linuxSyscall(53, 199, 1, 524289, 0, pair, 0, 0)
    if rc < 0 { emit platError("cannot run", name, rc) }
    let mine = bufGetDwordAt(pair, 0)
    let theirs = bufGetDwordAt(pair, 4)
    let argv = bufNew((vecLen(args) + 2) * 8)
    bufSetQwordAt(argv, 0, path)
    let i = 0
    while i < vecLen(args) {
        bufSetQwordAt(argv, (i + 1) * 8, vecAt(args, i))
        i += 1
    }
    let envp = desktopEnv()
    let devnull = fileOpen("/dev/null", fileReadWrite(), 0)
    let pid = linuxSyscall(56, 220, 17, 0, 0, 0, 0, 0)
    if pid == 0 {
        if !wait {
            // Detach so the launcher does not leave a zombie.
            let inner = linuxSyscall(56, 220, 17, 0, 0, 0, 0, 0)
            if inner != 0 { linuxSyscall(231, 94, 0, 0, 0, 0, 0, 0) }
        }
        linuxSyscall(292, 24, devnull, 0, 0, 0, 0, 0)
        linuxSyscall(292, 24, theirs, 1, 0, 0, 0, 0)
        linuxSyscall(292, 24, devnull, 2, 0, 0, 0, 0)
        linuxSyscall(59, 221, path, argv, envp, 0, 0, 0)
        linuxSyscall(231, 94, 127, 0, 0, 0, 0, 0)
    }
    platSockClose(theirs)
    platClose(devnull)
    if pid < 0 {
        platSockClose(mine)
        emit platError("cannot run", name, pid)
    }
    let out = binNew(256)
    let st = bufNew(8)
    if wait {
        let chunk = bufNew(4096)
        let clock = platClock()
        while platNow(clock) < 5000 && binLen(out) < 65536 {
            let ready = platPollOne(mine, platIn(), 100)
            if ready <= 0 { continue }
            let n = platRecv(mine, chunk, 0, 4096)
            if n <= 0 { break }
            binAppendRaw(out, chunk, 0, n)
        }
        if platNow(clock) >= 5000 { linuxSyscall(62, 129, pid, 9, 0, 0, 0, 0) }
    }
    platSockClose(mine)
    let w = linuxSyscall(61, 260, pid, st, 0, 0, 0, 0)
    while w == -4 { w = linuxSyscall(61, 260, pid, st, 0, 0, 0, 0) }
    if wait && bufGetDwordAt(st, 0) != 0 { emit errResult(textCat(name, " failed")) }
    emit okResult(binText(out))
}

func desktopArgs(a, b, c) {
    let v = vecPush(vecNew(), a)
    if !textEmpty(b) { vecPush(v, b) }
    if !textEmpty(c) { vecPush(v, c) }
    emit v
}

func desktopOpen(path) { emit desktopRun("xdg-open", desktopArgs(path, "", ""), 0) }

func desktopClipboard() {
    let r = desktopRun("wl-paste", desktopArgs("--no-newline", "--type", "text"), 1)
    if !resultOk(r) { emit "" }
    emit resultValue(r)
}

func desktopDataHome() {
    let d = platEnv("XDG_DATA_HOME")
    if pathIsAbsolute(d) { emit d }
    let home = platEnv("HOME")
    if !pathIsAbsolute(home) { emit "" }
    emit pathJoin(home, ".local/share")
}

func desktopInstall() {
    let home = platEnv("HOME")
    if !pathIsAbsolute(home) { emit errResult("home directory is unavailable") }
    let data = desktopDataHome()
    let dir = pathJoin(home, ".local/lib/orbit")
    let rc = platMkdirAll(dir, 493)
    if rc < 0 { emit platError("cannot create", dir, rc) }
    let binary = pathJoin(dir, "orbit")
    let exe = fileReadLink("/proc/self/exe")
    if platFailed(exe) { emit errResult("cannot find the Orbit executable") }
    if !textEqual(exe, binary) {
        let r = platReadFile(exe, 268435456)
        if !resultOk(r) { emit r }
        r = platWriteFile(binary, resultValue(r), 493)
        if !resultOk(r) { emit r }
        platChmod(binary, 493)
        let icon = pathJoin(pathParent(exe), "orbit-krypton.png")
        if platKind(icon) == 1 {
            let icons = pathJoin(data, "icons/hicolor/256x256/apps")
            platMkdirAll(icons, 493)
            let png = platReadFile(icon, 16777216)
            if resultOk(png) { platWriteFile(pathJoin(icons, "org.krypton-lang.orbit.png"), resultValue(png), 420) }
        }
    }
    let apps = pathJoin(data, "applications")
    rc = platMkdirAll(apps, 493)
    if rc < 0 { emit platError("cannot create", apps, rc) }
    let entry = desktopEntry(binary)
    if !resultOk(entry) { emit entry }
    let r = platWriteFile(pathJoin(apps, desktopId()), binFromText(resultValue(entry)), 420)
    if !resultOk(r) { emit r }
    desktopRun("update-desktop-database", desktopArgs(apps, "", ""), 1)
    emit okResult(1)
}

func desktopMakeDefault() {
    let r = desktopInstall()
    if !resultOk(r) { emit r }
    if textEmpty(desktopWhich("xdg-mime")) { emit errResult("xdg-mime is required; install xdg-utils") }
    let types = textSplit("application/x-bittorrent x-scheme-handler/magnet", 32)
    let i = 0
    while i < 2 {
        let mime = vecAt(types, i)
        i += 1
        r = desktopRun("xdg-mime", desktopArgs("default", desktopId(), mime), 1)
        if !resultOk(r) { emit errResult(textCat("xdg-mime failed for ", mime)) }
        r = desktopRun("xdg-mime", desktopArgs("query", "default", mime), 1)
        if !resultOk(r) || !textEqual(textTrim(resultValue(r)), desktopId()) {
            emit errResult(textCat("the desktop did not confirm Orbit as the default for ", mime))
        }
    }
    emit okResult(1)
}

// ---------------------------------------------------------------------------
// Single-instance activation

func activationAddr() {
    let text = platEnv("ORBIT_ACTIVATION_ADDRESS")
    if textEmpty(text) { text = "127.0.0.1:47618" }
    let p = peerParse(text)
    if p == 0 { emit 0 }
    emit platAddr(peerAddr(p), peerPort(p))
}

// Returns a listening fd, -1 when another instance took the sources, or -2
// when activation is unavailable.
func activationStart(a, sources) {
    if a == 0 { emit -2 }
    let fd = platListen(a)
    if fd >= 0 { emit fd }
    if platErrno(fd) != 98 { emit -2 }
    let c = platConnect(a)
    if c < 0 { emit -1 }
    platPollOne(c, platOut(), 1000)
    let out = binNew(256)
    let i = 0
    while i < vecLen(sources) {
        if i > 0 { binAppend(out, 0) }
        binAppendText(out, vecAt(sources, i))
        i += 1
    }
    let off = 0
    while off < binLen(out) {
        let n = platSend(c, binData(out), off, binLen(out) - off)
        if n <= 0 { break }
        off += n
    }
    platSockClose(c)
    emit -1
}

// Collects sources forwarded by another launch.
func activationPoll(fd) {
    let out = vecNew()
    if fd < 0 { emit out }
    let c = platAccept(fd, platAddrNew())
    if c < 0 { emit out }
    let all = binNew(256)
    let chunk = bufNew(4096)
    let clock = platClock()
    while platNow(clock) < 500 && binLen(all) < 65536 {
        if platPollOne(c, platIn(), 50) <= 0 { continue }
        let n = platRecv(c, chunk, 0, 4096)
        if n <= 0 { break }
        binAppendRaw(all, chunk, 0, n)
    }
    platSockClose(c)
    let start = 0
    let i = 0
    while i <= binLen(all) {
        if i == binLen(all) || binAt(all, i) == 0 {
            let s = binTextRange(all, start, i - start)
            if desktopSupported(s) { vecPush(out, s) }
            start = i + 1
        }
        i += 1
    }
    emit out
}

// ---------------------------------------------------------------------------
// Watch folder

func watchCollect(folder, depth, out) {
    if depth > 8 || vecLen(out) > 1000 { emit out }
    let names = platList(folder)
    if names == 0 { emit out }
    let i = 0
    while i < vecLen(names) {
        let p = pathJoin(folder, vecAt(names, i))
        i += 1
        let kind = platLinkKind(p)
        if kind == 2 { watchCollect(p, depth + 1, out) }
        else if kind == 1 && persistIsTorrentName(p) { vecPush(out, p) }
    }
    emit out
}

func desktopCopy(text) {
    let r = desktopRun("wl-copy", desktopArgs("--", text, ""), 0)
    if resultOk(r) { emit 1 }
    emit 0
}
