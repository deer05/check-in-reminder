import Foundation
import UserNotifications
#if canImport(UIKit)
import UIKit
#endif

/// 一条独立的提醒，比如「打卡」「吃药」「喝水」。
/// 设置、今天的状态、连续天数都挂在它自己身上，互不影响。
struct Reminder: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var startHour: Int = 12
    var startMinute: Int = 20
    /// 星期几提醒。用系统编号：1=周日，2=周一，……，7=周六。
    var weekdays: [Int] = [1, 2, 3, 4, 5, 6, 7]
    /// 一条提醒发出后，等几分钟没选择就当作忽略。
    var waitMinutes: Int = 2
    /// 点「还没」之后隔几分钟再提醒；忽略之后也是再隔这么久。
    var snoozeMinutes: Int = 5
    var enabled: Bool = true
    var doneButtonTitle: String = "已打卡"
    var notYetButtonTitle: String = "未打卡"
    /// 哪一天已经确认完成（当天零点）。
    var doneDay: Date?
    /// 点「还没」时算好的下一次时刻，是当天后续提醒的锚点。
    var anchorDue: Date?
    /// 完成过的日子，"2026-12-18" 这样，用来算连续天数。
    var history: [String] = []

    static func dayKey(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    func isScheduled(on day: Date, calendar: Calendar = .current) -> Bool {
        weekdays.contains(calendar.component(.weekday, from: day))
    }

    var isDoneToday: Bool {
        guard let doneDay else { return false }
        return Calendar.current.isDateInToday(doneDay)
    }

    /// 连续完成天数，只数该提醒的日子（比如只设工作日，周末不会断连胜）。
    /// 今天还没完成时从上一个该提醒的日子往前数，零点一过不会突然清零吓人。
    var streak: Int {
        let cal = Calendar.current
        let set = Set(history)
        var day = cal.startOfDay(for: Date())
        if !set.contains(Self.dayKey(day)) {
            // 退到上一个该提醒的日子
            var steps = 0
            repeat {
                guard let prev = cal.date(byAdding: .day, value: -1, to: day) else { return 0 }
                day = prev
                steps += 1
            } while !isScheduled(on: day, calendar: cal) && steps < 8
        }
        var count = 0
        var guardSteps = 0
        while set.contains(Self.dayKey(day)) && guardSteps < 4000 {
            count += 1
            guardSteps += 1
            var prev = day
            var steps = 0
            repeat {
                guard let p = cal.date(byAdding: .day, value: -1, to: prev) else { return count }
                prev = p
                steps += 1
            } while !isScheduled(on: prev, calendar: cal) && steps < 8
            day = prev
        }
        return count
    }

    var weekdayText: String {
        if Set(weekdays) == Set([1, 2, 3, 4, 5, 6, 7]) { return "每天" }
        if Set(weekdays) == Set([2, 3, 4, 5, 6]) { return "工作日" }
        if Set(weekdays) == Set([1, 7]) { return "周末" }
        let names = [2: "一", 3: "二", 4: "三", 5: "四", 6: "五", 7: "六", 1: "日"]
        let order = [2, 3, 4, 5, 6, 7, 1]
        return "周" + order.filter { weekdays.contains($0) }.compactMap { names[$0] }.joined()
    }

    var timeText: String {
        String(format: "%02d:%02d", startHour, startMinute)
    }
}

enum ReminderStatus {
    case disabled
    case notToday
    case beforeStart
    case waiting
    case done
}

/// 全部提醒 + 通知权限状态。存在 UserDefaults 里，
/// App 被杀掉、手机重启、续签（不删 App）都还在。
final class ReminderStore: ObservableObject {
    static let shared = ReminderStore()

    @Published private(set) var reminders: [Reminder]
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var now = Date()
    @Published var hasSeenOnboarding: Bool
    /// 点通知进来时，要直接打开的那条提醒。
    @Published var reminderToOpen: UUID?

