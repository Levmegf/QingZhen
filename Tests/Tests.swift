import ScreenCaptureKit
import AppKit
import SwiftUI
func later(_ delay:Double=0.55,_ action:@escaping ()->Void){DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:action)}
func testStart(_ c:Controller) {
    let env=ProcessInfo.processInfo.environment
    guard let source=env["QF_TEST_INPUT"],let dest=env["QF_TEST_EXPORT"] else{return}
    let m=c.model
    func verifyExport(){
        guard let folder=c.last,
              let data=try? Data(contentsOf:folder.appendingPathComponent("压缩报告.json")),
              let report=try? JSONSerialization.jsonObject(with:data) as? Obj,
              let failures=report["failed"] as? [String],failures.isEmpty,
              let files=report["files"] as? [Obj],files.count==m.stats.selected,!files.isEmpty
        else{fatalError("Missing or incomplete export")}
        for row in files {
            let file=folder.appendingPathComponent(row["file"] as! String)
            let bytes=try! Data(contentsOf:file)
            assert(bytes.count==row["bytes"] as? Int)
            if let cap=row["cap"] as? Int{assert(bytes.count<=cap)}
            if let hash=row["sourceSHA256"] as? String{assert(Preflight.digest(bytes)==hash)}
        }
        print("files verified",files.count)
    }
    func shot(_ name:String){
        let w=c.window.attachedSheet ?? c.window!
        let wid=CGWindowID(w.windowNumber)
        if #available(macOS 14.4,*) {
            Task { @MainActor in
                do{
                    let current=try await SCShareableContent.currentProcess
                    guard let own=current.windows.first(where:{$0.windowID==wid}) else{return}
                    let filter=SCContentFilter(desktopIndependentWindow:own)
                    let cfg=SCStreamConfiguration()
                    cfg.showsCursor=false;cfg.ignoreShadowsSingleWindow=true;cfg.width=Int(w.frame.width*2);cfg.height=Int(w.frame.height*2)
                    let img=try await SCScreenshotManager.captureImage(contentFilter:filter,configuration:cfg)
                    let snapshot=NSBitmapImageRep(cgImage:img)
                    try snapshot.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:dest+"/window-"+name+".png"))
                }catch{print(error)}
            }
        }
    }
    func wait(_ check:@escaping ()->Bool,_ action:@escaping ()->Void){
        later(0.28){ if check(){action()}else{wait(check,action)} }
    }
    later(180){print("timed out");fflush(stdout);c.verified.removeAll();NSApp.terminate(nil)}
    c.applyStyle(1)
    var tasks=[()->Void]()
    func step(_ action:@escaping ()->Void){tasks.append(action)}
    func advance(){
        if !tasks.isEmpty {let next=tasks.removeFirst();next();later(0.95){advance()}}
    }
    for (i,k) in LimitScale.stops.enumerated(){
        let x=LimitScale.position(Double(k))*254
        assert(LimitScale.resolve(x+3,width:254,latch:nil).0==k)
        assert(LimitScale.resolve(x+6,width:254,latch:i).0==k)
        var c=Constraints();c.pick(k);assert(c.limit==k*1000)
    }
    let values=(0...254).map{LimitScale.resolve(Double($0),width:254,latch:nil).0}
    assert(values==values.sorted())
    assert(m.settings.mode == .automatic)
    for (bytes,tier) in [(0,AutoTier.original),(999999,.original),(1000000,.one),(1000001,.one),(4999999,.one),(5000000,.five),(5000001,.five),(9999999,.five),(10000000,.ten),(10000001,.ten),(19999999,.ten),(20000000,.ten),(20000001,.ten),(180000000,.ten)] {
        assert(AutoTier.forSize(bytes)==tier)
    }
    var custom=Constraints()
    custom.mode = .manual
    for k in [500,1000,5000,10000]{
        custom.pick(k);assert(custom.config["cap"] as? Int == k*1000)
    }
    custom.strict=true;assert(custom.config["cap"] as? Int == 9999999)
    custom.width="2";assert(custom.validation != nil)
    custom.mode = .automatic
    assert(custom.validation == nil && custom.config["w"]==nil && custom.config["cap"]==nil)
    custom.mode = .lossless
    assert(custom.config["cap"] as? Int == 0)
    assert(!m.settings.fullSearch && m.settings.canReuse)
    c.toggleReuse(c.reuseItem);assert(!m.settings.canReuse)
    c.toggleReuse(c.reuseItem);assert(m.settings.canReuse)
    assert(c.workersItems.map(\.tag)==[0,3,4,6])
    c.chooseSearch(c.searchItems[1]);assert(m.settings.fullSearch && !m.settings.canReuse)
    c.chooseSearch(c.searchItems[0]);assert(!m.settings.fullSearch)
    m.toast=nil
    var preset=Constraints();preset.mode = .manual;preset.grouped=true;preset.bands=SizeBand.standard
    assert(preset.validation==nil && preset.band(for:999999)==nil)
    for (n,c) in [(1000000,1),(4999999,1),(5000000,5),(9999999,5),(10000000,10),(19999999,10),(20000000,20),(49999999,20),(50000000,50),(180000000,50)]{
        assert(preset.band(for:n)?.cap==c*1000000)
    }
    preset.bands.append(SizeBand(from:"0.5",to:"1.1",amount:"200",unit:"KB"))
    assert(preset.validation != nil)
    preset.bands[5].to="1";assert(preset.validation == nil && preset.band(for:750000)?.cap==200000)
    var level=Framing()
    level.straighten(CGSize(width:100,height:10))
    assert(level.angle == -5.7)
    level.straighten(CGSize(width:10,height:100))
    assert(level.angle==0)
    level.turn(1);level.turn(1)
    assert(level.plan(CGSize(width:600,height:400))!.changed)
    let example=Framing(ratio:"4:5",mode:.long,first:"800",x:0.42,y:0.35,fraction:0.86,turns:1,angle:4.2)
    assert(example.plan(CGSize(width:2000,height:1072))!.label=="640 × 800")
    var portrait=example;portrait.mode = .exact;portrait.first="1200";portrait.second="1200"
    assert(portrait.plan(CGSize(width:300,height:220))==nil)
    portrait.noUpscale=false
    assert(portrait.plan(CGSize(width:300,height:220))!.label=="1200 × 1200")
    do {
        let photos=["A","B","C"].map{Photo(id:$0,name:$0,rel:$0,size:321,file:URL(fileURLWithPath:"/tmp"),pixels:CGSize(width:1700,height:1300))}
        var drafts=CropDrafts(),a=Framing(),b=Framing()
        a.ratio="4:5";a.fraction=0.64;a.x=0.13;a.y=0.77;a.angle=5.3
        b.mode = .width;b.first="700";b.turn(1)
        let saved=["C":b]
        drafts.put(a,"A",saved);drafts.put(b,"B",saved)
        assert(drafts.value("A",saved)==a && drafts.value("B",saved)==b)
        assert(drafts.sync(a,to:[photos[2]],saved:saved))
        assert(drafts.value("B",saved)==b && drafts.value("C",saved)==a)
        var invalid=b;invalid.first=""
        drafts.put(invalid,"B",saved)
        assert(drafts.merged(saved,photos)==nil && drafts.invalid(photos)?.id=="B")
        drafts.put(b,"B",saved);drafts.put(Framing(),"C",saved)
        assert(drafts.merged(saved,photos)==["A":a,"B":b])
        assert(drafts.sync(a,to:photos,saved:saved))
        drafts.values["C"]=nil
        assert(drafts.merged(saved,photos)==["A":a,"B":a,"C":b])
        print("drafts switch, sync, reset, discard and atomic apply passed")
    }
    if env["QF_COPY"] != nil {
        later(0.3){c.ingest([URL(fileURLWithPath:source)])}
        wait({!m.reading && !m.rows.isEmpty}){
            m.run()
            wait({m.finished}){
                assert(m.stats.ready==m.rows.count && m.rows.allSatisfy{$0.data["route"] as? String=="swiftCopy"})
                assert(!fs.fileExists(atPath:c.preview.folder!.appendingPathComponent("jobs.json").path))
                print("Swift copy only",m.stats.ready)
                fflush(stdout);c.verified.removeAll();NSApp.terminate(nil)
            }
        }
        return
    }
    if env["QF_BURST"] != nil{
        later(1.1){c.ingest([URL(fileURLWithPath:source)])}
        wait({!m.reading && !m.rows.isEmpty}){
            m.settings.mode = .manual;m.settings.grouped=false;m.settings.pick(500)
            m.run()
            if env["QF_CONTROL_TEST"] != nil{
                later(0.2){
                    c.pause()
                    print("paused",c.paused)
                    later(0.2){
                        c.cancel()
                        wait({m.finished}){
                            print("cancelled",c.cancelled)
                            fflush(stdout);c.verified.removeAll();NSApp.terminate(nil)
                        }
                    }
                }
                return
            }
            wait({m.finished}){
                print("verified",m.stats.ready,"reused",m.stats.reused,"failed",m.stats.errors)
                assert(m.stats.ready==m.rows.count && m.stats.reused>0)
                assert(m.stats.groupedCount==m.rows.count)
                assert(m.rows.allSatisfy{($0.data["attempted"] as? [String])?.count==1})
                later(1.2){shot("burst");later(2.0){
                    m.save()
                    wait({!m.saving}){
                verifyExport()
                        print("export",c.last?.path ?? "-")
                        fflush(stdout);c.verified.removeAll();NSApp.terminate(nil)
                    }
                }}
            }
        }
        return
    }
    step{shot("light")}
    step{m.settings.mode = .manual}
    step{shot("manual")}
    step{m.settings.grouped=true;m.settings.bands=SizeBand.standard;c.ingest([URL(fileURLWithPath:source)])}
    step{shot("added")}
    step{m.showBands=true}
    step{shot("bands")}
    step{m.showBands=false}
    step{
        let p=m.rows.first(where:{$0.name=="静物细节.jpg"}) ?? m.rows[0]
        m.stashed.put(example,p.id,m.frames)
        if let second=m.rows.first(where:{$0.id != p.id}){
            var square=Framing()
            square.ratio="1:1";square.fraction=0.8
            m.stashed.put(square,second.id,m.frames)
        }
        m.framing=EditTarget(id:p.id)
    }
    step{shot("single")}
    step{m.framing=nil;m.stashed=CropDrafts();c.applyStyle(2)}
    let chosenNames=["静物细节.jpg","手持照片.heic","花园全景.png"]
    step{
        let group=m.rows.filter{chosenNames.contains($0.name)}
        if let photo=group.first(where:{$0.name=="静物细节.jpg"}){
            m.framing=EditTarget(id:photo.id,subset:Set(group.map(\.id)))
        }
    }
    step{shot("subset")}
    step{m.framing=nil}
    step{m.apply(example,to:m.rows);m.framing=EditTarget(id:"")}
    step{shot("batch")}
    step{m.framing=nil;c.applyStyle(1)}
    step{
        m.apply(Framing(),to:m.rows)
        let subset=m.rows.filter{chosenNames.contains($0.name)}
        m.apply(example,to:subset)
        assert(m.frames.count==subset.count)
        c.window.setContentSize(NSSize(width:896,height:563))
    }
    step{shot("compact")}
    step{
        c.window.setContentSize(NSSize(width:1100,height:700));c.window.center()
        m.run()
        later(0.35){c.pause();later(0.18){if c.paused{c.pause()}}}
        wait({m.finished}){
            for p in m.rows where p.output != nil {
                if let cap=m.settings.band(for:p.size)?.cap{
                    assert(p.data["cap"] as? Int == cap && p.output!<=cap)
                }
                if let plan=m.pending(p){assert(p.data["geometry"] as? [Int]==plan.values)}
                else{assert(p.data["geometry"]==nil);if p.size<1000000{assert(p.kind=="copy")}}
            }
            step{shot("list")}
            step{(c.toolbarItems["view"] as? NSToolbarItemGroup)?.selectedIndex=1;m.grid=true;c.applyStyle(2)}
            step{shot("grid")}
            step{if let p=m.rows.first(where:{$0.kind=="lossy"}){m.show(p)}}
            step{shot("preview")}
            step{m.detail=nil}
            step{m.save()}
            step{wait({!m.saving}){
                verifyExport()
                print("results",m.stats.ready,m.stats.selected,m.stats.errors,c.last?.path ?? "-")
                fflush(stdout);c.verified.removeAll();NSApp.terminate(nil)
            }}
            later(1.05){advance()}
        }
    }
    later(1.2){advance()}
}
