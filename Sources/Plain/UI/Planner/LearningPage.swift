import SwiftUI

/// School, and whatever you learn after it: your courses or subjects, each in its own colour, with the
/// week's timetable drawn as a grid, how much each has been studied, the next class, the exam countdown and
/// your goal. Everything is editable here (add a course or a self-study subject, change times, notes, exam
/// dates, how you study it), and Wren plans study from the same data.
struct LearningPage: View {
    @ObservedObject var planner: Planner
    var ask: (String) -> Void
    @StateObject private var tick = Box(0)
    @StateObject private var open = Box<String?>(nil)
    @StateObject private var adding = Box(false)

    static let palette: [UInt32] = [0x5B8DEF, 0xE8694A, 0x2EA043, 0xB8A0E3, 0xD97706, 0x13BBAF, 0xE0218A, 0x8A6D3B, 0x0EA5E9, 0x9E2B25]

    static func color(_ c: SchoolTerm.Course, in t: SchoolTerm) -> Color {
        if let v = c.color { return Color(hex: v) }
        let i = t.courses.firstIndex { $0.code == c.code } ?? 0
        return Color(hex: palette[i % palette.count])
    }

    var body: some View {
        let t = School.load()
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 14)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("School").font(.system(size: 26, weight: .bold)).tracking(-0.4).foregroundStyle(P.cream)
                if let t { Text(t.name).font(.system(size: 14)).foregroundStyle(P.dust).lineLimit(1) }
                Spacer()
                PButton("Add a course or subject", .normal) { adding.value = true; open.value = nil }
            }
            .padding(.horizontal, 32).padding(.bottom, 16)
            Rectangle().fill(P.rule).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let t {
                        tiles(t)
                        if adding.value { CourseEditor(course: nil, term: t) { adding.value = false; tick.value += 1 } }
                        if t.courses.contains(where: { !$0.slots.isEmpty }) { WeekGrid(term: t) }
                        SectionLabel("Courses", count: "\(t.courses.count)")
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                            ForEach(t.courses) { c in
                                CourseCard(course: c, term: t, studied: minutes(c, t), selected: open.value == c.code) {
                                    open.value = open.value == c.code ? nil : c.code
                                }
                            }
                        }
                        if let code = open.value, let c = t.courses.first(where: { $0.code == code }) {
                            CourseDetail(course: c, term: t, ask: ask) { tick.value += 1 } close: { open.value = nil }
                        }
                    } else {
                        empty
                    }
                }
                .id(tick.value)
                .padding(.horizontal, 32).padding(.vertical, 24)
                .frame(maxWidth: 1000, alignment: .leading).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
        }
    }

    private func minutes(_ c: SchoolTerm.Course, _ t: SchoolTerm) -> Int {
        School.history(t, before: Date(), store: planner.store)[c.code]?.minutes ?? 0
    }

    private func tiles(_ t: SchoolTerm) -> some View {
        let left = School.daysToExams(t, from: Date())
        let week = t.courses.reduce(0) { $0 + minutes($1, t) }
        let target = School.focus(t, on: Date(), history: [:]).minutes * 7
        return HStack(spacing: 12) {
            tile(left.map { $0 >= 0 ? "\($0)" : "On" } ?? "—", left.map { $0 >= 0 ? "days to exams" : "exams are on" } ?? "no exam date yet",
                 sub: t.examsApprox ? "from about \(t.examsFrom)" : t.examsFrom, tint: (left ?? 99) <= 14 ? P.busy : P.lamp)
            tile(Day.duration(week), "studied, last 2 weeks", sub: target > 0 ? "aim ≈ \(Day.duration(target)) a week now" : nil, tint: P.color(.study),
                 progress: target > 0 ? min(1, Double(week) / Double(target * 2)) : nil)
            if let g = t.goal {
                VStack(alignment: .leading, spacing: 4) {
                    Text("GOAL").font(.system(size: 9.5, weight: .semibold)).tracking(1.2).foregroundStyle(P.free)
                    Text(g).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14).frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
            }
        }
    }

    private func tile(_ big: String, _ label: String, sub: String?, tint: Color, progress: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(big).font(.system(size: 28, weight: .semibold).monospacedDigit()).foregroundStyle(P.cream)
            Text(label).font(.system(size: 12)).foregroundStyle(P.dust)
            if let progress {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2).fill(P.ink3)
                        RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: g.size.width * progress)
                    }
                }
                .frame(height: 4)
            }
            if let sub { Text(sub).font(.system(size: 11)).foregroundStyle(P.dim) }
        }
        .padding(14).frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(alignment: .topLeading) { Rectangle().fill(tint).frame(width: 28, height: 2).padding(.leading, 14) }
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Nothing here yet").font(.system(size: 17, weight: .semibold)).foregroundStyle(P.cream)
            Text("Add your courses, or anything you're learning on your own: a language, a certification, interview prep. Wren plans study time from it.")
                .font(.system(size: 13)).foregroundStyle(P.dust).frame(maxWidth: 520, alignment: .leading)
            PButton("Start a term", .primary) {
                School.save(SchoolTerm(name: "This term", courses: [], examsFrom: Day.key(Calendar.current.date(byAdding: .month, value: 3, to: Date())!), examsApprox: true, registrationBy: nil, goal: nil, folder: nil))
                adding.value = true; tick.value += 1
            }
        }
    }
}

