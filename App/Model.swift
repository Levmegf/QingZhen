import SwiftUI
import AppKit

func bytes(_ n:Int)->String {
    if n<1000 {return "\(n) B"}
    if n<1000000{return String(format:"%.1f KB",Double(n)/1000)}
    if n<1000000000{return String(format:"%.2f MB",Double(n)/1e6)}
    return String(format:"%.2f GB",Double(n)/1e9)
}
struct Photo: Identifiable {
    let id:String,name:String,rel:String,size:Int,file:URL
    var pixels:CGSize = .zero
    var data:Obj=[:]
    var selected=false
    var kind:String {data["kind"] as? String ?? ""}
    var output:Int? {data["bytes"] as? Int}
    var progress:Int {kind.isEmpty ? data["percent"] as? Int ?? 0 : 100}
    var status:String {
        switch kind {
        case "copy":return "原样保留"
        case "edited":return "已调整"
        case "lossless":return "无损优化"
        case "lossy":return "有损压缩"
        case "error":return data["category"] as? String ?? "未通过"
        case "stop":return "已停止"
        default:return data["stage"] as? String ?? "待处理"
        }
    }
    var symbol:String {
        switch kind {
        case "copy":return "checkmark.circle"
        case "edited":return "crop"
        case "lossless":return "checkmark.circle.fill"
        case "lossy":return "arrow.down.right.circle.fill"
        case "error":return "exclamationmark.circle.fill"
        case "stop":return "stop.circle"
        default:return "clock"
        }
    }
    var color:Color{
        switch kind {
        case "edited":return .accentColor
        case "copy","lossless":return .green
        case "lossy":return .accentColor
        case "error":return .red
        default:return .secondary
        }
    }
    var dimensions:String{
        if let w=data["width"] as? Int,let h=data["height"] as? Int{return "\(w) × \(h)"}
        return file.pathExtension.uppercased()
    }
    var reason:String?{data["reason"] as? String}
}
struct Detail:Identifiable{
    let photo:Photo
    let result:URL?
    var id:String{photo.id}
}
enum CompressionMode:Int,CaseIterable {
    case automatic,manual,lossless
    var label:String {
        switch self {
        case .automatic:return "自动识别"
        case .manual:return "手动限容"
        case .lossless:return "无损优化"
        }
    }
    var key:String {
        switch self {
        case .automatic:return "automatic"
        case .manual:return "manual"
        case .lossless:return "lossless"
        }
    }
}

