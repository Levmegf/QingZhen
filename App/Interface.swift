import SwiftUI
typealias LocalState<T> = SwiftUI.State<T>
import AppKit
import UniformTypeIdentifiers
import ImageIO

struct MaterialPanel:NSViewRepresentable {
    func makeNSView(context:Context)->NSVisualEffectView{
        let v=NSVisualEffectView()
        v.blendingMode = .behindWindow;v.material = .sidebar;v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ nsView:NSVisualEffectView,context:Context){}
}
struct ModePicker:View {
    @Binding var mode:CompressionMode
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) var reduced
    var body:some View{
        HStack(spacing:0){
            ForEach(CompressionMode.allCases,id:\.self){item in
                let active=mode==item
                Button{mode=item}label:{
                    Text(item.label).font(.system(size:13,weight:active ? .semibold:.medium))
                        .foregroundStyle(active ? Color.white:Color.primary)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                        .contentShape(Rectangle())
                        .background{
                            if active{
                                RoundedRectangle(cornerRadius:8,style:.continuous)
                                    .fill(Color.accentColor.gradient)
                                    .shadow(color:.black.opacity(0.12),radius:1,y:1)
                                    .matchedGeometryEffect(id:"active",in:selection)
                            }
                        }
                }.buttonStyle(.plain).focusEffectDisabled().accessibilityAddTraits(active ? .isSelected:[])
            }
        }.padding(2).background(Color.primary.opacity(0.075),in:RoundedRectangle(cornerRadius:10,style:.continuous))
        .animation(reduced ? nil:.snappy(duration:0.29,extraBounce:0.04),value:mode)
        .accessibilityElement(children:.contain).accessibilityLabel("压缩方式")
    }
}
extension View{
    @ViewBuilder func mainAction()->some View{
        if #available(macOS 26,*) {self.buttonStyle(.glassProminent).controlSize(.large)}
        else {self.buttonStyle(.borderedProminent).controlSize(.large)}
    }
    @ViewBuilder func secondaryAction()->some View{
        if #available(macOS 26,*) {self.buttonStyle(.glass).controlSize(.large)}
        else {self.buttonStyle(.bordered).controlSize(.large)}
    }
}
struct Workspace:View{
    @ObservedObject var model:Model
    @LocalState private var dragging=false
    @Environment(\.accessibilityReduceMotion) var reduced
    var body:some View{
        let info=model.stats
        HStack(spacing:0){
            VStack(spacing:0){
                if model.rows.isEmpty{Welcome(m:model)}
                else{Photos(m:model,info:info)}
                Divider()
                status(info).frame(height:36).padding(.horizontal,18)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(Color(nsColor:.textBackgroundColor))
            .overlay{
                if dragging{
                    ZStack{
                        RoundedRectangle(cornerRadius:19).fill(.regularMaterial)
                        RoundedRectangle(cornerRadius:19).stroke(.tint,style:StrokeStyle(lineWidth:3,dash:[9,5]))
                        Label("松开以添加照片",systemImage:"plus.circle.fill").font(.title2.bold()).foregroundStyle(.tint)
                    }.padding(12).allowsHitTesting(false)
                }
            }
            .dropDestination(for:URL.self){urls,_ in
                guard !model.locked,!urls.isEmpty else{return false}
                model.controller?.ingest(urls);return true
            }isTargeted:{dragging=$0 && !model.locked}
            if model.inspector{
                Divider()
                Inspector(m:model,info:info).frame(width:318).background(MaterialPanel()).transition(.move(edge:.trailing))
            }
        }
        .animation(reduced ? nil:.smooth(duration:0.32),value:model.inspector)
        .animation(reduced ? nil:.snappy(duration:0.23),value:dragging)
        .animation(reduced ? nil:.smooth(duration:0.26),value:model.rows.isEmpty)
        .overlay(alignment:.bottom){
            if let t=model.toast{
                Text(t).font(.callout.weight(.medium)).padding(.horizontal,19).padding(.vertical,11)
                .background(.thickMaterial,in:Capsule()).shadow(color:.black.opacity(0.13),radius:10,y:3).padding(.bottom,48).allowsHitTesting(false)
            }
        }
        .animation(reduced ? nil:.smooth(duration:0.2),value:model.toast)
        .sheet(isPresented:$model.showBands){BandEditor(m:model,draft:model.settings.bands)}
        .sheet(item:$model.framing){target in CropSheet(m:model,target:target)}
        .sheet(isPresented:$model.help){HelpPanel()}
        .sheet(item:$model.detail){d in ComparePanel(m:model,d:d)}
        .alert(model.finished && !model.exported && info.ready>0 ? "有结果未导出，仍要清空？":"清空照片队列？",isPresented:$model.askClear){
            Button("取消",role:.cancel){};Button("清空",role:.destructive){model.drop(model.rows.map(\.id))}
        }message:{Text("未导出的临时结果与裁剪草稿将被移除。原图和已导出的照片会保留。")}
        .alert("有结果未导出，仍要重新压缩？",isPresented:$model.askRerun){
            Button("取消",role:.cancel){};Button("替换未导出的结果",role:.destructive){model.run()}
        }message:{Text("本次处理会替换当前的临时预览，已导出的照片不受影响。")}
        .alert("确认导出有损副本？",isPresented:$model.askSave){
            Button("取消",role:.cancel){};Button("选择导出位置"){model.save()}
        }message:{Text("已选的 \(info.selected) 张中有 \(info.lossy) 张经过有损压缩。原文件不会被修改。"+(model.rows.contains{$0.selected && $0.kind=="lossy" && $0.data["contentType"] as? String=="text"} ? "\n含疑似文字或表格，建议放大检查小字笔画。需要逐像素保留时请选择无损优化。":""))}
        .alert("未能处理照片",isPresented:Binding(get:{model.errorMessage != nil},set:{if !$0{model.errorMessage=nil}})){
            Button("好",role:.cancel){}
        }message:{Text(model.errorMessage ?? "")}
    }
    @ViewBuilder func status(_ s:Summary)->some View{
        HStack(spacing:12){
            if model.reading{ProgressView().controlSize(.small);Text("正在读取照片…")}
            else if model.rows.isEmpty{
                Label("仅在本机处理",systemImage:"lock.fill")
                Spacer();Text("不会修改原始文件")
            }else{
                Text("\(model.rows.count) 张 · "+bytes(s.total)).monospacedDigit()
                if model.finished{
                    Text((s.saved>=0 ? "节省 ":"增加 ")+bytes(abs(s.saved))).monospacedDigit()
                    if s.errors>0{Text("\(s.errors) 张未通过")}
                }
                Spacer()
                if let url=model.controller?.last{Button("在访达中显示"){NSWorkspace.shared.open(url)}.buttonStyle(.link)}
            }
            if !model.inspector{
                if model.busy {ProgressView(value:s.progress).frame(width:80)}
                Button("压缩设置"){model.inspector=true}.buttonStyle(.link)
            }
        }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
    }
}
struct Welcome:View{
    @ObservedObject var m:Model
    @Environment(\.colorScheme) var cs
    var body:some View{
        VStack(spacing:0){
            Spacer()
            PhotoStack().padding(.bottom,16)
            Text("将照片拖到这里").font(.system(size:25,weight:.bold))
            Text("支持批量添加 JPG、HEIC、HEIF、PNG 和 WebP").foregroundStyle(.secondary).font(.system(size:14)).padding(.top,7)
            HStack(spacing:12){
                Button{m.controller?.openPics()}label:{Label("添加照片",systemImage:"photo.badge.plus").frame(minWidth:103)}.mainAction()
                Button{m.controller?.openDir()}label:{Label("选择文件夹",systemImage:"folder").frame(minWidth:108)}.secondaryAction()
            }.padding(.top,23).disabled(m.reading)
            Spacer()
            Color.clear.frame(height:13)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(RadialGradient(colors:[Color.accentColor.opacity(cs == .dark ? 0.085:0.047),.clear],center:UnitPoint(x:0.5,y:0.4),startRadius:20,endRadius:335))
    }
}

struct AutoRules:View {
    let info:Summary
    let count:Int
    @Environment(\.colorScheme) var cs
    @Binding var expanded:Bool
    var summary:String{
        if count==0{return "按原图大小"}
        if info.done==count{return "已处理 \(count) 张"}
        return info.toCompress==0 ? "全部已达标":"\(info.toCompress) 张需压缩"
    }
    @Environment(\.accessibilityReduceMotion) var reduced
    var body:some View{
        VStack(spacing:0){
            Button{expanded.toggle()}label:{
                HStack(spacing:8){
                    Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold))
                        .foregroundStyle(.secondary).rotationEffect(.degrees(expanded ? 90:0))
                    Text("自动分配上限").font(.system(size:13,weight:.medium))
                    Spacer()
                    Text(summary)
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }.padding(.horizontal,13).frame(height:40).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "已展开":"已收起")
                .help(expanded ? "收起自动分档规则":"查看分档规则与张数")
            if expanded{
                ForEach(AutoTier.allCases,id:\.self){tier in
                    Divider().padding(.horizontal,13)
                    HStack(spacing:6){
                        Text(tier.range)
                        Spacer(minLength:0)
                        Image(systemName:"arrow.right").font(.caption).foregroundStyle(.tertiary)
                        Text(tier.label).fontWeight(.medium).frame(width:56,alignment:.trailing)
                        if count>0{
                            Text("\(info.counts[tier,default:0]) 张").foregroundStyle(.secondary)
                                .frame(width:48,alignment:.trailing)
                        }
                    }.font(.callout).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal,13).frame(height:34)
                }
            }
        }.groupSurface(cs).padding(.top,16)
            .animation(reduced ? nil:.smooth(duration:0.23),value:expanded)
    }
}

