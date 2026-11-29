import Foundation
import Combine
import UserNotifications

enum EBTimerMode: String, CaseIterable { case sleep="睡前陪伴", focus="专注陪伴" }
@MainActor final class EBCompanionTimer: ObservableObject {
    @Published private(set) var deadline: Date?
    @Published private(set) var remaining = 0.0
    @Published private(set) var completed = false
    @Published private(set) var paused = false
    private var began: Date?
    private var elapsedBefore = 0.0
    private var tick: Timer?
    var now: () -> Date = Date.init
    private var onComplete: ((Double)->Void)?
    var running:Bool{deadline != nil || paused}
    func start(minutes:Int,onComplete:@escaping(Double)->Void){cancel();self.onComplete=onComplete;began=now();remaining=Double(minutes*60);deadline=now().addingTimeInterval(remaining);completed=false;schedule()}
    private func schedule(){tick?.invalidate();tick=Timer.scheduledTimer(withTimeInterval:1,repeats:true){[weak self] _ in Task{@MainActor in self?.update()}}}
    func update(){guard let deadline else{return};remaining=max(0,deadline.timeIntervalSince(now()));if remaining<=0{let duration=elapsedBefore+now().timeIntervalSince(began ?? now());self.deadline=nil;tick?.invalidate();completed=true;onComplete?(duration);onComplete=nil}}
    func togglePause(){if paused{paused=false;began=now();deadline=now().addingTimeInterval(remaining);schedule()}else if deadline != nil{elapsedBefore+=now().timeIntervalSince(began ?? now());update();deadline=nil;paused=true;tick?.invalidate()}}
    func cancel(){tick?.invalidate();tick=nil;deadline=nil;paused=false;remaining=0;elapsedBefore=0;began=nil;onComplete=nil}
}
enum EBNotifications {
    static func schedule(_ reminder:EBReminder) async throws {
        let center=UNUserNotificationCenter.current()
        guard try await center.requestAuthorization(options:[.alert,.sound]) else{throw AppError.message("通知未开启，可到系统设置中允许提醒。")}
        try Task.checkCancellation()
        guard reminder.date>Date() else{throw AppError.message("请选择未来时间。")}
        let content=UNMutableNotificationContent();content.title=reminder.title;content.body=reminder.body;content.sound = .default
        let request=UNNotificationRequest(identifier:"emptybox."+reminder.id.uuidString,content:content,trigger:UNTimeIntervalNotificationTrigger(timeInterval:max(1,reminder.date.timeIntervalSinceNow),repeats:false))
        try await center.add(request)
        if Task.isCancelled { remove(reminder.id);throw CancellationError() }
    }
    static func remove(_ id:UUID){UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:["emptybox."+id.uuidString])}
}

