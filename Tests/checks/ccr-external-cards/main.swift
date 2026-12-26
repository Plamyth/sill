import Foundation

var failures = 0, checks = 0
func check(_ ok: @autoclosure () -> Bool, _ what: @autoclosure () -> String) {
    checks += 1
    if !ok() { failures += 1; print("FAIL \(what())") }
}

let now = Date()
let stamp = ISO8601DateFormatter().string(from: now)

/// A card as the relay passes a CCR PR #377 one on: a non-Codex card it calls stale and unavailable.
func external(_ id: String, provider: Any, reason: Any? = "Claude 대화는 CCR에서만 보낼 수 있습니다", status: String = "진행 중",
              extra: [String: Any] = [:]) -> [String: Any] {
    var card: [String: Any] = ["id": id, "title": "Claude · 설계 검토", "titleVerified": true, "status": status,
                               "available": false, "unavailableReason": "stale", "stale": true, "source": "claude",
                               "readOnly": true, "external": ["provider": provider, "id": "ext-\(id)"]]
    if let reason { card["readOnlyReason"] = reason }
    for (k, v) in extra { card[k] = v }
    return card
}
func slot(_ index: Int, _ card: [String: Any]?, kind: String = "normal", reason: String? = "stale") -> [String: Any] {
    var s: [String: Any] = ["index": index, "kind": kind]
    if let card { s["threadId"] = card["id"]; s["card"] = card }
    s["unavailableReason"] = card == nil ? "empty-slot" : (reason.map { $0 as Any } ?? NSNull())
    return s
}
let claude = external("11111111-1111-8111-8111-111111111111", provider: "claude")
let cursor = external("22222222-2222-8222-8222-222222222222", provider: "cursor", reason: "", status: "사용자 입력 필요")
let broken = external("33333333-3333-8333-8333-333333333333", provider: 42, reason: nil)
let hidden = external("44444444-4444-8444-8444-444444444444", provider: "claude", extra: ["hidden": true])
// A Codex card from before PR #377: none of the new fields, really stale.
let codexStale: [String: Any] = ["id": "55555555-5555-4555-8555-555555555555", "title": "Codex", "available": false,
                                 "stale": true, "source": "codex"]
let codex: [String: Any] = ["id": "66666666-6666-4666-8666-666666666666", "title": "Codex", "titleVerified": true,
                            "available": true, "source": "codex", "status": "진행 중"]

/// A slot naming one thread with another thread's card.
var mismatched: [String: Any] { var m = slot(6, claude); m["threadId"] = "77777777-7777-8777-8777-777777777777"; return m }
func workspace(_ id: String, kind: String, label: String, _ slots: [[String: Any]]) -> [String: Any] {
    ["id": id, "label": label, "kind": kind, "slots": slots]
}
let raw: [String: Any] = [
    "schemaVersion": 1, "generatedAt": stamp, "workspace": "all",
    "projects": [["id": "p1", "label": "BT", "projectKind": "codex"]],
    "currentGrid": [slot(0, claude), slot(1, codex, reason: nil), slot(2, codexStale), slot(3, hidden, kind: "hidden", reason: "hidden"),
                    slot(4, claude, kind: "hidden", reason: "hidden"), slot(5, claude, reason: "hidden"), mismatched],
    "workspaces": [
        workspace("project:p1", kind: "project", label: "BT", [slot(0, claude), slot(1, cursor)]),
        workspace("no-project", kind: "no-project", label: "프로젝트 없음", [slot(0, cursor), slot(1, broken)]),
        workspace("subagents", kind: "subagent", label: "서브 에이전트", [slot(0, claude), slot(1, codex, reason: nil)]),
    ],
]
let data = try! JSONSerialization.data(withJSONObject: raw)
guard let projection = try? JSONDecoder().decode(ControlRoomProjection.self, from: data) else {
    print("FAIL the projection with external cards decodes"); exit(1)
}

// MARK: - Reading a Claude or Cursor card

let grid = projection.slots(layoutID: nil)
let c0 = grid[0]
check(c0.availableCard == nil, "the relay's unavailable stays unavailable for Codex's rules")
check(c0.viewableCard?.id == claude["id"] as? String, "a read-only Claude card shows and opens")
check(c0.viewableCard?.external == ControlRoomExternal(provider: "claude", id: "ext-\(claude["id"]!)"), "its external target is kept")
check(c0.viewableCard?.external?.name == "Claude", "the Claude badge")
check(c0.sourceKindLabel == "Claude 대화 · 읽기 전용", "the slot says Claude, read-only: \(c0.sourceKindLabel)")
check(c0.availabilityLabel == "읽기 전용 · Claude 대화는 CCR에서만 보낼 수 있습니다", "the reason, not stale: \(c0.availabilityLabel ?? "nil")")
check(c0.viewableCard?.readOnlyLabel == c0.availabilityLabel, "the card says the same reason")
check(!(c0.availabilityLabel ?? "").contains("stale"), "never 'stale' for a read-only card")
check(ControlRoomCardReference.slot(layoutID: nil, index: 0, threadId: claude["id"] as! String).card(in: projection) != nil,
      "the detail finds the card it opened")
