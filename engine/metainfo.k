module orbit_metainfo

import "core.k"
import "sha1.k"
import "bencode.k"

// BitTorrent v1 metainfo.
//
// Torrent: [0 infoHash bytes, 1 name, 2 pieceLength, 3 pieces bytes,
//           4 total wide, 5 files vec, 6 trackers vec, 7 private,
//           8 multiFile, 9 info bytes, 10 comment, 11 createdBy, 12 createdAt wide]
// File: [0 path, 1 length wide, 2 offset wide]

func torrentInfoHash(t) { emit recGet(t, 0) }
func torrentInfoHashHex(t) { emit binHex(recGet(t, 0)) }
func torrentName(t) { emit recGet(t, 1) }
func torrentPieceLength(t) { emit recGet(t, 2) }
func torrentPieces(t) { emit recGet(t, 3) }
func torrentPieceCount(t) { emit binLen(recGet(t, 3)) / 20 }
func torrentTotal(t) { emit recGet(t, 4) }
func torrentFiles(t) { emit recGet(t, 5) }
func torrentTrackers(t) { emit recGet(t, 6) }
func torrentPrivate(t) { emit recGet(t, 7) }
func torrentMultiFile(t) { emit recGet(t, 8) }
func torrentInfoBytes(t) { emit recGet(t, 9) }
func torrentComment(t) { emit recGet(t, 10) }
func torrentCreatedBy(t) { emit recGet(t, 11) }
func torrentCreatedAt(t) { emit recGet(t, 12) }

func filePath(f) { emit recGet(f, 0) }
func fileLength(f) { emit recGet(f, 1) }
func fileOffset(f) { emit recGet(f, 2) }

func torrentMaxSize() { emit 33554432 }

func torrentPieceOffset(t, index) {
    emit wideMul(wide(index), wide(recGet(t, 2)))
}

func torrentPieceSize(t, index) {
    let start = torrentPieceOffset(t, index)
    let left = wideSub(recGet(t, 4), start)
    emit wideInt(wideMin(left, wide(recGet(t, 2))))
}

func torrentPieceHash(t, index) {
    emit binSlice(recGet(t, 3), index * 20, 20)
}

func torrentVerifyPiece(t, index, data) {
    if index < 0 || index >= torrentPieceCount(t) { emit 0 }
    if binLen(data) != torrentPieceSize(t, index) { emit 0 }
    let digest = sha1(data)
    emit rawEqual(binData(digest), 0, binData(recGet(t, 3)), index * 20, 20)
}

// Parses a .torrent file.
func torrentParse(b) {
    if binLen(b) > torrentMaxSize() { emit errResult("torrent: file too large") }
    let decoded = benDecodeRange(b, 0, binLen(b), 1)
    if !resultOk(decoded) { emit decoded }
    let root = resultValue(decoded)
    if !benIsDict(root) { emit errResult("torrent: root is not a dict") }
    let info = benGet(root, "info")
    if !benIsDict(info) { emit errResult("torrent: missing info dict") }
    let raw = binSlice(b, benStart(info), benEnd(info) - benStart(info))
    let r = torrentFromInfo(info, raw)
    if !resultOk(r) { emit r }
    let t = resultValue(r)
    let trackers = recGet(t, 6)
    let list = benGet(root, "announce-list")
    if benIsList(list) {
        let i = 0
        while i < benCount(list) {
            let tier = benItem(list, i)
            if benIsList(tier) {
                let j = 0
                while j < benCount(tier) {
                    torrentAddTracker(trackers, benItem(tier, j))
                    j += 1
                }
            }
            i += 1
        }
    }
    torrentAddTracker(trackers, benGet(root, "announce"))
    recSet(t, 10, benGetText(root, "comment", ""))
    recSet(t, 11, benGetText(root, "created by", ""))
    recSet(t, 12, benGetInt(root, "creation date", wideZero()))
    emit r
}

func torrentAddTracker(trackers, node) {
    if !benIsStr(node) { emit trackers }
    let s = benValue(node)
    if binHasNul(s) || binLen(s) > 2048 { emit trackers }
    let url = textTrim(binText(s))
    if !trackerUrlSupported(url) { emit trackers }
    if vecLen(trackers) < torrentMaxTrackers() && !vecContainsText(trackers, url) { vecPush(trackers, url) }
    emit trackers
}

