import AppKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import Foundation

typealias Obj = [String:Any]
let fs = FileManager.default
let resources = Bundle.main.resourceURL!
let ui = resources.appendingPathComponent("ui")
let session = fs.temporaryDirectory.appendingPathComponent("QingFrame-"+UUID().uuidString,isDirectory:true)

struct Input {
    let url:URL, rel:String, bytes:Int, pixels:CGSize
}
let thumbQueue:OperationQueue = {
    let q=OperationQueue();q.maxConcurrentOperationCount=3;return q
}()
final class SessionFiles {
    var photos = [String:Input]()
    var folder:URL?
}
final class Controller:NSObject,NSApplicationDelegate,NSWindowDelegate,NSToolbarDelegate,NSToolbarItemValidation {
    let model = Model()
    var appearanceItems=[NSMenuItem]()
    var searchItems=[NSMenuItem]()
    var workersItems=[NSMenuItem]()
    var reuseItem:NSMenuItem!
    var requestedWorkers:Int = {
        let saved=UserDefaults.standard.integer(forKey:"workerLimit")
        return [3,4,6].contains(saved) ? saved:0
    }()
    var toolbarItems=[String:NSToolbarItem]()
    var window:NSWindow!
    let preview=SessionFiles()
    var busy=false, importing=false, saving=false,ready=false,paused=false,cancelled=false
    var early=[URL]()
    var checkSampleItem:NSMenuItem?
    private let memoryEvents=DispatchSource.makeMemoryPressureSource(eventMask:[.normal,.warning,.critical],queue:.main)
    private var pressure=false
    private func updatePressure(){
        guard busy,let dir=preview.folder else{return}
        let flag=dir.appendingPathComponent("pressure")
        if pressure{_ = fs.createFile(atPath:flag.path,contents:nil)}
        else if fs.fileExists(atPath:flag.path){try? fs.removeItem(at:flag)}
    }
    var runner:Process?
    private var warm:Worker?
    private func retire(){
        warm?.releaseGate();warm=nil
    }
    private func prepareWorker(){
        guard warm==nil,!busy,!model.rows.isEmpty,model.settings.validation==nil else{return}
        let settings=model.settings
        guard model.rows.contains(where:{ p in
            let adjusted=model.pending(p)?.changed == true
            return settings.mode == .lossless || adjusted || settings.planned(p,adjusted:false) != "原样保留"
        }) else{return}
        warm=try? Worker(session.appendingPathComponent(UUID().uuidString))
        DispatchQueue.main.asyncAfter(deadline:.now()+30){[weak self,weak worker=warm] in
            if let worker,self?.warm === worker{self?.retire()}
        }
    }
    var verified=[String:Obj]()
    // Main-queue only. Coalesce progress for large imports and always drain
    // before marking the batch complete, even after a stop.
    private var pendingRows=[String:Obj]()
    private func flushRows(){
        guard !pendingRows.isEmpty else{return}
        let updates=pendingRows
        pendingRows.removeAll(keepingCapacity:true)
        event("rows",updates)
    }
    private func enqueueRow(_ id:String,_ row:Obj){
        if row["bytes"] != nil {verified[id]=row}
        if pendingRows.isEmpty {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.05){[weak self] in self?.flushRows()}
        }
        pendingRows[id]=row
    }
    var last:URL?
    var latestArgs=Obj()
    func event(_ name:String,_ payload:Any = "") {
        model.receive(name,payload)
        syncToolbar()
    }
    func say(_ msg:String){event("notice",msg)}
    func applicationDidFinishLaunching(_ note:Notification) {
        do {try fs.createDirectory(at:session,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])}
        catch{NSApp.terminate(nil);return}
        memoryEvents.setEventHandler{[weak self] in
            guard let self else{return}
            self.pressure = !self.memoryEvents.data.contains(.normal)
            self.updatePressure()
        }
        memoryEvents.resume()
        let menu=NSMenu()
        func sub(_ name:String)->NSMenu{let item=NSMenuItem();menu.addItem(item);let m=NSMenu(title:name);item.submenu=m;return m}
        let app=sub("轻帧")
        app.addItem(withTitle:"关于轻帧",action:#selector(help),keyEquivalent:"")
        app.addItem(.separator())
        app.addItem(withTitle:"隐藏轻帧",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        app.addItem(withTitle:"退出轻帧",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file=sub("文件")
        file.addItem(withTitle:"添加照片…",action:#selector(openPics),keyEquivalent:"o")
        file.addItem(withTitle:"添加文件夹…",action:#selector(openDir),keyEquivalent:"O")
        file.addItem(.separator())
        file.addItem(withTitle:"关闭",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let edit=sub("编辑")
        for (title,sel,key) in [("撤销","undo:","z"),("重做","redo:","Z"),("剪切","cut:","x"),("复制","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] { edit.addItem(withTitle:title,action:NSSelectorFromString(sel),keyEquivalent:key) }
        let compression=sub("压缩")
        for (tag,name) in ["快速匹配","完整搜索"].enumerated(){
            let item=compression.addItem(withTitle:name,action:#selector(chooseSearch(_:)),keyEquivalent:"")
            item.tag=tag;item.target=self;searchItems.append(item)
        }
        compression.addItem(.separator())
        reuseItem=compression.addItem(withTitle:"按文件名与体积分组加速",action:#selector(toggleReuse(_:)),keyEquivalent:"")
        reuseItem.target=self
        checkSampleItem=compression.addItem(withTitle:"复用前抽检画面",action:#selector(toggleSample(_:)),keyEquivalent:"")
        checkSampleItem?.target=self
        let threads=NSMenu(title:"同时处理")
        compression.addItem(withTitle:"同时处理",action:nil,keyEquivalent:"").submenu=threads
        for count in [0,3,4,6]{
            let title=count==0 ? "自动（按芯片与内存）":"最多 \(count) 张"
            let item=threads.addItem(withTitle:title,action:#selector(chooseWorkers(_:)),keyEquivalent:"")
            item.target=self;item.tag=count;workersItems.append(item)
        }
        updateSearchMenu()
        let view=sub("显示")
        view.addItem(withTitle:"显示或隐藏压缩设置",action:#selector(togglePanel),keyEquivalent:"i")
        view.addItem(.separator())
        let look=NSMenu(title:"外观")
        let title=view.addItem(withTitle:"外观",action:nil,keyEquivalent:"")
        title.submenu=look
        for (tag,name) in ["跟随系统","浅色","深色"].enumerated(){
            let item=look.addItem(withTitle:name,action:#selector(setStyle(_:)),keyEquivalent:"")
            item.tag=tag;item.target=self;appearanceItems.append(item)
        }
        let win=sub("窗口")
        win.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        win.addItem(withTitle:"缩放",action:#selector(NSWindow.performZoom(_:)),keyEquivalent:"")
        NSApp.mainMenu=menu
        let frame=NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:800)
        let rect=NSRect(x:0,y:0,width:min(1100,frame.width-28),height:min(700,frame.height-80))
        window=NSWindow(contentRect:rect,styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        applyStyle(UserDefaults.standard.integer(forKey:"appearance"))
        window.title="轻帧"
        window.minSize=NSSize(width:865,height:574)
        window.isReleasedWhenClosed=false;window.delegate=self
        window.toolbarStyle = .unified
        let bar=NSToolbar(identifier:"QingFrameMain")
        bar.displayMode = .iconOnly;bar.delegate=self
        bar.allowsUserCustomization=false
        window.toolbar=bar
        window.titlebarSeparatorStyle = .automatic
        model.controller=self
        let host=NSHostingController(rootView:Workspace(model:model))
        host.sizingOptions=[]
        window.contentViewController=host
        window.setContentSize(rect.size)
        window.center()
        window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        self.ready=true
        if !early.isEmpty {ingest(early);early=[]}
        syncToolbar()
        #if QA
        testStart(self)
        #endif
    }
    func toolbarDefaultItemIdentifiers(_ toolbar:NSToolbar)->[NSToolbarItem.Identifier] {
        [.flexibleSpace,.init("view"), .space,.init("photos"),.init("folder"),.init("remove"),.space,.init("help"),.init("inspector")]
    }
    func toolbarAllowedItemIdentifiers(_ toolbar:NSToolbar)->[NSToolbarItem.Identifier] {toolbarDefaultItemIdentifiers(toolbar)}
    func toolbar(_ toolbar:NSToolbar,itemForItemIdentifier ident:NSToolbarItem.Identifier,willBeInsertedIntoToolbar:Bool)->NSToolbarItem? {
        let id=ident.rawValue
        if id=="view" {
            let g=NSToolbarItemGroup(itemIdentifier:ident,images:["list.bullet","square.grid.2x2"].map{NSImage(systemSymbolName:$0,accessibilityDescription:nil)!},selectionMode:.selectOne,labels:["列表","缩略图"],target:self,action:#selector(viewMode(_:)))
            g.label="显示方式";g.selectedIndex=0;g.toolTip="切换列表或缩略图"
            toolbarItems[id]=g;return g
        }
        let config:[String:(String,String,Selector)]=[
            "photos":("添加照片","plus",#selector(openPics)),
            "folder":("添加文件夹","folder.badge.plus",#selector(openDir)),
            "remove":("清空队列","trash",#selector(clearQueue)),
            "inspector":("显示或隐藏压缩设置","sidebar.right",#selector(togglePanel)),
            "help":("使用说明","questionmark.circle",#selector(help))]
        guard let (label,icon,selector)=config[id] else{return nil}
        let item=NSToolbarItem(itemIdentifier:ident)
        item.label=label;item.toolTip=label;item.image=NSImage(systemSymbolName:icon,accessibilityDescription:label)
        item.target=self;item.action=selector;toolbarItems[id]=item
        return item
    }
    func validateToolbarItem(_ item:NSToolbarItem)->Bool{
        switch item.itemIdentifier.rawValue{
        case "photos","folder":return !busy && !saving && !importing && model.detail==nil && model.framing==nil && !model.showBands
        case "remove":return !busy && !saving && !importing && !model.rows.isEmpty && model.detail==nil && model.framing==nil && !model.showBands
        default:return true
        }
    }
    func syncToolbar(){
        window?.subtitle=model.rows.isEmpty ? "" : "\(model.rows.count) 张照片"
        window?.toolbar?.validateVisibleItems()
    }
    func updateSearchMenu(){
        checkSampleItem?.state=model.settings.sampleGuard ? .on:.off
        reuseItem?.state=model.settings.reuse ? .on:.off
        for item in workersItems{item.state=requestedWorkers==item.tag ? .on:.off}
        for item in searchItems {item.state=(item.tag==1)==model.settings.fullSearch ? .on:.off}
    }
    @objc func chooseWorkers(_ item:NSMenuItem){
        guard !model.locked else{model.notify("任务结束后可调整并行数量");return}
        requestedWorkers=item.tag
        UserDefaults.standard.set(item.tag,forKey:"workerLimit")
        updateSearchMenu()
        model.notify(item.tag==0 ? "根据处理器和内存自动分配":"同时处理 · "+item.title)
    }
    @objc func toggleSample(_ item:NSMenuItem){
        guard !model.locked else{return}
        model.settings.sampleGuard.toggle()
        updateSearchMenu()
        model.notify(model.settings.sampleGuard ? "文件名分组时，差异大的照片会独立匹配":"已关闭分组画面抽检")
    }
    @objc func toggleReuse(_ item:NSMenuItem){
        guard !model.locked else{model.notify("任务结束后可修改复用设置");return}
        model.settings.reuse.toggle()
        updateSearchMenu()
        model.notify(model.settings.reuse ? "连续编号且大小相近的照片共用方案":"每张照片独立匹配")
    }
    @objc func chooseSearch(_ item:NSMenuItem){
        guard !model.locked else{model.notify("当前任务结束后可切换搜索方式");return}
        model.settings.fullSearch=item.tag==1
        updateSearchMenu()
        model.notify(model.settings.mode == .lossless ? "搜索方式仅用于自动识别和手动限容":"已选择"+item.title)
    }
    @objc func setStyle(_ item:NSMenuItem){
        UserDefaults.standard.set(item.tag,forKey:"appearance")
        applyStyle(item.tag)
    }
    func applyStyle(_ idx:Int){
        let value = (0...2).contains(idx) ? idx:0
        for item in appearanceItems {item.state = item.tag==value ? .on:.off}
        NSApp.appearance = value==0 ? nil:NSAppearance(named:value==1 ? .aqua:.darkAqua)
    }
    @objc func viewMode(_ sender:NSToolbarItemGroup){model.grid=sender.selectedIndex==1}
    @objc func togglePanel(){model.inspector.toggle()}
    @objc func help(){model.help=true}
    @objc func clearQueue(){if !model.rows.isEmpty && !model.locked{model.askClear=true}}
    @objc func openPics(){choose(false)}
    @objc func openDir(){choose(true)}
    func application(_ app:NSApplication,open urls:[URL]){if ready { ingest(urls) } else { early += urls }}
    func choose(_ folders:Bool) {
        guard !busy && !saving && !importing && model.detail == nil,model.framing == nil,!model.showBands else{return}
        let p=NSOpenPanel();p.canChooseFiles = !folders;p.canChooseDirectories=folders;p.allowsMultipleSelection=true;p.prompt="添加"
        if !folders{p.allowedContentTypes=["jpg","jpeg","png","heic","heif","webp"].compactMap{UTType(filenameExtension:$0)}}
        p.beginSheetModal(for:window){ [weak self] r in if r == .OK {self?.ingest(p.urls)} }
    }
    func ingest(_ urls:[URL]){
        guard !busy && !saving && !importing && model.detail == nil,model.framing == nil,!model.showBands else {say("请等待当前操作完成");return}
        importing=true;event("reading")
        var existing=Set(preview.photos.values.map{$0.url.path})
        DispatchQueue.global(qos:.userInitiated).async {
            var added=[String:Input](),items=[Obj](),ignored=0
            func add(_ f:URL,_ rel:String) {
                let ext=f.pathExtension.lowercased()
                guard ["jpg","jpeg","png","heic","heif","webp"].contains(ext),!existing.contains(f.path),
                  let attrs=try? f.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
                  attrs.isRegularFile==true,attrs.isSymbolicLink != true,let size=attrs.fileSize else{ignored+=1;return}
                let id=UUID().uuidString
                existing.insert(f.path);added[id]=Input(url:f,rel:rel,bytes:size,pixels:displayedPixels(f))
                items.append(["id":id,"name":f.lastPathComponent,"rel":rel,"size":size])
            }
            for url in urls where url.isFileURL {
                let u=url.standardizedFileURL.resolvingSymlinksInPath()
                if (try? u.resourceValues(forKeys:[.isDirectoryKey]).isDirectory)==true {
                    let root=u.path.hasSuffix("/") ? u.path:u.path+"/"
                    if let list=fs.enumerator(at:u,includingPropertiesForKeys:[.isDirectoryKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles,.skipsPackageDescendants]) {
                        for case let child as URL in list {
                            if child.hasDirectoryPath {continue}
                            let rel=u.lastPathComponent+"/"+String(child.path.dropFirst(root.count))
                            if child.path.hasPrefix(root) && !rel.split(separator:"/").contains("..") {add(child,rel)}
                        }
                    }
                } else {add(u,u.lastPathComponent)}
            }
            items.sort{ ($0["rel"] as! String).localizedStandardCompare($1["rel"] as! String) == .orderedAscending }
            let batch=items,records=added,skipped=ignored
            DispatchQueue.main.async {
                self.importing=false;self.preview.photos.merge(records){a,_ in a}
                self.event("added",["items":batch,"skipped":skipped]);self.prepareWorker()
            }
        }
    }
    func discard(_ ids:[String]){
        if !busy && !saving {
            for id in ids {
                preview.photos.removeValue(forKey:id);verified.removeValue(forKey:id)
                if let dir=preview.folder,UUID(uuidString:id) != nil{try? fs.removeItem(at:dir.appendingPathComponent(id))}
            }
        }
        if preview.photos.isEmpty{retire()}
        syncToolbar()
    }
    // Signal only a private group owned by our live compressor, never the app's own group.
    private func signalWorker(_ process:Process,_ signal:Int32)->Bool{
        let pid=process.processIdentifier
        guard pid>1,process.isRunning else{return false}
        let group=getpgid(pid)
        return Darwin.kill(group==pid && group != getpgrp() ? -pid:pid,signal)==0
    }
    func pause(){
        if busy && runner==nil {paused.toggle();event("paused",paused);return}
        if let p=runner,p.isRunning {
            let success=signalWorker(p,paused ? SIGCONT:SIGSTOP)
            if success {paused.toggle();event("paused",paused)}
        }
    }
    func cancel(){
        if busy && runner==nil{cancelled=true;paused=false;return}
        if let p=runner,p.isRunning {cancelled=true;if paused{_ = signalWorker(p,SIGCONT)};_ = signalWorker(p,SIGTERM)}
    }
    func start(_ settings:Constraints,ids:[String]) {
        guard !busy && !importing && !saving,!ids.isEmpty else{return}
        let entries:[Obj]=ids.compactMap{id in
            guard let input=preview.photos[id] else{return nil}
            var job:Obj=["id":id,"path":input.url.path,"size":input.bytes]
            job["sourceSize"]=[Int(input.pixels.width),Int(input.pixels.height)]
            job["pixels"]=Int(input.pixels.width*input.pixels.height)
            if settings.mode == .automatic {job["cap"]=AutoTier.forSize(input.bytes).cap}
            if settings.byBand{
                job["cap"]=settings.band(for:input.bytes)?.cap ?? 0
            }
            if let frame=model.processedFrames[id],let plan=frame.plan(input.pixels),plan.changed{
                job["geometry"]=plan.values
                job["turns"]=frame.turns;job["angle"]=frame.angle
            }
            return job
        }
        let ready=warm
        warm=nil
        let dir=ready?.directory ?? session.appendingPathComponent(UUID().uuidString)
        var cfg=settings.config
        if settings.mode != .lossless{cfg["fullSearch"]=settings.fullSearch}
        cfg["sampleGuard"]=settings.sampleGuard
        cfg["reuse"]=settings.canReuse
        cfg["workers"]=requestedWorkers
        latestArgs=cfg
        cfg["ownProcessGroup"]=true
        let hw=ProcessInfo.processInfo
        cfg["memoryGB"]=Int(hw.physicalMemory >> 30)
        cfg["activeCPUs"]=hw.activeProcessorCount
        cfg["thermalPressure"] = hw.thermalState == .serious || hw.thermalState == .critical
        var count:Int32=0, length=MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu",&count,&length,nil,0)==0 && count>0 {
            cfg["performanceCPUs"]=Int(count)
        }
        busy=true;paused=false;cancelled=false;verified.removeAll()
        if let old=preview.folder {try? fs.removeItem(at:old)}
        preview.folder=dir
        do {
            try fs.createDirectory(at:dir,withIntermediateDirectories:false)
            updatePressure()
            let options=cfg
            DispatchQueue.global(qos:.userInitiated).async {
                var pending=[Obj]()
                for (i,item) in entries.enumerated(){
                    var job=item;job["position"]=i+1
                    guard Preflight.eligible(job,options) else{pending.append(job);continue}
                    while DispatchQueue.main.sync(execute:{self.paused && !self.cancelled}){
                        Thread.sleep(forTimeInterval:0.05)
                    }
                    if DispatchQueue.main.sync(execute:{self.cancelled}){break}
                    let result:Obj?=autoreleasepool{
                        do{return try Preflight.copy(job,options,dir)}
                        catch{return ["id":job["id"]!,"kind":"error","reason":"临时文件写入或复核失败"]}
                    }
                    if let row=result,let id=row["id"] as? String {
                        DispatchQueue.main.async{self.enqueueRow(id,row)}
                    }else{pending.append(job)}
                }
                var remaining=options
                remaining["jobs"]=pending
                let request=remaining,empty=pending.isEmpty
                DispatchQueue.main.async{
                    self.flushRows()
                    if empty || self.cancelled {
                        ready?.releaseGate()
                        self.busy=false;self.paused=false
                        self.event("done",self.cancelled ? "stopped":"ok")
                    }else{self.launch(request,dir,ready)}
                }
            }
        }catch{ready?.releaseGate();busy=false;event("done","failed")}
    }
    private func launch(_ cfg:Obj,_ dir:URL,_ ready:Worker?){
        do {
            try JSONSerialization.data(withJSONObject:cfg).write(to:dir.appendingPathComponent("jobs.json"))
            let worker:Worker
            if let ready,ready.process.isRunning{worker=ready}
            else{worker=try Worker(dir)}
            let p=worker.process,pipe=worker.output
            runner=p
            worker.releaseGate()
            if paused{_ = signalWorker(p,SIGSTOP)}
            DispatchQueue.global(qos:.userInitiated).async {
                var buffer=Data()
                while true {
                    let data=pipe.fileHandleForReading.availableData
                    if data.isEmpty {break}
                    buffer.append(data)
                    while let idx=buffer.firstIndex(of:10) {
                        let line=buffer[..<idx];buffer.removeSubrange(...idx)
                        if let row=try? JSONSerialization.jsonObject(with:line) as? Obj,let id=row["id"] as? String {
                            DispatchQueue.main.async {
                                self.enqueueRow(id,row)
                            }
                        }
                    }
                }
                p.waitUntilExit()
                DispatchQueue.main.async{
                    self.flushRows()
                    self.busy=false;self.runner=nil
                    self.event("done",self.cancelled ? "stopped":(p.terminationStatus==0 ? "ok":"failed"))
                }
            }
        }catch{ready?.releaseGate();busy=false;runner=nil;event("done","failed")}
    }
    func save(_ d:Obj){
        guard !busy && !saving,let ids=d["ids"] as? [String],let dir=preview.folder else{return}
        let records=ids.compactMap{id -> (String,Input,Obj)? in
            guard let input=preview.photos[id],let row=verified[id] else{return nil}
            return (id,input,row)
        }
        guard !records.isEmpty else{say("请先选择可导出的照片");return}
        let panel=NSOpenPanel()
        panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.canCreateDirectories=true;panel.prompt="导出到此处"
        panel.message="将在所选位置新建「轻帧导出」文件夹，保留原有目录结构。"
        let args=latestArgs
        func export(_ selected:URL){
            // Normalize the root before joining relative paths. Keep the
            // component-boundary check on every destination.
            let parent=selected.standardizedFileURL
            self.saving=true;self.event("saving")
            DispatchQueue.global(qos:.userInitiated).async {
                var folder=parent.appendingPathComponent("轻帧导出")
                var suffix=1
                while fs.fileExists(atPath:folder.path){suffix+=1;folder=parent.appendingPathComponent("轻帧导出 "+String(suffix))}
                var rows=[Obj](),failed=[String]()
                do {
                    try fs.createDirectory(at:folder,withIntermediateDirectories:false)
                    for (id,photo,row) in records {
                        do{
                            let base=folder.appendingPathComponent(photo.rel)
                            guard base.standardizedFileURL.path.hasPrefix(folder.path+"/") else{throw CocoaError(.fileWriteInvalidFileName)}
                            try fs.createDirectory(at:base.deletingLastPathComponent(),withIntermediateDirectories:true)
                            var out=base,k=1
                            while fs.fileExists(atPath:out.path){k+=1;out=base.deletingLastPathComponent().appendingPathComponent(base.deletingPathExtension().lastPathComponent+" ("+String(k)+")."+base.pathExtension)}
                            let data=try Data(contentsOf:dir.appendingPathComponent(id),options:.mappedIfSafe)
                            guard data.count==row["bytes"] as? Int else{throw CocoaError(.fileReadCorruptFile)}
                            if let expected=row["sourceSHA256"] as? String,Preflight.digest(data) != expected{
                                throw CocoaError(.fileReadCorruptFile)
                            }
                            try data.write(to:out,options:.withoutOverwriting)
                            guard try Data(contentsOf:out,options:.mappedIfSafe)==data else{throw CocoaError(.fileWriteUnknown)}
                            var log=row;log["id"]=nil
                            for name in ["score","worst"]{if let n=row[name] as? Double {log[name]=String(format:"%.1f",n)}}
                            log["original"]=photo.bytes;log["file"]=String(out.path.dropFirst(folder.path.count+1))
                            rows.append(log)
                        }catch{failed.append(photo.rel)}
                    }
                    let report=try JSONSerialization.data(withJSONObject:["settings":args,"files":rows,"failed":failed],options:[.prettyPrinted,.sortedKeys])
                    try report.write(to:folder.appendingPathComponent("压缩报告.json"),options:.withoutOverwriting)
                }catch{
                    DispatchQueue.main.async{ self.saving=false;self.event("saveError","导出目录或报告写入失败，请检查权限和剩余空间。") };return
                }
                let target=folder,count=rows.count,errors=failed.count
                DispatchQueue.main.async{ self.saving=false;self.last=target;self.event("saved",["count":count,"failed":errors,"folder":target.lastPathComponent]) }
            }
        }
        #if QA
        if let dest=ProcessInfo.processInfo.environment["QF_TEST_EXPORT"] {export(URL(fileURLWithPath:dest));return}
        #endif
        panel.beginSheetModal(for:window){result in if result == .OK,let parent=panel.url {export(parent)} }
    }
    func windowShouldClose(_ sender:NSWindow)->Bool{
        if saving {say("请等待导出完成");return false}
        let unsaved=model.finished && !model.exported && !verified.isEmpty
        if busy || unsaved || !model.stashed.values.isEmpty || model.framing != nil {

            let alert=NSAlert();alert.messageText=busy ? "停止本次压缩并退出？":unsaved ? "有结果尚未导出，仍要退出？":"退出并清除本次裁剪草稿？"
            alert.alertStyle = .warning
            alert.informativeText="尚未导出的结果和本次草稿将被清除。原件及已导出的照片会保留。"
            alert.addButton(withTitle:"继续使用");alert.addButton(withTitle:"退出")
            return alert.runModal() == .alertSecondButtonReturn
        }
        return true
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        if window != nil && window.isVisible && !windowShouldClose(window) {return .terminateCancel}
        return .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{true}
    func applicationWillTerminate(_ note:Notification){ retire();cancel();runner?.waitUntilExit();try? fs.removeItem(at:session) }
}
@main enum Main {
    static func main(){
        let app=NSApplication.shared
        let delegate=Controller();app.delegate=delegate;app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate){app.run()}
    }
}
