#!/usr/bin/env kr
import "k:sh"
import "k:env"

func quote(s) {
    let out = "'"
    let i = 0
    while i < len(s) {
        let c = substring(s, i, i + 1)
        if c == "'" { out = out + "'\"'\"'" } else { out = out + c }
        i += 1
    }
    emit out + "'"
}

func checked(command) {
    let result = exec("( " + command + " ) 2>&1; code=$?; printf '\\n__ORBIT_K_STATUS_%s' \"$code\"")
    let marker = indexOf(result, "\n__ORBIT_K_STATUS_")
    if marker < 0 { print(result) exit(1) }
    let output = substring(result, 0, marker)
    if len(output) > 0 { print(output) }
    let code = substring(result, marker + len("\n__ORBIT_K_STATUS_"), len(result))
    if code != "0" { exit(1) }
    emit 1
}

just run {
    let root = sh("pwd")
    let krypton = environ("KRYPTON_ROOT")
    if krypton == "" { krypton = root + "/../krypton" }
    let driver = krypton + "/bootstrap/kcc_driver_linux_aarch64"
    let out = root + "/native/target/linux-krypton-aarch64"
    checked("test -x " + quote(driver))
    checked("mkdir -p " + quote(out))
    checked("KRYPTON_ROOT=" + quote(krypton) + " " + quote(driver) + " --native " + quote(root + "/linux-krypton/orbit.k") + " -o " + quote(out + "/orbit-krypton"))
    checked("KRYPTON_ROOT=" + quote(krypton) + " " + quote(driver) + " --native " + quote(root + "/linux-krypton/transfer_smoke.k") + " -o " + quote(out + "/transfer-smoke"))
    checked(quote(out + "/transfer-smoke"))
    checked("rm -f " + quote(out + "/transfer-smoke"))
    checked("cp " + quote(root + "/linux-krypton/orbit.desktop") + " " + quote(out + "/orbit-krypton.desktop"))
    checked("cp " + quote(root + "/native/assets/orbit-icon-final.png") + " " + quote(out + "/orbit-krypton.png"))
    checked("cp " + quote(root + "/linux-krypton/README.md") + " " + quote(out + "/README.md"))
    checked("tar -C " + quote(root + "/native/target") + " -czf " + quote(root + "/native/target/orbit-krypton-linux-aarch64.tar.gz") + " linux-krypton-aarch64")
    checked("cd " + quote(root + "/native/target") + " && sha256sum orbit-krypton-linux-aarch64.tar.gz > orbit-krypton-linux-aarch64.SHA256SUMS")
    print("Built " + root + "/native/target/orbit-krypton-linux-aarch64.tar.gz")
}