    private let defaults = UserDefaults.standard
    private let remindersKey = "reminders.v2"
    private let onboardingKey = "hasSeenOnboarding"

    private init() {
        hasSeenOnboarding = defaults.bool(forKey: onboardingKey)
        if let data = defaults.data(forKey: remindersKey),
           let decoded = try? JSONDecoder().decode([Reminder].self, from: data) {
            reminders = decoded
        } else {
            // 第一次打开：把他要的那条先建好，12:20、等 2 分钟、隔 5 分钟。
            reminders = [Reminder(name: "打卡")]
        }
    }

    func reminder(id: UUID) -> Reminder? {
        reminders.first { $0.id == id }
    }

    func status(of reminder: Reminder) -> ReminderStatus {
        if !reminder.enabled { return .disabled }
        if reminder.isDoneToday { return .done }
        let cal = Calendar.current
        if !reminder.isScheduled(on: now, calendar: cal) { return .notToday }
        let today = cal.startOfDay(for: now)
        let start = cal.date(bySettingHour: reminder.startHour,
                             minute: reminder.startMinute,
                             second: 0,
                             of: today) ?? today
        return now < start ? .beforeStart : .waiting
    }

    func nextDate(of reminder: Reminder) -> Date? {
        NotificationScheduler.candidates(for: reminder, now: now).first
    }

    // MARK: - 操作（每一次都会把通知队列重新排满）

    func markDone(id: UUID) {
        update(id) { r in
            r.doneDay = Calendar.current.startOfDay(for: Date())
            r.anchorDue = nil
            let key = Reminder.dayKey(Date())
            if !r.history.contains(key) { r.history.append(key) }
        }
        clearBadgeIfAllDone()
    }

    func markNotYet(id: UUID) {
        update(id) { r in
            if r.isDoneToday {
                r.doneDay = nil
                r.history.removeAll { $0 == Reminder.dayKey(Date()) }
            }
            r.anchorDue = Date().addingTimeInterval(TimeInterval(r.snoozeMinutes * 60))
        }
    }

    func undoDone(id: UUID) {
        update(id) { r in
            r.history.removeAll { $0 == Reminder.dayKey(Date()) }
            r.doneDay = nil
            r.anchorDue = nil
        }
    }

    func save(_ reminder: Reminder) {
        if let index = reminders.firstIndex(where: { $0.id == reminder.id }) {
            reminders[index] = reminder
        } else {
            reminders.append(reminder)
        }
        persistAndReschedule()
    }

    func delete(id: UUID) {
        reminders.removeAll { $0.id == id }
        persistAndReschedule()
    }

    func setEnabled(id: UUID, _ enabled: Bool) {
        update(id) { $0.enabled = enabled }
    }

    private func update(_ id: UUID, _ change: (inout Reminder) -> Void) {
        guard let index = reminders.firstIndex(where: { $0.id == id }) else { return }
        change(&reminders[index])
        persistAndReschedule()
    }

    func finishOnboarding() {
        hasSeenOnboarding = true
        defaults.set(true, forKey: onboardingKey)
    }

    func refresh() {
        now = Date()
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                self?.authorizationStatus = settings.authorizationStatus
            }
        }
        NotificationScheduler.reschedule(reminders: reminders, now: now)
    }

    func requestAuthorization(completion: @escaping (Bool) -> Void = { _ in }) {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
                DispatchQueue.main.async {
                    self?.refresh()
                    completion(granted)
                }
            }
    }

    private func persistAndReschedule() {
        now = Date()
        if let data = try? JSONEncoder().encode(reminders) {
            defaults.set(data, forKey: remindersKey)
        }
        NotificationScheduler.reschedule(reminders: reminders, now: now)
    }

    private func clearBadgeIfAllDone() {
        let anyWaiting = reminders.contains { status(of: $0) == .waiting }
        if !anyWaiting {
            UNUserNotificationCenter.current().setBadgeCount(0)
        }
    }
}
