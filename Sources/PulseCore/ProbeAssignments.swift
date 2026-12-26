import Foundation

// Only change which existing monitoring tasks a server participates in.
// Targets and scheduling are controlled by the panel administrator.
package struct ProbeAssignment: Identifiable, Equatable, Sendable {
    package let id: Int
    package let name: String
    package let kind: String
    package let interval: Int
    package let members: Set<String>
}

private struct KomariTask: Codable {
    let id: Int
    let name: String
    let type: String
    let interval: Int
    let target: String
    let default_on: Bool
    let weight: Int
    var clients: [String]?

    var assignment: ProbeAssignment {
        ProbeAssignment(id: id, name: name, kind: type.uppercased(), interval: interval, members: Set(clients ?? []))
    }
}

extension NodeManager {
    private func komariTasks() async throws -> [KomariTask] {
        struct Response: Decodable { let status: String; let data: [KomariTask]? }
        let response: Response = try await client.fetch(panel.request("admin/ping/"))
        guard response.status == "success" else { throw AdminError.invalidResponse }
        return response.data ?? []
    }

    package func assignments() async throws -> [ProbeAssignment] {
        let result: [ProbeAssignment]
        if hub {
            struct Tasks: Decodable {
                struct Row: Decodable { let id: Int; let name: String; let interval: Int; let nodes: [Int] }
                let tasks: [Row]
            }
            let reply: Tasks = try await client.fetch(panel.request("ping-tasks"))
            result = reply.tasks.map { task in
                ProbeAssignment(id: task.id, name: task.name, kind: "TCP", interval: task.interval,
                                members: Set(task.nodes.map(String.init)))
            }
        } else {
            result = try await komariTasks().map(\.assignment)
        }
        guard Set(result.map(\.id)).count == result.count else { throw AdminError.invalidResponse }
        return result
    }

    package func assign(_ selection: Set<Int>, to server: Server, previous: [ProbeAssignment], code: String = "") async throws {
        let base = Set(previous.filter { $0.members.contains(server.id) }.map(\.id))
        guard base != selection else { return }
        guard server.backend == panel.backend, server.source == nil,
              selection.isSubset(of: previous.map(\.id)) else { throw AdminError.conflict }
        if hub {
            guard let id = Int(server.id), id > 0 else { throw AdminError.invalidResponse }
            let body = try JSONEncoder().encode(["tasks": selection.sorted(), "base": base.sorted()])
            try await send("nodes/\(id)/ping-tasks", method: "PUT", body: body)
        } else {
            // Komari replaces entire task definitions. Merge only our membership
            // into the latest definitions, preserving peers and scheduling.
            let changed = base.symmetricDifference(selection)
            let tasks = try await komariTasks().filter { changed.contains($0.id) }
            guard Set(tasks.map(\.id)) == changed else { throw AdminError.conflict }
            let updates = tasks.map { task -> KomariTask in
                var updated = task
                var ids = (task.clients ?? []).filter { $0 != server.id }
                if selection.contains(task.id) { ids.append(server.id) }
                updated.clients = ids
                return updated
            }
            try await send("admin/ping/edit", method: "POST", body: JSONEncoder().encode(["tasks": updates]), code: code)
        }
    }
}
