module orbit_window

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
import "k:wayland"
import "k:kapsuleui/geometry"
import "k:kapsuleui/view"
import "k:kapsuleui/compositor"
import "k:socam_linux/events"
import "k:socam_linux/delegate"
import "k:socam_linux/app"
import "k:socam_linux/window"
import "canvas.k"
import "desktop.k"
import "ui.k"

// A Socam Wayland window around the Orbit UI.

// Window: [0 ui, 1 app, 2 win, 3 fd, 4 wm, 5 xdg, 6 top, 7 surface, 8 kb,
// 9 ptr, 10 shm, 11 input, 12 input length, 13 configured, 14 closed,
// 15 next id, 16 buffer id, 17 memfd, 18 mapping, 19 width, 20 height,
// 21 pending width, 22 pending height, 23 repeat key, 24 repeat at,
// 25 repeat rate, 26 repeat delay, 27 clock]
func winOpen(u, w, h, title) {
    let app = socamLinuxAppConnect()
    if ptrEq(app, 0) { emit 0 }
    let win = socamLinuxWindowCreate(app, w, h, title)
    if ptrEq(win, 0) {
        socamLinuxAppQuit(app)
        emit 0
    }
    let x = recNew(28)
    recSet(x, 0, u)
    recSet(x, 2, win)
    let fd = toInt(getField(app, "fd"))
    recSet(x, 3, fd)
    recSet(x, 4, getField(app, "wm"))
    recSet(x, 5, getField(win, "xdgS"))
    recSet(x, 6, getField(win, "top"))
    recSet(x, 7, getField(win, "surf"))
    if hasField(app, "kb") {
        recSet(x, 8, getField(app, "kb"))
        recSet(x, 9, getField(app, "ptr"))
    }
    recSet(x, 10, getField(app, "shm"))
    recSet(x, 11, bufNew(65536))
    recSet(x, 15, getField(win, "nextId"))
    recSet(x, 17, -1)
    recSet(x, 19, w)
    recSet(x, 20, h)
    recSet(x, 25, 25)
    recSet(x, 26, 500)
    recSet(x, 27, platClock())
    wlSetAppId(fd, recGet(x, 6), "org.krypton-lang.orbit")
    _wlSend2(fd, recGet(x, 6), 8, 900, 620)
    app = socamLinuxSetDelegateBuf(app, x, funcptr(winEvent))
    recSet(x, 1, app)
    uiResize(u, w, h)
    emit x
}

func winClosed(x) { emit recGet(x, 14) }
func winConfigured(x) { emit recGet(x, 13) }

// Reads a signed 32-bit value without overflowing the native range.
func winInt(b, off) {
    let hi = bufGetByte(b, off + 3)
    let v = bufGetByte(b, off) + bufGetByte(b, off + 1) * 256 + bufGetByte(b, off + 2) * 65536
    if hi >= 128 { emit -1 }
    emit v
}

// Reads whatever the compositor sent and dispatches complete messages.
func winPump(x, waitMs) {
    let fd = recGet(x, 3)
    let ready = platPollOne(fd, platIn(), waitMs)
    if ready <= 0 { emit 0 }
    let buf = recGet(x, 11)
    let have = recGet(x, 12)
    let n = platRecv(fd, buf, have, 65536 - have)
    if n <= 0 {
        if n < 0 && platRetry(n) { emit 0 }
        recSet(x, 14, 1)
        emit 0
    }
    have += n
    let app = recGet(x, 1)
    let off = 0
    while off + 8 <= have {
        let size = wlSize(buf, off)
        if size < 8 {
            recSet(x, 14, 1)
            emit 0
        }
        if off + size > have { break }
        if bufGetByte(buf, off + 3) == 0 {
            let obj = wlObject(buf, off)
            let op = wlOpcode(buf, off)
            if obj == recGet(x, 4) && op == 0 { wlPong(fd, obj, wlU32(buf, off + 8)) }
            else { callPtr(socamLinuxDelegate(app), socamLinuxDelegateContext(app), obj, op, buf, off, size) }
        }
        off += size
    }
    let rest = have - off
    if rest > 0 && off > 0 { rawCopy(buf, 0, buf, off, rest) }
    recSet(x, 12, rest)
    emit 1
}