enum AutoTier:Int,CaseIterable {
    case ten=10,five=5,one=1,original=0
    static let mb=1_000_000
    static func forSize(_ bytes:Int)->AutoTier{
        // Compare raw file bytes, never the rounded display string.
        if bytes>=ten.cap{return .ten}
        if bytes>=five.cap{return .five}
        if bytes>=one.cap{return .one}
        return .original
    }
    var cap:Int{max(rawValue,1)*Self.mb}
    var range:String{
        switch self {
        case .ten:return "10 MB 及以上"
        case .five:return "5 至不足 10 MB"
        case .one:return "1 至不足 5 MB"
        case .original:return "小于 1 MB"
        }
    }
    var label:String{self == .original ? "原样保留":"\(rawValue) MB"}
    static func preview(_ size:Int)->String {
        let tier=forSize(size)
        return size<=tier.cap ? "原样保留":"≤ "+tier.label
    }
}
struct Constraints:Equatable {
    var mode:CompressionMode = .automatic
    var fullSearch=false
    var reuse=true
    var sampleGuard=false
    var canReuse:Bool{reuse && !fullSearch && mode != .lossless && (mode == .automatic || byBand || (low ?? 0)==0)}
    var grouped=false
    var bands=SizeBand.saved ?? SizeBand.standard
    var byBand:Bool{mode == .manual && grouped}
    func band(for size:Int)->SizeBand?{bands.first{$0.matches(size)}}
    func planned(_ p:Photo,adjusted:Bool)->String?{
        if mode == .lossless{return nil}
        if byBand && band(for:p.size)==nil{return adjusted ? "仅调整":"原样保留"}
        guard let cap=mode == .automatic ? AutoTier.forSize(p.size).cap:byBand ? band(for:p.size)?.cap:limit else{return nil}
        if !adjusted && p.size<=cap-(mode == .manual && !grouped && strict ? 1:0){return "原样保留"}
        let suffix=cap%1000000==0 ? String(cap/1000000)+" MB":cap%1000==0 ? String(cap/1000)+" KB":String(cap)+" B"
        return (mode == .manual && !grouped && strict ? "< ":"≤ ")+suffix
    }
    var size="500",unit="KB",minimum="",width="",height="",strict=false
    var extras:Bool {strict || !minimum.isEmpty || !width.isEmpty || !height.isEmpty}
    func integer(_ value:String,_ factor:Double)->Int? {
        let trimmed=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !trimmed.isEmpty,trimmed.allSatisfy({"0123456789.".contains($0)}),let n=Double(trimmed) else{return nil}
        let v=n*factor
        guard v>=0,v<=1e10,abs(v-v.rounded())<0.000001 else{return nil}
        return Int(v.rounded())
    }
    var limit:Int?{integer(size,unit=="MB" ? 1e6:unit=="KB" ? 1000:1)}
    var low:Int?{minimum.isEmpty ? 0:integer(minimum,1000)}
    var w:Int?{width.isEmpty ? 0:integer(width,1)}
    var h:Int?{height.isEmpty ? 0:integer(height,1)}
    var validation:String? {
        if mode != .manual{return nil}
        if grouped{return SizeBand.validate(bands)}
        guard let n=limit, n>(strict ? 1:0) else{return "请填写有效的文件上限。"}
        guard let low=low,low<=n-(strict ? 1:0) else{return "请检查下限是否超过上限。"}
        if !width.isEmpty || !height.isEmpty {
            guard let w=w,let h=h,w>0,h>0,w<=65000000,h<=65000000 else{return "请同时填写有效的宽度和高度。"}
        }
        return nil
    }
    var config:Obj{
        if byBand{return ["mode":"bands","bands":bands.map(\.object)]}
        if mode == .automatic{return ["mode":mode.key]}
        if mode == .lossless{return ["mode":mode.key,"cap":0]}
        return ["mode":mode.key,"cap":(limit ?? 0)-(strict ? 1:0),"min":low ?? 0,"w":w ?? 0,"h":h ?? 0]
    }
    mutating func pick(_ k:Int){
        unit=k>=1000 ? "MB":"KB"
        size=k<1000 ? String(k) : k%1000==0 ? String(k/1000):String(Double(k)/1000)
    }
}
struct Summary {
    var ready=0,done=0,total=0,saved=0,selected=0,errors=0,lossy=0
    var counts=[AutoTier:Int]()
    var toCompress=0,reused=0,active=0,groupedCount=0
    var progress:Double=0
    init(_ rows:[Photo]){
        for row in rows{
            let tier=AutoTier.forSize(row.size)
            counts[tier,default:0]+=1
            if row.size>tier.cap{toCompress+=1}
            total+=row.size;progress+=Double(row.progress)
            if !row.kind.isEmpty{done+=1}
            if row.kind=="error"{errors+=1}
            if row.kind.isEmpty && row.progress>0 && row.status != "等待相似方案"{active+=1}
            if row.output != nil && row.data["matchMode"] as? String == "filename"{groupedCount+=1}
            if row.output != nil && row.data["reused"] as? Bool == true{reused+=1}
            if let b=row.output{
                ready+=1
                if row.selected {
                    selected+=1;saved+=row.size-b
                    if row.kind=="lossy"{lossy+=1}
                }
            }
        }
        progress/=Double(max(1,rows.count)*100)
    }
}
final class Model:ObservableObject {
    weak var controller:Controller?
    @Published var rows=[Photo]()
    @Published var settings=Constraints()
    @Published var grid=false
    @Published var inspector=true
    @Published var advanced=false
    @Published var showTiers=false
    @Published var showBands=false
    @Published var framing:EditTarget?
    @Published var stashed=CropDrafts()
    @Published var frames=[String:Framing]()
    var processedFrames=[String:Framing]()
    var activeFrames:[String:Framing]{settings.mode == .lossless ? [:]:frames}
    func apply(_ edit:Framing,to targets:[Photo]){
        var updates=frames
        for p in targets{
            if let plan=edit.plan(p.pixels),plan.changed{updates[p.id]=edit}
            else{updates.removeValue(forKey:p.id)}
        }
        frames=updates
    }
    func pending(_ p:Photo)->PixelPlan?{
        guard settings.mode != .lossless else{return nil}
        return frames[p.id]?.plan(p.pixels)
    }
    @Published var help=false
    @Published var askClear=false
    @Published var askSave=false
    @Published var askRerun=false
    @Published var busy=false
    @Published var reading=false
    @Published var saving=false
    @Published var finished=false
    @Published var paused=false
    @Published var exported=false
    @Published var detail:Detail?
    @Published var toast:String?
    @Published var errorMessage:String?
    var messageID=0
    var positions=[String:Int]()
    var processed:Constraints?
    var changed:Bool{finished && (activeFrames != processedFrames || settings.mode != processed?.mode || (settings.mode == .automatic && (settings.fullSearch != processed?.fullSearch || settings.canReuse != processed?.canReuse || settings.sampleGuard != processed?.sampleGuard)) || (settings.mode == .manual && settings != processed))}
    var locked:Bool{busy || reading || saving}
    var stats:Summary{Summary(rows)}
    func notify(_ message:String){
        messageID+=1;let id=messageID;toast=message
        DispatchQueue.main.asyncAfter(deadline:.now()+3.6){if self.messageID==id{self.toast=nil}}
    }
    func indexRows(){positions=Dictionary(uniqueKeysWithValues:rows.enumerated().map{($0.element.id,$0.offset)})}
    func receive(_ event:String,_ payload:Any){
        switch event{
        case "reading":reading=true
        case "added":
            reading=false
            guard let obj=payload as? Obj,let list=obj["items"] as? [Obj] else{return}
            var added=[Photo]()
            for row in list{
                guard let id=row["id"] as? String,let item=controller?.preview.photos[id] else{continue}
                added.append(Photo(id:id,name:item.url.lastPathComponent,rel:item.rel,size:item.bytes,file:item.url,pixels:item.pixels))
            }
            if !added.isEmpty{rows.append(contentsOf:added);indexRows()}
            if let n=obj["skipped"] as? Int,n>0{notify("已跳过 \(n) 个重复或不支持的文件")}
            else if list.isEmpty{notify("请添加 JPG、PNG、HEIC、HEIF 或 WebP 照片")}
        case "paused":paused=payload as? Bool ?? false
        case "rows":
            guard let updates=payload as? [String:Obj] else{return}
            var next=rows
            for (id,row) in updates {
                guard let idx=positions[id] else{continue}
                next[idx].data=row
                if next[idx].output != nil {next[idx].selected=true}
            }
            rows=next
        case "done":
            busy=false;finished=true;paused=false
            let state=payload as? String
            for i in rows.indices where rows[i].kind.isEmpty{
                rows[i].data=state=="stopped" ? ["kind":"stop"]:["kind":"error","reason":"处理进程提前结束，请检查原图后重试。"]
            }
            if state=="stopped"{notify("已停止。完成的照片仍可导出。")}
            if state=="failed"{notify("部分文件未能完成，请重试。")}
        case "saving":saving=true
        case "saved":
            saving=false
            if let obj=payload as? Obj,let count=obj["count"] as? Int,let failed=obj["failed"] as? Int{
                exported=failed==0 && !rows.contains(where:{$0.output != nil && !$0.selected})
                notify("已导出 \(count) 张照片"+(failed>0 ? "，\(failed) 张失败，请查看导出报告。":""))
            }
        case "notice","saveError":saving=false;notify(payload as? String ?? "操作未完成")
        default:break
        }
    }
    func show(_ p:Photo){
        if let reason=p.reason {
            errorMessage=p.name+"\n"+reason+((p.data["losslessSize"] as? Int).map{"\n无损优化后仍需 "+bytes($0)} ?? "")
        }else if p.output != nil || p.kind.isEmpty || p.kind=="stop" {
            detail=Detail(photo:p,result:p.output==nil ? nil:controller?.preview.folder?.appendingPathComponent(p.id))
        }
    }
    func drop(_ ids:[String]){
        guard !locked else{return}
        for id in ids{stashed.values[id]=nil;frames.removeValue(forKey:id);processedFrames.removeValue(forKey:id)}
        let set=Set(ids);rows.removeAll{set.contains($0.id)}
        if rows.isEmpty{finished=false;exported=false;processed=nil}
        indexRows();controller?.discard(ids)
    }
    func select(_ id:String,_ checked:Bool){
        if let index=positions[id],rows[index].output != nil{rows[index].selected=checked}
    }
    func selectAll(_ checked:Bool){
        for i in rows.indices where rows[i].output != nil{rows[i].selected=checked}
    }
    func requestRun(){
        guard !locked else{return}
        if rows.isEmpty{controller?.openPics();return}
        if let msg=settings.validation{notify(msg);return}
        if stats.ready>0 && !exported{askRerun=true}else{run()}
    }
    func run(){
        guard !locked,!rows.isEmpty,settings.validation==nil else{return}
        busy=true;finished=false;exported=false;paused=false;processed=settings;processedFrames=activeFrames
        for i in rows.indices{rows[i].data=[:];rows[i].selected=false}
        controller?.start(settings,ids:rows.map(\.id))
    }
    func requestSave(){if stats.lossy>0{askSave=true}else{save()}}
    func save(){controller?.save(["ids":rows.filter{$0.selected}.map(\.id)])}
}
