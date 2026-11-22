import SwiftUI
import UserNotifications

// باب «تنظيف الحساب»: رحلة واضحة من البداية — شرح، ثم المنصة وماذا نزيل، ثم النوع، ثم الخطة،
// ثم الجلسات (قصيرة: دقيقتان حتى ٣ يوميًا، أو وضع الليل)، ثم الملخص. التنفيذ في CleanupState وcleanup.js.

/// خطة التنظيف المحفوظة على الجهاز فقط
struct CleanupPlan: Codable, Equatable {
    var platform: String
    var kinds: [String]
    var categories: [String]
    var mode: String            // daily | two | night
    var reminderHour = 21
    var reminderMinute = 0
    var nightChargingOnly = true
    var nightRepeat = true
    var removed = 0
    var kept = 0
    var sessions = 0
    var lastSession: Date?
    var todayDate = ""
    var todayCount = 0
    var startedAt = Date()
    var finished = false

    private static let key = "hisnCleanupPlan"
    static var current: CleanupPlan? {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(CleanupPlan.self, from: $0) } }
        set {
            if let v = newValue, let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    /// جلسات قصيرة: حتى ٣ يوميًا، بينها ساعة على الأقل (حتى لا تعدّها المنصّة نشاطًا آليًا)
    static let perDay = 3
    static let gap: TimeInterval = 3600
    var sessionsToday: Int { todayDate == Self.day(Date()) ? todayCount : 0 }
    var nextAllowed: Date? {
        guard let l = lastSession else { return nil }
        if sessionsToday >= Self.perDay { return Calendar.current.startOfDay(for: Date()).addingTimeInterval(86400) }
        let n = l.addingTimeInterval(Self.gap)
        return n > Date() ? n : nil
    }
    static func day(_ d: Date) -> String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d) }
    mutating func countSession() {
        let t = Self.day(Date())
        if todayDate != t { todayDate = t; todayCount = 0 }
        todayCount += 1; sessions += 1; lastSession = Date()
    }
    static func clock(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: Lang.isEnglish ? "en" : "ar"); f.timeStyle = .short; return f.string(from: d)
    }

    var platformName: String { CleanupCatalog.platform(platform)?.name ?? platform }
    var timeText: String {
        var c = DateComponents(); c.hour = reminderHour; c.minute = reminderMinute
        let d = Calendar.current.date(from: c) ?? Date()
        let f = DateFormatter(); f.locale = Locale(identifier: Lang.isEnglish ? "en" : "ar"); f.timeStyle = .short
        return f.string(from: d)
    }
    /// سطر الباب في الرئيسية أثناء خطة جارية
    var homeLine: String {
        if finished { return tr("انتهت الخطة — أُزيل \(removed)", "Plan done — \(removed) removed") }
        switch mode {
        case "night": return tr("وضع الليل · أُزيل \(removed) حتى الآن", "Night mode · \(removed) removed so far")
        default:
            if let n = nextAllowed { return tr("الجلسة القادمة \(Self.clock(n)) · أُزيل \(removed)", "Next session \(Self.clock(n)) · \(removed) removed") }
            return tr("جلسة دقيقتين جاهزة · أُزيل \(removed)", "A 2-minute session is ready · \(removed) removed")
        }
    }

    static let dailyID = "hisn.cleanup.daily"
    static let secondID = "hisn.cleanup.second"
    /// تذكير الجلسة القادمة حسب الخطة
    func scheduleReminders() {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        cancelReminders()
        guard !finished else { return }
        let c = UNMutableNotificationContent()
        c.sound = .default
        switch mode {
        case "two":
            guard sessions < 2 else { return }
            c.title = tr("حان وقت الجلسة الثانية", "Time for the second session")
            c.body = tr("ربع ساعة ونكمل تنظيف حسابك في \(platformName).", "Fifteen minutes to continue cleaning your \(platformName) account.")
            center.add(UNNotificationRequest(identifier: Self.secondID, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2 * 3600, repeats: false)))
        case "night":
            guard nightRepeat else { return }
            c.title = tr("وضع الليل جاهز", "Night mode is ready")
            c.body = tr("ضع الجوال على الشاحن وافتح حصن ليكمل التنظيف وأنت نائم.", "Put the phone on the charger and open Hisn to keep cleaning while you sleep.")
            var dc = DateComponents(); dc.hour = 20; dc.minute = 55
            center.add(UNNotificationRequest(identifier: Self.dailyID, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)))
        default:
            if let n = nextAllowed, sessionsToday < Self.perDay, Calendar.current.isDateInToday(n) {
                let c2 = UNMutableNotificationContent(); c2.sound = .default
                c2.title = tr("جلسة تنظيف جاهزة", "A cleanup session is ready")
                c2.body = tr("دقيقتان ونكمل. أُزيل \(removed) حتى الآن.", "Two minutes to continue. \(removed) removed so far.")
                center.add(UNNotificationRequest(identifier: Self.secondID, content: c2, trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(60, n.timeIntervalSinceNow), repeats: false)))
            }
            c.title = tr("دقيقتان لتنظيف حسابك", "Two minutes to clean your account")
            c.body = tr("أُزيل \(removed) حتى الآن. افتح حصن لجلسة اليوم.", "\(removed) removed so far. Open Hisn for today's session.")
            var dc = DateComponents(); dc.hour = reminderHour; dc.minute = reminderMinute
            center.add(UNNotificationRequest(identifier: Self.dailyID, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: dc, repeats: true)))
        }
    }
    func cancelReminders() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.dailyID, Self.secondID])
    }
}