/// The week as a grid: a column a day, each class a block in its course's colour.
struct WeekGrid: View {
    var term: SchoolTerm
    private let days = [2, 3, 4, 5, 6]          // Mon–Fri, plus the weekend when anything's on it
    var body: some View {
        let shown = days + [7, 1].filter { d in term.courses.contains { $0.slots.contains { $0.weekday == d } } }
        let all = term.courses.flatMap { c in c.slots.map { (c, $0) } }
        let mins = all.compactMap { minutes($0.1.start) }, maxs = all.compactMap { minutes($0.1.end) }
        let lo = max(6 * 60, ((mins.min() ?? 480) / 60) * 60), hi = min(23 * 60, (((maxs.max() ?? 1080) + 59) / 60) * 60)
        let span = CGFloat(max(60, hi - lo))
        let today = Calendar.current.component(.weekday, from: Date())
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel("This week")
            HStack(alignment: .top, spacing: 6) {
                VStack(alignment: .trailing, spacing: 0) {
                    Color.clear.frame(height: 22)
                    GeometryReader { g in
                        ForEach(Array(stride(from: lo, through: hi, by: 120)), id: \.self) { m in
                            Text(String(format: "%02d:00", m / 60)).font(.system(size: 10).monospacedDigit()).foregroundStyle(P.dim)
                                .position(x: 18, y: CGFloat(m - lo) / span * g.size.height)
                        }
                    }
                }
                .frame(width: 38)
                ForEach(shown, id: \.self) { d in
                    VStack(spacing: 4) {
                        Text(TimetableClass.dayNames[d]).font(.system(size: 11, weight: d == today ? .bold : .medium)).foregroundStyle(d == today ? P.lamp : P.dust).frame(height: 18)
                        GeometryReader { g in
                            ZStack(alignment: .top) {
                                RoundedRectangle(cornerRadius: P.r(8)).fill(d == today ? P.lamp.opacity(0.05) : P.ink2)
                                ForEach(all.filter { $0.1.weekday == d }, id: \.1.start) { c, s in
                                    let y = CGFloat((minutes(s.start) ?? lo) - lo) / span * g.size.height
                                    let h = max(18, CGFloat((minutes(s.end) ?? lo) - (minutes(s.start) ?? lo)) / span * g.size.height)
                                    let col = LearningPage.color(c, in: term)
                                    let off = School.skipping(term, c.code, on: Date()) && d == today || c.attend == "never"
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(c.code).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(off ? col : P.cream)
                                        if h > 34 { Text("\(s.start)\(s.room.map { " · \($0)" } ?? "")").font(.system(size: 9.5)).foregroundStyle(P.dust).lineLimit(1) }
                                    }
                                    .padding(5).frame(width: g.size.width - 6, height: h, alignment: .topLeading)
                                    .background(RoundedRectangle(cornerRadius: P.r(6)).fill(off ? .clear : col.opacity(0.22)))
                                    .overlay(alignment: .leading) { Rectangle().fill(col).frame(width: 3) }
                                    .overlay(RoundedRectangle(cornerRadius: P.r(6)).strokeBorder(off ? col.opacity(0.6) : .clear, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                                    .clipShape(RoundedRectangle(cornerRadius: P.r(6)))
                                    .offset(y: y)
                                    .help("\(c.code) \(c.title), \(s.start)–\(s.end)")
                                }
                            }
                        }
                    }
                }
            }
            .frame(height: 300)
        }
    }

    private func minutes(_ hhmm: String) -> Int? {
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : nil
    }
}

