import Foundation
import UserNotifications

/// 排好的一条通知：属于哪条提醒、什么时候发。
struct ScheduledItem: Equatable {
    let reminderID: UUID
    let date: Date
}

/// 通知调度器。
///
/// 重要取舍：iOS 每个 App 最多保留 64 条待发本地通知，这是所有提醒共享的名额，
/// 超出的会被系统直接丢掉。提醒一多，没法让每条都从早催到晚。实际分配办法：
/// 1. 先给每条开着的提醒保住它的「下一次」和下一个提醒日的第一条——再怎么挤，
///    每条提醒至少会响，明天也不会没人提醒；
/// 2. 剩下的名额把所有提醒后续的催促按时间先后填进去，谁先到谁先占；
/// 3. 任何一次交互（打开 App、点按钮、点通知上的操作、改设置）都重新排满，
///    所以日常用下来队列一直是新鲜的。
///
/// 只有默认那条打卡提醒时：12:20 开始每 7 分钟一条，完全不理也能催到
/// 晚上七点半左右，第二天 12:20 的第一条也还在。再加两条同样密的提醒，
/// 每条能预排的催促次数就明显变少——这是系统上限，不是 App 偷懒。
enum NotificationScheduler {
    static let maxPending = 64
    static let notYetActionIdentifier = "NOT_YET"
    static let doneActionIdentifier = "DONE"
    static let reminderIDUserInfoKey = "reminderID"
    private static let reminderIDPrefix = "reminder-"
    static let testIdentifier = "test-notification"

    static func categoryIdentifier(for reminderID: UUID) -> String {
        "REMINDER-\(reminderID.uuidString)"
    }

    // MARK: - 纯调度逻辑（不碰系统通知，方便验证）

    /// 某一条提醒接下来想发的全部时刻，按时间排好，最多 limit 条。
    static func candidates(for reminder: Reminder,
                           now: Date,
                           limit: Int = maxPending,
                           calendar: Calendar = .current) -> [Date] {
        guard reminder.enabled, !reminder.weekdays.isEmpty else { return [] }
        let interval = TimeInterval(max(1, reminder.waitMinutes + reminder.snoozeMinutes) * 60)
        let today = calendar.startOfDay(for: now)

        func startTime(on day: Date) -> Date {
            calendar.date(bySettingHour: reminder.startHour,
                          minute: reminder.startMinute,
                          second: 0,
                          of: day) ?? day
        }
        func nextScheduledDay(after day: Date) -> Date? {
            var d = day
            for _ in 0..<8 {
                guard let n = calendar.date(byAdding: .day, value: 1, to: d) else { return nil }
                d = n
                if reminder.isScheduled(on: d, calendar: calendar) { return d }
            }
            return nil
        }

        var firstDay: Date
        var firstDate: Date
        if reminder.isDoneToday || !reminder.isScheduled(on: today, calendar: calendar) {
            guard let d = nextScheduledDay(after: today) else { return [] }
            firstDay = d
            firstDate = startTime(on: d)
        } else {
            let todayStart = startTime(on: today)
            var anchor = todayStart
            if let due = reminder.anchorDue,
               calendar.isDate(due, inSameDayAs: today),
               due >= todayStart {
                anchor = due
            }
            var candidate = anchor
            while candidate <= now {
                candidate = candidate.addingTimeInterval(interval)
            }
            if calendar.isDate(candidate, inSameDayAs: today) {
                firstDay = today
                firstDate = candidate
            } else {
                guard let d = nextScheduledDay(after: today) else { return [] }
                firstDay = d
                firstDate = startTime(on: d)
            }
        }

        var dates: [Date] = []
        var day: Date? = firstDay
        var dayFirst = firstDate
        var daysWalked = 0
        while let currentDay = day, dates.count < limit, daysWalked < 370 {
            var date = dayFirst
            while calendar.isDate(date, inSameDayAs: currentDay), dates.count < limit {
                if date > now { dates.append(date) }
                date = date.addingTimeInterval(interval)
            }
            daysWalked += 1
            day = nextScheduledDay(after: currentDay)
            if let day { dayFirst = startTime(on: day) }
        }
        return dates
    }

