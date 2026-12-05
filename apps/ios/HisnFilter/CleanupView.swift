import SwiftUI
import UserNotifications
import WebKit

/// «تنظيف الحساب»: إلغاء الإعجابات وإزالة إعادات النشر من حساب المستخدم نفسه، داخل متصفح حصن،
/// بدفعات مع استراحة (الموقع يوقف الحساب مؤقتًا عند الإفراط) وتذكير بعد الاستراحة. التنفيذ في cleanup.js.
@MainActor
final class CleanupState: ObservableObject {
    static let shared = CleanupState()
    struct Task: Equatable { var platform: String; var kind: String; var batch: Int; var username: String; var dryRun: Bool; var categories: [String] = []; var urls: [String] = [] }
    @Published var task: Task?
    @Published var phase = "" // started | progress | paused | finished | stopped | error | ""
    @Published var done = 0
    @Published var batchDone = 0
    @Published var note = ""
    @Published var pausedAt: Date?
    /// جلسة الخطة: موعد انتهائها، وقائمة الأنواع التالية، ووضع الليل
    @Published var deadline: Date?
    @Published var night = false
    @Published var dim = false
    var queue: [String] = []
    private var baseRemoved = 0
    private var savedBrightness: CGFloat?
    var active: Bool { task != nil && !["finished", "stopped", "error", "session-done", "night-over"].contains(phase) }
    /// السكربت يُشغَّل فقط في هاتين الحالتين (لا أثناء الاستراحة أو التبريد أو انفصال الشاحن)
    var canRun: Bool { task != nil && (phase == "started" || phase == "progress") }
    static let notifyID = "hisn.cleanup.resume"

    func start(_ t: Task) {
        task = t; phase = "started"; done = 0; batchDone = 0; note = ""; pausedAt = nil
        deadline = nil; night = false; dim = false; queue = []; baseRemoved = 0
        HisnLog.write("cleanup: start \(t.platform)/\(t.kind) batch=\(t.batch) dry=\(t.dryRun)")
    }
    func stopAll() { phase = "stopped"; task = nil; endKeepAwake() }

    /// بدء جلسة من خطة «تنظيف الحساب»: الأنواع بالترتيب، ومدة الجلسة أو وضع الليل
    func startSession(_ plan: CleanupPlan, batch: Int = 200, dryRun: Bool = false) {
        guard let first = plan.kinds.first else { return }
        let user = plan.platform == "tiktok" ? HisnSettings.ttUsername : HisnSettings.igUsername
        start(.init(platform: plan.platform, kind: first, batch: batch, username: user, dryRun: dryRun, categories: plan.categories))
        queue = Array(plan.kinds.dropFirst())
        baseRemoved = plan.removed
        night = plan.mode == "night"
        dim = night
        // الجلسة القصيرة: دفعة واحدة (حتى ٢٠٠ عنصر، نحو دقيقتين) أو ٤ دقائق كحد أعلى
        deadline = night ? nil : Date().addingTimeInterval(4 * 60)
        UIApplication.shared.isIdleTimerDisabled = true
        if night { setDim(true) }
        HisnLog.write("cleanup: session \(plan.mode) kinds=\(plan.kinds)")
    }

