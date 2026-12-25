import AppKit
let img=NSImage(contentsOfFile:"App/ui/logo.svg")!
let path=CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath:path,withIntermediateDirectories:true)
for base in [16,32,128,256,512] {
    for k in 1...2 {
        let dim=base*k
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:dim,pixelsHigh:dim,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
        let d=CGFloat(dim)
        img.draw(in:NSRect(x:d*0.07,y:d*0.07,width:d*0.86,height:d*0.86))
        NSGraphicsContext.restoreGraphicsState()
        let file="icon_\(base)x\(base)"+(k==2 ? "@2x":"")+".png"
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:path+"/"+file))
    }
}
func be(_ x:Int)->Data{withUnsafeBytes(of:UInt32(x).bigEndian){Data($0)}}
var data=Data()
for (type,name) in [("icp4","16x16"),("ic11","16x16@2x"),("icp5","32x32"),("ic12","32x32@2x"),("ic07","128x128"),("ic13","128x128@2x"),("ic08","256x256"),("ic14","256x256@2x"),("ic09","512x512"),("ic10","512x512@2x")]{
    let png=try Data(contentsOf:URL(fileURLWithPath:path+"/icon_"+name+".png"))
    data.append(Data(type.utf8));data.append(be(8+png.count));data.append(png)
}
try (Data("icns".utf8)+be(8+data.count)+data).write(to:URL(fileURLWithPath:path).deletingPathExtension().appendingPathExtension("icns"))
