#!/usr/bin/env kr
// Builds and runs every engine/tests/test_*.k suite.
//
//   KRYPTON_ROOT=/path/to/krypton kr engine/test.ks [--aarch64] [name...]
//
// Run from the repository root. --aarch64 builds AArch64 binaries on an
// x86-64 host and runs them under qemu-aarch64-static.

func anchor() { emit "orbit-test-runner" }

func quote(s) {
    emit "'" + replace(s, "'", "'\\''") + "'"
}

func capture(cmd) { emit trim(exec(cmd)) }

func run(cmd) { emit toInt(shellRun(cmd)) }

func die(msg) {
    printErr(msg)
    exit(1)
}

// The x86-64 backend interns numeric-looking literals by value, so two
// different spellings of the same number would share one literal.
func checkLiterals(ir) {
    let lits = exec("grep -o '^PUSH \"-\\{0,1\\}[0-9][0-9]*\"$' " + quote(ir) + " | sort -u | cut -d'\"' -f2")
    let n = lineCount(lits)
    let i = 0
    while i < n {
        let a = getLine(lits, i)
        let j = i + 1
        while j < n {
            let b = getLine(lits, j)
            if a == b { die("numeric literal collision in " + ir + ": <" + a + "> and <" + b + ">") }
            j += 1
        }
        i += 1
    }
    emit 0
}

just run {
    let root = capture("pwd")
    if run("test -d " + quote(root + "/engine/tests")) != 0 { die("run engine/test.ks from the repository root") }
    let krypton = environ("KRYPTON_ROOT")
    if krypton == "" { krypton = root + "/../krypton" }
    let arch = capture("uname -m")
    let target = arch
    let filters = ""
    let i = 0
    while i < argCount() {
        let a = arg(i)
        if a == "--aarch64" { target = "aarch64" }
        else { filters = filters + " " + a }
        i += 1
    }
    let fe = krypton + "/compiler/linux_x86/kcc-x64"
    let be = krypton + "/compiler/linux_x86/elf_host"
    let emu = ""
    if arch == "aarch64" {
        fe = krypton + "/compiler/linux_aarch64/kcc-aarch64"
        be = krypton + "/compiler/linux_aarch64/elf_host"
    } else if target == "aarch64" {
        be = "qemu-aarch64-static " + quote(krypton + "/compiler/linux_aarch64/elf_host")
        emu = "qemu-aarch64-static "
    }
    if run("test -x " + quote(fe)) != 0 { die("missing Krypton frontend " + fe) }
    let beCmd = be
    if emu == "" { beCmd = quote(be) }
    let out = root + "/native/target/engine-tests-" + target
    run("mkdir -p " + quote(out))

    let suites = capture("cd " + quote(root + "/engine/tests") + " && ls test_*.k")
    let total = lineCount(suites)
    let ran = 0
    let failed = 0
    i = 0
    while i < total {
        let file = getLine(suites, i)
        i += 1
        let name = substring(file, 0, len(file) - 2)
        if filters != "" {
            let wanted = 0
            let k = 0
            while k < argCount() {
                let f = arg(k)
                if f != "--aarch64" && contains(name, f) { wanted = 1 }
                k += 1
            }
            if !wanted { continue }
        }
        ran += 1
        let src = root + "/engine/tests/" + file
        let ir = out + "/" + name + ".ir"
        let bin = out + "/" + name
        let log = out + "/" + name + ".log"
        let env = "KRYPTON_ROOT=" + quote(krypton) + " KCC_NO_TYPE_SCAN=1 "
        if run(env + quote(fe) + " --ir " + quote(src) + " > " + quote(ir) + " 2> " + quote(log)) != 0 {
            print(readFile(log))
            print("[FAIL] " + name + ": frontend failed")
            failed += 1
            continue
        }
        checkLiterals(ir)
        if run("rm -f " + quote(bin)) != 0 { die("could not remove " + bin) }
        let built = run(env + beCmd + " " + quote(ir) + " " + quote(bin) + " > " + quote(log) + " 2>&1")
        let buildLog = readFile(log)
        if built != 0 || run("test -s " + quote(bin)) != 0 || contains(buildLog, "unresolved") || contains(buildLog, "error") {
            print(buildLog)
            print("[FAIL] " + name + ": build failed")
            failed += 1
            continue
        }
        run("chmod +x " + quote(bin))
        let rc = run("timeout 300 " + emu + quote(bin) + " > " + quote(log) + " 2>&1")
        let output = readFile(log)
        print(trim(output))
        if rc != 0 || contains(output, "[FAIL]") || !contains(output, "[PASS]") {
            print("[FAIL] " + name + " exited " + toStr(rc))
            failed += 1
        }
    }
    if ran == 0 { die("no suites matched") }
    print(toStr(ran - failed) + " of " + toStr(ran) + " suites passed on " + target)
    if failed > 0 { exit(1) }
}
