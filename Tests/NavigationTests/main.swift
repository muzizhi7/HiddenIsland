import Foundation
import IslandCore

var failures = 0
func check(_ name: String, _ condition: Bool) {
    if !condition { failures += 1 }
    print("\(condition ? "PASS" : "FAIL") \(name)")
}
let session = "01a08032-cea5-7b13-a7f1-10999255444b"
check("Codex session routes to a concrete thread", TaskNavigation.codexThreadURL(sessionID: session)?.absoluteString == "codex://threads/" + session)
for invalid in ["", "abc", "../settings", "https://example.com", session + "?command=delete", "\n" + session] {
    check("invalid session rejected", TaskNavigation.codexThreadURL(sessionID: invalid) == nil)
}
print("\(failures) navigation failures")
exit(failures == 0 ? 0 : 1)
