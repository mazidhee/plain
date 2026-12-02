import Foundation

extension SelfTest {
    /// The one app's tools for Rakazo's bots: what's in, what's left to Rakazo, and which ones ask first.
    static func hostChecks() {
        let names = Set(MCPBridge.tools(for: MCPBridge.rakazoID).map(\.name))
        check(names.contains("place_day") && names.contains("today") && names.contains("look_at_day"), "host: the planner's tools are built in")
        check(names.isDisjoint(with: ["approve", "remember", "message_user", "send_to_bot", "save_skill", "create_routine", "draft_email"]) && !names.contains { $0.hasPrefix("screen_") },
              "host: what Rakazo does itself is left to it")
        check(MCPBridge.readOnly("today") && MCPBridge.readOnly("look_at_day") && !MCPBridge.readOnly("place_day") && !MCPBridge.readOnly("add_todo"),
              "host: tools that change things ask first")
        MCPBridge.writeManifest()
        let url = PlainPaths.directory.appendingPathComponent("harness/tools.json")
        let m = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        check((m?["bot"] as? String) == MCPBridge.rakazoID && ((m?["tools"] as? [[String: Any]])?.count ?? 0) == names.count, "host: the tool manifest is written")
    }
}
