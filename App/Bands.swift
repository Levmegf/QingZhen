import SwiftUI

struct SizeBand:Identifiable,Equatable,Codable {
    var id=UUID()
    var from:String,to:String,amount:String,unit:String="MB"
    static var standard:[Self] {
        [("1","5"),("5","10"),("10","20"),("20","50"),("50","")].map {Self(from:$0.0,to:$0.1,amount:$0.0)}
    }
    static var automatic:[Self] { Array(standard.prefix(2))+[Self(from:"10",to:"",amount:"10")] }
    static func parse(_ s:String,_ scale:Double=1e6)->Int?{
        guard !s.isEmpty,s.allSatisfy({"0123456789.".contains($0)}),let value=Double(s) else{return nil}
        let n=value*scale
        guard n>=0,n<=1e10,abs(n-n.rounded())<0.00001 else{return nil}
        return Int(n.rounded())
    }
    var lower:Int?{Self.parse(from)}
    var upper:Int?{to.isEmpty ? Int.max:Self.parse(to)}
    var cap:Int?{Self.parse(amount,unit=="MB" ? 1e6:1000)}
    func matches(_ size:Int)->Bool{
        guard let l=lower,let h=upper else{return false}
        return l<=size && size<h
    }
    static func validate(_ rows:[Self])->String?{
        if rows.isEmpty{return "请至少添加一个区间。"}
        for (i,r) in rows.enumerated(){
            guard let l=r.lower,let h=r.upper,l<h,let c=r.cap,c>0 else{return "第 \(i+1) 行的大小区间或上限无效。"}
            for (j,prev) in rows.prefix(i).enumerated(){
                if l < (prev.upper ?? 0) && (prev.lower ?? 0)<h{return "第 \(j+1) 行和第 \(i+1) 行有重叠，请修改区间。"}
            }
        }
        return nil
    }
    var object:Obj{
        var o:Obj=["minInclusive":lower ?? 0,"cap":cap ?? 0]
        if !to.isEmpty{o["maxExclusive"]=upper ?? 0}
        return o
    }
    static let savedKey="custom-size-bands"
    static var saved:[Self]?{
        guard let data=UserDefaults.standard.data(forKey:savedKey),let v=try? JSONDecoder().decode([Self].self,from:data),validate(v)==nil else{return nil}
        return v
    }
}
struct BandEditor:View{
    @ObservedObject var m:Model
    @LocalState var draft:[SizeBand]
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var cs
    var issue:String?{SizeBand.validate(draft)}
    var body:some View{
        VStack(alignment:.leading,spacing:16){
            HStack{
                Text("批量文件上限").font(.title2.bold())
                Spacer()
                Menu("载入预设"){
                    Button("阶梯压缩 · 5 档"){draft=SizeBand.standard}
                    Button("沿用自动识别"){draft=SizeBand.automatic}
                    if let saved=SizeBand.saved{Button("上次使用的分档"){draft=saved}}
                }.fixedSize()
            }
            Text("按每张原图的大小匹配。包含起点，不含终点，终点留空表示不限。").foregroundStyle(.secondary)
            HStack(spacing:10){
                Text("起点（MB）").frame(width:92)
                Color.clear.frame(width:14)
                Text("终点（MB）").frame(width:92)
                Color.clear.frame(width:22)
                Text("每张上限").frame(width:158)
                Text("匹配").frame(width:56)
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal,12)
            ScrollView{
                VStack(spacing:0){
                    ForEach($draft){$r in
                        HStack(spacing:10){
                            TextField("0",text:$r.from).frame(width:92)
                            Text("–").foregroundStyle(.secondary).frame(width:14)
                            TextField("不限",text:$r.to).frame(width:92)
                            Image(systemName:"arrow.right").foregroundStyle(.secondary).frame(width:22)
                            HStack(spacing:6){
                                TextField("上限",text:$r.amount).frame(width:82)
                                Picker("单位",selection:$r.unit){Text("MB").tag("MB");Text("KB").tag("KB")}.labelsHidden().frame(width:70)
                            }
                            Text("\(m.rows.filter{r.matches($0.size)}.count) 张").foregroundStyle(.secondary).frame(width:56)
                            Button{let id=r.id;draft.removeAll{$0.id==id}}label:{Image(systemName:"minus.circle")}.buttonStyle(.borderless).help("移除区间")
                        }.textFieldStyle(.roundedBorder).multilineTextAlignment(.center).monospacedDigit().frame(height:46).padding(.horizontal,12)
                        if r.id != draft.last?.id{Divider().padding(.horizontal,12)}
                    }
                }.groupSurface(cs)
            }.frame(height:244)
            HStack{
                Button{
                    if let first=draft.first,let lower=first.lower,lower>0{
                        draft.insert(SizeBand(from:"0",to:first.from,amount:"500",unit:"KB"),at:0)
                    }else if let last=draft.last,last.to.isEmpty,let start=last.lower,start<180000000{
                        let mid=String(min(180,max(start/1000000+1,(start/1000000)*2)))
                        draft[draft.count-1].to=mid
                        draft.append(SizeBand(from:mid,to:"",amount:mid))
                    }else{
                        let start=draft.last?.to ?? "0"
                        draft.append(SizeBand(from:start,to:"",amount:start=="0" ? "1":start))
                    }
                }label:{Label("添加区间",systemImage:"plus")}
                Spacer()
                Text("未匹配 \(m.rows.filter{p in !draft.contains{$0.matches(p.size)}}.count) 张").foregroundStyle(.secondary)
            }
            Text(issue ?? "区间外的照片原样保留。如已指定裁剪或缩放，只应用这些调整。")
                .font(.callout).foregroundStyle(issue == nil ? Color.secondary:Color.red)
            Divider()
            HStack{
                Text("应用后保存这组分档").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("应用分档"){
                    guard issue==nil else{return}
                    let result=draft.sorted{($0.lower ?? 0)<($1.lower ?? 0)}
                    m.settings.bands=result;m.settings.grouped=true
                    if let data=try? JSONEncoder().encode(result){UserDefaults.standard.set(data,forKey:SizeBand.savedKey)}
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(issue != nil)
            }
        }.padding(22).frame(width:620)
    }
}
struct BandSummary:View{
    @ObservedObject var m:Model
    @Environment(\.colorScheme) var cs
    var body:some View{
        let hits=m.rows.filter{p in m.settings.band(for:p.size) != nil}.count
        Button{m.showBands=true}label:{
            HStack{
                Image(systemName:"slider.horizontal.3").foregroundStyle(.tint).font(.title3)
                VStack(alignment:.leading,spacing:3){
                    Text("批量文件上限").fontWeight(.medium)
                    Text("\(m.settings.bands.count) 个区间 · 匹配 \(hits) 张").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("编辑").foregroundStyle(.tint)
                Image(systemName:"chevron.right").font(.caption).foregroundStyle(.tertiary)
            }.padding(12).groupSurface(cs).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.top,12)
        Text("根据原图大小分别限容，区间外不压缩。").font(.callout).foregroundStyle(.secondary).padding(.top,8)
    }
}