func torrentMaxTrackers() { emit 64 }

func trackerUrlSupported(url) {
    emit textStartsFold(url, "http://") || textStartsFold(url, "https://") || textStartsFold(url, "udp://")
}

// Parses a bare info dictionary, as received over the metadata extension.
func torrentParseInfo(raw) {
    if binLen(raw) > torrentMaxSize() { emit errResult("torrent: info too large") }
    let decoded = benDecodeRange(raw, 0, binLen(raw), 1)
    if !resultOk(decoded) { emit decoded }
    let info = resultValue(decoded)
    if !benIsDict(info) { emit errResult("torrent: info is not a dict") }
    emit torrentFromInfo(info, binSlice(raw, 0, binLen(raw)))
}

func torrentFromInfo(info, raw) {
    let pieces = benGetStr(info, "pieces")
    if pieces == 0 {
        if benGet(info, "meta version") != 0 { emit errResult("torrent: v2-only torrents are not supported") }
        emit errResult("torrent: missing pieces")
    }
    if binLen(pieces) % 20 != 0 { emit errResult("torrent: bad pieces length") }
    let plenNode = benGet(info, "piece length")
    if !benIsInt(plenNode) { emit errResult("torrent: missing piece length") }
    let plenW = benValue(plenNode)
    if wideLe(plenW, wideZero()) || wideGt(plenW, wide(268435456)) { emit errResult("torrent: bad piece length") }
    let plen = wideInt(plenW)
    let nameBytes = benGetStr(info, "name.utf-8")
    if nameBytes == 0 { nameBytes = benGetStr(info, "name") }
    if nameBytes == 0 { emit errResult("torrent: missing name") }
    let name = safeComponent(nameBytes)
    if textEmpty(name) { emit errResult("torrent: unsafe name") }

    let files = vecNew()
    let total = wideZero()
    let multi = 0
    let fileList = benGet(info, "files")
    let lengthNode = benGet(info, "length")
    if fileList != 0 && lengthNode != 0 { emit errResult("torrent: both length and files present") }
    if fileList != 0 {
        if !benIsList(fileList) || benCount(fileList) == 0 { emit errResult("torrent: bad file list") }
        multi = 1
        let i = 0
        while i < benCount(fileList) {
            let entry = benItem(fileList, i)
            if !benIsDict(entry) { emit errResult("torrent: bad file entry") }
            let lenNode = benGet(entry, "length")
            if !benIsInt(lenNode) || wideIsNeg(benValue(lenNode)) { emit errResult("torrent: bad file length") }
            let parts = benGet(entry, "path.utf-8")
            if parts == 0 { parts = benGet(entry, "path") }
            if !benIsList(parts) || benCount(parts) == 0 { emit errResult("torrent: bad file path") }
            let path = torrentPath(parts)
            if textEmpty(path) { emit errResult("torrent: unsafe file path") }
            let flen = benValue(lenNode)
            vecPush(files, torrentFile(path, flen, total))
            total = wideAdd(total, flen)
            if wideGt(total, wideMax()) { emit errResult("torrent: total size too large") }
            i += 1
        }
        if torrentHasDuplicatePaths(files) { emit errResult("torrent: duplicate file path") }
    } else {
        if !benIsInt(lengthNode) || wideIsNeg(benValue(lengthNode)) { emit errResult("torrent: bad length") }
        total = benValue(lengthNode)
        vecPush(files, torrentFile(name, total, wideZero()))
    }
    if wideIsZero(total) { emit errResult("torrent: empty content") }
    let expected = wideCeilDiv(total, plenW)
    if !wideEq(expected, wide(binLen(pieces) / 20)) { emit errResult("torrent: piece count mismatch") }

    let t = recNew(13)
    recSet(t, 0, sha1(raw))
    recSet(t, 1, name)
    recSet(t, 2, plen)
    recSet(t, 3, pieces)
    recSet(t, 4, total)
    recSet(t, 5, files)
    recSet(t, 6, vecNew())
    recSet(t, 7, wideEq(benGetInt(info, "private", wideZero()), wide(1)))
    recSet(t, 8, multi)
    recSet(t, 9, raw)
    recSet(t, 10, "")
    recSet(t, 11, "")
    recSet(t, 12, wideZero())
    emit okResult(t)
}

