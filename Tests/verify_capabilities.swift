import Foundation
import ImageIO
import VideoToolbox
print("decode",(CGImageSourceCopyTypeIdentifiers() as! [String]).filter{$0.contains("heic") || $0.contains("avif") || $0.contains("jxl")})
print("encode",(CGImageDestinationCopyTypeIdentifiers() as! [String]).filter{$0.contains("heic") || $0.contains("avif") || $0.contains("jxl")})
print("HEVC hardware decode",VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC))
var list:CFArray?
let status=VTCopyVideoEncoderList(nil,&list)
if status==noErr,let items=list as? [[String:Any]] {
 for item in items where (item[kVTVideoEncoderList_CodecType as String] as? UInt32)==kCMVideoCodecType_HEVC{
  print(item[kVTVideoEncoderList_EncoderID as String] ?? "")
 }
}