/// ما تدعمه كل منصة الآن (ما ليس جاهزًا يظهر «قريبًا» بدل أن يختفي)
enum CleanupCatalog {
    struct P: Identifiable { let id: String; let name: String; let kinds: [String]; let soon: [String]; let ready: Bool }
    static let platforms: [P] = [
        P(id: "instagram", name: tr("إنستغرام", "Instagram"), kinds: ["likes", "reposts"], soon: ["saved", "comments"], ready: true),
        P(id: "tiktok", name: tr("تيك توك", "TikTok"), kinds: ["likes", "reposts"], soon: ["saved", "comments"], ready: true),
        P(id: "youtube", name: tr("يوتيوب", "YouTube"), kinds: ["likes", "subs"], soon: ["comments"], ready: true),
        P(id: "facebook", name: tr("فيسبوك", "Facebook"), kinds: ["likes", "comments", "posts"], soon: [], ready: true),
        P(id: "x", name: tr("إكس", "X"), kinds: [], soon: ["likes", "reposts", "comments"], ready: false),
    ]
    static func platform(_ id: String) -> P? { platforms.first { $0.id == id } }
    static func kindName(_ k: String) -> String {
        switch k {
        case "likes": return tr("الإعجابات", "Likes")
        case "reposts": return tr("إعادة النشر", "Reposts")
        case "saved": return tr("المحفوظات", "Saved")
        case "comments": return tr("التعليقات", "Comments")
        case "posts": return tr("المنشورات", "Posts")
        case "subs": return tr("الاشتراكات", "Subscriptions")
        default: return k
        }
    }
    /// حذف نهائي لا يُسترجع: يحتاج تأكيد المستخدم
    static func permanent(_ k: String) -> Bool { k == "comments" || k == "posts" }
    struct C: Identifiable { let id: String; let title: String; let sub: String?; let ready: Bool }
    static let categories: [C] = [
        C(id: "all", title: tr("الكل", "Everything"), sub: tr("بداية نظيفة تمامًا", "A completely fresh start"), ready: true),
        C(id: "songs", title: tr("الأغاني والموسيقى", "Songs and music"), sub: tr("نقرأ اسم الصوت أولًا، ونستمع فقط عند الشك", "We read the sound name first and listen only when unsure"), ready: false),
        C(id: "nudity", title: tr("محتوى غير لائق", "Inappropriate content"), sub: tr("عُري أو إيحاء", "Nudity or suggestive"), ready: false),
        C(id: "women", title: tr("مقاطع فيها نساء", "Clips showing women"), sub: tr("مناسب لحسابات الرجال", "Suited to men's accounts"), ready: false),
        C(id: "occult", title: tr("سحر وأبراج ورعب", "Magic, horoscopes and horror"), sub: nil, ready: false),
        C(id: "accounts", title: tr("من حسابات معيّنة", "From specific accounts"), sub: nil, ready: false),
        C(id: "before", title: tr("كل ما قبل تاريخ", "Everything before a date"), sub: nil, ready: false),
    ]
}

