module orbit_dht

import "core.k"
import "sha1.k"
import "bencode.k"
import "metainfo.k"
import "magnet.k"
import "tracker.k"

// BEP 5 mainline DHT. Like the session, it does no I/O: the caller feeds it
// datagrams and sends the ones it queues.

// DHT: [0 id, 1 nodes, 2 queries, 3 lookups, 4 outbox, 5 now, 6 secret,
// 7 stored peers, 8 next tid, 9 results, 10 read only, 11 secret at]
func dhtNew(id, secret, readOnly) {
    let d = recNew(12)
    recSet(d, 0, id)
    recSet(d, 1, vecNew())
    recSet(d, 2, vecNew())
    recSet(d, 3, vecNew())
    recSet(d, 4, vecNew())
    recSet(d, 6, secret)
    recSet(d, 7, vecNew())
    recSet(d, 9, vecNew())
    recSet(d, 10, readOnly)
    emit d
}

func dhtId(d) { emit recGet(d, 0) }
func dhtNodeCount(d) { emit vecLen(recGet(d, 1)) }
func dhtLookupCount(d) { emit vecLen(recGet(d, 3)) }

// Compares the distances of a and b from target.
func dhtCloser(target, a, b) {
    let i = 0
    while i < 20 {
        let t = binAt(target, i)
        let x = bitXor(binAt(a, i), t)
        let y = bitXor(binAt(b, i), t)
        if x != y { emit x < y }
        i += 1
    }
    emit 0
}

// Node: [0 id, 1 peer, 2 last seen, 3 failures]
func dhtFindNode(d, id) {
    let ns = recGet(d, 1)
    let i = 0
    while i < vecLen(ns) {
        if binEqual(recGet(vecAt(ns, i), 0), id) { emit vecAt(ns, i) }
        i += 1
    }
    emit 0
}

func dhtAddNode(d, id, p) {
    if binLen(id) != 20 || binEqual(id, recGet(d, 0)) || !peerUsable(p) || binLen(peerAddr(p)) != 4 { emit 0 }
    let n = dhtFindNode(d, id)
    if n != 0 {
        // A node's address is kept once known.
        if peerEqual(recGet(n, 1), p) {
            recSet(n, 2, recGet(d, 5))
            recSet(n, 3, 0)
        }
        emit n
    }
    let ns = recGet(d, 1)
    if vecLen(ns) >= 200 {
        let worst = 0
        let i = 1
        while i < vecLen(ns) {
            let c = vecAt(ns, i)
            let w = vecAt(ns, worst)
            if recGet(c, 3) > recGet(w, 3) || (recGet(c, 3) == recGet(w, 3) && recGet(c, 2) < recGet(w, 2)) { worst = i }
            i += 1
        }
        let w = vecAt(ns, worst)
        if recGet(w, 3) == 0 && recGet(d, 5) - recGet(w, 2) < 900000 { emit 0 }
        vecRemoveAt(ns, worst)
    }
    n = recNew(4)
    recSet(n, 0, id)
    recSet(n, 1, p)
    recSet(n, 2, recGet(d, 5))
    vecPush(ns, n)
    emit n
}

// The k nodes nearest target.
func dhtNearest(d, target, k) {
    let ns = recGet(d, 1)
    let out = vecNew()
    let i = 0
    while i < vecLen(ns) {
        let n = vecAt(ns, i)
        i += 1
        let at = vecLen(out)
        while at > 0 && dhtCloser(target, recGet(n, 0), recGet(vecAt(out, at - 1), 0)) { at -= 1 }
        if at >= k { continue }
        vecPush(out, n)
        let j = vecLen(out) - 1
        while j > at {
            vecPut(out, j, vecAt(out, j - 1))
            j -= 1
        }
        vecPut(out, at, n)
        if vecLen(out) > k { vecPop(out) }
    }
    emit out
}

func dhtCompactPeer(out, p) {
    binAppendBytes(out, peerAddr(p))
    emit binAppendU16(out, peerPort(p))
}

func dhtCompactNodes(d, target) {
    let ns = dhtNearest(d, target, 8)
    let out = binNew(26)
    let i = 0
    while i < vecLen(ns) {
        let n = vecAt(ns, i)
        binAppendBytes(out, recGet(n, 0))
        dhtCompactPeer(out, recGet(n, 1))
        i += 1
    }
    emit out
}

func dhtSend(d, p, msg) {
    let o = recNew(2)
    recSet(o, 0, p)
    recSet(o, 1, benEncode(msg))
    vecPush(recGet(d, 4), o)
    emit d
}
// Next datagram to send as [peer, bytes], or 0.
func dhtNextPacket(d) { emit vecRemoveAt(recGet(d, 4), 0) }
func dhtPacketPeer(o) { emit recGet(o, 0) }
func dhtPacketData(o) { emit recGet(o, 1) }

