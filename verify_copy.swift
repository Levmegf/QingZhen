import Foundation
typealias Obj=[String:Any]
@main enum VerifyCopy {
 static func main()throws{
    let samples=URL(fileURLWithPath:CommandLine.arguments[1])
    let cfg:Obj=["mode":"automatic"]
    var times=[Double]()
    for _ in 0..<9 {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:dir)}
        var jobs=[Obj]()
        for name in ["春日花园.jpg","Frame-0.jpg","Frame-15.png"]{
            let f=samples.appendingPathComponent(name)
            let n=try f.resourceValues(forKeys:[.fileSizeKey]).fileSize!
            let j:Obj=["path":f.path,"id":name,"size":n,"cap":1000000]
            precondition(!Preflight.eligible(j,["mode":"lossless"]))
            precondition(!Preflight.eligible(j,["min":n+1]))
            precondition(!Preflight.eligible(j.merging(["geometry":[1]]){$1},cfg))
            precondition(!Preflight.eligible(j.merging(["cap":n-1]){$1},cfg))
            jobs.append(j)
        }
        let t=Date()
        for j in jobs{
            let result=try Preflight.copy(j,cfg,dir)
            precondition(result?["kind"] as? String=="copy")
        }
        times.append(Date().timeIntervalSince(t)*1000)
    }
    let data=try Data(contentsOf:samples.appendingPathComponent("Frame-0.jpg"))
    precondition(Preflight.jpeg(data+Data([0]))==nil && Preflight.jpeg(data.dropLast(3))==nil)
    print("Swift median ms",times.sorted()[4])
 }
}