/// مسودة الرحلة تنتقل بين الشاشات
final class CleanupDraft: ObservableObject {
    @Published var platform = "instagram"
    @Published var kinds: Set<String> = ["likes", "reposts"]
    @Published var categories: Set<String> = ["all"]
    @Published var mode = "daily"
    @Published var reminder = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: Date()) ?? Date()
    @Published var chargingOnly = true
    @Published var nightRepeat = true
    @Published var username = ""

    func plan() -> CleanupPlan {
        let order = ["likes", "reposts", "saved", "subs", "posts", "comments"]
        var p = CleanupPlan(platform: platform, kinds: order.filter { kinds.contains($0) }, categories: Array(categories), mode: mode)
        p.reminderHour = Calendar.current.component(.hour, from: reminder)
        p.reminderMinute = Calendar.current.component(.minute, from: reminder)
        p.nightChargingOnly = chargingOnly
        p.nightRepeat = nightRepeat
        return p
    }
    var needsUsername: Bool { platform == "tiktok" || (platform == "instagram" && kinds.contains("reposts")) }
}

// MARK: - ٠ البداية (وتصير لوحة الخطة إن كانت هناك خطة)

struct CleanupIntroView: View {
    @StateObject private var draft = CleanupDraft()
    @State private var plan = CleanupPlan.current
    @State private var session: Platform?
    @State private var confirmEnd = false

