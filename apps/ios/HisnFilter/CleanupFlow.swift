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
    /// «راجعها بنفسك»: عناصر فيها شك، لا تُزال إلا بقرار المستخدم
    struct ReviewItem: Codable, Equatable, Identifiable { var id: String; var href: String; var src: String; var reason: String; var platform: String }
    var review: [ReviewItem] = []
    /// ما قرر المستخدم إبقاءه: لا يعود للقائمة في جلسة لاحقة
    var keptIDs: [String] = []

    init(platform: String, kinds: [String], categories: [String], mode: String) {
        self.platform = platform; self.kinds = kinds; self.categories = categories; self.mode = mode
    }
    /// قراءة متسامحة: خطة محفوظة من إصدار أقدم (بلا حقول جديدة) تبقى صالحة
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        platform = try c.decode(String.self, forKey: .platform)
        kinds = try c.decode([String].self, forKey: .kinds)
        categories = (try? c.decodeIfPresent([String].self, forKey: .categories)) ?? ["all"]
        mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? "daily"
        reminderHour = (try? c.decodeIfPresent(Int.self, forKey: .reminderHour)) ?? 21
        reminderMinute = (try? c.decodeIfPresent(Int.self, forKey: .reminderMinute)) ?? 0
        nightChargingOnly = (try? c.decodeIfPresent(Bool.self, forKey: .nightChargingOnly)) ?? true
        nightRepeat = (try? c.decodeIfPresent(Bool.self, forKey: .nightRepeat)) ?? true
        removed = (try? c.decodeIfPresent(Int.self, forKey: .removed)) ?? 0
        kept = (try? c.decodeIfPresent(Int.self, forKey: .kept)) ?? 0
        sessions = (try? c.decodeIfPresent(Int.self, forKey: .sessions)) ?? 0
        lastSession = try? c.decodeIfPresent(Date.self, forKey: .lastSession)
        todayDate = (try? c.decodeIfPresent(String.self, forKey: .todayDate)) ?? ""
        todayCount = (try? c.decodeIfPresent(Int.self, forKey: .todayCount)) ?? 0
        startedAt = (try? c.decodeIfPresent(Date.self, forKey: .startedAt)) ?? Date()
        finished = (try? c.decodeIfPresent(Bool.self, forKey: .finished)) ?? false
        review = (try? c.decodeIfPresent([ReviewItem].self, forKey: .review)) ?? []
        keptIDs = (try? c.decodeIfPresent([String].self, forKey: .keptIDs)) ?? []
    }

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
            c.body = tr("ضع الجهاز على الشاحن وافتح حصن ليكمل التنظيف وأنت نائم.", "Put the phone on the charger and open Hisn to keep cleaning while you sleep.")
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
    /// فئات يفرزها المحرك الآن (من حكم فلتر حصن على صورة العنصر)
    static func sortable(_ id: String, platform: String) -> Bool { platform == "instagram" && ["songs", "nudity", "women", "occult"].contains(id) }
    static func reasonName(_ r: String) -> String {
        switch r {
        case "nudity": return tr("قد يكون غير لائق", "May be inappropriate")
        case "women": return tr("قد تظهر فيه امرأة", "May show a woman")
        case "occult": return tr("قد يكون سحرًا أو رعبًا", "May be magic or horror")
        case "song": return tr("لم نعرف اسم صوته", "Couldn't read its sound")
        default: return tr("لم نتأكد", "Not sure")
        }
    }
    static let categories: [C] = [
        C(id: "all", title: tr("الكل", "Everything"), sub: tr("بداية نظيفة تمامًا", "A completely fresh start"), ready: true),
        C(id: "songs", title: tr("الأغاني والموسيقى", "Songs and music"), sub: tr("نفتح كل منشور ونقرأ اسم صوته: الأغنية تُزال، والصوت الأصلي والأناشيد والقرآن تبقى. أبطأ من غيره (نحو ١٠ منشورات في الدقيقة)", "We open each post and read its sound name: songs go; original audio, nasheeds and Quran stay. Slower than the rest (about 10 posts a minute)"), ready: false),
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
            if !p.review.isEmpty {
                Section {
                    NavigationLink { CleanupReviewView { plan = CleanupPlan.current; if plan != nil, CleanupState.shared.task?.kind == "unlike-urls" { session = Platform.builtIn.first { $0.id == CleanupState.shared.task?.platform } } } } label: {
                        Label(tr("راجعها بنفسك (\(p.review.count))", "Review it yourself (\(p.review.count))"), systemImage: "eye.slash")
                    }
                } footer: { Text(tr("عناصر لم نتأكد منها. لا تُزال إلا بقرارك.", "Items we weren't sure about. Nothing is removed without your decision.")) }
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
                    Text(p.mode == "night" ? tr("أبقِ حصن مفتوحًا والجهاز على الشاحن.", "Keep Hisn open with the phone on the charger.")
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
                    Text(tr("نحتاجه لفتح صفحة ملفك. لا يخرج من جهازك.", "Needed to open your profile page. It never leaves your device."))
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
                    if c.ready || CleanupCatalog.sortable(c.id, platform: draft.platform) {
                        Toggle(isOn: Binding(get: { draft.categories.contains(c.id) }, set: { on in
                            // «الكل» لا يجتمع مع غيره
                            if on { if c.id == "all" { draft.categories = ["all"] } else { draft.categories.remove("all"); draft.categories.insert(c.id) } }
                            else { draft.categories.remove(c.id) }
                        })) {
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
                Text(draft.platform == "instagram"
                     ? tr("نزيل ما نتأكد منه فقط. ما فيه شك نضعه في «راجعها بنفسك» وتقرر أنت. الفرز يعمل على الإعجابات.", "We remove only what we're sure of. Anything uncertain goes to “Review it yourself” for you to decide. Sorting works on likes.")
                     : tr("الفرز حسب النوع متاح الآن في إنستغرام، ويصل للمنصّات الأخرى لاحقًا.", "Sorting by kind is available on Instagram now, and comes to other platforms later."))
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
                option("night", tr("وضع الليل", "Night mode"), tr("من ٩ مساءً إلى ٥ فجرًا والجهاز على الشاحن.", "From 9 PM to 5 AM with the phone on the charger."))
            } header: {
                Text(tr("كيف تحب نكملها؟", "How would you like to do it?"))
            } footer: {
                Text(tr("لماذا على مراحل؟ المنصّات توقف الحساب مؤقتًا إذا كثرت الإزالة دفعة واحدة.", "Why in stages? Platforms temporarily restrict accounts that remove too much at once."))
            }
            if draft.categories.contains("songs") {
                Section {
                    Label {
                        Text(tr("فرز الأغاني يفتح كل منشور ليقرأ اسم صوته، فيأخذ وقتًا أطول (نحو ١٠ منشورات في الدقيقة). يناسبه وضع الليل إن كانت إعجاباتك كثيرة.", "Sorting songs opens each post to read its sound name, so it takes longer (about 10 posts a minute). Night mode suits it if you have many likes."))
                    } icon: { Image(systemName: "music.note").foregroundStyle(Color.brand) }
                    .font(.footnote)
                }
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
                point("iphone", tr("الجهاز يبقى مفتوحًا طوال الليل وحصن على الشاشة، لكن الشاشة معتمة جدًا.", "The phone stays on all night with Hisn on screen, but the screen is very dim."))
                point("bolt.fill", tr("ضعه على الشاحن.", "Put it on the charger."))
                point("thermometer.medium", tr("إذا سخن الجهاز نوقف تلقائيًا ونكمل بعد ما يبرد.", "If the phone gets warm we pause and continue once it cools."))
                point("clock", tr("نتوقف الساعة ٥ فجرًا ونكمل الليلة التالية إن بقي شيء.", "We stop at 5 AM and continue the next night if anything is left."))
            }
            Section {
                Toggle(tr("أعمل فقط والجهاز على الشاحن", "Only while charging"), isOn: $draft.chargingOnly).tint(Color.brand)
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
        case "cooling": return tr("الجهاز دافئ — ننتظر حتى يبرد", "Phone is warm — waiting for it to cool")
        case "unplugged": return tr("الشاحن مفصول — نكمل عند توصيله", "Charger unplugged — we continue when it's connected")
        case "paused": return tr("استراحة قصيرة حتى لا توقف المنصّة الحساب", "Short break so the platform doesn't restrict the account")
        default: return tr("نتوقف الساعة ٥:٠٠ فجرًا", "We stop at 5:00 AM")
        }
    }
}


// MARK: - ٦ راجعها بنفسك

struct CleanupReviewView: View {
    var onStart: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var items = CleanupPlan.current?.review ?? []
    @State private var keep: Set<String> = []
    @State private var confirmAll = false
    private let cols = [GridItem(.adaptive(minimum: 104), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("هذه لم نتأكد منها. الصور مغطّاة؛ اضغط على أي واحدة لتبديلها بين «إزالة» و«إبقاء».", "We weren't sure about these. Images are covered; tap any to switch between “Remove” and “Keep”."))
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack {
                    Text(tr("محدد للإزالة: \(removeList.count) من \(items.count)", "Selected to remove: \(removeList.count) of \(items.count)")).font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(keep.isEmpty ? tr("أبقِ الكل", "Keep all") : tr("حدد الكل", "Select all")) {
                        keep = keep.isEmpty ? Set(items.map(\.id)) : []
                    }.font(.subheadline.weight(.semibold))
                }
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(items) { it in tile(it) }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button { run(removeList) } label: { primary(tr("أزل المحدد (\(removeList.count))", "Remove selected (\(removeList.count))")) }
                    .disabled(removeList.isEmpty)
                Button { confirmAll = true } label: {
                    Text(tr("نفّذ الكل بلا مراجعة (\(items.count))", "Do all without review (\(items.count))")).font(.headline).foregroundStyle(Color.brand)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.brand, lineWidth: 1.5))
                }
                .disabled(items.isEmpty)
                Button(tr("احفظ قراري (أبقِ غير المحدد)", "Save my choices (keep the unselected)")) { saveKeeps() }
                    .font(.footnote).disabled(keep.isEmpty)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.bar)
        }
        .navigationTitle(tr("راجعها بنفسك", "Review it yourself"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(tr("إزالة الإعجاب عن كل الـ\(items.count) بلا مراجعة؟ يمكن إرجاع الإعجاب لاحقًا.", "Remove the like from all \(items.count) without review? Likes can be restored later."), isPresented: $confirmAll, titleVisibility: .visible) {
            Button(tr("نفّذ الكل", "Do all")) { run(items) }
        }
    }

    private var removeList: [CleanupPlan.ReviewItem] { items.filter { !keep.contains($0.id) } }

    private func tile(_ it: CleanupPlan.ReviewItem) -> some View {
        let removing = !keep.contains(it.id)
        return Button {
            if removing { keep.insert(it.id) } else { keep.remove(it.id) }
        } label: {
            VStack(spacing: 4) {
                AsyncImage(url: URL(string: it.src)) { img in img.resizable().scaledToFill() } placeholder: { Color(.systemGray5) }
                    .frame(height: 96).frame(maxWidth: .infinity)
                    .blur(radius: 16).clipped()
                    .overlay(Image(systemName: "eye.slash").foregroundStyle(.white.opacity(0.9)))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                Text(CleanupCatalog.reasonName(it.reason)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                Text(removing ? tr("إزالة", "Remove") : tr("إبقاء", "Keep"))
                    .font(.caption.weight(.semibold)).frame(maxWidth: .infinity).padding(.vertical, 2)
                    .foregroundStyle(removing ? Color.white : Color.primary)
                    .background(removing ? Color.brand : Color(.systemGray5), in: Capsule())
            }
            .padding(6)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(removing ? Color.brand : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CleanupCatalog.reasonName(it.reason) + "، " + (removing ? tr("للإزالة", "to remove") : tr("للإبقاء", "to keep")))
    }

    private func saveKeeps() {
        guard var plan = CleanupPlan.current else { return }
        plan.kept += keep.count
        plan.keptIDs = Array((plan.keptIDs + keep).suffix(5000))
        plan.review.removeAll { keep.contains($0.id) }
        CleanupPlan.current = plan
        items = plan.review; keep = []
    }
    private func run(_ list: [CleanupPlan.ReviewItem]) {
        guard var plan = CleanupPlan.current, !list.isEmpty else { return }
        let ids = Set(list.map(\.id))
        plan.kept += items.filter { !ids.contains($0.id) && keep.contains($0.id) }.count
        plan.keptIDs = Array((plan.keptIDs + keep.subtracting(ids)).suffix(5000))
        plan.review.removeAll { ids.contains($0.id) || keep.contains($0.id) }
        CleanupPlan.current = plan
        CleanupState.shared.startReviewRemoval(list)
        dismiss()
        onStart()
    }
}