func torrentFile(path, length, offset) {
    let f = recNew(3)
    recSet(f, 0, path)
    recSet(f, 1, length)
    recSet(f, 2, offset)
    emit f
}

func torrentPath(parts) {
    let out = binNew(64)
    let i = 0
    while i < benCount(parts) {
        let part = benItem(parts, i)
        if !benIsStr(part) { emit "" }
        let comp = safeComponent(benValue(part))
        if textEmpty(comp) { emit "" }
        if i > 0 { binAppend(out, 47) }
        binAppendText(out, comp)
        if binLen(out) > 4096 { emit "" }
        i += 1
    }
    emit binText(out)
}

// Returns a single safe path component, or "" when it cannot be used.
func safeComponent(b) {
    let n = binLen(b)
    if n == 0 || n > 255 { emit "" }
    let d = binData(b)
    let i = 0
    while i < n {
        let c = bufGetByte(d, i)
        if c < 32 || c == 127 || c == 47 || c == 92 { emit "" }
        i += 1
    }
    let s = binText(b)
    if textEqual(s, ".") || textEqual(s, "..") { emit "" }
    emit s
}

// Detects repeated paths and a file that is also used as a directory.
func torrentHasDuplicatePaths(files) {
    let n = vecLen(files)
    let sorted = vecNew()
    let i = 0
    while i < n {
        vecPush(sorted, filePath(vecAt(files, i)))
        i += 1
    }
    textSort(sorted)
    i = 1
    while i < n {
        let a = vecAt(sorted, i - 1)
        let b = vecAt(sorted, i)
        if textEqual(a, b) { emit 1 }
        i += 1
    }
    i = 0
    while i < n {
        let p = vecAt(sorted, i)
        let slash = textFindByte(p, 47, 0)
        while slash >= 0 {
            if textSortedHas(sorted, textSlice(p, 0, slash)) { emit 1 }
            slash = textFindByte(p, 47, slash + 1)
        }
        i += 1
    }
    emit 0
}

func textCompare(a, b) { emit rawCompare(a, 0, len(a), b, 0, len(b)) }

func textSortedHas(v, key) {
    let lo = 0
    let hi = vecLen(v) - 1
    while lo <= hi {
        let mid = (lo + hi) / 2
        let c = textCompare(vecAt(v, mid), key)
        if c == 0 { emit 1 }
        if c < 0 { lo = mid + 1 } else { hi = mid - 1 }
    }
    emit 0
}

// Bottom-up merge sort.
func textSort(v) {
    let n = vecLen(v)
    if n < 2 { emit v }
    let tmp = bufNew(n * 8)
    let width = 1
    while width < n {
        let lo = 0
        while lo < n {
            let mid = lo + width
            if mid > n { mid = n }
            let hi = lo + width * 2
            if hi > n { hi = n }
            let a = lo
            let b = mid
            let k = lo
            while k < hi {
                if a < mid && (b >= hi || textCompare(vecAt(v, a), vecAt(v, b)) <= 0) {
                    bufSetQwordAt(tmp, k * 8, vecAt(v, a))
                    a += 1
                } else {
                    bufSetQwordAt(tmp, k * 8, vecAt(v, b))
                    b += 1
                }
                k += 1
            }
            lo = hi
        }
        let i = 0
        while i < n {
            vecPut(v, i, bufGetQwordAt(tmp, i * 8))
            i += 1
        }
        width = width * 2
    }
    emit v
}

// Rebuilds a .torrent file around the original info bytes.
func torrentEncode(t) {
    let out = binNew(binLen(recGet(t, 9)) + 128)
    binAppend(out, 100)
    let trackers = recGet(t, 6)
    if vecLen(trackers) > 0 {
        benWriteStr(out, binFromText("announce"))
        benWriteStr(out, binFromText(vecAt(trackers, 0)))
        if vecLen(trackers) > 1 {
            benWriteStr(out, binFromText("announce-list"))
            let list = benList()
            let i = 0
            while i < vecLen(trackers) {
                benPush(list, benPush(benList(), benText(vecAt(trackers, i))))
                i += 1
            }
            benWrite(out, list)
        }
    }
    benWriteStr(out, binFromText("info"))
    binAppendBytes(out, recGet(t, 9))
    binAppend(out, 101)
    emit out
}
