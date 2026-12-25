import SwiftUI

private func tone(_ value:Int) -> Color {
    Color(.sRGB,red:Double((value>>16)&255)/255,green:Double((value>>8)&255)/255,blue:Double(value&255)/255)
}

private struct Landscape:View {
    let type:Int
    var body:some View{
        Canvas { g,sz in
            g.scaleBy(x:sz.width/160,y:sz.height/124)
            func gradient(_ colors:[Int],_ start:CGPoint,_ end:CGPoint)->GraphicsContext.Shading{
                .linearGradient(Gradient(colors:colors.map(tone)),startPoint:start,endPoint:end)
            }
            func fill(_ path:Path,_ colors:[Int],_ y:CGFloat,_ x:CGFloat=0){
                let start=CGPoint(x:x,y:y),end=CGPoint(x:160-x,y:125)
                g.fill(path,with:gradient(colors,start,end))
            }
            func dot(_ x:CGFloat,_ y:CGFloat,_ radius:CGFloat,_ color:Int){
                g.fill(Path(ellipseIn:CGRect(x:x-radius,y:y-radius,width:radius*2,height:radius*2)),with:.color(tone(color)))
            }
            func layer(_ points:[CGFloat],_ colors:[Int],_ height:CGFloat,_ x:CGFloat=0){
                var path=Path();path.move(to:CGPoint(x:0,y:points[0]))
                for i in stride(from:1,to:points.count-5,by:6){
                    path.addCurve(to:CGPoint(x:points[i+4],y:points[i+5]),control1:CGPoint(x:points[i],y:points[i+1]),control2:CGPoint(x:points[i+2],y:points[i+3]))
                }
                path.addLine(to:CGPoint(x:160,y:125));path.addLine(to:CGPoint(x:0,y:125));path.closeSubpath()
                fill(path,colors,height,x)
            }
            let rect=Path(CGRect(origin:.zero,size:CGSize(width:160,height:124)))
            let skies=[[0x7655ef,0xf69ac5,0xffca83],[0x19b5f8,0x87eadd,0xffedb0],[0x0a64e5,0x52bbff,0xb4eafa]]
            g.fill(rect,with:gradient(skies[type],.init(x:45,y:0),.init(x:75,y:85)))
            if type==0{
                dot(28,43,14,0xfff4d1)
                layer([72,50,76,44,44,103,55,137,59,141,26,160,32],[0xf3637a,0xffb674],76)
                layer([79,34,82,53,68,88,78,122,83,134,50,160,59],[0x8337cc,0xff5777],87)
                layer([89,42,83,56,112,87,81,122,49,138,53,160,44],[0x4332b6,0xae5ada],75)
            }else if type==1{
                layer([66,32,45,45,89,87,62,122,41,133,60,160,40],[0x0bab81,0x80ef91],66)
                layer([63,22,82,69,52,97,75,130,102,145,96,160,72],[0x4ac7cd,0x0ebc87,0x04805c],56,160)
                layer([95,47,114,64,112,107,94,137,81,146,112,160,94],[0x006caa,0x104da8],86,160)
            }else{
                dot(115,32,13,0xfff6cd)
                layer([68,26,57,27,54,48,62,77,72,92,38,115,53,133,64,144,42,160,46],[0x88dbff,0x288dea],50,148)
                layer([61,12,60,28,42,39,49,60,61,63,80,88,68,111,58,119,82,160,60],[0x2884f0,0x9edfff],49)
                layer([82,27,86,43,50,72,35,86,27,91,86,160,71],[0x0348b2,0x1b75ed,0x17baff],34,91)
                layer([82,27,88,47,50,72,35,60,50,83,72,116,87,138,97,150,89,160,95],[0xb5f8ff,0x5edafa,0x2f96f3],40,56)
                layer([65,48,67,48,93,89,94,120,94,136,73,160,72],[0x11b1f3,0x0257e2],68,119)
                layer([94,46,100,64,69,98,73,125,75,147,108,160,98],[0x0b77ee,0x122abe,0x2a78f4],79)
                layer([98,28,84,74,132,116,98,134,85,152,82,160,83],[0x31cfff,0x2773f1,0x293bc7],95,158)
                layer([107,49,106,65,125,98,112,125,102,143,118,160,113],[0x1832b8,0x0048b0],103)
            }
        }
    }
}
struct PhotoStack:View {
    @Environment(\.colorScheme) var scheme
    func card(_ id:Int)->some View{
        Landscape(type:id).frame(width:142,height:110)
            .clipShape(RoundedRectangle(cornerRadius:10,style:.continuous)).padding(5)
            .background(.white,in:RoundedRectangle(cornerRadius:15,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:15,style:.continuous).stroke(.black.opacity(0.08),lineWidth:0.5))
            .shadow(color:.black.opacity(scheme == .dark ? 0.3:0.14),radius:11,y:7)
            .shadow(color:.black.opacity(0.08),radius:2,y:1)
    }
    var body:some View{
        ZStack{
            card(0).rotationEffect(.degrees(-15)).offset(x:-42,y:-8)
            card(1).rotationEffect(.degrees(15)).offset(x:42,y:-8)
            card(2).offset(y:9)
        }.frame(width:276,height:174).accessibilityHidden(true)
    }
}