// Query: [0 tid, 1 peer, 2 sent at, 3 lookup, 4 candidate, 5 kind]
func dhtQuery(d, p, kind, args, lookup, cand) {
    let qs = recGet(d, 2)
    if vecLen(qs) >= 256 { emit 0 }
    let n = (recGet(d, 8) + 1) % 65536
    recSet(d, 8, n)
    let tid = binNew(2)
    binAppendU16(tid, n)
    benSet(args, "id", benStr(recGet(d, 0)))
    let m = benDict()
    benSet(m, "t", benStr(tid))
    benSet(m, "y", benText("q"))
    benSet(m, "q", benText(kind))
    benSet(m, "a", args)
    if recGet(d, 10) { benSet(m, "ro", benSmall(1)) }
    dhtSend(d, p, m)
    let q = recNew(6)
    recSet(q, 0, tid)
    recSet(q, 1, p)
    recSet(q, 2, recGet(d, 5))
    recSet(q, 3, lookup)
    recSet(q, 4, cand)
    recSet(q, 5, kind)
    vecPush(qs, q)
    emit q
}

// Contacts a node whose id is not known yet.
func dhtBootstrap(d, p) {
    let a = benDict()
    benSet(a, "target", benStr(recGet(d, 0)))
    emit dhtQuery(d, p, "find_node", a, 0, 0)
}

func dhtToken(d, p) {
    let b = binNew(24)
    binAppendBytes(b, recGet(d, 6))
    binAppendBytes(b, peerAddr(p))
    emit binSlice(sha1(b), 0, 8)
}

func dhtReply(d, p, tid, r) {
    benSet(r, "id", benStr(recGet(d, 0)))
    let m = benDict()
    benSet(m, "t", benStr(tid))
    benSet(m, "y", benText("r"))
    benSet(m, "r", r)
    emit dhtSend(d, p, m)
}

func dhtError(d, p, tid, code, text) {
    let e = benList()
    benPush(e, benSmall(code))
    benPush(e, benText(text))
    let m = benDict()
    benSet(m, "t", benStr(tid))
    benSet(m, "y", benText("e"))
    benSet(m, "e", e)
    emit dhtSend(d, p, m)
}

func dhtId20(dict, key) {
    let v = benGetStr(dict, key)
    if v == 0 || binLen(v) != 20 { emit 0 }
    emit v
}

// Stored swarm: [0 info hash, 1 peers, 2 updated]
func dhtSwarm(d, hash, create) {
    let ss = recGet(d, 7)
    let i = 0
    while i < vecLen(ss) {
        if binEqual(recGet(vecAt(ss, i), 0), hash) { emit vecAt(ss, i) }
        i += 1
    }
    if !create { emit 0 }
    if vecLen(ss) >= 500 { vecRemoveAt(ss, 0) }
    let s = recNew(3)
    recSet(s, 0, hash)
    recSet(s, 1, vecNew())
    recSet(s, 2, recGet(d, 5))
    vecPush(ss, s)
    emit s
}

func dhtReceive(d, from, data) {
    if binLen(data) < 2 || binLen(data) > 2048 || binLen(peerAddr(from)) != 4 { emit 0 }
    let r = benDecodeRange(data, 0, binLen(data), 1)
    if !resultOk(r) { emit 0 }
    let m = resultValue(r)
    if !benIsDict(m) { emit 0 }
    let tid = benGetStr(m, "t")
    if tid == 0 || binLen(tid) > 16 { emit 0 }
    let y = benGetText(m, "y", "")
    if textEqual(y, "q") { emit dhtOnQuery(d, from, tid, m) }
    if textEqual(y, "r") || textEqual(y, "e") { emit dhtOnReply(d, from, tid, m, textEqual(y, "e")) }
    emit 0
}

