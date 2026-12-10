import Foundation

extension WrenTools {
    /// Databases on Things 4 pages: tables with the owner's own columns (a trip's flights and documents,
    /// an application tracker) that agents keep current. Things 4 shows each row with the face of whoever
    /// changed it last.
    static let databaseTools: [WrenTool] = [
        WrenTool(name: "database_read", summary: "Read the owner's Things 4 databases (tables on pages). Without `database` it lists them (optionally only those on `page`); with `database` (id or title) it returns its columns and every row; with `row` too (id or first-column value) it returns that row and its own page (each row opens as a page with notes). Writes nothing.",
                 args: [("database?", "the database's id or title"), ("page?", "a page id or title, to list or find databases on it"), ("row?", "a row's id or first-column value, to read its page")]) { _, a in
            let c = ThingsClient()
            do {
                if !a.s("database").isEmpty, !a.s("row").isEmpty {
                    let ref = a.s("database").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("database")
                    let row = a.s("row").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("row")
                    guard let r = try await c.request("GET", "databases/\(ref)/rows/\(row)") as? [String: Any] else { return .fail("No such row.") }
                    let v = (r["values"] as? [String: Any] ?? [:]).map { "\($0.key): \($0.value)" }.sorted().joined(separator: "; ")
                    let md = (r["markdown"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    return .read("Row \(a.s("row")) (id \(r["id"] as? String ?? "?"))\nValues (by column id): \(v)\n\nIts page:\n\(md.isEmpty ? "(empty)" : md)", step: "Read \(a.s("row")) in Things 4")
                }
                if a.s("database").isEmpty {
                    let list = (try await c.request("GET", "databases", query: a.s("page").isEmpty ? [:] : ["page": a.s("page")]) as? [[String: Any]]) ?? []
                    guard !list.isEmpty else { return .read("No databases yet\(a.s("page").isEmpty ? "" : " on that page").", step: "Looked at Things 4's databases") }
                    let pages = ((try? await c.request("GET", "pages")) as? [[String: Any]]) ?? []
                    let lines = list.map { d -> String in
                        let page = pages.first { ($0["id"] as? String) == (d["page-id"] as? String) }?["title"] as? String ?? "?"
                        return "\(d["title"] as? String ?? "Untitled") · id \(d["id"] as? String ?? "?") · on page \(page) · \(d["rows"] ?? 0) rows"
                    }
                    return .read(lines.joined(separator: "\n"), step: "Looked at \(list.count) databases in Things 4")
                }
                let ref = a.s("database").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("database")
                guard let d = try await c.request("GET", "databases/\(ref)") as? [String: Any] else { return .fail("No such database.") }
                let cols = d["columns"] as? [[String: Any]] ?? []
                let head = cols.map { c -> String in
                    let opts = (c["options"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: " | ")
                    return "\(c["name"] as? String ?? "") (\(c["type"] as? String ?? "text")\(opts.map { $0.isEmpty ? "" : ": " + $0 } ?? ""))"
                }
                let rows = (d["rows"] as? [[String: Any]] ?? []).map { r -> String in
                    let v = r["values"] as? [String: Any] ?? [:]
                    let cells = cols.map { c -> String in
                        let x = v[c["id"] as? String ?? ""]
                        return "\(c["name"] as? String ?? ""): \(x.map { "\($0)" } ?? "")"
                    }
                    return "- " + cells.joined(separator: "; ") + ((r["has-page"] as? Bool) == true ? " [has a page]" : "") + (r["modified-by"].map { " (last changed by \($0))" } ?? "")
                }
                return .read("# \(d["title"] as? String ?? "Untitled") (id \(d["id"] as? String ?? "?"))\nColumns: \(head.joined(separator: ", "))\n\n\(rows.isEmpty ? "No rows yet." : rows.joined(separator: "\n"))",
                             step: "Read the \(d["title"] as? String ?? "") database in Things 4")
            } catch { return .fail("Things 4 didn't answer: \(error)") }
        },
        WrenTool(name: "database_write", summary: "Keep a database on a Things 4 page current. action create {page, title, columns:[{name, type: text|status|select|date|number|checkbox|url|person, options?:[names]}], rows?:[{column: value}]} makes one (first column is the row's name; status defaults to Not started | In progress | Waiting | Done). add {database, rows:[{column: value}]} adds rows. update {database, row, values:{column: value}} changes one row: row is its id or its first-column value (a name not there yet is added); null clears a cell; an unknown column is added as text. page {database, row, markdown, append?: true} writes the row's own page (notes, steps, links, what happened; append adds a dated line instead of replacing). delete_row {database, row}. columns {database, columns:[...]} adds columns. Dates are YYYY-MM-DD; person is You, Dee, Work, School or Career. Say who you are in agent. Never invent facts: leave a cell empty rather than guess.",
                 args: [("action", "create, add, update, page, delete_row or columns"), ("database?", "id or title"), ("page?", "page id or title (create)"), ("title?", "for create"),
                        ("columns?", "list of {name, type, options?}"), ("rows?", "list of {column: value}"), ("row?", "row id or first-column value"),
                        ("values?", "object {column: value}"), ("markdown?", "the row's page, as Markdown (page)"), ("append?", "true to add to the row's page instead of replacing it"), ("agent?", "who you are: Dee, Work, School or Career")],
                 types: ["columns": .objectArray, "rows": .objectArray, "values": .object], effect: .write) { _, a in
            let c = ThingsClient()
            let db = a.s("database").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("database")
            var who: [String: Any] = [:]
            if !a.s("agent").isEmpty { who["agent"] = a.s("agent") }
            func objects(_ k: String) -> [[String: Any]] {
                if let x = a.raw[k] as? [[String: Any]] { return x }
                if let s = a.raw[k] as? String, let x = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [[String: Any]] { return x }
                return []
            }
            func object(_ k: String) -> [String: Any]? {
                if let x = a.raw[k] as? [String: Any] { return x }
                if let s = a.raw[k] as? String { return try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? [String: Any] }
                return nil
            }
            do {
                switch a.s("action").lowercased() {
                case "create":
                    guard !a.s("page").isEmpty else { return .fail("Say which page (page: id or title).") }
                    var body = who; body["page"] = a.s("page"); body["title"] = a.s("title"); body["columns"] = objects("columns"); body["rows"] = objects("rows")
                    let made = try await c.request("POST", "databases", body: body) as? [String: Any]
                    return .done("Made the database \(a.s("title")) on \(a.s("page")) in Things 4 (id \(made?["id"] as? String ?? "?"), \((made?["rows"] as? [Any])?.count ?? 0) rows).")
                case "add":
                    guard !db.isEmpty else { return .fail("Say which database.") }
                    let rows = objects("rows").isEmpty ? (object("values").map { [$0] } ?? []) : objects("rows")
                    guard !rows.isEmpty else { return .fail("Give rows: [{column: value}].") }
                    var body = who; body["rows"] = rows
                    try await c.request("POST", "databases/\(db)/rows", body: body)
                    return .done("Added \(rows.count) row\(rows.count == 1 ? "" : "s") to \(a.s("database")) in Things 4.")
                case "update":
                    guard !db.isEmpty, !a.s("row").isEmpty, let values = object("values") else { return .fail("Give database, row and values {column: value}.") }
                    let row = a.s("row").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("row")
                    var body = who; body["values"] = values
                    try await c.request("PATCH", "databases/\(db)/rows/\(row)", body: body)
                    return .done("Updated \(a.s("row")) in \(a.s("database")) in Things 4.")
                case "page":
                    guard !db.isEmpty, !a.s("row").isEmpty, !a.s("markdown").isEmpty else { return .fail("Give database, row and markdown.") }
                    let row = a.s("row").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("row")
                    let append = ["true", "yes", "1"].contains(a.s("append").lowercased())
                    var body = who; body[append ? "append-markdown" : "markdown"] = a.s("markdown")
                    try await c.request("PATCH", "databases/\(db)/rows/\(row)", body: body)
                    return .done("\(append ? "Added to" : "Wrote") the page for \(a.s("row")) in \(a.s("database")) in Things 4.")
                case "delete_row":
                    guard !db.isEmpty, !a.s("row").isEmpty else { return .fail("Give database and row.") }
                    let row = a.s("row").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("row")
                    try await c.request("DELETE", "databases/\(db)/rows/\(row)")
                    return .done("Removed \(a.s("row")) from \(a.s("database")) in Things 4.")
                case "columns":
                    guard !db.isEmpty, !objects("columns").isEmpty else { return .fail("Give database and columns.") }
                    var body = who; body["add-columns"] = objects("columns")
                    try await c.request("PATCH", "databases/\(db)", body: body)
                    return .done("Added columns to \(a.s("database")) in Things 4.")
                default:
                    return .fail("action is create, add, update, page, delete_row or columns.")
                }
            } catch { return .fail("Things 4 didn't take it: \(error)") }
        },
    ]
}
