import Foundation
import AVFoundation
import Combine

struct EBTrack: Codable, Identifiable {
    var id = UUID()
    var title: String
    var filename: String
    var cover: String?
}
@MainActor final class EBMusic: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = EBMusic()
    @Published private(set) var tracks: [EBTrack] = []
    @Published private(set) var selected: UUID?
    @Published private(set) var playing = false
    @Published var repeating = false
    @Published var volume = 0.4 { didSet { player?.volume=Float(volume) } }
    var time = 0.0
    @Published private(set) var duration = 0.0
    @Published var issue: String?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var interruptedByVoice = false
    let folder: URL
    var current: EBTrack? { tracks.first{$0.id==selected} }
    override init() {
        folder=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("EmptyBox/Music",isDirectory:true)
        super.init()
        tracks=(try? JSONDecoder().decode([EBTrack].self,from:Data(contentsOf:folder.appendingPathComponent("playlist.json")))) ?? []
        let center=NotificationCenter.default
        for event in [AVAudioSession.interruptionNotification,AVAudioSession.routeChangeNotification] {
            observers.append(center.addObserver(forName:event,object:nil,queue:.main){[weak self] note in
                if event == AVAudioSession.routeChangeNotification,
                   (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) != AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { return }
                Task{@MainActor in self?.pause();self?.interruptedByVoice=false}
            })
        }
    }
    func importTracks(_ urls: [URL]) async {
        for url in urls {
            let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}}
            do {
                let ext=url.pathExtension.lowercased()
                guard ["mp3","m4a","wav","aac","aiff","caf"].contains(ext) else { throw AppError.message("请选择MP3、M4A、WAV或AAC音频。") }
                let size=(try url.resourceValues(forKeys:[.fileSizeKey])).fileSize ?? 0
                guard size<=100*1_024*1_024,tracks.count<200 else { throw AppError.message("每首不超过100MB，歌单最多200首。") }
                let target=folder.appendingPathComponent(UUID().uuidString+"."+ext)
                try await Task.detached(priority:.utility) {try FileManager.default.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true);try FileManager.default.copyItem(at:url,to:target)}.value
                guard (try? AVAudioPlayer(contentsOf:target)) != nil else { try? FileManager.default.removeItem(at:target);throw AppError.message("这首音频无法解码。") }
                tracks.append(EBTrack(title:url.deletingPathExtension().lastPathComponent,filename:target.lastPathComponent))
                try persist()
            } catch { issue=error.localizedDescription }
        }
    }
    func setCover(_ data:Data) throws {
        guard let id=selected,let i=tracks.firstIndex(where:{$0.id==id})else{return}
        let image=try MediaLibrary.saveImage(data);tracks[i].cover=image.path;try persist()
    }
    private func persist() throws {try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true);try JSONEncoder().encode(tracks).write(to:folder.appendingPathComponent("playlist.json"),options:.atomic)}
    func select(_ track: EBTrack) {
        stop()
        do {
            let p=try AVAudioPlayer(contentsOf:folder.appendingPathComponent(track.filename));p.delegate=self;p.volume=Float(volume);p.prepareToPlay()
            player=p;selected=track.id;duration=p.duration;time=0;resume()
        } catch{issue="歌曲文件缺失或无法播放，请重新导入。"}
    }
    func toggle(){if playing{pause()}else if player != nil{resume()}else if let first=tracks.first{select(first)}}
    func resume(){
        do {try AVAudioSession.sharedInstance().setCategory(.playback,mode:.default);try AVAudioSession.sharedInstance().setActive(true);playing=player?.play() == true
            timer?.invalidate();timer=Timer.scheduledTimer(withTimeInterval:0.5,repeats:true){[weak self] _ in Task{@MainActor in self?.time=self?.player?.currentTime ?? 0}}
        }catch{issue="音频设备暂时不可用。"}
    }
    func pause(){player?.pause();playing=false;timer?.invalidate();timer=nil}
    func stop(){pause();player?.stop();player=nil;time=0;interruptedByVoice=false}
    func seek(_ at:Double){player?.currentTime=max(0,min(at,duration));time=at}
    func next(_ delta:Int=1){guard !tracks.isEmpty else{return};let index=tracks.firstIndex{$0.id==selected} ?? 0;select(tracks[(index+delta+tracks.count)%tracks.count])}
    func remove(_ id:UUID){guard let track=tracks.first(where:{$0.id==id})else{return};if selected==id{stop();selected=nil};tracks.removeAll{$0.id==id};try? FileManager.default.removeItem(at:folder.appendingPathComponent(track.filename));try? persist()}
    func pauseForVoice(){if playing{interruptedByVoice=true;pause()}}
    func resumeAfterVoice(){guard interruptedByVoice else{return};interruptedByVoice=false;resume()}
    func fadeAndStop() async {let old=volume;for i in stride(from:10,through:0,by:-1){player?.volume=Float(old)*Float(i)/10;try? await Task.sleep(nanoseconds:150_000_000)};stop();volume=old}
    nonisolated func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool){Task{@MainActor in if self.repeating,let track=self.current{self.select(track)}else{self.next()}}}
}