    var body: some View {
        Group {
            if let p = plan { hub(p) } else { intro }
        }
        .navigationTitle(tr("تنظيف الحساب", "Account cleanup"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { plan = CleanupPlan.current }
        .navigationDestination(item: $session) { ProtectedBrowserView(platform: $0) }
    }

    private var intro: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(tr("نزيل من حسابك الإعجابات وإعادات النشر القديمة التي لا تريدها، فتتغيّر اقتراحات المنصّة لك.", "We remove old likes and reposts you no longer want, so the platform's suggestions change for you."))
                    .font(.body).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 18) {
                    Text(tr("كيف تمشي الرحلة", "How it works")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    step(1, tr("تختار", "You choose"), tr("المنصّة، وماذا نزيل", "The platform, and what to remove"))
                    step(2, tr("نقترح خطة", "We suggest a plan"), tr("جلسات قصيرة (دقيقتان)، أو وضع الليل", "Short 2-minute sessions, or night mode"))
                    step(3, tr("ننظّف", "We clean"), tr("وأنت ترى العدد يتناقص", "And you watch the count go down"))
                }
                VStack(alignment: .leading, spacing: 12) {
                    Label(tr("تسجّل الدخول للمنصّة داخل حصن. كلمة المرور لا نراها ولا نحفظها.", "You sign in to the platform inside Hisn. We never see or store your password."), systemImage: "lock")
                    Label(tr("لا شيء يُحذف نهائيًا بدون ضغطتك.", "Nothing is permanently deleted without your tap."), systemImage: "arrow.uturn.backward")
                }
                .font(.subheadline)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                NavigationLink { CleanupWhatView(draft: draft) } label: { primary(tr("ابدأ", "Start")) }
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func hub(_ p: CleanupPlan) -> some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(p.finished ? tr("حسابك أنظف الآن", "Your account is cleaner now") : tr("خطة جارية في \(p.platformName)", "Plan in progress on \(p.platformName)"))
                        .font(.title3.bold())
                    Text(tr("أُزيل \(p.removed) · \(p.sessions) جلسة", "\(p.removed) removed · \(p.sessions) sessions"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(p.kinds.map(CleanupCatalog.kindName).joined(separator: "، ")).font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            if !p.finished {
                Section {
                    if p.mode == "night" {
                        NavigationLink { CleanupNightView(draft: draft, startExisting: true) } label: {
                            Label(tr("ابدأ وضع الليل", "Start night mode"), systemImage: "moon.fill")
                        }
                    } else {
                        if let n = p.nextAllowed {
                            Label(tr("الجلسة القادمة \(CleanupPlan.clock(n))", "Next session \(CleanupPlan.clock(n))"), systemImage: "clock").foregroundStyle(.secondary)
                        } else {
                            Button { startSession(p) } label: { Label(tr("ابدأ جلسة دقيقتين الآن", "Start a 2-minute session now"), systemImage: "play.fill") }
                        }
                    }
                } footer: {
                    Text(p.mode == "night" ? tr("أبقِ حصن مفتوحًا والجوال على الشاحن.", "Keep Hisn open with the phone on the charger.")
                         : tr("جلسات اليوم: \(p.sessionsToday) من \(CleanupPlan.perDay). بين كل جلسة والثانية ساعة حتى لا توقف المنصّة الحساب. التذكير اليومي: \(p.timeText).", "Today's sessions: \(p.sessionsToday) of \(CleanupPlan.perDay). An hour between sessions so the platform doesn't restrict the account. Daily reminder: \(p.timeText)."))
                }
            }
            Section {
                if p.finished {
                    Button(tr("خطة جديدة", "New plan")) { CleanupPlan.current = nil; plan = nil }
                } else {
                    Button(tr("إنهاء الخطة", "End the plan"), role: .destructive) { confirmEnd = true }
                }
            }
        }
        .confirmationDialog(tr("إنهاء الخطة يوقف الجلسات والتذكيرات. ما أُزيل يبقى مُزالًا.", "Ending the plan stops sessions and reminders. What was removed stays removed."), isPresented: $confirmEnd, titleVisibility: .visible) {
            Button(tr("إنهاء الخطة", "End the plan"), role: .destructive) { p.cancelReminders(); CleanupPlan.current = nil; plan = nil }
        }
    }

    private func startSession(_ p: CleanupPlan) {
        CleanupState.shared.startSession(p)
        session = Platform.builtIn.first { $0.id == p.platform }
    }

    private func step(_ n: Int, _ t: String, _ s: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(n)").font(.headline).foregroundStyle(.white).frame(width: 34, height: 34).background(Color.brand, in: Circle())
            VStack(alignment: .leading, spacing: 2) { Text(t).font(.headline); Text(s).font(.subheadline).foregroundStyle(.secondary) }
        }
    }
}

func primary(_ t: String) -> some View {
    Text(t).font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 54).background(Color.brand, in: RoundedRectangle(cornerRadius: 16))
}

// MARK: - ١ المنصة وماذا نزيل

struct CleanupWhatView: View {
    @ObservedObject var draft: CleanupDraft

