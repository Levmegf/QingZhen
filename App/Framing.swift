import SwiftUI
import AppKit
import ImageIO

func displayedPixels(_ url:URL)->CGSize{
    guard let source=CGImageSourceCreateWithURL(url as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary),
        let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
        let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int else{return .zero}
    return (props[kCGImagePropertyOrientation] as? Int ?? 1)>=5 ? CGSize(width:h,height:w):CGSize(width:w,height:h)
}
enum OutputMode:String,CaseIterable {
    case keep="保持裁后尺寸",long="长边",short="短边",width="宽度",height="高度",fit="适合宽高范围",exact="指定宽高并裁剪",percent="百分比"
}
struct PixelPlan:Equatable{
    var source:CGSize,crop:CGRect,output:CGSize
    var rotated:Bool
    var changed:Bool{rotated || source != crop.size || output != source}
    var values:[Int]{[source.width,source.height,crop.minX,crop.minY,crop.width,crop.height,output.width,output.height].map{Int($0)}}
    var label:String{"\(Int(output.width)) × \(Int(output.height))"}
}
struct Framing:Equatable{
    static let ratios=["原始比例","自由裁剪","1:1","4:5","8.5:11","5:7","2:3","3:2","4:3","3:4","16:9","9:16","16:10","自定义"]
    var ratio="原始比例",rw="4",rh="5",flip=false
    var mode=OutputMode.keep,first="1920",second="1080",percent="75",noUpscale=true
    var x=0.5,y=0.5,fraction=1.0,freeHeight=1.0
    var turns=0,angle=0.0
    mutating func turn(_ delta:Int){
        turns=(turns+delta+4)%4
        let oldX=x
        x=delta>0 ? 1-y:y
        y=delta>0 ? oldX:1-oldX
        if free{let old=fraction;fraction=freeHeight;freeHeight=old}
    }
    mutating func straighten(_ line:CGSize){
        guard hypot(line.width,line.height)>=8 else{return}
        let slope=atan2(line.height,line.width)*180/Double.pi
        let correction=slope-(slope/90).rounded()*90
        angle=((angle-correction)*10).rounded()/10
        if angle>45{turn(1);angle-=90}
        if angle < -45{turn(-1);angle+=90}
    }
    func workingSize(_ original:CGSize)->CGSize{
        let w=turns%2==0 ? original.width:original.height
        let h=turns%2==0 ? original.height:original.width
        guard angle != 0,w>0,h>0 else{return CGSize(width:w,height:h)}
        let rad=abs(angle)*Double.pi/180,c=cos(rad),s=sin(rad)
        let factor=min(w/(w*c+h*s),h/(h*c+w*s))
        return CGSize(width:floor(w*factor+1e-7),height:floor(h*factor+1e-7))
    }
    var free:Bool{ratio=="自由裁剪" && mode != .exact}
    mutating func center(){x=0.5;y=0.5;fraction=1;freeHeight=1}
    var invalid:String?{
        func valid(_ s:String)->Bool{if let n=Int(s){return n>0 && n<=65535};return false}
        if mode != .exact && ratio=="自定义"{
            guard let a=Double(rw),let b=Double(rh),a>0,b>0,a<=65535,b<=65535,(0.001...1000).contains(a/b) else{return "请输入有效的宽高比例。"}
        }
        if mode == .percent{
            guard let p=Double(percent),p>=1,p<=500 else{return "请输入 1 至 500 的百分比。"}
            if p>100 && noUpscale{return "放大前请取消「不放大小图」。"}
        }else if mode != .keep{
            if !valid(first) || ((mode == .fit || mode == .exact) && !valid(second)){return "像素值应为 1 至 65535 的整数。"}
        }
        return nil
    }
    func aspect(_ size:CGSize)->Double{
        let original=size.width/max(1,size.height)
        let pair=ratio.split(separator:":").compactMap{Double($0)}
        var result=original
        if mode == .exact{return (Double(first) ?? 1)/max(1,Double(second) ?? 1)}
        if ratio=="自定义"{result=(Double(rw) ?? 1)/max(0.000001,Double(rh) ?? 1)}
        else if pair.count==2{result=pair[0]/pair[1]}
        return flip ? 1/max(0.000001,result):result
    }
    func largest(_ size:CGSize)->CGSize{
        if free || invalid != nil{return size}
        let a=aspect(size)
        return CGSize(width:min(size.width,size.height*a),height:min(size.height,size.width/a))
    }
    func rect(_ size:CGSize)->CGRect{
        let big=largest(size)
        let w=min(size.width,max(1,(big.width*fraction).rounded()))
        let h=min(size.height,max(1,(big.height*(free ? freeHeight:fraction)).rounded()))
        return CGRect(x:((size.width-w)*x).rounded(),y:((size.height-h)*y).rounded(),width:w,height:h)
    }
    func plan(_ original:CGSize)->PixelPlan?{
        let size=workingSize(original)
        guard invalid==nil,size.width>0,size.height>0 else{return nil}
        let box=rect(size),w=box.width,h=box.height
        let a=Double(first) ?? 0,b=Double(second) ?? 0
        var scale=1.0
        switch mode{
        case .keep:break
        case .long:scale=a/max(w,h)
        case .short:scale=a/min(w,h)
        case .width:scale=a/w
        case .height:scale=a/h
        case .percent:scale=(Double(percent) ?? 100)/100
        case .fit:scale=min(a/w,b/h)
        case .exact:if noUpscale && (a>w || b>h){return nil}
        }
        if noUpscale{scale=min(1,scale)}
        let output=mode == .exact ? CGSize(width:a,height:b):CGSize(width:max(1,(w*scale).rounded()),height:max(1,(h*scale).rounded()))
        guard output.width*output.height<=65_000_000,max(output.width,output.height)<=65535 else{return nil}
        return PixelPlan(source:original,crop:box,output:output,rotated:turns != 0 || angle != 0)
    }
}
struct EditTarget:Identifiable{let id:String;var subset:Set<String>?=nil}
struct CropCanvas:View{
    let image:NSImage
    let original:CGSize
    var size:CGSize{edit.workingSize(original)}
    @Binding var edit:Framing
    @Binding var leveling:Bool
    @LocalState private var line:DragGesture.Value?
    @Environment(\.accessibilityReduceMotion) var reduced
    @LocalState private var origin:Framing?
    @LocalState private var handle=0
    func drag(_ scale:Double)->some Gesture{
        DragGesture(minimumDistance:0).onChanged{g in
            if leveling{line=g;return}
            let start=origin ?? edit
            let box=start.rect(size)
            if origin == nil{
                origin=start
                let p=CGPoint(x:g.startLocation.x/scale,y:g.startLocation.y/scale)
                let tol=min(18/scale,min(box.width,box.height)*0.33)
                let nearX=abs(p.x-box.minX)<tol ? 1:abs(p.x-box.maxX)<tol ? 2:0
                let nearY=abs(p.y-box.minY)<tol ? 4:abs(p.y-box.maxY)<tol ? 8:0
                handle=nearX+nearY
            }
            let dx=g.translation.width/scale,dy=g.translation.height/scale
            func bound(_ x:Double)->Double{max(0,min(1,x))}
            var next=start
            var left=box.minX+dx,top=box.minY+dy
            if handle != 0{
                let l=handle&1 != 0,r=handle&2 != 0,t=handle&4 != 0,b=handle&8 != 0
                let w=box.width+(l ? -dx:r ? dx:0),h=box.height+(t ? -dy:b ? dy:0)
                let large=start.largest(size)
                let maxW=l ? box.maxX:r ? size.width-box.minX:size.width
                let maxH=t ? box.maxY:b ? size.height-box.minY:size.height
                if start.free{
                    next.fraction=bound(min(maxW,max(1,w))/size.width)
                    next.freeHeight=bound(min(maxH,max(1,h))/size.height)
                }else{
                    let fw=w/large.width,fh=h/large.height
                    let val = !(l || r) ? fh:!(t || b) ? fw:abs(dx)>abs(dy) ? fw:fh
                    next.fraction=bound(min(maxW/large.width,maxH/large.height,max(0.01,val)))
                }
                let new=next.rect(size)
                left=l ? box.maxX-new.width:r ? box.minX:box.midX-new.width/2
                top=t ? box.maxY-new.height:b ? box.minY:box.midY-new.height/2
            }
            let rect=next.rect(size)
            next.x=size.width>rect.width ? bound(left/(size.width-rect.width)):0.5
            next.y=size.height>rect.height ? bound(top/(size.height-rect.height)):0.5
            edit=next
        }.onEnded{g in
            if leveling{
                line=nil
                if hypot(g.translation.width,g.translation.height)>=8{
                    leveling=false
                    withAnimation(reduced ? nil:.smooth(duration:0.24)){edit.straighten(g.translation)}
                }
            }
            origin=nil;handle=0
        }
    }
    var body:some View{
        GeometryReader{geo in
            let k=max(0.00001,min((geo.size.width-42)/size.width,(geo.size.height-42)/size.height))
            let frame=edit.rect(size).applying(.init(scaleX:k,y:k))
            ZStack{
                Image(nsImage:image).resizable().interpolation(.high)
                    .frame(width:original.width*k,height:original.height*k)
                    .rotationEffect(.degrees(Double(edit.turns*90)+edit.angle))
                    .frame(width:size.width*k,height:size.height*k).clipped()
                Canvas{ctx,sz in
                    var mask=Path(CGRect(origin:.zero,size:sz));mask.addRect(frame)
                    ctx.fill(mask,with:.color(.black.opacity(0.61)),style:FillStyle(eoFill:true))
                    var grid=Path()
                    let divisions=leveling ? 8:3
                    for i in 1..<divisions{
                        let t=Double(i)/Double(divisions)
                        let x=frame.minX+t*frame.width,y=frame.minY+t*frame.height
                        grid.move(to:CGPoint(x:x,y:frame.minY));grid.addLine(to:CGPoint(x:x,y:frame.maxY))
                        grid.move(to:CGPoint(x:frame.minX,y:y));grid.addLine(to:CGPoint(x:frame.maxX,y:y))
                    }
                    ctx.stroke(grid,with:.color(.black.opacity(0.35)),lineWidth:1.8)
                    ctx.stroke(grid,with:.color(.white.opacity(0.82)),lineWidth:0.8)
                    ctx.stroke(Path(frame),with:.color(.black.opacity(0.45)),lineWidth:2.5)
                    ctx.stroke(Path(frame),with:.color(.white),lineWidth:1.1)
                    for x in [frame.minX,frame.maxX]{
                        for y in [frame.minY,frame.maxY]{
                            let len=min(14,frame.width/3,frame.height/3)
                            var corner=Path()
                            corner.move(to:CGPoint(x:x+(x==frame.minX ? len:-len),y:y))
                            corner.addLine(to:CGPoint(x:x,y:y))
                            corner.addLine(to:CGPoint(x:x,y:y+(y==frame.minY ? len:-len)))
                            ctx.stroke(corner,with:.color(.white),lineWidth:3.5)
                        }
                    }
                    if let line,leveling{
                        var guide=Path()
                        guide.move(to:line.startLocation)
                        guide.addLine(to:line.location)
                        ctx.stroke(guide,with:.color(.black.opacity(0.7)),lineWidth:4)
                        ctx.stroke(guide,with:.color(.yellow),lineWidth:2)
                        for pt in [line.startLocation,line.location]{
                            ctx.fill(Path(ellipseIn:CGRect(x:pt.x-4,y:pt.y-4,width:8,height:8)),with:.color(.yellow))
                        }
                    }
                }.allowsHitTesting(false)
            }.frame(width:size.width*k,height:size.height*k)
            .contentShape(Rectangle()).gesture(drag(k))
            .position(x:geo.size.width/2,y:geo.size.height/2)
        }.background(Color(white:0.095))
    }
}

