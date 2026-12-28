module orbit_disk

import "core.k"
import "sha1.k"
import "bencode.k"
import "metainfo.k"
import "wire.k"
import "pieces.k"
import "store.k"
import "platform.k"

// Disk-backed piece storage. Files live under root as layoutPath names them.
// Nothing below root may be a symlink, and existing files are only reused
// when the caller allows it.

// Disk: [0 root, 1 fds, 2 open order, 3 owned, 4 reuse, 5 direct]
// fds holds fd + 1 for each open file. owned marks files this store may write.

func diskMaxOpen() { emit 32 }

func diskJoin(dir, name) {
    if textEnds(dir, "/") { emit textCat(dir, name) }
    emit textCat3(dir, "/", name)
}

// Opens storage for torrent t under root. reuse permits writing into files
// that already exist, which resuming a transfer needs.
func storeDisk(t, root, reuse) { emit storeDiskAt(t, root, reuse, 0) }

// With direct set, files sit directly in root even for multi-file torrents.
// That is how the Rust engine's output_folder works.
func storeDiskAt(t, root, reuse, direct) {
    if textEmpty(root) || textAt(root, 0) != 47 { emit errResult("disk: destination must be an absolute path") }
    let rc = platMkdirAll(root, 493)
    if rc < 0 { emit platError("cannot create", root, rc) }
    let d = recNew(6)
    recSet(d, 0, root)
    recSet(d, 5, direct)
    let fds = vecNew()
    let files = torrentFiles(t)
    let n = vecLen(files)
    let owned = binZeroed(n)
    let i = 0
    while i < n {
        vecPush(fds, 0)
        let path = diskPathIn(t, d, i)
        let kind = platLinkKind(path)
        if kind != 0 {
            if kind != 1 { emit errResult(textCat("disk: destination is not a regular file: ", path)) }
            if !reuse { emit errResult(textCat("disk: file already exists: ", path)) }
            binPut(owned, i, 1)
        }
        i += 1
    }
    recSet(d, 1, fds)
    recSet(d, 2, vecNew())
    recSet(d, 3, owned)
    recSet(d, 4, reuse)
    let st = storeCustom(t, d, funcptr(diskWriteSeg), funcptr(diskReadSeg))
    let r = diskCheckTree(st)
    if !resultOk(r) { emit r }
    emit okResult(st)
}

func diskRoot(st) { emit recGet(storeState(st), 0) }
func diskDirect(st) { emit recGet(storeState(st), 5) }
func diskPathIn(t, d, fi) {
    if recGet(d, 5) { emit diskJoin(recGet(d, 0), filePath(vecAt(torrentFiles(t), fi))) }
    emit layoutPath(t, recGet(d, 0), fi)
}
func diskPath(st, fi) { emit diskPathIn(storeTorrent(st), storeState(st), fi) }

// Relative directories between root and file fi.
func diskDirs(st, fi) {
    let t = storeTorrent(st)
    let out = vecNew()
    let here = diskRoot(st)
    if torrentMultiFile(t) && !diskDirect(st) {
        here = diskJoin(here, torrentName(t))
        vecPush(out, here)
    }
    let parts = textSplit(filePath(vecAt(torrentFiles(t), fi)), 47)
    let i = 0
    while i + 1 < vecLen(parts) {
        here = diskJoin(here, vecAt(parts, i))
        vecPush(out, here)
        i += 1
    }
    emit out
}

func diskCheckTree(st) {
    let n = vecLen(torrentFiles(storeTorrent(st)))
    let fi = 0
    while fi < n {
        let dirs = diskDirs(st, fi)
        let i = 0
        while i < vecLen(dirs) {
            let kind = platLinkKind(vecAt(dirs, i))
            if kind == 0 { break }
            if kind != 2 { emit errResult(textCat("disk: unsafe folder in destination: ", vecAt(dirs, i))) }
            i += 1
        }
        fi += 1
    }
    emit okResult(1)
}