struct Inspector:View {
    @ObservedObject var m:Model
    let info:Summary
    @Environment(\.colorScheme) var cs
    @Environment(\.accessibilityReduceMotion) var reduced
    let quick=[500,1000,5000,10000]
    var body:some View{
        VStack(spacing:0){
            HStack{
                Text("压缩设置").font(.system(size:16,weight:.semibold))
                Spacer()
                Button{m.settings=Constraints();m.frames=[:];m.advanced=false;m.showTiers=false;m.controller?.updateSearchMenu()}label:{Image(systemName:"arrow.counterclockwise").font(.body)}
                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("恢复默认设置").disabled(m.locked)
            }.padding(.horizontal,21).padding(.vertical,17)
            ScrollView{
                VStack(alignment:.leading,spacing:0){
                    ModePicker(mode:$m.settings.mode).frame(maxWidth:.infinity).frame(height:31)
                    VStack(alignment:.leading,spacing:0){
                    if m.settings.mode == .automatic {
                        AutoRules(info:info,count:m.rows.count,expanded:$m.showTiers)
                    } else if m.settings.mode == .manual {
                        Picker("上限类型",selection:$m.settings.grouped){
                            Text("统一上限").tag(false);Text("分档上限").tag(true)
                        }.labelsHidden().pickerStyle(.segmented).padding(.top,15)
                        if m.settings.grouped{
                            BandSummary(m:m)
                            Text("证件照尺寸、文件下限和严格小于仅在统一上限下生效。")
                                .font(.caption).foregroundStyle(.secondary).padding(.top,8)
                        }
                        else{
                        HStack{
                            Text("单张文件上限").font(.headline);Spacer()
                            Menu{
                                Section("办事材料与证件照"){ForEach([15,20,30,45,50,100,200,500,1000],id:\.self){k in pick(k)}}
                                Section("照片与作品集"){ForEach([5,8,10,16,20,32,50,200],id:\.self){k in pick(k*1000)}}
                                Section("社交平台参考值"){
                                    pick(4900,"X");pick(7800,"Instagram");pick(9500,"豆瓣相册");pick(15500,"YouTube");pick(19500,"小红书、微博、抖音、图虫")
                                }
                            }label:{Text("预设")}.menuStyle(.borderlessButton).fixedSize().foregroundStyle(.tint)
                        }.padding(.top,23).padding(.bottom,9)
                        HStack{
                            TextField("上限",text:$m.settings.size).font(.system(size:26,weight:.medium,design:.rounded)).monospacedDigit().textFieldStyle(.plain)
                            Picker("单位",selection:$m.settings.unit){ForEach(["KB","MB","B"],id:\.self){Text($0)}}.labelsHidden().frame(width:74)
                        }.padding(.horizontal,13).frame(height:54).groupSurface(cs)
                        LimitSlider(settings:$m.settings).padding(.top,8)
                        HStack(spacing:6){
                            ForEach(quick,id:\.self){k in
                                let on=m.settings.limit==k*1000
                                Button{m.settings.pick(k)}label:{
                                    Text(sizeLabel(k)).font(.system(size:12,weight:on ? .semibold:.regular)).frame(maxWidth:.infinity).frame(height:27)
                                    .foregroundStyle(on ? Color.white:Color.primary)
                                    .background(on ? Color.accentColor:Color.primary.opacity(0.065),in:Capsule())
                                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected:[])
                            }
                        }.padding(.top,10)
                        .animation(reduced ? nil:.smooth(duration:0.16),value:quick.firstIndex(of:(m.settings.limit ?? 0)/1000))
                        DisclosureGroup(isExpanded:$m.advanced){
                            VStack(spacing:11){
                                HStack{Text("文件下限");Spacer();TextField("不限",text:$m.settings.minimum).frame(width:80);Text("KB")}
                                HStack{Text("核对尺寸");Spacer();TextField("宽",text:$m.settings.width).frame(width:53);Text("×");TextField("高",text:$m.settings.height).frame(width:53);Text("px")}
                                Toggle("严格小于上限",isOn:$m.settings.strict).toggleStyle(.checkbox).frame(maxWidth:.infinity,alignment:.leading)
                                Text("核对调整后的尺寸，不自动改变构图。").font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical,10).textFieldStyle(.roundedBorder)
                        }label:{
                            Text(m.settings.extras ? "证件照与更多限制 · 已启用":"证件照与更多限制").font(.system(size:13,weight:.medium))
                        }.padding(.top,20)
                    }
                    }
                    }.id(m.settings.mode)
                    .transition(reduced ? .identity:.opacity.combined(with:.offset(y:5)))
                    if m.settings.mode != .lossless{
                        Button{m.framing=EditTarget(id:"")}label:{
                            HStack(spacing:10){
                                Image(systemName:"crop").font(.system(size:15,weight:.medium)).foregroundStyle(.tint)
                                Text("裁剪与尺寸").fontWeight(.medium)
                                Spacer()
                                Text(!m.stashed.values.isEmpty ? String(m.stashed.values.count)+" 张草稿":m.frames.isEmpty ? "原始":String(m.frames.count)+" 张已调整").font(.callout).foregroundStyle(.secondary)
                                Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }.padding(.horizontal,12).frame(height:43).groupSurface(cs).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(m.rows.isEmpty).padding(.top,18).help("添加照片后，可调整当前、勾选或全部照片")
                    }else{
                        Text("无损优化期间，构图、裁剪与尺寸设置暂不生效。").foregroundStyle(.secondary).font(.caption).padding(.top,12)
                    }
                    if !m.stashed.values.isEmpty && m.settings.mode != .lossless{
                        Text("暂存草稿尚未应用，处理时将使用上一次已应用的设置。").font(.caption).foregroundStyle(.secondary).padding(.top,8)
                    }
                    if !m.activeFrames.isEmpty{
                        Text("裁剪和旋转仅同步部分 EXIF 尺寸与标准 IFD1 缩略图。相机私有预览、XMP 副本及定位仍可能保留。")
                            .font(.caption).foregroundStyle(.secondary).padding(.top,8)
                    }
                    Text("保留内容").font(.headline).padding(.top,19).padding(.bottom,9)
                    VStack(spacing:0){
                        if m.activeFrames.isEmpty{preserve("aspectratio","原始分辨率",.blue);Divider().padding(.leading,44)}
                        preserve("camera.fill","EXIF 等元数据",.indigo)
                    }.groupSurface(cs)
                    Text(m.settings.mode == .lossless ? "逐像素核对，无体积限制。HEIC、HEIF 和无法缩小的文件原样保留。":m.activeFrames.isEmpty ? "优先无损优化。超限时尝试有损压缩。":"将先调整构图或尺寸，再按原文件大小匹配上限。只生成副本，原文件保持不变。")
                        .font(.system(size:12)).foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal:false,vertical:true).padding(.top,12)
                    if let error=m.settings.validation{Label(error,systemImage:"exclamationmark.circle").font(.caption).foregroundStyle(.red).padding(.top,10)}
                }.padding(.horizontal,20).padding(.bottom,14).disabled(m.locked)
                .animation(reduced ? nil:.smooth(duration:0.28),value:m.settings.mode)
                .animation(reduced ? nil:.smooth(duration:0.25),value:m.advanced)
                .animation(reduced ? nil:.smooth(duration:0.22),value:m.settings.grouped)
            }
            actions.padding(.horizontal,20).padding(.top,12).padding(.bottom,20)
        }
    }
    func sizeLabel(_ k:Int)->String{
        if k<1000{return "\(k) KB"}
        return (k%1000==0 ? String(k/1000):String(Double(k)/1000))+" MB"
    }
    func pick(_ k:Int,_ name:String="")->some View{
        Button((name.isEmpty ? "":name+"  ·  ")+sizeLabel(k)){m.settings.pick(k)}
    }
    func preserve(_ icon:String,_ title:String,_ color:Color)->some View{
        HStack(spacing:10){
            Image(systemName:icon).font(.system(size:13,weight:.medium)).foregroundStyle(.white).frame(width:24,height:24).background(color.gradient,in:RoundedRectangle(cornerRadius:6))
            Text(title);Spacer();Image(systemName:"checkmark").font(.system(size:12,weight:.semibold)).foregroundStyle(.tint)
        }.padding(.horizontal,11).frame(height:43)
    }
    var actions:some View{
        VStack(spacing:10){
            if m.busy{
                HStack{Text(m.paused ? "已暂停":info.active>1 ? "正在处理 \(info.active) 张":"正在压缩");Spacer();Text("\(info.done) / \(m.rows.count)")}.font(.callout).monospacedDigit()
                ProgressView(value:info.progress).animation(reduced ? nil:.smooth(duration:0.2),value:info.progress)
                HStack{Button{m.controller?.pause()}label:{Label(m.paused ? "继续":"暂停",systemImage:m.paused ? "play.fill":"pause.fill").frame(maxWidth:.infinity)}.mainAction()
                    Button("停止"){m.controller?.cancel()}.secondaryAction()}
            }else if m.saving{
                ProgressView("正在导出…").controlSize(.small)
            }else{
                if m.finished && info.ready>0 {
                    Text(m.changed ? "设置已修改，旧结果仍可导出。":info.groupedCount>1 ? "已按文件名分组压缩 \(info.groupedCount) 张":info.reused>0 ? "\(info.reused) 张沿用了相似照片的方案":"点击照片对比原图和处理结果。").font(.caption).foregroundStyle(.secondary)
                    if m.changed || m.rows.contains(where:{$0.kind.isEmpty}){
                        actionRun("重新压缩",true)
                        Button("导出已有结果（\(info.selected)）"){m.requestSave()}.buttonStyle(.link).disabled(info.selected==0)
                    }else{
                        HStack{
                            Button{m.requestSave()}label:{Label("导出所选（\(info.selected)）",systemImage:"square.and.arrow.up").frame(maxWidth:.infinity)}.mainAction().disabled(info.selected==0)
                            Button{m.requestRun()}label:{Image(systemName:"arrow.clockwise")}.secondaryAction().help("重新压缩")
                        }
                    }
                }else{
                    Text(m.finished ? "点击未通过的照片查看具体原因。":m.settings.canReuse && m.rows.count>=2 ? "连续编号、体积相近的照片共用方案。":"压缩后可对比原图，再选择导出位置。").foregroundStyle(.secondary).font(.caption)
                    actionRun(m.finished ? "重新压缩":(m.settings.mode == .automatic ? "开始自动压缩":"开始压缩"),m.finished)
                }
            }
        }
    }
    func actionRun(_ label:String,_ again:Bool)->some View{
        Button{m.requestRun()}label:{Label(label,systemImage:again ? "arrow.clockwise":"arrow.down.right.and.arrow.up.left").fontWeight(.semibold).frame(maxWidth:.infinity)}
            .mainAction().disabled(m.locked || m.rows.isEmpty || m.settings.validation != nil).keyboardShortcut(.return,modifiers:.command)
    }
}
extension View{
    func groupSurface(_ scheme:ColorScheme)->some View{
        let shape=RoundedRectangle(cornerRadius:12,style:.continuous)
        return background(.white.opacity(scheme == .dark ? 0.075:0.72),in:shape).overlay(shape.strokeBorder(Color.primary.opacity(0.075),lineWidth:0.7))
    }
}