    /// يُستدعى كل 3 ثوانٍ من المتصفح: انتهاء الوقت، الحرارة، الشاحن، نافذة الليل، والاستئناف بعد استراحة الليل
    func tick(_ web: WKWebView?) {
        guard task != nil, CleanupPlan.current != nil else { return }
        let thermal = ProcessInfo.processInfo.thermalState
        if let d = deadline, Date() >= d, active { endSession(web, as: "session-done"); return }
        if night {
            let h = Calendar.current.component(.hour, from: Date())
            if h >= 5 && h < 21 && active { endSession(web, as: "night-over"); return }
            UIDevice.current.isBatteryMonitoringEnabled = true
            let unplugged = UIDevice.current.batteryState == .unplugged
            if CleanupPlan.current?.nightChargingOnly == true && unplugged && canRun { halt(web, as: "unplugged"); return }
            if phase == "unplugged" && !unplugged { phase = "started"; return }
            if phase == "paused", let p = pausedAt, Date().timeIntervalSince(p) > 30 * 60 { resumeAfterBreak(web); return }
        }
        if thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue && canRun { halt(web, as: "cooling"); return }
        if phase == "cooling" && thermal.rawValue <= ProcessInfo.ThermalState.fair.rawValue { phase = "started" }
    }
    private func halt(_ web: WKWebView?, as p: String) {
        web?.evaluateJavaScript("globalThis.__hisnCleanupStop && globalThis.__hisnCleanupStop()", in: nil, in: .defaultClient) { _ in }
        phase = p; HisnLog.write("cleanup: halt \(p)")
    }
    func endSession(_ web: WKWebView?, as p: String) {
        web?.evaluateJavaScript("globalThis.__hisnCleanupStop && globalThis.__hisnCleanupStop()", in: nil, in: .defaultClient) { _ in }
        phase = p
        if task?.dryRun != true, var plan = CleanupPlan.current { if !night { plan.countSession() } else { plan.sessions += 1; plan.lastSession = Date() }; plan.removed = baseRemoved + done; CleanupPlan.current = plan; plan.scheduleReminders() }
        endKeepAwake()
        HisnLog.write("cleanup: session end \(p) done=\(done)")
    }
    /// عناصر فيها شك من الفرز ← قائمة «راجعها بنفسك» في الخطة
    func receiveReview(_ m: [String: Any]) {
        guard var plan = CleanupPlan.current, let items = m["items"] as? [[String: Any]] else { return }
        let have = Set(plan.review.map(\.id)).union(plan.keptIDs)
        for i in items {
            guard let id = i["id"] as? String, !id.isEmpty, !have.contains(id) else { continue }
            plan.review.append(.init(id: id, href: i["href"] as? String ?? "", src: i["src"] as? String ?? "", reason: i["reason"] as? String ?? "unsure", platform: m["platform"] as? String ?? plan.platform))
        }
        if plan.review.count > 600 { plan.review.removeFirst(plan.review.count - 600) }
        CleanupPlan.current = plan
        HisnLog.write("cleanup: review +\(items.count) total=\(plan.review.count)")
    }
    /// المستخدم اختار إزالة عناصر من «راجعها بنفسك»: جلسة تفتح كل منشور وتلغي إعجابه
    func startReviewRemoval(_ items: [CleanupPlan.ReviewItem]) {
        guard let first = items.first else { return }
        start(.init(platform: first.platform, kind: "unlike-urls", batch: min(200, items.count), username: "", dryRun: false, urls: items.map(\.id)))
        if let plan = CleanupPlan.current { baseRemoved = plan.removed }
        deadline = Date().addingTimeInterval(6 * 60)
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func setDim(_ on: Bool) {
        dim = on
        if on { if savedBrightness == nil { savedBrightness = UIScreen.main.brightness }; UIScreen.main.brightness = 0.02 }
        else if let b = savedBrightness { UIScreen.main.brightness = b; savedBrightness = nil }
    }
    private func endKeepAwake() { UIApplication.shared.isIdleTimerDisabled = false; setDim(false); deadline = nil }

    /// رسالة تقدم من سكربت الصفحة
    func receive(_ m: [String: Any]) {
        let st = m["state"] as? String ?? ""
        // إيقاف طلبناه نحن (انتهاء الجلسة، التبريد، الشاحن): نبقي حالتنا كما هي
        if st == "stopped" && ["cooling", "unplugged", "session-done", "night-over"].contains(phase) { return }
        phase = st
        done = m["done"] as? Int ?? done
        batchDone = m["batchDone"] as? Int ?? batchDone
        note = m["note"] as? String ?? ""
        // التجربة الجافة (تحديد بلا إزالة) لا تغيّر أرقام الخطة ولا تنهيها: لا نكتب رقمًا لم يحدث
        let real = task?.dryRun != true
        if real, var plan = CleanupPlan.current, task != nil { plan.removed = baseRemoved + done; CleanupPlan.current = plan }
        if st == "paused" {
            pausedAt = Date()
            if CleanupPlan.current == nil { scheduleReminder() }
            else if !night { endSession(nil, as: "session-done") }
        }
        // انتهاء إزالة عناصر «راجعها بنفسك» لا يعني انتهاء الخطة
        if st == "finished", !real {
            endKeepAwake()
        } else if st == "finished", task?.kind == "unlike-urls" {
            if var plan = CleanupPlan.current { plan.removed = baseRemoved + done; CleanupPlan.current = plan }
            endKeepAwake()
        } else if st == "finished", CleanupPlan.current != nil {
            if let next = queue.first { queue.removeFirst(); task?.kind = next; phase = "started"; batchDone = 0; HisnLog.write("cleanup: next kind \(next)"); return }
            if var plan = CleanupPlan.current { plan.finished = true; plan.removed = baseRemoved + done; plan.sessions += 1; CleanupPlan.current = plan; plan.cancelReminders() }
            endKeepAwake()
        }
        if st == "error" || st == "stopped" { endKeepAwake() }
        if st == "finished" || st == "error" || st == "stopped" { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notifyID]) }
        HisnLog.write("cleanup: \(st) done=\(done) \(note)")
    }

    /// تذكير إيجابي بعد ربع ساعة من استراحة الدفعة
    private func scheduleReminder() {
        guard let t = task else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        center.removePendingNotificationRequests(withIdentifiers: [Self.notifyID])
        let c = UNMutableNotificationContent()
        let what = t.kind == "likes" ? tr("إعجاب", "likes") : t.kind == "subs" ? tr("اشتراك", "subscriptions") : t.kind == "comments" ? tr("تعليق", "comments") : t.kind == "posts" ? tr("منشور", "posts") : tr("إعادة نشر", "reposts")
        c.title = tr("أحسنت — أُلغي \(done) \(what) ✅", "Well done — \(done) \(what) removed ✅")
        c.body = tr("انتهت الاستراحة. افتح حصن للمتابعة من حيث توقفنا.", "Break is over. Open Hisn to continue where we stopped.")
        c.sound = .default
        center.add(UNNotificationRequest(identifier: Self.notifyID, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 15 * 60, repeats: false)))
    }

    /// أمر البدء/المتابعة لسكربت الصفحة (في عالم حصن المعزول)
    func kick(_ web: WKWebView?) {
        guard let web, let t = task, canRun else { return }
        let opts: [String: Any] = ["platform": t.platform, "kind": t.kind, "batch": t.batch, "username": t.username, "dryRun": t.dryRun, "done": done, "batchDone": batchDone, "categories": t.categories, "urls": t.urls]
        guard let data = try? JSONSerialization.data(withJSONObject: opts), let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("globalThis.__hisnCleanup && globalThis.__hisnCleanup(\(json))", in: nil, in: .defaultClient) { r in
            if case .success(let v) = r, let s = v as? String { HisnLog.write("cleanup: kick → \(s)") }
        }
    }
    func resumeAfterBreak(_ web: WKWebView?) { phase = "started"; pausedAt = nil; batchDone = 0; kick(web) }
    func stop(_ web: WKWebView?) {
        web?.evaluateJavaScript("globalThis.__hisnCleanupStop && globalThis.__hisnCleanupStop()", in: nil, in: .defaultClient) { _ in }
        stopAll()
    }
}