/// One course at a glance.
struct CourseCard: View {
    var course: SchoolTerm.Course
    var term: SchoolTerm
    var studied: Int
    var selected: Bool
    var action: () -> Void

    var body: some View {
        let col = LearningPage.color(course, in: term)
        let next = nextClass
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(course.code).font(.system(size: 12, weight: .bold)).foregroundStyle(col)
                    if course.risk >= 3 { chip("High risk", P.busy) } else if course.risk == 1 { chip("Low risk", P.free) }
                    if course.attend == "never" { chip("Not attending", P.dim) } else if course.attend == "sometimes" { chip("Sometimes", P.dust) }
                    Spacer()
                    Text(course.units > 0 ? "\(course.units) units" : course.style.capitalized).font(.system(size: 11)).foregroundStyle(P.dim)
                }
                Text(course.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(P.cream).lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing: 6) {
                    Image(systemName: "clock").font(.system(size: 10.5)).foregroundStyle(P.dim)
                    Text(next ?? (course.slots.isEmpty ? "Self-paced" : "No more classes this week")).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Studied, last 2 weeks").font(.system(size: 11)).foregroundStyle(P.dim)
                        Spacer()
                        Text(studied > 0 ? Day.duration(studied) : "Not yet").font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(studied > 0 ? P.cream : P.busy)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2).fill(P.ink3)
                            RoundedRectangle(cornerRadius: 2).fill(col).frame(width: g.size.width * min(1, Double(studied) / Double(max(60, course.units * 120))))
                        }
                    }
                    .frame(height: 4)
                }
                if let e = course.exam { Label("Exam \(e)", systemImage: "flag").font(.system(size: 11.5)).foregroundStyle(P.lamp) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
            .overlay(alignment: .top) { Rectangle().fill(col).frame(height: 3).clipShape(RoundedRectangle(cornerRadius: 2)).padding(.horizontal, 14) }
            .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(selected ? col : P.rule, lineWidth: selected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func chip(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 10, weight: .semibold)).foregroundStyle(c)
            .padding(.horizontal, 6).frame(height: 17).background(RoundedRectangle(cornerRadius: P.r(5)).fill(c.opacity(0.12)))
    }

    /// "Tomorrow 08:00 · Hall 1A&B", the next time this course meets.
    private var nextClass: String? {
        let cal = Calendar.current
        let now = Date()
        for d in 0..<7 {
            guard let day = cal.date(byAdding: .day, value: d, to: cal.startOfDay(for: now)) else { continue }
            let wd = cal.component(.weekday, from: day)
            for s in course.slots.filter({ $0.weekday == wd }).sorted(by: { $0.start < $1.start }) {
                guard let at = Day.at(day, s.start), at > now else { continue }
                let when = d == 0 ? "Today" : d == 1 ? "Tomorrow" : TimetableClass.dayNames[wd]
                return "\(when) \(s.start)\(s.room.map { " · \($0)" } ?? "")\(s.online == true ? " · online" : "")"
            }
        }
        return nil
    }
}

/// Everything about one course, editable: when it meets, the exam, how risky it is, how you study it, the
/// notes, its colour, whether you go; your notes from the school folder; and a way to ask Wren about it.
struct CourseDetail: View {
    var course: SchoolTerm.Course
    var term: SchoolTerm
    var ask: (String) -> Void
    var changed: () -> Void
    var close: () -> Void
    @StateObject private var editing = Box(false)
    @StateObject private var note = Box("")