func winEvent(x, obj, op, b, off, size) {
    let u = recGet(x, 0)
    let fd = recGet(x, 3)
    if obj == 1 && op == 0 {
        recSet(x, 14, 1)
        emit 0
    }
    if obj == recGet(x, 6) {
        if op == 0 && size >= 16 {
            recSet(x, 21, winInt(b, off + 8))
            recSet(x, 22, winInt(b, off + 12))
        }
        if op == 1 { recSet(x, 14, 1) }
        emit 0
    }
    if obj == recGet(x, 5) && op == 0 {
        wlAckConfigure(fd, obj, wlU32(b, off + 8))
        let w = recGet(x, 21)
        let h = recGet(x, 22)
        if w > 0 && h > 0 {
            w = max(900, min(w, 8192))
            h = max(620, min(h, 8192))
            uiResize(u, w, h)
        }
        recSet(x, 13, 1)
        emit 0
    }
    if obj == recGet(x, 8) && obj != 0 {
        if op == 2 {
            recSet(x, 23, 0)
            uiSetMods(u, 0)
        } else if op == 3 && size >= 24 {
            let code = winInt(b, off + 16)
            if bufGetByte(b, off + 20) == 1 {
                uiKey(u, code)
                recSet(x, 23, code)
                recSet(x, 24, platNow(recGet(x, 27)) + recGet(x, 26))
            } else if code == recGet(x, 23) { recSet(x, 23, 0) }
        } else if op == 4 && size >= 16 {
            uiSetMods(u, bufGetByte(b, off + 12))
        } else if op == 5 && size >= 16 {
            recSet(x, 25, max(0, min(winInt(b, off + 8), 100)))
            recSet(x, 26, max(100, winInt(b, off + 12)))
        }
        emit 0
    }
    if obj == recGet(x, 9) && obj != 0 {
        if op == 0 && size >= 24 { uiPointer(u, wlFixed(b, off + 16), wlFixed(b, off + 20)) }
        else if op == 1 { uiPointer(u, -1, -1) }
        else if op == 2 && size >= 20 { uiPointer(u, wlFixed(b, off + 12), wlFixed(b, off + 16)) }
        else if op == 3 && size >= 24 {
            if winInt(b, off + 16) == 272 && bufGetByte(b, off + 20) == 1 {
                uiClick(u, uiPointerX(u), uiPointerY(u))
                uiDraw(u)
                recSet(x, 13, 2)
            }
        } else if op == 4 && size >= 20 && bufGetByte(b, off + 12) == 0 {
            uiScroll(u, wlFixed(b, off + 16) * 4)
        }
    }
    emit 0
}

func winRepeat(x) {
    let code = recGet(x, 23)
    let rate = recGet(x, 25)
    if code == 0 || rate == 0 { emit 0 }
    let now = platNow(recGet(x, 27))
    if now < recGet(x, 24) { emit 0 }
    recSet(x, 24, now + 1000 / rate)
    if code == 14 || uiKeyChar(code, 0) != 0 { uiKey(recGet(x, 0), code) }
    emit 0
}

func winDropBuffer(x) {
    let fd = recGet(x, 3)
    if recGet(x, 16) != 0 {
        wlBufferDestroy(fd, recGet(x, 16))
        recSet(x, 16, 0)
    }
    if recGet(x, 17) >= 0 {
        linuxSyscall(11, 215, recGet(x, 18), recGet(x, 19) * recGet(x, 20) * 4, 0, 0, 0, 0)
        platClose(recGet(x, 17))
        recSet(x, 17, -1)
    }
    emit 0
}

// Presents the canvas through one reused shared-memory buffer.
func winPresent(x) {
    if recGet(x, 13) == 0 { emit 0 }
    let c = uiCanvas(recGet(x, 0))
    let w = canvasWidth(c)
    let h = canvasHeight(c)
    let fd = recGet(x, 3)
    if recGet(x, 16) == 0 || w != recGet(x, 19) || h != recGet(x, 20) {
        winDropBuffer(x)
        let size = w * h * 4
        let m = memfdCreate(size)
        if m < 0 { emit 0 }
        let id = recGet(x, 15)
        recSet(x, 15, id + 2)
        wlCreatePool(fd, recGet(x, 10), id, m, size)
        wlPoolCreateBuffer(fd, id, id + 1, 0, w, h, w * 4, 1)
        wlPoolDestroy(fd, id)
        recSet(x, 16, id + 1)
        recSet(x, 17, m)
        recSet(x, 18, mmapShared(m, size))
        recSet(x, 19, w)
        recSet(x, 20, h)
    }
    let src = getField(canvasSurface(c), "buf")
    let dst = recGet(x, 18)
    let end = w * h * 4
    let o = 0
    while o < end {
        let px = bufGetDwordAt(src, o)
        bufSetDwordAt(dst, o, bitOr(bitOr(shl(bitAnd(px, 255), 16), bitAnd(px, 65280)), shr(bitAnd(px, 16711680), 16)))
        o += 4
    }
    let s = recGet(x, 7)
    wlSurfaceAttach(fd, s, recGet(x, 16), 0, 0)
    wlDamage(fd, s, 0, 0, w, h)
    wlCommit(fd, s)
    recSet(x, 13, 1)
    emit 1
}

func winClose(x) {
    winDropBuffer(x)
    socamLinuxWindowClose(recGet(x, 2))
    socamLinuxAppQuit(recGet(x, 1))
    emit 0
}
