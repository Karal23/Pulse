#if os(Android)
import Foundation
import PulseCore

/// Keep original records on the Swift side so partial edits cannot overwrite
/// fields the form never displayed. Only explicit form values cross JNI.
@MonitorActor final class AndroidManager {
    private var cf = [AdminServer]()
    private var nodes = [Server]()
    private var cfSite: SiteSettings?
    private var editing: Server?
    private var nodeSite: PanelSite?
    private var assignments: (id: String, tasks: [ProbeAssignment])?
    private var lastUsage: (data: CloudUsage, date: Date)?

    func reset() {
        cf.removeAll()
        nodes.removeAll()
        editing = nil
        cfSite = nil
        nodeSite = nil
        assignments = nil
        lastUsage = nil
    }

    func run(_ operation: String, _ args: [String: String], monitor: Monitor, panel: Panel) async throws -> Object {
        let session = monitor.sessionID
        let result: Object
        if let admin = monitor.admin {
            result = try await manageCF(operation, args, admin)
        } else if let client = NodeManager(client: monitor.client, panel: panel) {
            result = try await manageNodes(operation, args, client, monitor)
        } else { throw AdminError.credentials }
        guard monitor.sessionID == session else { reset(); throw AdminError.expired }
        if ["addNode", "saveNode", "deleteNode", "saveSite", "saveAssignments", "order"].contains(operation) {
            let affectsReadings = operation != "saveSite" || args.keys.contains {
                ["name", "visible", "showPrice", "showTraffic", "showExpiry", "showProbes"].contains($0)
                    || $0.hasPrefix("address.") || $0.hasPrefix("label.")
            }
            if affectsReadings { await monitor.refresh() }
            cf.removeAll()
            nodes.removeAll()
            editing = nil
            assignments = nil
        }
        return result
    }

    private func usage(_ admin: AdminClient, refresh: Bool) async throws -> Object {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let snapshot: (data: CloudUsage, date: Date)
        if !refresh, let lastUsage, Date.now.timeIntervalSince(lastUsage.date) < 300,
           utc.isDateInToday(lastUsage.date) {
            snapshot = lastUsage
        } else {
            snapshot = (try await admin.usage(), .now)
            lastUsage = snapshot
        }
        return ["updated": snapshot.date.timeIntervalSince1970, "usage": snapshot.data.meters.map { row -> Object in
            var item: Object = ["title": row.title, "today": row.today, "limit": row.limit, "unit": row.unit]
            item["yesterday"] = row.yesterday
            return item
        }]
    }

    private func manageCF(_ operation: String, _ args: [String: String], _ admin: AdminClient) async throws -> Object {
        switch operation {
        case "usage":
            return try await usage(admin, refresh: args["force"] == "true")
        case "site":
            let site = try await admin.settings()
            cfSite = site
            return ["site": try site.editorFields()]
        case "saveSite":
            guard let site = cfSite else { throw AdminError.conflict }
            var draft = site
            try draft.edit(args, servers: cf)
            // CF replaces the entire rules list. Avoid overwriting another editor's changes.
            if draft.rules != site.rules, try await admin.settings().rules != site.rules {
                throw AdminError.conflict
            }
            try await admin.save(draft, replacing: site)
            cfSite = nil
        case "addNode":
            var draft = ServerConfiguration()
            draft.name = args["name"] ?? ""
            draft.group = args["group"] ?? draft.group
            draft.region = args["override"] ?? ""
            draft.interfaces = args["interfaces"] ?? ""
            _ = try await admin.add(draft)
        case "saveNode":
            guard let row = cf.first(where: { $0.id == args["id"] }) else { throw AdminError.conflict }
            var value = row.configuration
            value.editReporting(args)
            value.name = args["name"] ?? value.name
            value.group = args["group"] ?? value.group
            value.region = args["override"] ?? value.region
            value.interfaces = args["interfaces"] ?? value.interfaces
            value.tags = args["tags"] ?? value.tags
            value.note = args["note"] ?? value.note
            value.hidden = args["hidden"].flatMap(Bool.init) ?? value.hidden
            value.limit = args["limit"] ?? value.limit
            value.price = args["price"] ?? value.price
            value.currency = args["currency"] ?? value.currency
            value.cycle = args["cycle"] ?? value.cycle
            value.renews = args["renews"].flatMap(Bool.init) ?? value.renews
            value.method = args["method"] ?? value.method
            value.alertPercent = args["alertPercent"] ?? value.alertPercent
            value.resetDay = args["resetDay"].flatMap(Int.init) ?? value.resetDay
            if let date = args["expiry"] {
                if !date.isEmpty { _ = try Self.validDate(date) }
                value.expiry = date
            }
            try await admin.save(value, replacing: row)
        case "deleteNode":
            guard let row = cf.first(where: { $0.id == args["id"] }), row.canEdit,
                  row.configuration.name == args["expectedName"],
                  let latest = try await admin.servers(refresh: true).first(where: { $0.id == row.id }),
                  latest.canEdit, latest.configuration == row.configuration else { throw AdminError.conflict }
            try await admin.remove(id: row.id)
        case "order":
            let ids = try JSONDecoder().decode([String].self, from: Data((args["order"] ?? "").utf8))
            guard ids.count == cf.count, Set(ids) == Set(cf.map(\.id)), try await admin.servers(refresh: true).map(\.id) == cf.map(\.id)
            else { throw AdminError.conflict }
            try await admin.reorder(ids)
        case "manage":
            cf = try await admin.servers(refresh: args["force"] == "true")
            return ["managed": cf.map { row -> Object in
                let value = row.configuration
                var item: Object = ["id": row.id, "name": value.name, "group": value.group, "region": row.effectiveRegion,
                        "online": row.online, "editable": row.canEdit, "hidden": value.hidden,
                        "override": value.region, "interfaces": value.interfaces, "tags": value.tags, "note": value.note,
                        "price": value.price, "currency": value.currency, "cycle": value.cycle, "renews": value.renews,
                        "expiry": value.expiry, "limit": value.limit, "method": value.method,
                        "alertPercent": value.alertPercent, "resetDay": value.resetDay]
                item.merge(value.reportingFields) { old, _ in old }
                return item
            }]
        default: throw AdminError.rejected
        }
        return [:]
    }

