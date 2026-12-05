import EventKit
import Foundation

/// 读系统日历里接下来 12 小时内的第一件事（不含全天事件）。只读，不改日历，也不往外发。
/// 第一次打开时 macOS 会问你是否允许访问日历。
@MainActor
final class CalendarService {
    private let model: AppModel
    private let store = EKEventStore()
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    init(model: AppModel) {
        self.model = model
    }

    func start() {
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        enableIfNeeded()
    }

    /// 菜单里打开时调用：还没问过就问一次。
    func enableIfNeeded() {
        guard model.calendarEnabled else {
            model.nextEvent = nil
            return
        }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            refresh()
        case .notDetermined:
            store.requestFullAccessToEvents { [weak self] granted, _ in
                Task { @MainActor in
                    if granted { self?.refresh() }
                }
            }
        default:
            model.nextEvent = nil
        }
    }

    func refresh() {
        guard model.calendarEnabled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            model.nextEvent = nil
            return
        }
        let now = Date()
        let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(12 * 3600), calendars: nil)
        let next = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.startDate > now }
            .min { $0.startDate < $1.startDate }
        let event = next.map { UpcomingEvent(id: $0.calendarItemIdentifier + "|\(Int($0.startDate.timeIntervalSince1970))",
                                             title: $0.title ?? "（无标题）", start: $0.startDate) }
        if model.nextEvent != event { model.nextEvent = event }
    }
}
