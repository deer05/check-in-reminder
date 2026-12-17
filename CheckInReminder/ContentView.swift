import SwiftUI
import UserNotifications

private let dateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = "M月d日 EEEE HH:mm"
    return f
}()

struct ContentView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var showOnboarding = false
    @State private var addingReminder = false
    @State private var testMessage: String?

    var body: some View {
        NavigationStack {
            List {
                if store.authorizationStatus == .notDetermined || store.authorizationStatus == .denied {
                    Section { permissionBanner }
                }

                Section {
                    ForEach(store.reminders) { reminder in
                        NavigationLink {
                            ReminderDetailView(reminderID: reminder.id)
                        } label: {
                            row(for: reminder)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                store.delete(id: reminder.id)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("点任意一条进去确认。提醒加得越多，每条能提前排好的催促次数越少，因为系统总共只留 64 条待发通知；不过每条提醒的下一次我都会保住，打开 App 或点一次按钮，队列就会重新排满。")
                }

                Section {
                    Button {
                        addingReminder = true
                    } label: {
                        Label("加一条提醒", systemImage: "plus.circle.fill")
                    }
                    Button("一分钟后发一条测试通知") { sendTest() }
                    if let testMessage {
                        Text(testMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("我的提醒")
            .sheet(isPresented: $addingReminder) {
                ReminderEditorView(reminder: Reminder(name: ""), isNew: true)
                    .environmentObject(store)
            }
            .sheet(item: openedReminder) { reminder in
                NavigationStack {
                    ReminderDetailView(reminderID: reminder.id)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("关闭") { store.reminderToOpen = nil }
                            }
                        }
                }
                .environmentObject(store)
            }
            .sheet(isPresented: $showOnboarding) {
                OnboardingView { showOnboarding = false }
                    .environmentObject(store)
                    .interactiveDismissDisabled()
            }
        }
        .onAppear {
            store.refresh()
            if !store.hasSeenOnboarding { showOnboarding = true }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { store.refresh() }
        }
    }

    /// 点通知进来时要直达的那条提醒。
    private var openedReminder: Binding<Reminder?> {
        Binding(
            get: { store.reminderToOpen.flatMap { store.reminder(id: $0) } },
            set: { store.reminderToOpen = $0?.id }
        )
    }

    private func sendTest() {
        if store.authorizationStatus == .notDetermined {
            store.requestAuthorization { granted in
                if granted {
                    NotificationScheduler.scheduleTestNotification()
                    testMessage = "排好了，大约一分钟后到。可以把 App 切到后台看横幅。"
                } else {
                    testMessage = "通知权限没开，测试通知发不出来。"
                }
            }
        } else if store.authorizationStatus == .denied {
            testMessage = "通知权限关着，先去系统设置里打开。"
        } else {
            NotificationScheduler.scheduleTestNotification()
            testMessage = "排好了，大约一分钟后到。可以把 App 切到后台看横幅。"
        }
    }

    @ViewBuilder
    private var permissionBanner: some View {
        if store.authorizationStatus == .denied {
            VStack(alignment: .leading, spacing: 10) {
                Text("通知权限关着，我提醒不了你").font(.headline)
                Text("去系统设置里把这个 App 的通知打开，顺便确认横幅、声音都开着。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("打开系统设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent).tint(.red)
            }
            .padding(.vertical, 6)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("先允许通知，我才能提醒你").font(.headline)
                Button("允许通知") { store.requestAuthorization() }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 6)
        }
    }

    private func row(for reminder: Reminder) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon(for: reminder))
                .font(.title2)
                .foregroundStyle(color(for: reminder))
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(reminder.name).font(.headline)
                    if reminder.streak > 0 {
                        Label("\(reminder.streak) 天", systemImage: "flame.fill")
                            .font(.caption.bold())
                            .foregroundStyle(.orange)
                    }
                }
                Text(subtitle(for: reminder))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(reminder.timeText)
                .font(.headline.monospacedDigit())
                .foregroundStyle(reminder.enabled ? .primary : .secondary)
        }
        .padding(.vertical, 6)
        .opacity(reminder.enabled ? 1 : 0.5)
    }

    private func subtitle(for reminder: Reminder) -> String {
        switch store.status(of: reminder) {
        case .disabled: return "关着 · \(reminder.weekdayText)"
        case .done: return "今天完成了 · \(reminder.weekdayText)"
        case .notToday: return "今天不用 · \(reminder.weekdayText)"
        case .beforeStart, .waiting:
            if let next = store.nextDate(of: reminder) {
                let prefix = store.status(of: reminder) == .waiting ? "等你确认" : "还没到时间"
                return "\(prefix) · 下一次 \(dateFormatter.string(from: next))"
            }
            return reminder.weekdayText
        }
    }

    private func icon(for reminder: Reminder) -> String {
        switch store.status(of: reminder) {
        case .disabled: return "bell.slash"
        case .done: return "checkmark.circle.fill"
        case .notToday: return "moon.zzz"
        case .beforeStart: return "clock"
        case .waiting: return "bell.badge.fill"
        }
    }

    private func color(for reminder: Reminder) -> Color {
        switch store.status(of: reminder) {
        case .disabled, .notToday: return .gray
        case .done: return .green
        case .beforeStart: return .blue
        case .waiting: return .orange
        }
    }
}

