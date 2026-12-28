module orbit_test_scratch

import "../core.k"
import "../platform.k"

func scratchJoin(dir, name) { emit textCat3(dir, "/", name) }

func scratchDir() {
    let base = environ("TMPDIR")
    if textEmpty(base) { base = "/tmp" }
    let dir = scratchJoin(base, textCat("orbit-test-", binHex(platRandom(8))))
    if platMkdir(dir, 448) < 0 {
        print("[FAIL] cannot create scratch directory")
        exit(1)
    }
    emit dir
}

func scratchRemove(path) {
    let kind = platLinkKind(path)
    if kind == 0 { emit 0 }
    if kind != 2 { emit platRemove(path) }
    let names = platList(path)
    let i = 0
    while names != 0 && i < vecLen(names) {
        scratchRemove(scratchJoin(path, vecAt(names, i)))
        i += 1
    }
    emit platRmdir(path)
}

// Waits until fd is ready and returns the event bits.
func scratchWait(fd, events) { emit platPollOne(fd, events, 2000) }
