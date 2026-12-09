import SwiftUI

/// First-class People Contact Cards & per-person Open Loops.
/// Searchable master-detail layout built with Plain's native `P.*` theme tokens and strict overflow guards.
struct PeoplePage: View {
    @ObservedObject var planner: Planner
    var openChat: (String) -> Void

    @StateObject private var people = Box<[Person]>(People.load())
    @StateObject private var loops = Box<[PlainDB.OpenLoop]>(PlainDB.shared.listLoops(status: .open, limit: 100))
    @StateObject private var selectedID = Box<String?>(nil)
    @StateObject private var filter = Box("all")
    @StateObject private var query = Box("")
    @StateObject private var creating = Box(false)

    // Draft fields for editing or creating a contact
    @StateObject private var editName = Box("")
    @StateObject private var editAliases = Box("")
    @StateObject private var editRelation = Box("")
    @StateObject private var editEmail = Box("")
    @StateObject private var editWhatsapp = Box("")
    @StateObject private var editTeams = Box("")
    @StateObject private var newNote = Box("")
    @StateObject private var newLoopTitle = Box("")
    @StateObject private var newLoopKind = Box<PlainDB.OpenLoop.Kind>(.owedByMe)
    @StateObject private var notice = Box<String?>(nil)

    var body: some View {
        let filtered = filteredPeople
        let active = people.value.first { $0.id == selectedID.value } ?? filtered.first

        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 14)
            header
                .padding(.horizontal, 32)
                .padding(.bottom, 16)
            Rectangle().fill(P.rule).frame(height: 1)