// MARK: - 一条提醒的确认界面

struct ReminderDetailView: View {
    @EnvironmentObject private var store: ReminderStore
    let reminderID: UUID
    @State private var editing = false
    @State private var justDone = false

    var body: some View {
        Group {
            if let reminder = store.reminder(id: reminderID) {
                content(reminder)
            } else {
                Text("这条提醒已经删掉了。")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func content(_ reminder: Reminder) -> some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 10) {
                    Image(systemName: store.status(of: reminder) == .done ? "checkmark.circle.fill" : "bell.badge.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(store.status(of: reminder) == .done ? Color.green : Color.orange)
                    Text(headline(reminder))
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                    Text(detail(reminder))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if reminder.streak > 0 {
                        Label("已经连续 \(reminder.streak) 天", systemImage: "flame.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 20))

                if justDone && reminder.isDoneToday {
                    Text(reminder.streak > 1
                         ? "漂亮，今天完成了，连胜 \(reminder.streak) 天。到下一次我再来找你。"
                         : "漂亮，今天完成了。到下一次我再来找你。")
                        .font(.subheadline.bold())
                        .foregroundStyle(.green)
                        .multilineTextAlignment(.center)
                }

                if reminder.isDoneToday {
                    Button("点错了，撤销今天的完成") {
                        store.undoDone(id: reminder.id)
                        justDone = false
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 14) {
                        Button {
                            withAnimation(.spring()) {
                                store.markDone(id: reminder.id)
                                justDone = true
                            }
                        } label: {
                            Label(reminder.doneButtonTitle, systemImage: "checkmark")
                                .font(.title3.bold())
                                .frame(maxWidth: .infinity, minHeight: 56)
                        }
                        .buttonStyle(.borderedProminent).tint(.green)

                        Button {
                            store.markNotYet(id: reminder.id)
                        } label: {
                            Label("\(reminder.notYetButtonTitle)，\(reminder.snoozeMinutes) 分钟后再提醒我",
                                  systemImage: "clock.arrow.circlepath")
                                .font(.title3.bold())
                                .frame(maxWidth: .infinity, minHeight: 56)
                        }
                        .buttonStyle(.borderedProminent).tint(.orange)
                    }
                }
            }
            .padding()
        }
        .navigationTitle(reminder.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("编辑") { editing = true }
            }
        }
        .sheet(isPresented: $editing) {
            ReminderEditorView(reminder: reminder, isNew: false)
                .environmentObject(store)
        }
    }

    private func headline(_ reminder: Reminder) -> String {
        switch store.status(of: reminder) {
        case .disabled: return "这条提醒关着"
        case .done: return "今天完成了"
        case .notToday: return "今天不用管它"
        case .beforeStart: return "还没到时间"
        case .waiting: return "\(reminder.name)，完成了吗？"
        }
    }

    private func detail(_ reminder: Reminder) -> String {
        if !reminder.enabled { return "编辑里可以重新打开。" }
        if let next = store.nextDate(of: reminder) {
            return "\(reminder.weekdayText) \(reminder.timeText) · 下一次提醒：\(dateFormatter.string(from: next))"
        }
        return "\(reminder.weekdayText) \(reminder.timeText)"
    }
}

// MARK: - 新增 / 编辑

struct ReminderEditorView: View {
    @EnvironmentObject private var store: ReminderStore
    @Environment(\.dismiss) private var dismiss
    @State var reminder: Reminder
    let isNew: Bool
    @State private var confirmingDelete = false

    private var startTime: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: reminder.startHour,
                                      minute: reminder.startMinute,
                                      second: 0, of: Date()) ?? Date()
            },
            set: { value in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
                reminder.startHour = parts.hour ?? 12
                reminder.startMinute = parts.minute ?? 20
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("这条提醒叫什么") {
                    TextField("比如：打卡、吃药、喝水", text: $reminder.name)
                }

                Section("什么时候开始提醒") {
                    DatePicker("开始时间", selection: startTime,
                               displayedComponents: .hourAndMinute)
                    weekdayPicker
                }

                Section {
                    Stepper("点「还没」后 \(reminder.snoozeMinutes) 分钟再提醒",
                            value: $reminder.snoozeMinutes, in: 1...120)
                    Stepper("等你选择 \(reminder.waitMinutes) 分钟",
                            value: $reminder.waitMinutes, in: 0...60)
                } header: {
                    Text("催多勤")
                } footer: {
                    Text("一条提醒发出后，\(reminder.waitMinutes) 分钟内没做选择，就再隔 \(reminder.snoozeMinutes) 分钟继续催，直到你确认完成。")
                }

                Section("两个按钮写什么") {
                    TextField("完成了的按钮", text: $reminder.doneButtonTitle)
                    TextField("还没的按钮", text: $reminder.notYetButtonTitle)
                }

                Section {
                    Toggle("开启这条提醒", isOn: $reminder.enabled)
                }

                if !isNew {
                    Section {
                        Button("删除这条提醒", role: .destructive) {
                            confirmingDelete = true
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "加一条提醒" : "编辑提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        var r = reminder
                        r.name = r.name.trimmingCharacters(in: .whitespaces)
                        if r.name.isEmpty { r.name = "提醒" }
                        if r.weekdays.isEmpty { r.weekdays = [1, 2, 3, 4, 5, 6, 7] }
                        if r.doneButtonTitle.isEmpty { r.doneButtonTitle = "已完成" }
                        if r.notYetButtonTitle.isEmpty { r.notYetButtonTitle = "还没" }
                        store.save(r)
                        dismiss()
                    }
                    .bold()
                }
            }
            .confirmationDialog("删掉「\(reminder.name)」？连续天数也会一起没了。",
                                isPresented: $confirmingDelete,
                                titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    store.delete(id: reminder.id)
                    dismiss()
                }
                Button("先不删", role: .cancel) {}
            }
        }
    }

    private var weekdayPicker: some View {
        let days: [(Int, String)] = [(2, "一"), (3, "二"), (4, "三"), (5, "四"),
                                     (6, "五"), (7, "六"), (1, "日")]
        return HStack(spacing: 6) {
            ForEach(days, id: \.0) { day in
                let selected = reminder.weekdays.contains(day.0)
                Button {
                    if selected {
                        if reminder.weekdays.count > 1 {
                            reminder.weekdays.removeAll { $0 == day.0 }
                        }
                    } else {
                        reminder.weekdays.append(day.0)
                    }
                } label: {
                    Text(day.1)
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(selected ? Color.green : Color.secondary.opacity(0.15),
                                    in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 第一次打开的引导

struct OnboardingView: View {
    @EnvironmentObject private var store: ReminderStore
    @State private var step = 0
    @State private var testSent = false
    let onFinish: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: step == 0 ? "bell.badge.fill"
                  : (step == 1 ? "bell.and.waves.left.and.right.fill" : "paperplane.fill"))
                .font(.system(size: 64))
                .foregroundStyle(.green)
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(detail)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                switch step {
                case 0:
                    withAnimation { step = 1 }
                case 1:
                    store.requestAuthorization { _ in withAnimation { step = 2 } }
                default:
                    if testSent {
                        finish()
                    } else {
                        NotificationScheduler.scheduleTestNotification()
                        testSent = true
                    }
                }
            } label: {
                Text(step == 0 ? "好，开始吧"
                     : (step == 1 ? "允许通知" : (testSent ? "完成" : "发一条测试通知")))
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent).tint(.green)

            if step == 2 {
                Button("跳过测试，直接开始") { finish() }
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(28)
    }

    private var title: String {
        switch step {
        case 0: return "每天 12:20，我来提醒你打卡"
        case 1: return "先允许我发通知"
        default: return "最后试一条，确认你收得到"
        }
    }

    private var detail: String {
        switch step {
        case 0:
            return "你那条 12:20 的打卡提醒我已经建好了，不用设置。到点你会收到通知，点开我选「已打卡」今天就安静了；选「未打卡」5 分钟后我再来；完全不理我，我也会隔一会儿继续催。以后想加吃药、喝水之类的提醒，在主页点「加一条提醒」就行。没网络照样工作。"
        case 1:
            return "下一步系统会问你允不允许通知，点「允许」就好。通知都在手机本地排好，不会把任何数据发出去。"
        default:
            return testSent
                ? "测试通知大约一分钟后到。你可以先把我切到后台，看看横幅和声音对不对。没收到的话，检查一下手机的静音和专注模式。"
                : "我会排一条一分钟后的测试通知，你亲眼确认横幅和声音都没问题，咱们再正式开始。"
        }
    }

    private func finish() {
        store.finishOnboarding()
        store.refresh()
        onFinish()
    }
}