func diskMakeDirs(st, fi) {
    let dirs = diskDirs(st, fi)
    let i = 0
    while i < vecLen(dirs) {
        let dir = vecAt(dirs, i)
        let kind = platLinkKind(dir)
        if kind == 0 {
            let rc = platMkdir(dir, 493)
            if rc < 0 && !platExists(rc) { emit storeFail(st, resultError(platError("cannot create", dir, rc))) }
            kind = platLinkKind(dir)
        }
        if kind != 2 { emit storeFail(st, textCat("disk: unsafe folder in destination: ", dir)) }
        i += 1
    }
    emit 1
}

func diskCloseFile(d, fi) {
    let fds = recGet(d, 1)
    let h = vecAt(fds, fi)
    if h > 0 {
        platClose(h - 1)
        vecPut(fds, fi, 0)
    }
    emit 0
}

func diskEvict(d) {
    let order = recGet(d, 2)
    while vecLen(order) >= diskMaxOpen() { diskCloseFile(d, vecRemoveAt(order, 0)) }
    emit 0
}

// Returns an open fd for file fi, or -1. create makes a missing file.
func diskOpen(st, fi, create) {
    let d = storeState(st)
    let fds = recGet(d, 1)
    let h = vecAt(fds, fi)
    if h > 0 { emit h - 1 }
    let path = diskPath(st, fi)
    let owned = recGet(d, 3)
    let kind = platLinkKind(path)
    if kind == 0 && !create {
        storeFail(st, textCat("disk: missing file: ", path))
        emit -1
    }
    if kind != 0 && kind != 1 {
        storeFail(st, textCat("disk: destination is not a regular file: ", path))
        emit -1
    }
    if kind == 1 && !binAt(owned, fi) {
        storeFail(st, textCat("disk: file already exists: ", path))
        emit -1
    }
    if !diskMakeDirs(st, fi) { emit -1 }
    diskEvict(d)
    let fd = -1
    if kind == 0 {
        fd = platOpenCreateNew(path, 420)
        if fd >= 0 { binPut(owned, fi, 1) }
    } else {
        fd = platOpenExisting(path)
    }
    if fd < 0 {
        storeFail(st, resultError(platError("cannot open", path, fd)))
        emit -1
    }
    if platFdKind(fd) != 1 {
        platClose(fd)
        storeFail(st, textCat("disk: destination is not a regular file: ", path))
        emit -1
    }
    vecPut(fds, fi, fd + 1)
    vecPush(recGet(d, 2), fi)
    emit fd
}

func diskWriteSeg(st, sg, buf, off) {
    let fi = segFile(sg)
    let fd = diskOpen(st, fi, 1)
    if fd < 0 { emit 0 }
    let rc = platPwrite(fd, buf, off, segLength(sg), segOffset(sg))
    if rc < 0 { emit storeFail(st, resultError(platError("cannot write", diskPath(st, fi), rc))) }
    emit 1
}

func diskReadSeg(st, sg, buf, off) {
    let fi = segFile(sg)
    let fd = diskOpen(st, fi, 0)
    if fd < 0 { emit 0 }
    let rc = platPread(fd, buf, off, segLength(sg), segOffset(sg))
    if rc < 0 { emit storeFail(st, resultError(platError("cannot read", diskPath(st, fi), rc))) }
    if rc < segLength(sg) { emit storeFail(st, textCat("disk: file is shorter than expected: ", diskPath(st, fi))) }
    emit 1
}

// Creates the empty files a torrent lists.
func diskCreateEmpty(st, picker) {
    let files = torrentFiles(storeTorrent(st))
    let i = 0
    while i < vecLen(files) {
        if wideIsZero(fileLength(vecAt(files, i))) && pickerFileSelected(picker, i) {
            if diskOpen(st, i, 1) < 0 { emit 0 }
        }
        i += 1
    }
    emit 1
}