    var body: some View {
        let col = LearningPage.color(course, in: term)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Circle().fill(col).frame(width: 10, height: 10)
                Text("\(course.code) · \(course.title)").font(.system(size: 17, weight: .semibold)).foregroundStyle(P.cream)
                Spacer()
                Button(editing.value ? "Done" : "Edit") { editing.value.toggle() }.buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(P.lamp)
                Button { close() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(P.dim) }.buttonStyle(.plain)
            }
            if editing.value {
                CourseEditor(course: course, term: term) { editing.value = false; changed() }
            } else {
                HStack(spacing: 18) {
                    fact("Meets", course.slots.isEmpty ? "Self-paced" : course.slots.map { "\(TimetableClass.dayNames[$0.weekday]) \($0.start)–\($0.end)" }.joined(separator: ", "))
                    fact("Exam", course.exam ?? "Not set")
                    fact("Studying it", course.style == "analytical" ? "Timed past questions" : course.style == "essay" ? "Outline answers" : "Mixed")
                    fact("Lecturers", course.lecturers ?? "—")
                }
                HStack(spacing: 8) {
                    Text("Do you go?").font(.system(size: 12)).foregroundStyle(P.dust)
                    ForEach(["always", "sometimes", "never"], id: \.self) { v in
                        let on = (course.attend ?? "always") == v
                        Button(v.capitalized) { _ = School.setSkip(course.code, day: nil, skip: false, always: v); changed() }
                            .buttonStyle(.plain).font(.system(size: 12, weight: on ? .semibold : .regular)).foregroundStyle(on ? P.cream : P.dim)
                            .padding(.horizontal, 9).frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: P.r(6)).fill(on ? P.ink3 : .clear))
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel("Notes", count: "\(course.notes.count)")
                ForEach(Array(course.notes.enumerated()), id: \.offset) { i, n in
                    HStack(alignment: .top, spacing: 8) {
                        Text("•").foregroundStyle(col)
                        Text(n).font(.system(size: 12.5)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { edit { $0.notes.remove(at: i) } } label: { Image(systemName: "xmark").font(.system(size: 9)).foregroundStyle(P.dim) }.buttonStyle(.plain)
                    }
                }
                HStack {
                    TextField("", text: $note.value, prompt: Text("Add a note (an outline topic, a rule, a tip)…").foregroundColor(P.dim))
                        .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                        .onSubmit { let t = note.value.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }; edit { $0.notes.append(t) }; note.value = "" }
                }
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.ink0))
                .overlay(RoundedRectangle(cornerRadius: P.r(8)).strokeBorder(P.rule2))
            }
            let files = School.files(term).filter { School.names($0, course.code) }
            if !files.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel("From your school folder")
                    ForEach(files.prefix(6), id: \.self) { f in
                        Button { if let root = School.folderURL(term) { NSWorkspace.shared.open(root.appendingPathComponent(f)) } } label: {
                            Label(f, systemImage: "doc.text").font(.system(size: 12)).foregroundStyle(P.dust)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 8) {
                PButton("Plan study for \(course.code)", .primary) { ask("Plan my study for \(course.code) \(course.title) between now and the exam: topics in order, how, and when this week.") }
                PButton("What's this course about?", .normal) { ask("Tell me what \(course.code) \(course.title) covers and how it's examined, from my notes and the class chat.") }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(col.opacity(0.5)))
    }

    private func fact(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(1).foregroundStyle(P.dim)
            Text(v).font(.system(size: 12.5)).foregroundStyle(P.cream).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func edit(_ change: (inout SchoolTerm.Course) -> Void) {
        guard var t = School.load(), let i = t.courses.firstIndex(where: { $0.code == course.code }) else { return }
        change(&t.courses[i])
        School.save(t)
        changed()
    }
}

/// Add or change a course or subject: what it is, when it meets ("Tue 08:00-10:00 Hall 1A; Thu 14:00-16:00"),
/// the exam, how risky it is, how to study it, and its colour.
struct CourseEditor: View {
    var course: SchoolTerm.Course?
    var term: SchoolTerm
    var done: () -> Void
    @StateObject private var code: Box<String>
    @StateObject private var title: Box<String>
    @StateObject private var units: Box<String>
    @StateObject private var slots: Box<String>
    @StateObject private var exam: Box<String>
    @StateObject private var risk: Box<Int>
    @StateObject private var style: Box<String>
    @StateObject private var color: Box<UInt32>