    /// 把 64 个名额分给全部提醒：先保每条的下一次，再按时间填催促。
    static func plan(reminders: [Reminder],
                     now: Date,
                     calendar: Calendar = .current) -> [ScheduledItem] {
        let perReminder: [(Reminder, [Date])] = reminders
            .map { ($0, candidates(for: $0, now: now, limit: 256, calendar: calendar)) }
            .filter { !$0.1.isEmpty }

        // 第一步：每条提醒的下一次，谁也挤不掉。
        // 第二步：每条提醒再保住下一个提醒日的第一条——不然只有一条提醒时，
        // 今天的催促会把 64 个名额吃光，明天 12:20 反而没人提醒。
        // 第三步：剩下的催促混在一起，按时间先后填满。
        var firsts: [ScheduledItem] = []
        var nextDayFirsts: [ScheduledItem] = []
        var rest: [ScheduledItem] = []
        for (reminder, dates) in perReminder {
            firsts.append(ScheduledItem(reminderID: reminder.id, date: dates[0]))
            var protectedNextDay = false
            for date in dates.dropFirst() {
                if !protectedNextDay,
                   !calendar.isDate(date, inSameDayAs: dates[0]) {
                    nextDayFirsts.append(ScheduledItem(reminderID: reminder.id, date: date))
                    protectedNextDay = true
                } else {
                    rest.append(ScheduledItem(reminderID: reminder.id, date: date))
                }
            }
        }
        firsts.sort { $0.date < $1.date }
        if firsts.count >= maxPending {
            return Array(firsts.prefix(maxPending))
        }
        var chosen = firsts
        nextDayFirsts.sort { $0.date < $1.date }
        chosen.append(contentsOf: nextDayFirsts.prefix(maxPending - chosen.count))
        rest.sort { $0.date < $1.date }
        chosen.append(contentsOf: rest.prefix(maxPending - chosen.count))
        return chosen.sorted { $0.date < $1.date }
    }

    // MARK: - 写入系统

    /// 每条提醒一个通知类别，这样长按通知时看到的是它自己的按钮文字。
    static func registerCategories(reminders: [Reminder]) {
        let categories = Set(reminders.map { reminder in
            UNNotificationCategory(
                identifier: categoryIdentifier(for: reminder.id),
                actions: [
                    UNNotificationAction(identifier: notYetActionIdentifier,
                                         title: reminder.notYetButtonTitle,
                                         options: []),
                    UNNotificationAction(identifier: doneActionIdentifier,
                                         title: reminder.doneButtonTitle,
                                         options: []),
                ],
                intentIdentifiers: [],
                options: [])
        })
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }

    /// 按当前状态把队列重新排满。只动自己的提醒通知，不碰测试通知。
    static func reschedule(reminders: [Reminder], now: Date = Date()) {
        registerCategories(reminders: reminders)
        let center = UNUserNotificationCenter.current()
        let items = plan(reminders: reminders, now: now)
        let byID = Dictionary(uniqueKeysWithValues: reminders.map { ($0.id, $0) })
        let calendar = Calendar.current

        center.getPendingNotificationRequests { pending in
            let oldIDs = pending.map(\.identifier).filter { $0.hasPrefix(reminderIDPrefix) }
            center.removePendingNotificationRequests(withIdentifiers: oldIDs)

            for (index, item) in items.enumerated() {
                guard let reminder = byID[item.reminderID] else { continue }
                let content = UNMutableNotificationContent()
                content.title = "\(reminder.name)，完成了吗？"
                content.body = "点开确认一下。还没的话，我过会儿再提醒你。"
                content.sound = .default
                content.categoryIdentifier = categoryIdentifier(for: reminder.id)
                content.threadIdentifier = reminder.id.uuidString
                content.badge = 1
                content.userInfo = [reminderIDUserInfoKey: reminder.id.uuidString]

                let components = calendar.dateComponents(
                    [.year, .month, .day, .hour, .minute, .second], from: item.date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: components,
                                                            repeats: false)
                let request = UNNotificationRequest(
                    identifier: "\(reminderIDPrefix)\(reminder.id.uuidString)-\(index)",
                    content: content,
                    trigger: trigger)
                center.add(request)
            }
        }
    }

    static func scheduleTestNotification(after seconds: TimeInterval = 60) {
        let content = UNMutableNotificationContent()
        content.title = "打卡了吗？（测试）"
        content.body = "这是一条测试通知。正式提醒长这个样子，点开就能确认。"
        content.sound = .default
        // 测试通知故意不带确认按钮，免得手滑改了真实状态。
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds),
                                                        repeats: false)
        let request = UNNotificationRequest(identifier: testIdentifier,
                                            content: content,
                                            trigger: trigger)
        UNUserNotificationCenter.current().add(request)
    }
}