func diskSync(st) {
    let fds = recGet(storeState(st), 1)
    let i = 0
    while i < vecLen(fds) {
        let h = vecAt(fds, i)
        if h > 0 {
            let rc = platSync(h - 1)
            if rc < 0 { emit storeFail(st, resultError(platError("cannot sync", diskPath(st, i), rc))) }
        }
        i += 1
    }
    emit 1
}

func diskClose(st) {
    let d = storeState(st)
    let order = recGet(d, 2)
    while vecLen(order) > 0 { diskCloseFile(d, vecPop(order)) }
    emit 0
}

// True when the files on disk are consistent with the pieces picker claims.
// Checks file lengths and verifies a spread of claimed pieces.
func diskResumeValid(st, picker) {
    let t = storeTorrent(st)
    let n = torrentPieceCount(t)
    let files = torrentFiles(t)
    let sizes = vecNew()
    let fi = 0
    while fi < vecLen(files) {
        vecPush(sizes, platSize(diskPath(st, fi)))
        fi += 1
    }
    let claimed = pickerHaveCount(picker)
    if claimed == 0 { emit 1 }
    let step = claimed / 8
    if step < 1 { step = 1 }
    let seen = 0
    let i = 0
    while i < n {
        if pickerHas(picker, i) {
            let segs = layoutPiece(t, i)
            let k = 0
            while k < vecLen(segs) {
                let sg = vecAt(segs, k)
                let need = wideAdd(segOffset(sg), wide(segLength(sg)))
                if wideLt(vecAt(sizes, segFile(sg)), need) { emit 0 }
                k += 1
            }
            if seen % step == 0 {
                let data = storeReadPiece(st, i)
                if data == 0 || !torrentVerifyPiece(t, i, data) { emit 0 }
            }
            seen += 1
        }
        i += 1
    }
    emit 1
}

// Finds the pieces already present on disk without reading missing files.
func diskRecheck(st, picker) {
    let t = storeTorrent(st)
    let files = torrentFiles(t)
    let sizes = vecNew()
    let fi = 0
    while fi < vecLen(files) {
        vecPush(sizes, platSize(diskPath(st, fi)))
        fi += 1
    }
    let found = 0
    let i = 0
    while i < torrentPieceCount(t) {
        let segs = layoutPiece(t, i)
        let present = 1
        let k = 0
        while k < vecLen(segs) {
            let sg = vecAt(segs, k)
            if wideLt(vecAt(sizes, segFile(sg)), wideAdd(segOffset(sg), wide(segLength(sg)))) { present = 0 }
            k += 1
        }
        if present {
            let data = storeReadPiece(st, i)
            if data != 0 && torrentVerifyPiece(t, i, data) {
                pickerMarkHave(picker, i)
                found += 1
            }
        }
        i += 1
    }
    emit found
}

// Deletes this torrent's files and any folders left empty beneath root.
func diskDelete(st) {
    diskClose(st)
    let t = storeTorrent(st)
    let n = vecLen(torrentFiles(t))
    let owned = recGet(storeState(st), 3)
    let fi = 0
    let failed = ""
    while fi < n {
        let path = diskPath(st, fi)
        if binAt(owned, fi) && platLinkKind(path) == 1 {
            let rc = platRemove(path)
            if rc < 0 && !platMissing(rc) { failed = resultError(platError("cannot delete", path, rc)) }
        }
        binPut(owned, fi, 0)
        fi += 1
    }
    fi = 0
    while fi < n {
        let dirs = diskDirs(st, fi)
        let i = vecLen(dirs) - 1
        while i >= 0 {
            if platLinkKind(vecAt(dirs, i)) == 2 { platRmdir(vecAt(dirs, i)) }
            i -= 1
        }
        fi += 1
    }
    if !textEmpty(failed) { emit errResult(failed) }
    emit okResult(1)
}