struct CropSheet:View{
    @ObservedObject var m:Model
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var cs
    @LocalState var focus:String
    @LocalState var book:CropDrafts
    @LocalState var undoSync:CropDrafts?
    enum Destructive:String,Identifiable{
        case reset="复位当前照片？",discard="放弃当前照片的草稿？"
        var id:String{rawValue}
    }
    @LocalState var confirmation:Destructive?
    var edit:Framing{
        get{book.value(focus,m.frames)}
        nonmutating set{undoSync=nil;book.put(newValue,focus,m.frames)}
    }
    var current:Binding<Framing>{
        let id=focus
        return Binding(get:{book.value(id,m.frames)},set:{v in
            guard focus==id else{return}
            undoSync=nil;book.put(v,id,m.frames)
        })
    }
    @LocalState var scope:Int
    @LocalState var marked:Set<String>
    @LocalState var preview:NSImage?
    @LocalState var failed=false
    @LocalState var leveling=false
    @Environment(\.accessibilityReduceMotion) var reduced
    static let sizes=["1024 × 768","1920 × 1080","1280 × 800","1080 × 1080","1080 × 1350","1080 × 1920"]
    func preset(_ value:String){
        let parts=value.components(separatedBy:" × ")
        edit.first=parts[0];edit.second=parts[1];edit.mode = .exact;edit.center()
    }
    init(m:Model,target:EditTarget){
        self.m=m
        let first=target.id.isEmpty ? m.rows.first?.id ?? "":target.id
        _focus=LocalState(initialValue:first)
        _scope=LocalState(initialValue:target.subset != nil ? 1:0)
        _book=LocalState(initialValue:m.stashed)
        _marked=LocalState(initialValue:target.subset ?? [first])
    }
    var photo:Photo{m.rows[m.positions[focus] ?? 0]}
    var targets:[Photo]{
        scope==0 ? [photo]:scope==2 ? m.rows:m.rows.filter{marked.contains($0.id)}
    }
    func load(){
        let p=photo
        preview=nil;failed=false
        thumbQueue.addOperation{
            let img=previewImage(p.file,2000)
            DispatchQueue.main.async{if focus==p.id{preview=img;failed=img==nil}}
        }
    }
    func summary(_ p:Photo)->String{
        let size=p.pixels
        guard let plan=book.value(p.id,m.frames).plan(size) else{return "无法输出此尺寸"}
        return "\(Int(size.width)) × \(Int(size.height))  →  "+plan.label+" px"
    }
    var syncIssue:String?{
        if targets.isEmpty{return "请勾选要调整的照片。"}
        if let invalid=edit.invalid{return invalid}
        if let bad=targets.first(where:{edit.plan($0.pixels)==nil}){
            return "\(bad.name) 尺寸不可用。请检查放大限制和输出尺寸。"
        }
        return nil
    }
    var body:some View{
        let frame=m.controller!.window.screen?.visibleFrame.size ?? CGSize(width:1200,height:820)
        VStack(spacing:0){
            HStack{
                Image(systemName:"crop").foregroundStyle(.tint)
                Text("裁剪与尺寸").font(.headline)
                Divider().frame(height:15)
                Text(photo.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(summary(photo)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }.padding(.horizontal,18).frame(height:48)
            Divider()
            HStack(spacing:0){
                VStack(spacing:0){
                    ZStack{
                        Color(white:0.095)
                        if let preview,photo.pixels.width>0,photo.pixels.height>0{
                            CropCanvas(image:preview,original:photo.pixels,edit:current,leveling:$leveling).id(focus)
                        }else if failed || photo.pixels.width==0{
                            Text("此文件无法预览").foregroundStyle(.white)
                        }else{ProgressView().colorScheme(.dark)}
                    }
                    if m.rows.count>1{filmstrip}
                }
                Divider()
                ScrollView{
                    VStack(alignment:.leading,spacing:14){
                        if m.rows.count>1{
                            HStack{
                                Text("批量应用").font(.headline)
                                Spacer()
                                if let previous=undoSync{
                                    Button("撤销同步"){book=previous;undoSync=nil}.buttonStyle(.link)
                                }
                            }
                            Picker("同步范围",selection:$scope){
                                Text("当前").tag(0)
                                Text("勾选 \(marked.count)").tag(1)
                                Text("全部 \(m.rows.count)").tag(2)
                            }.pickerStyle(.segmented).labelsHidden()
                            if scope != 0{
                            Button("批量应用到 \(targets.count) 张"){
                                let previous=book,source=edit
                                if book.sync(source,to:targets,saved:m.frames){undoSync=previous}
                            }.disabled(syncIssue != nil || preview==nil)
                            }
                            Text(syncIssue ?? (scope==0 ? "自动暂存每张调整。选「勾选」或「全部」可同步草稿。":"仅同步到所选范围的草稿，点底部「应用」后生效。"))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                            Divider()
                        }
                        rotationTools
                        Divider()
                        HStack{
                            Text("裁剪比例").font(.headline)
                            Spacer()
                            Button{edit.center()}label:{Image(systemName:"scope")}.help("最大居中裁剪").buttonStyle(.borderless)
                        }
                        HStack{
                            Picker("比例",selection:Binding(get:{edit.ratio},set:{v in var f=edit;f.ratio=v;f.flip=false;f.center();edit=f})){
                                ForEach(Framing.ratios,id:\.self){s in Text(s).tag(s)}
                            }.labelsHidden().disabled(edit.mode == .exact)
                            Button{edit.flip.toggle();edit.center()}label:{Image(systemName:"arrow.left.arrow.right")}.help("互换横竖比例").disabled(edit.free || edit.mode == .exact)
                        }
                        if edit.mode == .exact{
                            Text("按指定宽高比例裁剪").font(.caption).foregroundStyle(.secondary)
                        }else if edit.ratio=="自定义"{
                            HStack{TextField("宽",text:current.rw);Text("∶");TextField("高",text:current.rh)}
                        }
                        if edit.flip && edit.mode != .exact{Text("已互换横竖比例").font(.caption).foregroundStyle(.secondary)}
                        Text("拖动框内移动构图，拖动边角调整裁剪范围。").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        Divider()
                        HStack{
                            Text("输出尺寸").font(.headline)
                            Spacer()
                            Menu("常用尺寸"){
                                ForEach(Self.sizes,id:\.self){s in Button(s+" px"){preset(s)}}
                            }.fixedSize().menuStyle(.borderlessButton).foregroundStyle(.tint)
                        }
                        Picker("尺寸",selection:Binding(get:{edit.mode},set:{v in var f=edit;if f.mode == .exact || v == .exact{f.center()};f.mode=v;edit=f})){
                            ForEach(OutputMode.allCases,id:\.self){v in Text(v.rawValue).tag(v)}
                        }.labelsHidden()
                        if edit.mode != .keep{
                            HStack{
                                if edit.mode == .percent{TextField("百分比",text:current.percent);Text("%")}
                                else{
                                    TextField("像素",text:current.first)
                                    if edit.mode == .fit || edit.mode == .exact{Text("×");TextField("高",text:current.second)}
                                    Text("px")
                                }
                            }.monospacedDigit()
                            Toggle("不放大小图",isOn:current.noUpscale)
                        }
                        Text("只修改副本。仅更新部分 EXIF 尺寸及标准 IFD1 缩略图，私有预览、XMP 副本和定位仍可能保留。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    }.textFieldStyle(.roundedBorder).padding(17)
                    .animation(reduced ? nil:.smooth(duration:0.2),value:edit.mode)
                    .animation(reduced ? nil:.smooth(duration:0.2),value:edit.ratio)
                    .animation(reduced ? nil:.smooth(duration:0.2),value:scope)
                }.frame(width:254)
            }
            Divider()
            HStack(spacing:12){
                Button("复位"){confirmation = .reset}.disabled(edit==Framing())
                Button("放弃本张草稿"){confirmation = .discard}.disabled(book.values[focus]==nil)
                if let bad=book.invalid(m.rows){
                    Button("检查 \(bad.name)"){focus=bad.id}.lineLimit(1).foregroundStyle(.red)
                        .help(book.values[bad.id]?.invalid ?? "输出尺寸不可用，请检查放大限制。")
                }else{
                    Text("\(book.values.count) 张待应用").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("暂存并关闭"){m.stashed=book;dismiss()}.keyboardShortcut(.cancelAction)
                Button("应用"){
                    guard let all=book.merged(m.frames,m.rows) else{return}
                    m.frames=all;m.stashed=CropDrafts();dismiss()
                }.keyboardShortcut(.defaultAction).disabled(book.invalid(m.rows) != nil)
            }.padding(.horizontal,18).frame(height:54)
        }.frame(width:min(1060,frame.width-80,m.controller!.window.frame.width-30),height:min(705,frame.height-95,m.controller!.window.frame.height-58))
        .onAppear{load()}.onChange(of:focus){_,_ in leveling=false;load()}
        .interactiveDismissDisabled()
        .alert(item:$confirmation){action in
            Alert(title:Text(action.rawValue),message:Text(action == .reset ? "当前照片将恢复原始构图和尺寸，其他照片不变。":"恢复当前照片上一次已应用的设置。"),
                  primaryButton:.destructive(Text(action == .reset ? "复位":"放弃")){
                    leveling=false;undoSync=nil
                    if action == .reset{edit=Framing()}else{book.values[focus]=nil}
                  },secondaryButton:.cancel(Text("取消")))
        }
    }
    var rotationTools:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text("旋转与拉直").font(.headline)
                Spacer()
                Button{
                    edit.angle=0;edit.turns=0;leveling=false
                }label:{Text("重置")}.buttonStyle(.link).font(.callout)
                .disabled(!leveling && edit.turns==0 && edit.angle==0)
            }
            HStack(spacing:7){
                Button{edit.turn(-1)}label:{Image(systemName:"rotate.left").frame(width:24)}
                    .help("逆时针旋转 90°").accessibilityLabel("向左旋转")
                Button{edit.turn(1)}label:{Image(systemName:"rotate.right").frame(width:24)}
                    .help("顺时针旋转 90°").accessibilityLabel("向右旋转")
                Spacer()
                Toggle(isOn:$leveling){
                    Label(leveling ? "取消拉直":"拉水平线",systemImage:"level")
                }.toggleStyle(.button).tint(.accentColor).help("沿地平线或垂直边缘拖动")
            }
            HStack(spacing:6){
                Slider(value:Binding(get:{edit.angle},set:{edit.angle=($0*10).rounded()/10}),in:-45...45,step:0.1)
                    .accessibilityLabel("校正角度")
                Text(String(format:"%.1f°",edit.angle)).monospacedDigit().frame(width:47,alignment:.trailing)
                    .onTapGesture(count:2){edit.angle=0}.help("双击归零")
                Stepper("微调",value:Binding(get:{edit.angle},set:{edit.angle=($0*10).rounded()/10}),in:-45...45,step:0.1).labelsHidden()
            }
            if leveling{
                Text("沿照片中的水平线或垂直线拖动，松手完成校正。")
                    .font(.caption).foregroundStyle(.tint).fixedSize(horizontal:false,vertical:true)
            }else if edit.angle != 0{
                Text("已自动裁去旋转产生的空白边角。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .animation(reduced ? nil:.smooth(duration:0.2),value:leveling)
    }
    var filmstrip:some View{
        ScrollViewReader{reader in
            ScrollView(.horizontal){
                LazyHStack(spacing:10){
                    ForEach(m.rows){p in
                        Thumb(p:p,grid:true).frame(width:84,height:57)
                            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(focus==p.id ? Color.accentColor:.clear,lineWidth:2.5))
                            .contentShape(Rectangle()).onTapGesture{focus=p.id}
                            .overlay(alignment:.bottomTrailing){
                                if book.values[p.id] != nil{
                                    Image(systemName:"pencil.circle.fill").symbolRenderingMode(.palette)
                                        .foregroundStyle(.white,Color.accentColor).padding(3).allowsHitTesting(false)
                                }
                            }
                            .overlay(alignment:.topLeading){
                                if scope==1{
                                    Button{
                                        if marked.contains(p.id){marked.remove(p.id)}else{marked.insert(p.id)}
                                    }label:{
                                        Image(systemName:marked.contains(p.id) ? "checkmark.circle.fill":"circle")
                                            .symbolRenderingMode(.palette).foregroundStyle(.white,Color.accentColor)
                                            .font(.system(size:17)).background(.black.opacity(0.45),in:Circle())
                                    }.buttonStyle(.plain).padding(4).help("同步到此照片")
                                }
                            }.id(p.id).help(p.name+" · "+summary(p))
                    }
                }.padding(.horizontal,12).frame(height:78)
            }.frame(height:80).onAppear{reader.scrollTo(focus,anchor:.center)}.onChange(of:focus){_,id in reader.scrollTo(id,anchor:.center)}
        }
    }
}