    var body: some View {
        Form {
            Section(tr("المنصّة", "Platform")) {
                Picker(tr("المنصّة", "Platform"), selection: $draft.platform) {
                    ForEach(CleanupCatalog.platforms.filter(\.ready)) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline).labelsHidden()
                .onChange(of: draft.platform) { _, id in
                    draft.kinds = Set(CleanupCatalog.platform(id)?.kinds.filter { !CleanupCatalog.permanent($0) } ?? [])
                    draft.username = id == "tiktok" ? HisnSettings.ttUsername : HisnSettings.igUsername
                }
                ForEach(CleanupCatalog.platforms.filter { !$0.ready }) { p in
                    HStack { Text(p.name).foregroundStyle(.secondary); Spacer(); Text(tr("قريبًا", "Soon")).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Section(tr("ماذا تريد أن تزيل؟", "What do you want to remove?")) {
                let p = CleanupCatalog.platform(draft.platform)
                ForEach(p?.kinds ?? [], id: \.self) { k in
                    Toggle(isOn: Binding(get: { draft.kinds.contains(k) }, set: { on in if on { draft.kinds.insert(k) } else { draft.kinds.remove(k) } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(CleanupCatalog.kindName(k))
                            Text(CleanupCatalog.permanent(k) ? tr("حذف نهائي لا يُسترجع", "Permanent deletion") : tr("يمكن إرجاعه لاحقًا", "Can be undone later"))
                                .font(.caption).foregroundStyle(CleanupCatalog.permanent(k) ? Color.orange : .secondary)
                        }
                    }
                    .tint(Color.brand)
                }
                ForEach(p?.soon ?? [], id: \.self) { k in
                    HStack { Text(CleanupCatalog.kindName(k)).foregroundStyle(.secondary); Spacer(); Text(tr("قريبًا", "Soon")).font(.caption).foregroundStyle(.secondary) }
                }
            }
            if draft.needsUsername {
                Section {
                    TextField(tr("اسم المستخدم (بدون @)", "Username (without @)"), text: $draft.username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text(tr("اسم حسابك في \(p_name)", "Your \(p_name) username")) } footer: {
                    Text(tr("نحتاجه لفتح صفحة ملفك. لا يخرج من جوالك.", "Needed to open your profile page. It never leaves your phone."))
                }
            }
            Section {
                NavigationLink { CleanupCategoriesView(draft: draft) } label: { Text(tr("التالي", "Next")).font(.headline).foregroundStyle(Color.brand) }
                    .disabled(draft.kinds.isEmpty || (draft.needsUsername && draft.username.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
        .navigationTitle(tr("الخطوة ١ من ٣", "Step 1 of 3"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if draft.username.isEmpty { draft.username = draft.platform == "tiktok" ? HisnSettings.ttUsername : HisnSettings.igUsername } }
        .onDisappear { saveUser() }
    }
    private var p_name: String { CleanupCatalog.platform(draft.platform)?.name ?? "" }
    private func saveUser() {
        let u = draft.username.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "")
        guard !u.isEmpty else { return }
        if draft.platform == "tiktok" { HisnSettings.ttUsername = u } else if draft.platform == "instagram" { HisnSettings.igUsername = u }
    }
}

// MARK: - ٢ النوع

struct CleanupCategoriesView: View {
    @ObservedObject var draft: CleanupDraft

    var body: some View {
        Form {
            Section {
                ForEach(CleanupCatalog.categories) { c in
                    if c.ready {
                        Toggle(isOn: Binding(get: { draft.categories.contains(c.id) }, set: { on in if on { draft.categories.insert(c.id) } else { draft.categories.remove(c.id) } })) {
                            row(c)
                        }
                        .tint(Color.brand)
                    } else {
                        HStack { row(c).opacity(0.55); Spacer(); Text(tr("قريبًا", "Soon")).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            } header: {
                Text(tr("أي نوع تريد إزالته؟", "What kind do you want to remove?"))
            } footer: {
                Text(tr("الفرز حسب النوع (الأغاني، غير اللائق…) يصل في التحديث القادم، ومعه قائمة «راجعها بنفسك».", "Sorting by kind (songs, inappropriate…) arrives in the next update, with a “review it yourself” list."))
            }
            Section {
                NavigationLink { CleanupPlanView(draft: draft) } label: { Text(tr("التالي", "Next")).font(.headline).foregroundStyle(Color.brand) }
                    .disabled(draft.categories.isEmpty)
            }
        }
        .navigationTitle(tr("الخطوة ٢ من ٣", "Step 2 of 3"))
        .navigationBarTitleDisplayMode(.inline)
    }
    private func row(_ c: CleanupCatalog.C) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(c.title)
            if let s = c.sub { Text(s).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

// MARK: - ٣ الخطة

struct CleanupPlanView: View {
    @ObservedObject var draft: CleanupDraft
    @State private var session: Platform?

    var body: some View {
        Form {
            Section {
                option("daily", tr("جلسات قصيرة", "Short sessions"), tr("دقيقتان تقريبًا للجلسة، حتى ٣ جلسات يوميًا بينها ساعة. نذكّرك كل يوم حتى ننتهي.", "About two minutes each, up to 3 a day an hour apart. We remind you daily until done."), recommended: true)
                if draft.mode == "daily" {
                    DatePicker(tr("وقت التذكير", "Reminder time"), selection: $draft.reminder, displayedComponents: .hourAndMinute)
                }
                option("night", tr("وضع الليل", "Night mode"), tr("من ٩ مساءً إلى ٥ فجرًا والجوال على الشاحن.", "From 9 PM to 5 AM with the phone on the charger."))
            } header: {
                Text(tr("كيف تحب نكملها؟", "How would you like to do it?"))
            } footer: {
                Text(tr("لماذا على مراحل؟ المنصّات توقف الحساب مؤقتًا إذا كثرت الإزالة دفعة واحدة.", "Why in stages? Platforms temporarily restrict accounts that remove too much at once."))
            }
            Section {
                Label {
                    Text(tr("الشرط الوحيد: يبقى حصن مفتوحًا على الشاشة دقيقتين أثناء الجلسة. لو خرجت نوقف ونكمل من نفس المكان لاحقًا.", "The only condition: Hisn stays open on screen for the two minutes of the session. If you leave, we pause and resume later from the same spot."))
                } icon: { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
                .font(.footnote)
            }
            Section {
                if draft.mode == "night" {
                    NavigationLink { CleanupNightView(draft: draft, startExisting: false) } label: { Text(tr("التالي", "Next")).font(.headline).foregroundStyle(Color.brand) }
                } else {
                    Button { start() } label: { Text(tr("ابدأ أول جلسة", "Start the first session")).font(.headline).foregroundStyle(Color.brand) }
                }
            }
        }
        .navigationTitle(tr("الخطوة ٣ من ٣", "Step 3 of 3"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $session) { ProtectedBrowserView(platform: $0) }
    }

    private func option(_ id: String, _ t: String, _ s: String, recommended: Bool = false) -> some View {
        Button { draft.mode = id } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: draft.mode == id ? "largecircle.fill.circle" : "circle").font(.title3).foregroundStyle(draft.mode == id ? Color.brand : .secondary)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(t).font(.headline).foregroundStyle(.primary)
                        if recommended { Text(tr("المقترح", "Suggested")).font(.caption.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 2).background(Color.brand, in: Capsule()) }
                    }
                    Text(s).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func start() {
        let p = draft.plan()
        CleanupPlan.current = p
        p.scheduleReminders()
        CleanupState.shared.startSession(p)
        session = Platform.builtIn.first { $0.id == p.platform }
    }
}

// MARK: - ٤ تأكيد وضع الليل

struct CleanupNightView: View {
    @ObservedObject var draft: CleanupDraft
    let startExisting: Bool
    @State private var session: Platform?

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "moon.fill").font(.largeTitle).foregroundStyle(.yellow)
                    Text(tr("ينظّف حصن وأنت نائم. قبل البدء انتبه لهذه النقاط:", "Hisn cleans while you sleep. Before you start, note:")).font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                point("iphone", tr("الجوال يبقى مفتوحًا طوال الليل وحصن على الشاشة، لكن الشاشة معتمة جدًا.", "The phone stays on all night with Hisn on screen, but the screen is very dim."))
                point("bolt.fill", tr("ضعه على الشاحن.", "Put it on the charger."))
                point("thermometer.medium", tr("إذا سخن الجوال نوقف تلقائيًا ونكمل بعد ما يبرد.", "If the phone gets warm we pause and continue once it cools."))
                point("clock", tr("نتوقف الساعة ٥ فجرًا ونكمل الليلة التالية إن بقي شيء.", "We stop at 5 AM and continue the next night if anything is left."))
            }
            Section {
                Toggle(tr("أعمل فقط والجوال على الشاحن", "Only while charging"), isOn: $draft.chargingOnly).tint(Color.brand)
                Toggle(tr("ذكّرني كل ليلة حتى ننتهي", "Remind me every night until done"), isOn: $draft.nightRepeat).tint(Color.brand)
            }
            Section {
                Button { start() } label: { Text(tr("فهمت، ابدأ الليلة", "Got it, start tonight")).font(.headline).foregroundStyle(Color.brand) }
            } footer: {
                if !inWindow { Text(tr("الوقت الآن خارج ٩ مساءً – ٥ فجرًا. سنذكّرك الليلة.", "It's outside 9 PM – 5 AM now. We'll remind you tonight.")) }
            }
        }
        .navigationTitle(tr("وضع الليل", "Night mode"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $session) { ProtectedBrowserView(platform: $0) }
    }
    private var inWindow: Bool { let h = Calendar.current.component(.hour, from: Date()); return h >= 21 || h < 5 }
    private func point(_ icon: String, _ t: String) -> some View {
        Label { Text(t).font(.subheadline) } icon: { Image(systemName: icon).foregroundStyle(Color.brand) }
    }
    private func start() {
        var p = startExisting ? (CleanupPlan.current ?? draft.plan()) : draft.plan()
        p.nightChargingOnly = draft.chargingOnly
        p.nightRepeat = draft.nightRepeat
        CleanupPlan.current = p
        p.scheduleReminders()
        guard inWindow else { return }
        CleanupState.shared.startSession(p)
        session = Platform.builtIn.first { $0.id == p.platform }
    }
}

// MARK: - شاشة الليل المعتمة (فوق المتصفح)

struct CleanupNightDim: View {
    @ObservedObject var st = CleanupState.shared
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 14) {
                Spacer()
                Image(systemName: "moon.fill").font(.title).foregroundStyle(Color(white: 0.35))
                Text(tr("حصن ينظّف بهدوء", "Hisn is cleaning quietly")).font(.title3.weight(.semibold))
                Text(tr("أُزيل \(CleanupPlan.current?.removed ?? st.done)", "\(CleanupPlan.current?.removed ?? st.done) removed")).font(.largeTitle.bold())
                Text(statusLine).font(.footnote)
                Spacer()
                Text(tr("المس الشاشة مرتين للإيقاف المؤقت", "Double-tap to pause")).font(.footnote)
            }
            .foregroundStyle(Color(white: 0.45))
            .padding(32)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { st.setDim(false) }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(tr("إظهار الصفحة", "Show the page"))
    }
    private var statusLine: String {
        switch st.phase {
        case "cooling": return tr("الجوال دافئ — ننتظر حتى يبرد", "Phone is warm — waiting for it to cool")
        case "unplugged": return tr("الشاحن مفصول — نكمل عند توصيله", "Charger unplugged — we continue when it's connected")
        case "paused": return tr("استراحة قصيرة حتى لا توقف المنصّة الحساب", "Short break so the platform doesn't restrict the account")
        default: return tr("نتوقف الساعة ٥:٠٠ فجرًا", "We stop at 5:00 AM")
        }
    }
}