func dhtOnQuery(d, from, tid, m) {
    if recGet(d, 10) { emit 0 }
    let a = benGet(m, "a")
    let id = dhtId20(a, "id")
    if id == 0 { emit dhtError(d, from, tid, 203, "bad id") }
    if wideIsZero(benGetInt(m, "ro", wideZero())) { dhtAddNode(d, id, from) }
    let q = benGetText(m, "q", "")
    let r = benDict()
    if textEqual(q, "ping") { emit dhtReply(d, from, tid, r) }
    if textEqual(q, "find_node") {
        let target = dhtId20(a, "target")
        if target == 0 { emit dhtError(d, from, tid, 203, "bad target") }
        benSet(r, "nodes", benStr(dhtCompactNodes(d, target)))
        emit dhtReply(d, from, tid, r)
    }
    if textEqual(q, "get_peers") {
        let hash = dhtId20(a, "info_hash")
        if hash == 0 { emit dhtError(d, from, tid, 203, "bad info_hash") }
        benSet(r, "token", benStr(dhtToken(d, from)))
        let s = dhtSwarm(d, hash, 0)
        if s != 0 && vecLen(recGet(s, 1)) > 0 {
            let vals = benList()
            let ps = recGet(s, 1)
            let i = 0
            while i < vecLen(ps) {
                benPush(vals, benStr(dhtCompactPeer(binNew(6), vecAt(ps, i))))
                i += 1
            }
            benSet(r, "values", vals)
        }
        benSet(r, "nodes", benStr(dhtCompactNodes(d, hash)))
        emit dhtReply(d, from, tid, r)
    }
    if textEqual(q, "announce_peer") {
        let hash = dhtId20(a, "info_hash")
        if hash == 0 { emit dhtError(d, from, tid, 203, "bad info_hash") }
        let token = benGetStr(a, "token")
        if token == 0 || !binEqual(token, dhtToken(d, from)) { emit dhtError(d, from, tid, 203, "bad token") }
        let port = peerPort(from)
        if wideIsZero(benGetInt(a, "implied_port", wideZero())) {
            let w = benGetInt(a, "port", wideZero())
            if wideLe(w, wideZero()) || wideGt(w, wide(65535)) { emit dhtError(d, from, tid, 203, "bad port") }
            port = wideInt(w)
        }
        let s = dhtSwarm(d, hash, 1)
        let ps = recGet(s, 1)
        let p = peerNew(peerAddr(from), port)
        let i = 0
        while i < vecLen(ps) {
            if peerEqual(vecAt(ps, i), p) { break }
            i += 1
        }
        if i == vecLen(ps) {
            if vecLen(ps) >= 50 { vecRemoveAt(ps, 0) }
            vecPush(ps, p)
        }
        recSet(s, 2, recGet(d, 5))
        emit dhtReply(d, from, tid, r)
    }
    emit dhtError(d, from, tid, 204, "unknown method")
}

// Lookup: [0 target, 1 candidates, 2 in flight, 3 port, 4 found, 5 started]
// Candidate: [0 id, 1 peer, 2 state, 3 token]
// State 0 new, 1 queried, 2 answered, 3 failed.

// Starts a get_peers lookup. A nonzero port is announced when it finishes.
func dhtLookup(d, target, port) {
    let ls = recGet(d, 3)
    let i = 0
    while i < vecLen(ls) {
        if binEqual(recGet(vecAt(ls, i), 0), target) { emit 0 }
        i += 1
    }
    if vecLen(ls) >= 16 || dhtNodeCount(d) == 0 { emit 0 }
    let l = recNew(6)
    recSet(l, 0, target)
    recSet(l, 1, vecNew())
    recSet(l, 3, port)
    recSet(l, 4, vecNew())
    recSet(l, 5, recGet(d, 5))
    let ns = dhtNearest(d, target, 8)
    i = 0
    while i < vecLen(ns) {
        let n = vecAt(ns, i)
        dhtCandidate(l, recGet(n, 0), recGet(n, 1))
        i += 1
    }
    vecPush(ls, l)
    dhtAdvance(d, l)
    emit l
}

func dhtCandidate(l, id, p) {
    let cs = recGet(l, 1)
    let target = recGet(l, 0)
    let at = 0
    while at < vecLen(cs) {
        let c = vecAt(cs, at)
        if binEqual(recGet(c, 0), id) || peerEqual(recGet(c, 1), p) { emit 0 }
        if dhtCloser(target, id, recGet(c, 0)) { break }
        at += 1
    }
    if at >= 32 { emit 0 }
    let c = recNew(4)
    recSet(c, 0, id)
    recSet(c, 1, p)
    vecPush(cs, c)
    let j = vecLen(cs) - 1
    while j > at {
        vecPut(cs, j, vecAt(cs, j - 1))
        j -= 1
    }
    vecPut(cs, at, c)
    if vecLen(cs) > 32 { vecPop(cs) }
    emit c
}

// Queries the nearest unvisited candidates. Returns 1 while running.
func dhtAdvance(d, l) {
    let cs = recGet(l, 1)
    let live = 0
    let i = 0
    while i < vecLen(cs) && live < 8 {
        let c = vecAt(cs, i)
        i += 1
        let st = recGet(c, 2)
        if st == 3 { continue }
        live += 1
        if st == 0 && recGet(l, 2) < 3 {
            let a = benDict()
            benSet(a, "info_hash", benStr(recGet(l, 0)))
            if dhtQuery(d, recGet(c, 1), "get_peers", a, l, c) != 0 {
                recSet(c, 2, 1)
                recSet(l, 2, recGet(l, 2) + 1)
            }
        }
    }
    emit recGet(l, 2) > 0
}

