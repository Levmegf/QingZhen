import Foundation
import ImageIO
import CryptoKit

enum Preflight {
    // Conservative subset of engine.metadata. Defer unfamiliar containers and
    // markers to the full validator. Never re-serialize metadata during a copy.
    static func digest(_ data:Data)->String{
        Data(SHA256.hash(data:data)).base64EncodedString()
    }
    static func jpeg(_ data:Data)->Int?{
        guard data.starts(with:[255,216]) else{return nil}
        var p=2,meta=0,scans=0
        while p<data.count {
            guard data[p]==255 else{return nil}
            while p<data.count && data[p]==255{p+=1}
            guard p<data.count else{return nil}
            let tag=data[p];p+=1
            if tag==217{return p==data.count && scans>0 ? meta:nil}
            guard p+2<=data.count else{return nil}
            let n=Int(data[p])*256+Int(data[p+1])
            guard n>=2,p+n<=data.count else{return nil}
            if (224...239).contains(tag) || tag==254{
                guard scans==0 else{return nil}
                let b=data[(p+2)..<(p+n)]
                func prefix(_ s:String)->Bool{b.starts(with:s.utf8)}
                switch tag{
                case 224:guard prefix("JFIF\0") else{return nil}
                case 225:guard prefix("Exif\0\0") || prefix("http://ns.adobe.com/x") else{return nil}
                case 226:guard prefix("ICC_PROFILE\0") else{return nil}
                case 237,254:break
                case 238:guard prefix("Adobe"),b.last==1 else{return nil}
                default:return nil
                }
                for s in ["MotionPhoto","MicroVideo","hdrgm:","GainMap"] where b.range(of:Data(s.utf8)) != nil{return nil}
                meta+=n+2
            }
            p+=n
            if tag==218{
                scans+=1
                while let q=data[p...].firstIndex(of:255),q+1<data.count{
                    let next=data[q+1]
                    if next != 0 && !(208...215).contains(next){p=q;break}
                    p=q+2
                }
                guard p<data.count,data[p]==255 else{return nil}
            }
        }
        return nil
    }
    static func eligible(_ j:Obj,_ cfg:Obj)->Bool{
        guard cfg["mode"] as? String != "lossless",j["geometry"]==nil,
              let n=j["size"] as? Int, n>0,n<=180_000_000,n>=(cfg["min"] as? Int ?? 0),
              let cap=(j["cap"] ?? cfg["cap"]) as? Int else{return false}
        return n<=cap || (cap==0 && cfg["mode"] as? String=="bands")
    }
    static func copy(_ j:Obj,_ cfg:Obj,_ dir:URL)throws->Obj?{
        guard eligible(j,cfg),let id=j["id"] as? String,let path=j["path"] as? String,
              let size=j["size"] as? Int else{return nil}
        let url=URL(fileURLWithPath:path),ext=url.pathExtension.lowercased()
        let types=["jpg":"public.jpeg","jpeg":"public.jpeg","png":"public.png","webp":"org.webmproject.webp","heic":"public.heic","heif":"public.heic"]
        guard let type=types[ext],
              (try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize)==size,
              let data=try? Data(contentsOf:url),data.count==size,
              let src=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetType(src) as String? == type,
              CGImageSourceGetCount(src)==1,
              let props=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=65_000_000/h else{return nil}
        if (cfg["w"] as? Int ?? 0)>0{
            guard w==cfg["w"] as? Int,h==cfg["h"] as? Int,
                  (props[kCGImagePropertyOrientation] as? Int ?? 1)==1,!ext.hasPrefix("hei") else{return nil}
        }
        var meta:Int?
        if type=="public.jpeg"{
            guard let n=jpeg(data) else{return nil}
            meta=n
        }else if ext=="png"{
            guard data.suffix(12)==Data([0,0,0,0,73,69,78,68,174,66,96,130]),data.range(of:Data("acTL".utf8))==nil else{return nil}
        }else if ext=="webp"{
            guard data.range(of:Data("ANIM".utf8))==nil else{return nil}
        }else if data.range(of:Data("moov".utf8)) != nil{return nil}
        guard CGImageSourceCreateImageAtIndex(src,0,[kCGImageSourceShouldCacheImmediately:true] as CFDictionary) != nil,
              CGImageSourceGetStatusAtIndex(src,0) == .statusComplete else{return nil}
        let dest=dir.appendingPathComponent(id)
        try data.write(to:dest,options:.withoutOverwriting)
        guard try Data(contentsOf:dest,options:.mappedIfSafe)==data else{throw CocoaError(.fileReadCorruptFile)}
        var result:Obj=["id":id,"kind":"copy","bytes":size,"width":w,"height":h,"route":"swiftCopy","sourceSHA256":digest(data)]
        if let meta{result["meta"]=meta}
        if let n=(j["cap"] ?? cfg["cap"]) as? Int,n>0{result["cap"]=n}
        else{result["cap"]=NSNull()}
        return result
    }
}
