import SwiftUI
import AppKit

enum LimitScale {
    static let stops=[15,20,30,45,50,100,200,500,1000,5000,8000,10000,16000,20000,32000,50000,200000]
    static let last=stops.count-1
    static func position(_ kb:Double)->Double {
        guard let j=stops.firstIndex(where:{Double($0)>=kb}) else{return 1}
        if j==0{return 0}
        return (Double(j-1)+(kb-Double(stops[j-1]))/Double(stops[j]-stops[j-1]))/Double(last)
    }
    static func resolve(_ x:Double,width:Double,latch:Int?)->(Int,Int?){
        let step=width/Double(last)
        let t=max(0,min(Double(last),x/step))
        let i=Int(t.rounded())
        if abs(t-Double(i))*step <= min(step*(latch==i ? 0.42:0.26),latch==i ? 7:4) {
            return (stops[i],i)
        }
        let j=Int(t)
        let kb=Double(stops[j])+(t-Double(j))*Double(stops[j+1]-stops[j])
        return (Int(kb.rounded()),nil)
    }
}
struct LimitSlider:View {
    @Binding var settings:Constraints
    @Environment(\.accessibilityReduceMotion) var reduced
    @Environment(\.isEnabled) var enabled
    @LocalState private var tracking=false
    @LocalState private var latch:Int?
    @LocalState private var hover=false
    @FocusState private var focused:Bool
    private var kb:Double {Double(settings.limit ?? 0)/1000}
    private var phase:Double {LimitScale.position(kb)}
    private func move(_ up:Bool) {
        let stops=LimitScale.stops
        guard enabled else{return}
        if let k=up ? stops.first(where:{Double($0)>kb}):stops.last(where:{Double($0)<kb}) {settings.pick(k)}
    }
    private func drag(_ x:Double,_ width:Double){
        guard enabled else{return}
        let (value,at)=LimitScale.resolve(x-12,width:width,latch:latch)
        if tracking,at != nil,at != latch {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment,performanceTime:.now)
        }
        latch=at;tracking=true
        if settings.limit != value*1000{settings.pick(value)}
    }
    var body:some View{
        GeometryReader{g in
            let w=max(1,g.size.width-24)
            let x=w*phase
            ZStack(alignment:.topLeading){
                Capsule().fill(.primary.opacity(0.15)).frame(width:w,height:4).offset(x:12,y:14.5)
                Capsule().fill(Color.accentColor).frame(width:x,height:4).offset(x:12,y:14.5)
                Circle().fill(.white.gradient)
                    .overlay(Circle().strokeBorder(.black.opacity(0.13),lineWidth:0.6))
                    .overlay(Circle().stroke(Color.accentColor.opacity(focused ? 0.65:0),lineWidth:2.5).padding(-2))
                    .shadow(color:.black.opacity(0.20),radius:2,y:1)
                    .frame(width:21,height:21)
                    .scaleEffect(reduced ? 1:tracking ? 1.14:hover ? 1.06:1)
                    .animation(reduced ? nil:.snappy(duration:0.20),value:tracking)
                    .animation(reduced ? nil:.smooth(duration:0.18),value:hover)
                    .offset(x:x+1.5,y:6)
                HStack(spacing:0) {
                    Text("15 KB")
                    Spacer()
                    Text("200 MB")
                }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .frame(width:g.size.width).offset(y:31)
            }.frame(width:g.size.width,height:48,alignment:.topLeading)
            .animation(reduced || tracking ? nil:.snappy(duration:0.26,extraBounce:0.025),value:phase)
            .contentShape(Rectangle()).onHover{hover=$0}
            .gesture(DragGesture(minimumDistance:0).onChanged{value in drag(value.location.x,w)}
                .onEnded{value in drag(value.location.x,w);tracking=false;latch=nil})
        }.frame(height:48).opacity(enabled ? 1:0.5)
        .focusable(enabled).focused($focused).focusEffectDisabled().onMoveCommand{direction in
            if direction == .left || direction == .down {move(false)}
            if direction == .right || direction == .up {move(true)}
        }
        .accessibilityElement(children:.ignore).accessibilityLabel("单张文件上限")
        .accessibilityValue(settings.size+" "+settings.unit)
        .accessibilityAdjustableAction{move($0 == .increment)}
        .help("拖动时自动吸附到常用档位，也可用方向键逐档调整")
    }
}