struct CleanupView: View {
    @ObservedObject private var st = CleanupState.shared
    @State private var platformID = "instagram"
    @State private var kind = "likes"
    @State private var ttUser = HisnSettings.ttUsername
    @State private var batch = 200
    @State private var username = HisnSettings.igUsername
    @State private var open: Platform?
    @State private var showConfirm = false

    var body: some View {
        Form {
            Section {
                Text(tr("تحذف من حسابك أنتِ، داخل متصفح حصن، ما تراكم من إعجابات وإعادات نشر لمقاطع لم تعود تريدها — كأنك تضغط بيدك لكن بلا تعب. لا كلمات سر، ولا شيء يخرج من الجهاز.",
                        "Removes, from your own account inside Hisn's browser, the likes and reposts you no longer want — as if you tapped them yourself, without the effort. No passwords, nothing leaves the device."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section(tr("ماذا نزيل", "What to remove")) {
                Picker(tr("المنصة", "Platform"), selection: $platformID) {
                    Text(tr("إنستغرام", "Instagram")).tag("instagram")
                    Text(tr("يوتيوب", "YouTube")).tag("youtube")
                    Text(tr("تيك توك", "TikTok")).tag("tiktok")
                    Text(tr("فيسبوك", "Facebook")).tag("facebook")
                }.pickerStyle(.segmented)
                .onChange(of: platformID) { _, _ in kind = "likes" }
                Picker(tr("النوع", "Type"), selection: $kind) {
                    Text(tr("الإعجابات", "Likes")).tag("likes")
                    if platformID == "youtube" { Text(tr("الاشتراكات", "Subscriptions")).tag("subs") }
                    else if platformID == "facebook" {
                        Text(tr("التعليقات", "Comments")).tag("comments")
                        Text(tr("المنشورات", "Posts")).tag("posts")
                    }
                    else { Text(tr("إعادات النشر", "Reposts")).tag("reposts") }
                }.pickerStyle(.segmented)
                if platformID == "instagram" && kind == "reposts" {
                    TextField(tr("اسم المستخدم في إنستغرام (بدون @)", "Instagram username (without @)"), text: $username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: username) { _, v in HisnSettings.igUsername = v.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "") }
                }
                if platformID == "tiktok" {
                    TextField(tr("اسم المستخدم في تيك توك (بدون @)", "TikTok username (without @)"), text: $ttUser)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onChange(of: ttUser) { _, v in HisnSettings.ttUsername = v.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "@", with: "") }
                    Text(tr("سجّل الدخول في تيك توك داخل حصن أولًا، واجعل قائمة الإعجابات ظاهرة لك في ملفك.", "Sign in to TikTok inside Hisn first."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Picker(tr("حجم الدفعة", "Batch size"), selection: $batch) {
                    Text("100").tag(100); Text("200").tag(200); Text("300").tag(300)
                }
                Text(tr("بعد كل دفعة يتوقف ربع ساعة ويذكّرك بإشعار — حتى لا يوقف إنستغرام حسابك مؤقتًا.",
                        "After each batch it pauses 15 minutes and reminds you — so Instagram doesn't temporarily restrict your account."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Button {
                    showConfirm = true
                } label: {
                    Label(tr("ابدأ التنظيف", "Start cleaning"), systemImage: "sparkles")
                }
                .disabled((platformID == "instagram" && kind == "reposts" && username.isEmpty) || (platformID == "tiktok" && ttUser.isEmpty))
                if st.task != nil {
                    HStack {
                        Text(statusText).font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button(tr("إيقاف", "Stop"), role: .destructive) { st.stopAll() }.font(.footnote)
                    }
                }
            } footer: {
                Text(tr("يعمل فقط والشاشة مفتوحة على الصفحة. إن غيّرت المنصة أزرارها يتوقف ويخبرك بدل أن يعبث. سجل مشاهدة يوتيوب يُحذف كاملًا من «سجل النشاط» في حساب قوقل (زر حذف رسمي).",
                        "Works only while the page is open on screen. If the platform changes its buttons it stops and tells you instead of guessing. YouTube watch history can be deleted entirely from Google's My Activity."))
            }
        }
        .navigationTitle(tr("تنظيف الحساب", "Account cleanup"))
        .confirmationDialog(tr("سيُلغى ما تراكم في حسابك من \(kindAr) على دفعات. لا يمكن التراجع.", "This removes your accumulated \(kind) in batches. This cannot be undone."), isPresented: $showConfirm, titleVisibility: .visible) {
            Button(tr("ابدأ", "Start")) {
                st.start(.init(platform: platformID, kind: kind, batch: batch, username: platformID == "tiktok" ? HisnSettings.ttUsername : HisnSettings.igUsername, dryRun: false))
                open = Platform.builtIn.first { $0.id == platformID }
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        }
        .navigationDestination(item: $open) { ProtectedBrowserView(platform: $0) }
    }

    private var kindAr: String { kind == "likes" ? "إعجابات" : kind == "subs" ? "اشتراكات" : kind == "comments" ? "تعليقات" : kind == "posts" ? "منشورات" : "إعادات نشر" }

    private var statusText: String {
        switch st.phase {
        case "paused": return tr("استراحة: أُلغي \(st.done) حتى الآن — نذكّرك بعد ربع ساعة", "Break: \(st.done) removed so far — reminder in 15 min")
        case "finished": return tr("انتهى: أُلغي \(st.done) ولم يبقَ شيء", "Done: \(st.done) removed, nothing left")
        case "error": return tr("توقف: \(st.note) — ربما تغيّرت الصفحة، سنحدّث الأداة", "Stopped: \(st.note) — the page may have changed; we'll update the tool")
        default: return tr("يعمل: أُلغي \(st.done)", "Running: \(st.done) removed")
        }
    }
}