    init(course: SchoolTerm.Course?, term: SchoolTerm, done: @escaping () -> Void) {
        self.course = course; self.term = term; self.done = done
        let c = course
        _code = StateObject(wrappedValue: Box(c?.code ?? ""))
        _title = StateObject(wrappedValue: Box(c?.title ?? ""))
        _units = StateObject(wrappedValue: Box(c.map { "\($0.units)" } ?? ""))
        _slots = StateObject(wrappedValue: Box(c.map { CourseEditor.slotText($0.slots) } ?? ""))
        _exam = StateObject(wrappedValue: Box(c?.exam ?? ""))
        _risk = StateObject(wrappedValue: Box(c?.risk ?? 2))
        _style = StateObject(wrappedValue: Box(c?.style ?? "mixed"))
        _color = StateObject(wrappedValue: Box(c.map { $0.color ?? LearningPage.color($0, in: term).hex32 } ?? LearningPage.palette[term.courses.count % LearningPage.palette.count]))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if course == nil { Text("Add a course or subject").font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream) }
            HStack(spacing: 10) {
                field("Code or short name", code, "ECN 451, Spanish, AWS cert").frame(width: 200)
                field("Title", title, "Advanced Microeconomics")
                field("Units", units, "3").frame(width: 70)
            }
            field("When it meets (optional)", slots, "Tue 08:00-10:00 Hall 1A; Thu 14:00-16:00 online")
            HStack(spacing: 10) {
                field("Exam (optional)", exam, "2027-01-28 09:00").frame(width: 220)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Risk to your grade").font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.dust)
                    Picker("", selection: $risk.value) { Text("Low").tag(1); Text("Medium").tag(2); Text("High").tag(3) }.pickerStyle(.segmented).labelsHidden().frame(width: 200)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("How you study it").font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.dust)
                    Picker("", selection: $style.value) { Text("Problems").tag("analytical"); Text("Essays").tag("essay"); Text("Mixed").tag("mixed") }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                }
            }
            HStack(spacing: 6) {
                Text("Colour").font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.dust)
                ForEach(LearningPage.palette, id: \.self) { c in
                    Button { color.value = c } label: {
                        Circle().fill(Color(hex: c)).frame(width: 16, height: 16).overlay(Circle().strokeBorder(color.value == c ? P.cream : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if course != nil {
                    Button("Remove") { var t = term; t.courses.removeAll { $0.code == course!.code }; School.save(t); done() }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(P.busy)
                }
                PButton("Cancel", .quiet) { done() }
                PButton(course == nil ? "Add" : "Save", .primary) { save() }.disabled(code.value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink1))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule2))
    }

    private func field(_ label: String, _ box: Box<String>, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.dust)
            TextField("", text: Binding(get: { box.value }, set: { box.value = $0 }), prompt: Text(hint).foregroundColor(P.dim))
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(P.cream)
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.ink0))
                .overlay(RoundedRectangle(cornerRadius: P.r(8)).strokeBorder(P.rule2))
        }
    }

    private func save() {
        var t = School.load() ?? term
        let parsed = CourseEditor.parseSlots(slots.value)
        var c = course ?? SchoolTerm.Course(code: "", title: "", units: 0, compulsory: false, style: "mixed", risk: 2, lecturers: nil, slots: [], notes: [], exam: nil)
        c.code = code.value.trimmingCharacters(in: .whitespaces)
        c.title = title.value.trimmingCharacters(in: .whitespaces).isEmpty ? c.code : title.value
        c.units = Int(units.value.filter(\.isNumber)) ?? 0
        c.slots = parsed
        c.exam = exam.value.trimmingCharacters(in: .whitespaces).isEmpty ? nil : exam.value
        c.risk = risk.value; c.style = style.value; c.color = color.value
        if let old = course, let i = t.courses.firstIndex(where: { $0.code == old.code }) { t.courses[i] = c } else { t.courses.append(c) }
        School.save(t)
        done()
    }

    static func slotText(_ s: [SchoolTerm.Slot]) -> String {
        s.map { "\(TimetableClass.dayNames[$0.weekday]) \($0.start)-\($0.end)\($0.room.map { " \($0)" } ?? "")\($0.online == true ? " online" : "")" }.joined(separator: "; ")
    }

    /// "Tue 08:00-10:00 Hall 1A; Thu 14:00-16:00 online" → slots.
    static func parseSlots(_ s: String) -> [SchoolTerm.Slot] {
        let names = ["sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7]
        return s.split(separator: ";").compactMap { part in
            let t = part.trimmingCharacters(in: .whitespaces)
            guard let day = names.first(where: { t.lowercased().hasPrefix($0.key) })?.value,
                  let r = t.range(of: #"(\d{1,2}:\d{2})\s*[-–]\s*(\d{1,2}:\d{2})"#, options: .regularExpression) else { return nil }
            let times = t[r].components(separatedBy: CharacterSet(charactersIn: "-–")).map { $0.trimmingCharacters(in: .whitespaces) }
            func pad(_ x: String) -> String { x.count == 4 ? "0" + x : x }
            var rest = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            let online = rest.lowercased().contains("online")
            rest = rest.replacingOccurrences(of: "online", with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces)
            return SchoolTerm.Slot(weekday: day, start: pad(times[0]), end: pad(times[1]), room: rest.isEmpty ? nil : rest, online: online ? true : nil)
        }
    }
}