check(ControlRoomCardReference.voice(threadId: claude["id"] as! String).card(in: projection) == nil,
      "a read-only card is never the voice card that takes a drawing")

// MARK: - Codex cards as before

check(grid[1].viewableCard?.id == codex["id"] as? String && grid[1].availableCard != nil, "an available Codex card as before")
check(grid[1].viewableCard?.readOnlyLabel == nil && grid[1].viewableCard?.external == nil, "a Codex card: no read-only, no provider")
check(grid[2].viewableCard == nil && grid[2].availabilityLabel == "사용 불가 · stale", "a stale Codex card is still unavailable: \(grid[2].availabilityLabel ?? "nil")")
check(grid[2].card?.readOnly == nil && grid[2].card?.external == nil, "a card from before the fields decodes with none")
check(grid[3].viewableCard == nil, "a hidden card shows nothing")
check(grid[4].viewableCard == nil && grid[5].viewableCard == nil, "a hidden slot shows no external card, by its kind or its reason")
check(grid[6].viewableCard == nil, "a slot shows only its own thread's card")

// MARK: - Every workspace keeps its external rows

for layout in projection.workspaces {
    let externals = layout.slots.filter { $0.card?.external != nil }
    check(!externals.isEmpty, "\(layout.kind ?? "?") workspace has its external rows")
    for s in externals {
        check(s.viewableCard != nil, "\(layout.kind ?? "?") slot \(s.index): an external card shows")
        check(ControlRoomStatusFilter.all.matches(s) && !ControlRoomStatusFilter.unavailable.matches(s),
              "\(layout.kind ?? "?") slot \(s.index): not filtered as unavailable")
    }
}
let navigation = ControlRoomNavigation(projection: projection)
for id in ["no-project", "subagents"] {
    check(navigation.sections.contains { $0.id == .workspace(id) }, "the \(id) workspace is a section")
    check(navigation.target(for: navigation.selection(layoutID: id)) == .workspace(id), "the \(id) workspace opens itself")
}
check(navigation.target(for: navigation.selection(layoutID: "project:p1")) == .workspace("project:p1"), "the project's workspace opens")
let bt = projection.slots(layoutID: "project:p1")
check(ControlRoomStatusFilter.running.matches(bt[0]), "a running Claude card is running")
check(ControlRoomStatusFilter.needsInput.matches(bt[1]) && !ControlRoomStatusFilter.running.matches(bt[1]), "a Cursor card waiting for input needs input")
check(bt[1].viewableCard?.external?.name == "Cursor", "the Cursor badge")
check(bt[1].availabilityLabel == "읽기 전용 · 이 기기에서 보내거나 이름을 바꿀 수 없는 대화", "an empty reason: the general one: \(bt[1].availabilityLabel ?? "nil")")

// MARK: - The boundary

let odd = projection.slots(layoutID: "no-project")[1]
check(odd.viewableCard != nil && odd.viewableCard?.external?.known == nil, "a provider that is not a string leaves the card a card")
check(odd.viewableCard?.external?.name == "외부" && odd.sourceKindLabel == "외부 대화 · 읽기 전용", "an unknown provider: '외부'")
check(odd.viewableCard?.readOnlyLabel == "읽기 전용 · 이 기기에서 보내거나 이름을 바꿀 수 없는 대화", "no reason: the general one")
check(ControlRoomExternal(provider: "Cursor", id: nil).known == .cursor, "the provider's case does not matter")
check(ControlRoomExternal(provider: "", id: nil).name == "외부", "an empty provider: '외부'")
for bad in ["\"claude\"", "[1]", "null", "{}"] {
    let json = "{\"id\":\"x\",\"readOnly\":true,\"external\":\(bad)}"
    check((try? JSONDecoder().decode(ControlRoomCard.self, from: Data(json.utf8))) != nil, "external \(bad) decodes")
}
// A read-only card that is not external stays Codex's business.
let plainReadOnly = try! JSONDecoder().decode(ControlRoomCard.self, from: Data("{\"id\":\"x\",\"readOnly\":true}".utf8))
check(!plainReadOnly.isReadOnlyExternal, "read-only without a provider is not an external card")
for flag in ["hidden", "archived", "sourceMissing"] {
    let json = "{\"id\":\"x\",\"readOnly\":true,\"external\":{\"provider\":\"claude\"},\"\(flag)\":true}"
    check(!(try! JSONDecoder().decode(ControlRoomCard.self, from: Data(json.utf8))).isReadOnlyExternal, "a \(flag) external card does not show")
}

print("ccr-external-cards: \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
