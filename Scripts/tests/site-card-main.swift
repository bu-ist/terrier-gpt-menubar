// Checks SiteCard against the companion fixture. Built by Scripts/tests/test-site-card.sh.
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    fputs("usage: site-card-test FIXTURE.json\n", stderr)
    exit(2)
}

let data = try! Data(contentsOf: URL(fileURLWithPath: arguments[1]))
let fixture = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
let catalog = fixture["catalog"] as! [String: Any]
let cases = fixture["cases"] as! [[String: Any]]

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print("\(ok ? "ok  " : "FAIL")  \(name)")
    if !ok { failures += 1 }
}

for item in cases {
    let name = item["name"] as! String
    let text = item["text"] as! String
    let card = SiteCard.match(in: text, catalog: catalog)
    if item["title"] is NSNull || item["title"] == nil {
        check(name, card == nil)
        continue
    }
    check("\(name) title", card?.title == item["title"] as? String)
    check("\(name) detail", card?.detail == item["detail"] as? String)
    check("\(name) body", card?.body == item["body"] as? String)
    for absent in item["absent"] as? [String] ?? [] {
        check("\(name) leaves out \(absent)", card?.body.contains(absent) != true)
    }
}

if failures > 0 {
    fputs("\n\(failures) failing.\n", stderr)
    exit(1)
}
print("\nAll site-card tests passed.")
