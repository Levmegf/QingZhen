import SwiftUI
import AppKit
import ImageIO

private let cache:NSCache<NSString,NSImage>={
    let c=NSCache<NSString,NSImage>();c.totalCostLimit=80*1024*1024;return c
}()
func previewImage(_ file:URL,_ side:Int)->NSImage?{
    let opts=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:side,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary
    guard let src=CGImageSourceCreateWithURL(file as CFURL,[kCGImageSourceShouldCache:false] as CFDictionary),
          let im=CGImageSourceCreateThumbnailAtIndex(src,0,opts) else{return nil}
    return NSImage(cgImage:im,size:NSSize(width:im.width,height:im.height))
}
struct Thumb:View{
    let p:Photo
    let grid:Bool
    @LocalState var image:NSImage?
    var body:some View{
        Color.primary.opacity(0.045)
          .overlay{
              if p.kind=="error"{Image(systemName:"photo.badge.exclamationmark").font(.title2).foregroundStyle(.secondary)}
              else if let image{Image(nsImage:image).resizable().aspectRatio(contentMode:grid ? .fit:.fill)}
              else{Image(systemName:"photo").foregroundStyle(.secondary)}
          }.clipShape(RoundedRectangle(cornerRadius:grid ? 12:7,style:.continuous))
          .onAppear{
              let size=grid ? 520:120,key=(p.id+"-\(size)") as NSString
              if let img=cache.object(forKey:key){self.image=img;return}
              thumbQueue.addOperation{
                  guard let im=previewImage(p.file,size) else{return}
                  cache.setObject(im,forKey:key,cost:size*size*4)
                  DispatchQueue.main.async{self.image=im}
              }
          }
    }
}
struct Photos:View{
    @Environment(\.accessibilityReduceMotion) var reduced
    @ObservedObject var m:Model
    let info:Summary
    var showingPlan:Bool{m.settings.mode != .lossless && info.ready==0 && !m.finished}
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:10){
                if info.ready>0{
                    Toggle("全部",isOn:Binding(get:{info.selected==info.ready},set:{m.selectAll($0)})).toggleStyle(.checkbox).disabled(m.locked).help("全选或取消全选")
                    Text("已选 \(info.selected) 张").foregroundStyle(.secondary)
                }else{Text("照片").fontWeight(.semibold)}
                Spacer()
                if !m.grid{
                    Text("原始大小").frame(width:78,alignment:.trailing)
                    Text(showingPlan ? "文件上限":"处理后").frame(width:78,alignment:.trailing)
                    Text("状态").frame(width:102,alignment:.leading).padding(.leading,12)
                    Color.clear.frame(width:m.settings.mode == .lossless ? 18:44,height:1)
                }
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal,20).frame(height:39)
            Divider()
            ScrollView{
                if m.grid {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:165,maximum:265),spacing:17)],spacing:21){
                        ForEach(m.rows){p in PhotoCell(m:m,p:p,grid:true)}
                    }.padding(18)
                }else{
                    LazyVStack(spacing:0){ForEach(m.rows){p in PhotoCell(m:m,p:p,grid:false)}}
                }
            }.animation(reduced ? nil:.smooth(duration:0.24),value:m.grid)
        }
    }
}
struct PhotoCell:View{
    @ObservedObject var m:Model
    let p:Photo,grid:Bool
    @LocalState var hover=false
    var plan:String?{
        p.kind.isEmpty ? m.settings.planned(p,adjusted:m.pending(p) != nil):nil
    }
    var selector:some View{
        Toggle("导出此照片",isOn:Binding(get:{p.selected},set:{m.select(p.id,$0)})).toggleStyle(.checkbox).labelsHidden()
            .disabled(m.locked || p.output==nil).help("导出此照片")
    }
    var remove:some View{
        Button{m.drop([p.id])}label:{Image(systemName:"xmark.circle.fill").font(.system(size:15)).foregroundStyle(.secondary)}
        .buttonStyle(.plain).disabled(m.locked).opacity(hover ? 1:0.45).help("从队列移除")
    }
    var badge:some View{
        HStack(spacing:5){
            if p.progress>0 && p.kind.isEmpty{ProgressView().controlSize(.mini)}
            else{Image(systemName:p.symbol).foregroundStyle(p.color)}
            Text(grid ? (plan ?? p.status):p.status).font(.caption).foregroundStyle(p.kind=="error" ? p.color:.secondary)
        }.lineLimit(1)
        .help(p.data["referenceIndex"].map{"沿用本批第 \($0) 张的方案，已单独核对文件大小和元数据"} ?? p.status)
    }
    var fileInfo:some View{
        VStack(alignment:.leading,spacing:4){
            Text(p.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            if let reason=p.reason {Text(reason).font(.caption).foregroundStyle(.red).lineLimit(1).help(reason)}
            else if let result=m.pending(p){Label(result.label+" px",systemImage:"crop").font(.caption).foregroundStyle(.tint).lineLimit(1)}
            else{Text(p.dimensions).font(.caption).foregroundStyle(.secondary)}
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    var body:some View{
        Group{
            if grid{
                VStack(alignment:.leading,spacing:7){
                    Thumb(p:p,grid:true).frame(height:146).contentShape(Rectangle()).onTapGesture{m.show(p)}.contentShape(Rectangle())
                        .overlay(alignment:.topLeading){if p.output != nil{selector.padding(5).background(.regularMaterial,in:RoundedRectangle(cornerRadius:7)).padding(6)}}
                        .overlay(alignment:.topTrailing){remove.padding(4).background(.regularMaterial,in:Circle()).padding(6)}
                    Text(p.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).onTapGesture{m.show(p)}
                    HStack{badge;Spacer();Text(bytes(p.output ?? p.size)).foregroundStyle(.secondary).font(.caption)}.contentShape(Rectangle()).onTapGesture{m.show(p)}
                }
            }else{
                VStack(spacing:0){
                    HStack(spacing:10){
                        if p.output != nil{selector}
                        HStack(spacing:10){
                            Thumb(p:p,grid:false).frame(width:48,height:48)
                            fileInfo
                            Text(bytes(p.size)).frame(width:78,alignment:.trailing).foregroundStyle(.secondary)
                            VStack(alignment:.trailing,spacing:2){
                                Text(p.output.map(bytes) ?? plan ?? "—")
                                    .foregroundStyle(plan == nil ? Color.primary:Color.accentColor)
                                if let b=p.output,b<p.size{Text(String(format:"−%.1f%%",100*(1-Double(b)/Double(p.size)))).font(.caption2).foregroundStyle(.green)}
                            }.frame(width:78,alignment:.trailing)
                            badge.frame(width:102,alignment:.leading).padding(.leading,12)
                        }.font(.callout).monospacedDigit().contentShape(Rectangle()).onTapGesture{m.show(p)}
                        if m.settings.mode != .lossless{
                            Button{m.framing=EditTarget(id:p.id)}label:{Image(systemName:"crop").foregroundStyle(m.frames[p.id]==nil ? Color.secondary:Color.accentColor)}
                            .buttonStyle(.borderless).disabled(m.locked).help("仅调整这张照片")
                        }
                        remove.frame(width:18)
                    }.padding(.horizontal,20).frame(height:73)
                    Divider().padding(.leading,20)
                }.background(hover ? Color.primary.opacity(0.04):.clear)
            }
        }.help(p.rel).onHover{hover=$0}
        .contextMenu{
            Button("裁剪与尺寸…"){m.framing=EditTarget(id:p.id)}.disabled(m.locked || m.settings.mode == .lossless)
            Button(p.output==nil ? "查看详情":"对比原图"){m.show(p)}
            Button("在访达中显示"){NSWorkspace.shared.activateFileViewerSelecting([p.file])}
            Divider()
            Button("从队列移除"){m.drop([p.id])}.disabled(m.locked)
        }
    }
}

struct HelpPanel:View{
    @Environment(\.dismiss) var dismiss
    func section(_ icon:String,_ title:String,_ text:String)->some View{
        HStack(alignment:.top,spacing:14){
            Image(systemName:icon).font(.title2).foregroundStyle(.tint).frame(width:25)
            VStack(alignment:.leading,spacing:4){Text(title).font(.headline);Text(text).font(.callout).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal:false,vertical:true)}
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:19){
            HStack{Image(nsImage:NSApp.applicationIconImage).resizable().frame(width:60,height:60);VStack(alignment:.leading){Text("轻帧").font(.title.bold());Text("版本 2.0.1 · Apple Silicon").foregroundStyle(.secondary)}}
            section("photo.on.rectangle","添加照片","⌘O 选择照片，⇧⌘O 选择文件夹。也可直接拖入工作区。支持单张 180 MB、6,500 万像素以内的 JPG、HEIC、HEIF、PNG 和 WebP。动画、HDR 和特殊附加信息可能被拦截。")
            section("slider.horizontal.3","自动识别与手动限容","自动识别会按每张原图的字节数选择 1、5 或 10 MB 上限，已达标的原样保留。手动限容可统一设定上限，或按原图体积分档。点裁剪图标可单独调整一张，也可同步到勾选或全部照片。快速匹配优先按文件名和体积分组。可在「压缩」菜单关闭分组加速、选择完整搜索或调整并行数量。自动并行会根据芯片与内存安排任务，部分 PNG 滤波会自动使用 Metal。无损优化不设上限。")
            section("rectangle.split.2x1","核对细节","点击已处理的照片，拖动分界线对比。在「裁剪与尺寸」里选择「拉水平线」，沿倾斜的边缘拖动即可校正。")
            section("lock.shield","本机导出","导出时新建文件夹并保留相对路径。内嵌元数据可能包含定位信息。重新处理或退出会清除临时结果，不影响原图及已导出的文件。")
            HStack{Text("⌘I 显示或隐藏设置栏").font(.caption).foregroundStyle(.secondary);Spacer()
                Button("开源许可"){NSWorkspace.shared.activateFileViewerSelecting([
                    resources.appendingPathComponent("LICENSE"),resources.appendingPathComponent("THIRD_PARTY.md"),
                    resources.appendingPathComponent("NOTICE"),resources.appendingPathComponent("Licenses")])}.buttonStyle(.link)
                Button("完成"){dismiss()}.keyboardShortcut(.defaultAction)}
        }.padding(26).frame(width:495)
    }
}

struct ComparePanel:View{
    @ObservedObject var m:Model
    let d:Detail
    @Environment(\.dismiss) var dismiss
    @LocalState var left:NSImage?
    @LocalState var right:NSImage?
    @LocalState var loading=true
    @LocalState var fraction=0.5
    @LocalState var zoom:CGFloat=1
    @LocalState var pan=CGSize.zero
    @LocalState var origin=CGSize.zero
    @LocalState var pinch:CGFloat=1
    @LocalState var fitting:CGFloat=1
    @LocalState var wheel:Any?
    var p:Photo{d.photo}
    func clamp(_ v:CGFloat,_ limit:CGFloat)->CGFloat{min(max(0,limit),max(-max(0,limit),v))}
    func zoomTo(_ z:CGFloat){zoom=min(max(z,1),max(5,6/fitting));if zoom==1{pan = .zero;origin = .zero};pinch=zoom}
    var body:some View{
        let screen=m.controller?.window.screen?.visibleFrame.size ?? CGSize(width:1180,height:800)
        VStack(spacing:0){
            HStack{
                Text(p.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                if p.data["geometry"] == nil{ControlGroup{
                    Button{zoomTo(zoom/1.4)}label:{Image(systemName:"minus.magnifyingglass")}
                    Button{zoomTo(1/fitting)}label:{Text("\(Int(zoom*fitting*100+0.5))%").monospacedDigit()}.help("原始大小")
                    Button{zoomTo(zoom*1.4)}label:{Image(systemName:"plus.magnifyingglass")}
                }
                Button{zoomTo(1)}label:{Image(systemName:"arrow.down.right.and.arrow.up.left")}.help("适合窗口")}
                Button("完成"){dismiss()}.keyboardShortcut(.defaultAction)
            }.padding(15)
            GeometryReader{geo in
                ZStack{
                    Color(white:0.09)
                    if let left, !loading && (d.result==nil || right != nil){
                        if p.data["geometry"] != nil,let right{
                            HStack(spacing:2){
                                Image(nsImage:left).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity).overlay(alignment:.topLeading){Text("原图").padding(8).background(.regularMaterial,in:Capsule()).padding()}
                                Image(nsImage:right).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity).overlay(alignment:.topTrailing){Text("调整后").padding(8).background(.regularMaterial,in:Capsule()).padding()}
                            }
                        }else{canvas(left,geo.size)}
                    }else if loading {ProgressView().colorScheme(.dark)}
                    else{Text("无法预览，请确认原始文件仍可访问。").foregroundStyle(.white)}
                }.clipped()
            }
            footer.padding(15)
        }
        .frame(width:min(1010,screen.width-90,m.controller!.window.frame.width-40),height:min(720,screen.height-100,m.controller!.window.frame.height-62))
        .onDisappear{if let wheel{NSEvent.removeMonitor(wheel)}}
        .onAppear{
            wheel=NSEvent.addLocalMonitorForEvents(matching:.scrollWheel){event in
                guard p.data["geometry"] == nil,let w=m.controller?.window.attachedSheet, event.window===w else{return event}
                let factor=event.hasPreciseScrollingDeltas ? 0.004:0.07
                zoomTo(zoom*exp(event.scrollingDeltaY*factor))
                return nil
            }
            thumbQueue.addOperation {
                let before=previewImage(p.file,65000000)
                let after=d.result.flatMap{previewImage($0,65000000)}
                DispatchQueue.main.async {self.left=before;self.right=after;self.loading=false}
            }
        }
    }
    func canvas(_ original:NSImage,_ sz:CGSize)->some View{
        let fit=min(1,sz.width/original.size.width,sz.height/original.size.height)
        let w=original.size.width*fit*zoom,h=original.size.height*fit*zoom
        let offset=CGSize(width:clamp(pan.width,(w-sz.width)/2),height:clamp(pan.height,(h-sz.height)/2))
        let reveal=fraction*sz.width
        return ZStack{
            Image(nsImage:original).resizable().frame(width:w,height:h).offset(offset)
            if let right {
                Image(nsImage:right).resizable().frame(width:w,height:h).offset(offset)
                    .frame(width:sz.width,height:sz.height)
                    .mask(alignment:.trailing){Rectangle().frame(width:sz.width-reveal)}
            }
        }.frame(width:sz.width,height:sz.height).contentShape(Rectangle())
        .gesture(DragGesture().onChanged{g in
            pan=CGSize(width:origin.width+g.translation.width,height:origin.height+g.translation.height)
        }.onEnded{_ in pan=offset;origin=offset})
        .simultaneousGesture(MagnifyGesture().onChanged{zoom=min(max(pinch*$0.magnification,1),max(5,6/fitting))}.onEnded{_ in pinch=zoom})
        .onTapGesture(count:2){zoomTo(zoom==1 ? max(1/fit,2):1)}
        .overlay{
            if right != nil {
                ZStack{
                    Rectangle().fill(.white).frame(width:1.5)
                    Image(systemName:"arrow.left.and.right").font(.body.bold()).frame(width:34,height:34).background(.regularMaterial,in:Circle())
                }.shadow(radius:3).frame(width:38).contentShape(Rectangle()).position(x:reveal,y:sz.height/2)
                 .gesture(DragGesture(minimumDistance:0,coordinateSpace:.named("wipe")).onChanged{g in fraction=min(0.99,max(0.01,g.location.x/sz.width))})
            }
        }.coordinateSpace(name:"wipe")
        .overlay(alignment:.top){
            HStack{
                Text("原图  "+bytes(p.size)).padding(.horizontal,12).padding(.vertical,6).background(.regularMaterial,in:Capsule())
                Spacer()
                if let n=p.output{Text(p.status+"  "+bytes(n)).padding(.horizontal,12).padding(.vertical,6).background(.regularMaterial,in:Capsule())}
            }.font(.callout.weight(.medium)).padding(14).allowsHitTesting(false)
        }.onAppear{fitting=fit}.onChange(of:fit){_,val in fitting=val}
    }
    var footer:some View{
        HStack(spacing:16){
            VStack(alignment:.leading,spacing:5){
                if let n=p.output{
                    let ll=(p.data["losslessSize"] as? Int).map{n != $0 ? "    ·    无损大小 "+bytes($0):""} ?? ""
                    Text(p.dimensions+" px    ·    "+n.formatted()+" 字节    ·    已核对元数据"+ll).font(.callout)
                    Text(p.data["geometry"] != nil ? "已应用构图或尺寸调整，原文件未修改。":p.kind=="lossy" ? "有损副本，拖动分界线对比。":"像素保持一致").foregroundStyle(.secondary).font(.callout)
                }else{Text("原始文件 · "+bytes(p.size)).foregroundStyle(.secondary)}
            }
            Spacer()
            if p.output != nil{
                Toggle("选中导出",isOn:Binding(get:{m.positions[p.id].map{m.rows[$0].selected} ?? false},set:{m.select(p.id,$0)})).disabled(m.locked)
            }
        }
    }
}
