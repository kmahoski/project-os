#!/usr/bin/env bash
# No package resolution or app build required. Runs the production value types.
set -euo pipefail
cd "$(dirname "$0")/.."
{
  cat apps/macos/ProjectOS/{Database,Domain,Handoff}.swift
  cat <<'SWIFT'
let decoder = JSONDecoder()
let detail = try decoder.decode(Detail.self, from: Data(contentsOf: URL(fileURLWithPath:"contracts/detail.json")))
let prompt = try decoder.decode(PromptVersion.self, from: Data(contentsOf: URL(fileURLWithPath:"contracts/prompt.json")))
precondition(detail.project.id == prompt.project_id && detail.prompts.first?.id == prompt.id)
precondition(detail.project.status == .inProgress && detail.project.target_date == nil)
precondition(Day.event(detail.project.created_at) != nil && Day.event(detail.project.updated_at) != nil)
precondition(Day.string(Day.date(detail.project.project_date)!) == "2024-02-29")
precondition(detail.upcoming?.state == .ready && detail.url(for: detail.releases[0])?.host == "example.org")
precondition(prompt.body == "  Прва верзија — Café\n\n```ts\nconst π = 3.14159;\n```\n")
let text = Handoff.text(detail, prompt: prompt.body)
precondition(!text.contains("Прва") && !text.contains("example.org") && !text.contains("Private finding"))
let expanded = Handoff.text(detail,scope: .init(notes:true,prompt:true,links:true),prompt:prompt.body)
precondition(expanded.contains("Прва") && expanded.contains("https://example.org/chat"))
struct PrivacyExample: Decodable { let input: String; let hidden: String; let shared: String }
let examples = try decoder.decode([PrivacyExample].self, from: Data(contentsOf: URL(fileURLWithPath:"contracts/privacy.json")))
for item in examples {
    precondition(Handoff.redact(item.input, links: false) == item.hidden)
    precondition(Handoff.redact(item.input, links: true) == item.shared)
}
let insert = Change(.projects, values: ["name":.text("Draft")])
let fields = try JSONSerialization.jsonObject(with: JSONEncoder().encode(insert)) as! [String:Any]
precondition(fields["p_project_id"] is NSNull)
print("Swift contract checks passed")
SWIFT
} | swift -