    private static func validDate(_ value: String) throws -> Date {
        guard let parsed = ServicePlan.parse(value) else { throw AdminError.input("请检查到期日。") }
        return parsed
    }

    private static func fields(_ row: Server) -> Object {
        let value = NodeSettings(row)
        let date = value.expiry.map {
            let parts = ServicePlan.calendar.dateComponents([.year, .month, .day], from: $0)
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
        return ["id": row.id, "name": value.name, "group": value.group, "region": row.region ?? "",
                "online": row.isOnline(at: .now), "editable": true, "hidden": value.hidden,
                "note": value.note, "price": value.price, "currency": value.currency, "renews": value.renews,
                "expiry": date ?? "", "limit": value.limit, "method": value.method.rawValue, "resetDay": value.resetDay]
    }

    private func manageNodes(_ operation: String, _ args: [String: String], _ client: NodeManager,
                             _ monitor: Monitor) async throws -> Object {
        let code = args["code"] ?? ""
        switch operation {
        case "site":
            let site = try await client.site()
            nodeSite = site
            return ["site": ["name": site.name, "visible": site.isPublic]]
        case "saveSite":
            guard let site = nodeSite else { throw AdminError.conflict }
            var draft = site
            draft.name = args["name"] ?? site.name
            draft.isPublic = args["visible"].flatMap(Bool.init) ?? site.isPublic
            try await client.save(draft, replacing: site, code: code)
            nodeSite = nil
        case "addNode":
            try await client.add(name: args["name"] ?? "", code: code)
        case "deleteNode":
            guard let row = nodes.first(where: { $0.id == args["id"] }), row.name == args["expectedName"],
                  let latest = monitor.dashboard?.server(id: row.id), NodeSettings(latest) == NodeSettings(row)
            else { throw AdminError.conflict }
            try await client.remove(row, code: code)
        case "assignments":
            guard let row = nodes.first(where: { $0.id == args["id"] }) else { throw AdminError.conflict }
            let tasks = try await client.assignments()
            assignments = (row.id, tasks)
            let enabled = tasks.filter { $0.members.contains(row.id) }.map(\.id).sorted()
            let choices: [Object] = tasks.map { ["id": $0.id, "name": $0.name, "kind": $0.kind, "interval": $0.interval] }
            return ["assignments": ["id": row.id, "name": row.name, "tasks": choices, "selection": enabled]]
        case "saveAssignments":
            guard let draft = assignments, draft.id == args["id"],
                  let row = nodes.first(where: { $0.id == draft.id }),
                  let encoded = args["selection"],
                  let ids = try? JSONDecoder().decode([Int].self, from: Data(encoded.utf8)),
                  Set(ids).count == ids.count else { throw AdminError.conflict }
            try await client.assign(Set(ids), to: row, previous: draft.tasks, code: code)
        case "nodeConfiguration":
            guard let node = nodes.first(where: { $0.id == args["id"] }) else { throw AdminError.conflict }
            let row = try await client.configuration(for: node)
            editing = row
            return ["configured": Self.fields(row)]
        case "saveNode":
            guard let node = nodes.first(where: { $0.id == args["id"] }) else { throw AdminError.conflict }
            let row: Server
            if node.backend == .lite {
                guard let editing, editing.id == node.id else { throw AdminError.conflict }
                row = editing
            } else { row = node }
            var value = NodeSettings(row)
            value.name = args["name"] ?? value.name
            value.group = args["group"] ?? value.group
            value.note = args["note"] ?? value.note
            value.hidden = args["hidden"].flatMap(Bool.init) ?? value.hidden
            value.limit = args["limit"] ?? value.limit
            value.price = args["price"] ?? value.price
            value.currency = args["currency"] ?? value.currency
            value.renews = args["renews"].flatMap(Bool.init) ?? value.renews
            value.method = args["method"].flatMap(TrafficMethod.init(rawValue:)) ?? value.method
            value.resetDay = args["resetDay"].flatMap(Int.init) ?? value.resetDay
            if let date = args["expiry"] { value.expiry = date.isEmpty ? nil : try Self.validDate(date) }
            try await client.save(value, replacing: row, code: code)
        case "manage":
            if args["force"] == "true" { await monitor.refresh() }
            nodes = monitor.dashboard?.servers ?? []
            editing = nil
            return ["managed": nodes.map(Self.fields)]
        default: throw AdminError.rejected
        }
        return [:]
    }
}
#endif