            HStack(spacing: 0) {
                // Left master list
                VStack(alignment: .leading, spacing: 0) {
                    searchAndFilters
                    Rectangle().fill(P.rule).frame(height: 1)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            if filtered.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(people.value.isEmpty ? "No people saved yet" : "No matches")
                                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(P.dust)
                                    Text("Add someone above or sync from Mail & WhatsApp.")
                                        .font(.system(size: 12)).foregroundStyle(P.dim).fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(14)
                            } else {
                                ForEach(filtered) { p in
                                    personRow(p, selected: !creating.value && active?.id == p.id)
                                }
                            }
                        }
                        .padding(10)
                    }
                    .scrollIndicators(.never)
                }
                .frame(width: 284)
                .background(P.ink1.opacity(0.45))
                .clipped()

                Rectangle().fill(P.rule).frame(width: 1)

                // Right detail card
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if creating.value {
                            newPersonCard
                        } else if let person = active {
                            detailCard(person)
                        } else {
                            emptyDetail
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.never)
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            reload()
            if selectedID.value == nil, let first = filteredPeople.first {
                select(first)
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("People").font(.system(size: 26, weight: .bold)).tracking(-0.4).foregroundStyle(P.cream)
            Text("\(people.value.count) contacts · \(loops.value.count) open loops")
                .font(.system(size: 14)).foregroundStyle(P.dust).lineLimit(1)
            Spacer(minLength: 10)
            PButton("Sync contacts", .quiet) {
                People.refresh(mail: planner.openMail)
                PlainDB.shared.syncLocalStores(memoryLines: planner.memory.lines)
                reload()
                flash("Synced contacts from Mail & WhatsApp.")
            }
            PButton("+ Add person", .primary) {
                creating.value = true
                clearDraft()
            }
        }
    }

    // MARK: - Master List

    private var searchAndFilters: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(P.dim)
                TextField("", text: $query.value, prompt: Text("Search name, alias, relation…").foregroundColor(P.dim))
                    .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                if !query.value.isEmpty {
                    Button { query.value = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(P.dim)
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).strokeBorder(P.rule))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach([("all", "All"), ("loops", "Open loops"), ("work", "Work"), ("school", "School"), ("family", "Family")], id: \.0) { k, title in
                        let on = filter.value == k
                        Button { filter.value = k } label: {
                            Text(title)
                                .font(.system(size: 11.5, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? P.cream : P.dust)
                                .padding(.horizontal, 10).frame(height: 24)
                                .background(Capsule().fill(on ? P.ink3 : P.ink2.opacity(0.6)))
                                .overlay(Capsule().strokeBorder(on ? P.rule2 : P.rule))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(12)
    }

    private func personRow(_ p: Person, selected: Bool) -> some View {
        let count = loopsFor(p).count
        return Button {
            creating.value = false
            select(p)
        } label: {
            HStack(spacing: 10) {
                monogram(p.name, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(p.name)
                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                            .foregroundStyle(P.cream)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let alias = p.aliases.first {
                            Text(alias)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(P.lamp)
                                .lineLimit(1)
                        }
                    }
                    HStack(spacing: 5) {
                        if let rel = p.relation, !rel.isEmpty {
                            Text(rel).font(.system(size: 11.5)).foregroundStyle(P.dust).lineLimit(1).truncationMode(.tail)
                        } else if let talked = p.lastTalked {
                            Text("Last \(Day.dayLabel(talked))").font(.system(size: 11.5)).foregroundStyle(P.dim).lineLimit(1)
                        } else {
                            Text("Contact").font(.system(size: 11.5)).foregroundStyle(P.dim)
                        }
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    if p.email != nil { Image(systemName: "envelope").font(.system(size: 10)).foregroundStyle(P.dim) }
                    if p.whatsapp != nil { Image(systemName: "message").font(.system(size: 10)).foregroundStyle(P.dim) }
                    if p.teams != nil { Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 10)).foregroundStyle(P.dim) }
                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(P.lampInk)
                            .padding(.horizontal, 6).frame(height: 18)
                            .background(Capsule().fill(P.lamp))
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(selected ? P.ink3 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Detail Contact Card

    private func detailCard(_ p: Person) -> some View {
        let personLoops = loopsFor(p)
        return VStack(alignment: .leading, spacing: 20) {
            // Identity header
            HStack(alignment: .center, spacing: 14) {
                monogram(p.name, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(p.name)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(P.cream)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        if let rel = p.relation, !rel.isEmpty {
                            pill(rel, tint: P.lamp)
                        }
                        ForEach(p.aliases.prefix(3), id: \.self) { a in
                            pill("aka \(a)", tint: P.dust)
                        }
                        if let t = p.lastTalked {
                            Text("Last talked \(Day.dayLabel(t))").font(.system(size: 12)).foregroundStyle(P.dim)
                        }
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }

            // Quick actions
            HStack(spacing: 8) {
                PButton("Draft email", .normal) {
                    let target = p.email ?? p.name
                    openChat("Draft an email to \(p.name) (\(target)) — hold it in Needs You for my approval, don't send it.")
                }
                if p.whatsapp != nil {
                    PButton("Draft WhatsApp", .normal) {
                        openChat("Check our recent WhatsApp chat with \(p.name) and help me draft a reply (do not send without my approval).")
                    }
                }
                PButton("Catch up in Chat", .quiet) {
                    openChat("Tell me everything we have open with \(p.name): recent messages, emails, notes and open loops.")
                }
                Spacer()
            }

            if let n = notice.value {
                Text(n)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(P.free)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.free.opacity(0.12)))
            }

            // Editable contact fields
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel("Contact Card")
                VStack(spacing: 10) {
                    fieldRow("Name", text: $editName.value, placeholder: "Full name")
                    fieldRow("Aliases", text: $editAliases.value, placeholder: "e.g. Mom, Boss (comma-separated)")
                    fieldRow("Relation", text: $editRelation.value, placeholder: "e.g. manager at Rank, course rep")
                    fieldRow("Email", text: $editEmail.value, placeholder: "name@example.com")
                    fieldRow("WhatsApp", text: $editWhatsapp.value, placeholder: "Phone digits")
                    fieldRow("Teams", text: $editTeams.value, placeholder: "Teams handle or chat name")
                }
                HStack(spacing: 8) {
                    PButton("Save contact", .primary) { saveEdits(for: p) }
                    Spacer()
                    Button("Delete contact") { deletePerson(p) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(P.busy.opacity(0.85))
                }
                .padding(.top, 4)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))

            // Open loops for this person
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Open Loops", count: "\(personLoops.count)")
                if personLoops.isEmpty {
                    Text("No open commitments or waiting items with \(p.name).")
                        .font(.system(size: 12.5)).foregroundStyle(P.dim)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(personLoops.enumerated()), id: \.element.id) { i, loop in
                            HStack(alignment: .top, spacing: 10) {
                                Circle()
                                    .fill(loop.kind == .owedByMe ? P.lamp : Color(hex: 0x60A5FA))
                                    .frame(width: 7, height: 7)
                                    .padding(.top, 5)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(loop.title).font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                                    HStack(spacing: 8) {
                                        Text(loop.kind == .owedByMe ? "You owe" : loop.kind == .waitingOnThem ? "Waiting on them" : loop.kind.rawValue)
                                            .font(.system(size: 11)).foregroundStyle(P.dust)
                                        if let due = loop.dueAt {
                                            Text("Due \(Day.dayLabel(due))").font(.system(size: 11)).foregroundStyle(due < Date() ? P.busy : P.dim)
                                        }
                                    }
                                }
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                PButton("Follow up", .quiet) {
                                    openChat("Help me follow up with \(p.name) on: \"\(loop.title)\". Draft a message for my approval.")
                                }
                                PButton("Done", .normal) {
                                    _ = PlainDB.shared.setLoopStatus(id: loop.id, status: .done)
                                    reload()
                                }
                            }
                            .padding(.vertical, 10)
                            if i < personLoops.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
                    .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
                }

                // Inline track loop for this person
                HStack(spacing: 8) {
                    Picker("", selection: $newLoopKind.value) {
                        Text("I owe").tag(PlainDB.OpenLoop.Kind.owedByMe)
                        Text("Waiting").tag(PlainDB.OpenLoop.Kind.waitingOnThem)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 145)
                    TextField("", text: $newLoopTitle.value, prompt: Text("Track a commitment with \(p.name)…").foregroundColor(P.dim))
                        .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                        .onSubmit { addLoop(for: p) }
                    PButton("Track", .normal) { addLoop(for: p) }
                        .disabled(newLoopTitle.value.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 10).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).strokeBorder(P.rule))
            }

            // Notes
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel("Notes", count: "\(p.notes.count)")
                if !p.notes.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(p.notes.enumerated()), id: \.offset) { i, note in
                            HStack(alignment: .top, spacing: 10) {
                                Text("•").foregroundStyle(P.dim)
                                Text(note).font(.system(size: 13)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                Button { removeNote(at: i, for: p) } label: {
                                    Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(P.dim)
                                }.buttonStyle(.plain)
                            }
                            .padding(.vertical, 8)
                            if i < p.notes.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
                    .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
                }
                HStack(spacing: 8) {
                    TextField("", text: $newNote.value, prompt: Text("Add a note about \(p.name)…").foregroundColor(P.dim))
                        .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                        .onSubmit { addNote(for: p) }
                    PButton("Add note", .normal) { addNote(for: p) }
                        .disabled(newNote.value.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 12).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).strokeBorder(P.rule))
            }
        }
    }

    private var newPersonCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Contact Card").font(.system(size: 19, weight: .bold)).foregroundStyle(P.cream)
            Text("Plain uses contact cards to recognize names, aliases, relations, and preferred channels across chat, mail, and planning.")
                .font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                fieldRow("Name", text: $editName.value, placeholder: "Full name (required)")
                fieldRow("Aliases", text: $editAliases.value, placeholder: "e.g. Mom, Leke")
                fieldRow("Relation", text: $editRelation.value, placeholder: "e.g. manager at Rank, classmate")
                fieldRow("Email", text: $editEmail.value, placeholder: "name@example.com")
                fieldRow("WhatsApp", text: $editWhatsapp.value, placeholder: "Phone digits")
                fieldRow("Teams", text: $editTeams.value, placeholder: "Teams handle")
            }
            HStack(spacing: 8) {
                PButton("Create contact", .primary) { createPerson() }
                    .disabled(editName.value.trimmingCharacters(in: .whitespaces).isEmpty)
                PButton("Cancel", .quiet) { creating.value = false }
            }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule2))
    }

    private var emptyDetail: some View {
        VStack(spacing: 10) {
            Image(systemName: "person.crop.rectangle.stack").font(.system(size: 28)).foregroundStyle(P.dim)
            Text("Select a contact card").font(.system(size: 16, weight: .semibold)).foregroundStyle(P.cream)
            Text("Keep aliases, relations, channels, notes, and open commitments in one place.")
                .font(.system(size: 13)).foregroundStyle(P.dust).multilineTextAlignment(.center).frame(maxWidth: 340)
            PButton("+ Add person", .primary) { creating.value = true; clearDraft() }
        }
        .frame(maxWidth: .infinity).padding(.top, 80)
    }

    // MARK: - Helpers & Persistence

    private var filteredPeople: [Person] {
        let q = query.value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return people.value
            .filter { p in
                let hay = ([p.name, p.relation ?? "", p.email ?? "", p.whatsapp ?? ""] + p.aliases + p.notes).joined(separator: " ").lowercased()
                if !q.isEmpty && !hay.contains(q) { return false }
                switch filter.value {
                case "loops": return !loopsFor(p).isEmpty
                case "work": return hay.contains("work") || hay.contains("rank") || hay.contains("manager") || hay.contains("lead") || hay.contains("colleague") || p.teams != nil
                case "school": return hay.contains("school") || hay.contains("course") || hay.contains("class") || hay.contains("prof") || hay.contains("lecturer") || hay.contains("student")
                case "family": return hay.contains("mom") || hay.contains("dad") || hay.contains("mother") || hay.contains("father") || hay.contains("sister") || hay.contains("brother") || hay.contains("family")
                default: return true
                }
            }
            .sorted { a, b in
                let la = loopsFor(a).count, lb = loopsFor(b).count
                if la != lb { return la > lb }
                let ka = (a.relation != nil || !a.aliases.isEmpty) ? 0 : 1
                let kb = (b.relation != nil || !b.aliases.isEmpty) ? 0 : 1
                if ka != kb { return ka < kb }
                return (a.lastTalked ?? .distantPast) > (b.lastTalked ?? .distantPast)
            }
    }

    private func loopsFor(_ p: Person) -> [PlainDB.OpenLoop] {
        let names = ([p.name] + p.aliases).map { $0.lowercased() }.filter { $0.count >= 2 }
        return loops.value.filter { l in
            guard let who = l.person?.lowercased(), !who.isEmpty else { return false }
            return names.contains { who.contains($0) || $0.contains(who) }
        }
    }

    private func reload() {
        people.value = People.load()
        loops.value = PlainDB.shared.listLoops(status: .open, limit: 100)
    }

    private func select(_ p: Person) {
        selectedID.value = p.id
        editName.value = p.name
        editAliases.value = p.aliases.joined(separator: ", ")
        editRelation.value = p.relation ?? ""
        editEmail.value = p.email ?? ""
        editWhatsapp.value = p.whatsapp ?? ""
        editTeams.value = p.teams ?? ""
        notice.value = nil
    }

    private func clearDraft() {
        editName.value = ""
        editAliases.value = ""
        editRelation.value = ""
        editEmail.value = ""
        editWhatsapp.value = ""
        editTeams.value = ""
        notice.value = nil
    }

    private func saveEdits(for person: Person) {
        let name = editName.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let rel = editRelation.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rel.isEmpty && PrivateTopics.matches(rel) {
            flash("Skipped private-topic relation (protected by privacy rules).")
            return
        }
        var all = People.load()
        guard let idx = all.firstIndex(where: { $0.id == person.id }) else { return }
        all[idx].name = name
        all[idx].aliases = editAliases.value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        all[idx].relation = rel.isEmpty ? nil : rel
        let email = editEmail.value.trimmingCharacters(in: .whitespacesAndNewlines)
        all[idx].email = email.isEmpty ? nil : email
        let wa = editWhatsapp.value.filter(\.isNumber)
        all[idx].whatsapp = wa.isEmpty ? nil : wa
        let tm = editTeams.value.trimmingCharacters(in: .whitespacesAndNewlines)
        all[idx].teams = tm.isEmpty ? nil : tm
        People.save(all)
        PlainDB.shared.syncLocalStores(memoryLines: planner.memory.lines)
        reload()
        select(all[idx])
        flash("Saved contact card for \(name).")
    }

    private func createPerson() {
        let name = editName.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let rel = editRelation.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let aliases = editAliases.value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let p = Person(
            name: name,
            aliases: aliases,
            relation: (!rel.isEmpty && !PrivateTopics.matches(rel)) ? rel : nil,
            whatsapp: { let d = editWhatsapp.value.filter(\.isNumber); return d.isEmpty ? nil : d }(),
            email: { let e = editEmail.value.trimmingCharacters(in: .whitespacesAndNewlines); return e.isEmpty ? nil : e }(),
            teams: { let t = editTeams.value.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t }()
        )
        var all = People.load()
        all.insert(p, at: 0)
        People.save(all)
        PlainDB.shared.syncLocalStores(memoryLines: planner.memory.lines)
        creating.value = false
        reload()
        select(p)
        flash("Added \(p.name).")
    }

    private func deletePerson(_ p: Person) {
        let remaining = People.load().filter { $0.id != p.id }
        People.save(remaining)
        PlainDB.shared.syncLocalStores(memoryLines: planner.memory.lines)
        reload()
        if let first = filteredPeople.first { select(first) } else { selectedID.value = nil }
    }

    private func addNote(for p: Person) {
        let text = newNote.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard !PrivateTopics.matches(text) else {
            flash("Note not saved: matches your private-topics guard.")
            return
        }
        var all = People.load()
        guard let idx = all.firstIndex(where: { $0.id == p.id }) else { return }
        all[idx].notes.append(text)
        People.save(all)
        newNote.value = ""
        PlainDB.shared.syncLocalStores(memoryLines: planner.memory.lines)
        reload()
    }

    private func removeNote(at index: Int, for p: Person) {
        var all = People.load()
        guard let idx = all.firstIndex(where: { $0.id == p.id }), all[idx].notes.indices.contains(index) else { return }
        all[idx].notes.remove(at: index)
        People.save(all)
        reload()
    }

    private func addLoop(for p: Person) {
        let title = newLoopTitle.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let now = Date()
        let loop = PlainDB.OpenLoop(
            id: "loop-" + UUID().uuidString.prefix(8).lowercased(),
            kind: newLoopKind.value,
            title: title,
            person: p.name,
            source: "people",
            sourceRef: p.id,
            dueAt: nil,
            lastTouched: now,
            status: .open,
            notes: "",
            createdAt: now
        )
        if PlainDB.shared.upsertLoop(loop) != nil {
            newLoopTitle.value = ""
            reload()
            flash("Tracked open loop with \(p.name).")
        } else {
            flash("Loop not saved: matches private-topics guard.")
        }
    }

    private func flash(_ msg: String) {
        notice.value = msg
    }

    private func monogram(_ name: String, size: CGFloat) -> some View {
        let parts = name.split(separator: " ")
        let initials = parts.prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
        return Text(initials.isEmpty ? "?" : initials)
            .font(.system(size: size * 0.36, weight: .semibold))
            .foregroundStyle(P.lamp)
            .frame(width: size, height: size)
            .background(Circle().fill(P.lamp.opacity(0.18)))
            .overlay(Circle().strokeBorder(P.lamp.opacity(0.32)))
    }

    private func pill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, 8).frame(height: 20)
            .background(Capsule().fill(tint.opacity(0.14)))
    }

    private func fieldRow(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(P.dust)
                .frame(width: 78, alignment: .leading)
            TextField("", text: text, prompt: Text(placeholder).foregroundColor(P.dim))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(P.cream)
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(P.ink0))
                .overlay(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).strokeBorder(P.rule))
        }
    }
}
