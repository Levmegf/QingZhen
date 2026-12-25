import Foundation

// Missing key = use committed setting. An explicit default means reset on Apply.
struct CropDrafts {
    var values=[String:Framing]()
    func value(_ id:String,_ saved:[String:Framing])->Framing{
        values[id] ?? saved[id] ?? Framing()
    }
    mutating func put(_ edit:Framing,_ id:String,_ saved:[String:Framing]){
        values[id] = edit == (saved[id] ?? Framing()) ? nil : edit
    }
    mutating func sync(_ edit:Framing,to targets:[Photo],saved:[String:Framing])->Bool{
        guard !targets.isEmpty,targets.allSatisfy({edit.plan($0.pixels) != nil}) else{return false}
        for p in targets{put(edit,p.id,saved)}
        return true
    }
    func invalid(_ rows:[Photo])->Photo?{
        rows.first{p in
            guard let draft=values[p.id] else{return false}
            return draft.plan(p.pixels)==nil
        }
    }
    func merged(_ saved:[String:Framing],_ rows:[Photo])->[String:Framing]?{
        var result=saved
        for photo in rows {
            guard let edit=values[photo.id] else{continue}
            guard let plan=edit.plan(photo.pixels) else{return nil}
            result[photo.id]=plan.changed ? edit:nil
        }
        return result
    }
}