func dhtFinish(d, l) {
    let port = recGet(l, 3)
    if port > 0 {
        let cs = recGet(l, 1)
        let sent = 0
        let i = 0
        while i < vecLen(cs) && sent < 8 {
            let c = vecAt(cs, i)
            i += 1
            if recGet(c, 2) != 2 || recGet(c, 3) == 0 { continue }
            let a = benDict()
            benSet(a, "info_hash", benStr(recGet(l, 0)))
            benSet(a, "port", benSmall(port))
            benSet(a, "token", benStr(recGet(c, 3)))
            dhtQuery(d, recGet(c, 1), "announce_peer", a, 0, 0)
            sent += 1
        }
    }
    let res = recNew(2)
    recSet(res, 0, recGet(l, 0))
    recSet(res, 1, recGet(l, 4))
    vecPush(recGet(d, 9), res)
    emit d
}

// Finished lookup as [info hash, peers], or 0.
func dhtNextResult(d) { emit vecRemoveAt(recGet(d, 9), 0) }
func dhtResultHash(r) { emit recGet(r, 0) }
func dhtResultPeers(r) { emit recGet(r, 1) }

func dhtOnReply(d, from, tid, m, failed) {
    let qs = recGet(d, 2)
    let q = 0
    let i = 0
    while i < vecLen(qs) {
        let c = vecAt(qs, i)
        if binEqual(recGet(c, 0), tid) && peerEqual(recGet(c, 1), from) {
            q = vecRemoveAt(qs, i)
            break
        }
        i += 1
    }
    if q == 0 { emit 0 }
    let l = recGet(q, 3)
    let cand = recGet(q, 4)
    if l != 0 { recSet(l, 2, recGet(l, 2) - 1) }
    let r = benGet(m, "r")
    let id = dhtId20(r, "id")
    if failed || id == 0 || (cand != 0 && !binEqual(recGet(cand, 0), id)) {
        if cand != 0 { recSet(cand, 2, 3) }
        emit 0
    }
    dhtAddNode(d, id, from)
    if cand != 0 {
        recSet(cand, 2, 2)
        let token = benGetStr(r, "token")
        if token != 0 && binLen(token) <= 64 { recSet(cand, 3, token) }
        let vals = benGet(r, "values")
        if benIsList(vals) {
            i = 0
            while i < benCount(vals) && i < 100 {
                let v = benItem(vals, i)
                if benIsStr(v) && binLen(benValue(v)) == 6 { peersCompact(recGet(l, 4), benValue(v), 0, 6, 4) }
                i += 1
            }
        }
    }
    let nodes = benGetStr(r, "nodes")
    if nodes != 0 && binLen(nodes) % 26 == 0 {
        let off = 0
        let probed = 0
        while off < binLen(nodes) && off < 26 * 16 {
            let nid = binSlice(nodes, off, 20)
            let p = peerNew(binSlice(nodes, off + 20, 4), binU16(nodes, off + 24))
            off += 26
            if !peerUsable(p) || binEqual(nid, recGet(d, 0)) { continue }
            if l != 0 {
                dhtCandidate(l, nid, p)
            } else if textEqual(recGet(q, 5), "find_node") && probed < 4 && dhtFindNode(d, nid) == 0 && dhtNodeCount(d) < 64 {
                // Only nodes that answer join the table.
                dhtQuery(d, p, "ping", benDict(), 0, 0)
                probed += 1
            }
        }
    }
    emit 1
}

func dhtTick(d, now) {
    recSet(d, 5, now)
    let qs = recGet(d, 2)
    let i = vecLen(qs) - 1
    while i >= 0 {
        let q = vecAt(qs, i)
        if now - recGet(q, 2) > 3000 {
            vecRemoveAt(qs, i)
            let l = recGet(q, 3)
            if l != 0 {
                recSet(l, 2, recGet(l, 2) - 1)
                let c = recGet(q, 4)
                recSet(c, 2, 3)
                let n = dhtFindNode(d, recGet(c, 0))
                if n != 0 { recSet(n, 3, recGet(n, 3) + 1) }
            }
        }
        i -= 1
    }
    let ls = recGet(d, 3)
    i = vecLen(ls) - 1
    while i >= 0 {
        let l = vecAt(ls, i)
        if !dhtAdvance(d, l) || now - recGet(l, 5) > 60000 {
            vecRemoveAt(ls, i)
            dhtFinish(d, l)
        }
        i -= 1
    }
    let ss = recGet(d, 7)
    i = vecLen(ss) - 1
    while i >= 0 {
        if now - recGet(vecAt(ss, i), 2) > 1800000 { vecRemoveAt(ss, i) }
        i -= 1
    }
    emit d
}

// Rotates the token secret every ten minutes.
func dhtRotate(d, secret) {
    recSet(d, 6, secret)
    recSet(d, 11, recGet(d, 5))
    emit d
}
func dhtNeedsRotation(d) { emit recGet(d, 5) - recGet(d, 11) > 600000 }
