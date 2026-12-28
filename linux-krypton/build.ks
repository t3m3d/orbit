#!/usr/bin/env kr
// Builds and packages the Krypton Linux app.
//
//   KRYPTON_ROOT=/path/to/krypton kr linux-krypton/build.ks [--aarch64]
//
// Run from the repository root.

func anchor() { emit "orbit-linux-build" }

func quote(s) { emit "'" + replace(s, "'", "'\\''") + "'" }
func capture(cmd) { emit trim(exec(cmd)) }
func run(cmd) { emit toInt(shellRun(cmd)) }
func die(msg) {
    printErr(msg)
    exit(1)
}
func checked(cmd) {
    if run(cmd) != 0 { die("failed: " + cmd) }
    emit 0
}

just run {
    let root = capture("pwd")
    if run("test -f " + quote(root + "/linux-krypton/orbit.k")) != 0 { die("run linux-krypton/build.ks from the repository root") }
    let krypton = environ("KRYPTON_ROOT")
    if krypton == "" { krypton = root + "/../krypton" }
    if run("test -f " + quote(krypton + "/stdlib/platform/all.k")) != 0 { die("Krypton at " + krypton + " lacks the k:platform modules") }
    let arch = capture("uname -m")
    let target = arch
    if argCount() > 0 && arg(0) == "--aarch64" { target = "aarch64" }
    let fe = krypton + "/compiler/linux_x86/kcc-x64"
    let be = quote(krypton + "/compiler/linux_x86/elf_host")
    if arch == "aarch64" {
        fe = krypton + "/compiler/linux_aarch64/kcc-aarch64"
        be = quote(krypton + "/compiler/linux_aarch64/elf_host")
    } else if target == "aarch64" {
        be = "qemu-aarch64-static " + quote(krypton + "/compiler/linux_aarch64/elf_host")
    }
    if run("test -x " + quote(fe)) != 0 { die("missing Krypton frontend " + fe) }
    let base = root + "/native/target"
    let out = base + "/linux-krypton-" + target
    checked("mkdir -p " + quote(out))
    let ir = base + "/orbit-krypton-" + target + ".ir"
    let bin = out + "/orbit-krypton"
    let env = "KRYPTON_ROOT=" + quote(krypton) + " KCC_NO_TYPE_SCAN=1 "
    checked(env + quote(fe) + " --ir " + quote(root + "/linux-krypton/orbit.k") + " > " + quote(ir))
    checked("rm -f " + quote(bin))
    checked(env + be + " " + quote(ir) + " " + quote(bin))
    checked("test -s " + quote(bin))
    checked("chmod +x " + quote(bin))
    checked("rm -f " + quote(ir))
    checked("cp " + quote(root + "/linux-krypton/orbit.desktop") + " " + quote(out + "/orbit-krypton.desktop"))
    checked("cp " + quote(root + "/native/assets/orbit-icon-final.png") + " " + quote(out + "/orbit-krypton.png"))
    checked("cp " + quote(root + "/linux-krypton/README.md") + " " + quote(out + "/README.md"))
    let name = "orbit-krypton-linux-" + target
    checked("tar -C " + quote(base) + " -czf " + quote(base + "/" + name + ".tar.gz") + " linux-krypton-" + target)
    checked("cd " + quote(base) + " && sha256sum " + name + ".tar.gz > " + name + ".SHA256SUMS")
    print("Built " + base + "/" + name + ".tar.gz")
}
