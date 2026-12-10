import Foundation

extension WrenTools {
    /// Databases on Things 4 pages: tables with the owner's own columns (a trip's flights and documents,
    /// an application tracker) that agents keep current. Things 4 shows each row with the face of whoever
    /// changed it last.
    static let databaseTools: [WrenTool] = [
        WrenTool(name: "database_read", summary: "Read the owner's Things 4 databases (tables on pages). Without `database` it lists them (optionally only those on `page`); with `database` (id or title) it returns its columns and every row; with `row` too (id or first-column value) it returns that row and its own page (each row opens as a page with notes). Relations show the linked rows' names, rollups and formulas their worked-out values; templates are listed. With `history: true` it returns the recent changes (who changed what, with change ids for database_write undo). Writes nothing.",
                 args: [("database?", "the database's id or title"), ("page?", "a page id or title, to list or find databases on it"), ("row?", "a row's id or first-column value, to read its page"), ("history?", "true for the database's recent changes")]) { _, a in
            let c = ThingsClient()
            do {
                if !a.s("database").isEmpty, ["true", "yes", "1"].contains(a.s("history").lowercased()) {
                    let ref = a.s("database").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("database")
                    let list = (try await c.request("GET", "databases/\(ref)/changes", query: ["limit": "40"]) as? [[String: Any]]) ?? []
                    let fmt = ISO8601DateFormatter()
                    let lines = list.map { ch -> String in
                        let at = (ch["at"] as? Double).map { fmt.string(from: Date(timeIntervalSince1970: $0)) } ?? "?"
                        let what = "\(ch["kind"] ?? "?") \(ch["row-title"].map { "“\($0)”" } ?? "")"
                        let diff = (ch["after"] as? [String: Any]).map { after in after.keys.sorted().map { k in "\(k): \((ch["before"] as? [String: Any])?[k] ?? "empty") → \(after[k] ?? "empty")" }.joined(separator: "; ") } ?? ""
                        return "- \(at) \(ch["who"] ?? "?") \(what)\(diff.isEmpty || ch["kind"] as? String != "update" ? "" : ": " + diff) (change \(ch["id"] ?? "?"))"
                    }
                    return .read(lines.isEmpty ? "No changes yet." : lines.joined(separator: "\n"), step: "Read the history of \(a.s("database")) in Things 4")
                }
                if !a.s("database").isEmpty, !a.s("row").isEmpty {
                    let ref = a.s("database").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("database")
                    let row = a.s("row").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("row")
                    guard let r = try await c.request("GET", "databases/\(ref)/rows/\(row)") as? [String: Any] else { return .fail("No such row.") }
                    var vals = r["values"] as? [String: Any] ?? [:]
                    for (k, x) in r["computed"] as? [String: Any] ?? [:] { vals[k] = x }
                    let v = vals.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "; ")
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
                    var extra = opts.map { $0.isEmpty ? "" : ": " + $0 } ?? ""
                    switch c["type"] as? String {
                    case "relation": extra = " to database \(c["db"] as? String ?? "?")"
                    case "rollup": extra = " \(c["fn"] as? String ?? "count") of relation \(c["relation"] as? String ?? "?")"
                    case "formula": extra = " = \(c["expr"] as? String ?? "")"
                    default: break
                    }
                    return "\(c["name"] as? String ?? "") (\(c["type"] as? String ?? "text")\(extra))"
                }
                let rows = (d["rows"] as? [[String: Any]] ?? []).map { r -> String in
                    var v = r["values"] as? [String: Any] ?? [:]
                    for (k, x) in r["computed"] as? [String: Any] ?? [:] { v[k] = (x as? [Any]).map { $0.map { "\($0)" }.joined(separator: ", ") } ?? x }
                    let cells = cols.map { c -> String in
                        let x = v[c["id"] as? String ?? ""]
                        return "\(c["name"] as? String ?? ""): \(x.map { "\($0)" } ?? "")"
                    }
                    return "- " + cells.joined(separator: "; ") + ((r["has-page"] as? Bool) == true ? " [has a page]" : "") + (r["modified-by"].map { " (last changed by \($0))" } ?? "")
                }
                let templates = (d["templates"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
                return .read("# \(d["title"] as? String ?? "Untitled") (id \(d["id"] as? String ?? "?"))\nColumns: \(head.joined(separator: ", "))\(templates.isEmpty ? "" : "\nTemplates: " + templates.joined(separator: ", "))\n\n\(rows.isEmpty ? "No rows yet." : rows.joined(separator: "\n"))",
                             step: "Read the \(d["title"] as? String ?? "") database in Things 4")
            } catch { return .fail("Things 4 didn't answer: \(error)") }
        },
        WrenTool(name: "database_write", summary: "Keep a database on a Things 4 page current. action create {page, title, columns:[{name, type: text|status|select|date|number|checkbox|url|person, options?:[names]}], rows?:[{column: value}]} makes one (first column is the row's name; status defaults to Not started | In progress | Waiting | Done). Columns can also be relation {name, type: relation, db: another database's title or id} (a cell is the linked rows' names), rollup {type: rollup, relation: relation column name, target: column name there, fn: count|sum|average|min|max|percent_done|show} and formula {type: formula, expr: e.g. if(prop(\"Status\") == \"Done\", 1, 0), dateBetween(prop(\"Due\"), now(), \"days\"), concat()}; rollups and formulas work themselves out. add {database, rows:[{column: value}], template?} adds rows (template: a template's name fills values and the row's page first). update {database, row, values:{column: value}} changes one row: row is its id or its first-column value (a name not there yet is added); null clears a cell; an unknown column is added as text. page {database, row, markdown, append?: true} writes the row's own page (notes, steps, links, what happened; append adds a dated line instead of replacing). delete_row {database, row}. columns {database, columns:[...]} adds columns. template {database, name, values?, markdown?} saves a row template (same name replaces it); remove_template {database, name}. undo {database, change} puts back what one change did (change ids come from database_read history). Dates are YYYY-MM-DD; person is You, Dee, Work, School or Career. Say who you are in agent. Never invent facts: leave a cell empty rather than guess.",
                 args: [("action", "create, add, update, page, delete_row, columns, template, remove_template or undo"), ("template?", "a template's name (add); the name for template/remove_template"), ("change?", "a change id (undo)"), ("name?", "template name (template, remove_template)"), ("database?", "id or title"), ("page?", "page id or title (create)"), ("title?", "for create"),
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
                    if !a.s("template").isEmpty { body["template"] = a.s("template") }
                    try await c.request("POST", "databases/\(db)/rows", body: body)
                    return .done("Added \(rows.count) row\(rows.count == 1 ? "" : "s") to \(a.s("database")) in Things 4\(a.s("template").isEmpty ? "" : " from the template " + a.s("template")).")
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
                case "template":
                    let name = a.s("name").isEmpty ? a.s("template") : a.s("name")
                    guard !db.isEmpty, !name.isEmpty else { return .fail("Give database and name (and values and/or markdown).") }
                    var t: [String: Any] = ["name": name, "markdown": a.s("markdown")]
                    if let v = object("values") { t["values"] = v }
                    var body = who; body["add-template"] = t
                    try await c.request("PATCH", "databases/\(db)", body: body)
                    return .done("Saved the template \(name) for \(a.s("database")) in Things 4.")
                case "remove_template":
                    let name = a.s("name").isEmpty ? a.s("template") : a.s("name")
                    guard !db.isEmpty, !name.isEmpty else { return .fail("Give database and name.") }
                    var body = who; body["remove-template"] = name
                    try await c.request("PATCH", "databases/\(db)", body: body)
                    return .done("Removed the template \(name) from \(a.s("database")) in Things 4.")
                case "undo":
                    guard !db.isEmpty, !a.s("change").isEmpty else { return .fail("Give database and change (an id from database_read history).") }
                    try await c.request("POST", "databases/\(db)/changes/\(a.s("change"))/undo", body: who)
                    return .done("Undid that change in \(a.s("database")) in Things 4.")
                default:
                    return .fail("action is create, add, update, page, delete_row, columns, template, remove_template or undo.")
                }
            } catch { return .fail("Things 4 didn't take it: \(error)") }
        },
    ]
}
