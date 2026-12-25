// SPDX-License-Identifier: MIT
// A single independent HEVC picture, kept in full-range 4:2:0 throughout search.
// All input buffers are borrowed until the synchronous session drains.
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>

extern "C" void *vtImage(const uint8_t *hvcc,size_t hsz,const uint8_t *sample,size_t n,int width,int height) {
    @autoreleasepool {
        if(hsz<23) return NULL;
        size_t off=23,count=0,lens[32];
        const uint8_t *sets[32];
        for(int a=0;a<hvcc[22];a++) {
            if(off+3>hsz)return NULL;
            unsigned type=hvcc[off++]&63, num=hvcc[off]*256+hvcc[off+1];off+=2;
            for(unsigned i=0;i<num;i++) {
                if(off+2>hsz||count>=32)return NULL;
                size_t size=hvcc[off]*256+hvcc[off+1];off+=2;
                if(!size||off+size>hsz)return NULL;
                if(type==32||type==33||type==34){sets[count]=hvcc+off;lens[count++]=size;}
                off+=size;
            }
        }
        CMVideoFormatDescriptionRef fmt=NULL;
        if(CMVideoFormatDescriptionCreateFromHEVCParameterSets(NULL,count,sets,lens,1+(hvcc[21]&3),NULL,&fmt))return NULL;
        auto dim=CMVideoFormatDescriptionGetDimensions(fmt);
        if(dim.width!=width||dim.height!=height||width<1||height<1||width>20000000/height){CFRelease(fmt);return NULL;}
        VTDecompressionSessionRef dec=NULL;
        NSDictionary *props=@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange),
                             (id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
        if(VTDecompressionSessionCreate(NULL,fmt,NULL,(__bridge CFDictionaryRef)props,NULL,&dec)){CFRelease(fmt);return NULL;}
        CMBlockBufferRef bb=NULL; CMSampleBufferRef frame=NULL;
        __block CVPixelBufferRef result=NULL;
        if(!CMBlockBufferCreateWithMemoryBlock(NULL,(void*)sample,n,kCFAllocatorNull,NULL,0,n,0,&bb)
           &&!CMSampleBufferCreateReady(NULL,bb,fmt,1,0,NULL,1,&n,&frame)) {
            VTDecompressionSessionDecodeFrameWithOutputHandler(dec,frame,0,NULL,^(OSStatus status,VTDecodeInfoFlags flags,CVImageBufferRef buf,CMTime pts,CMTime d){
                if(!status&&buf&&!result&&CVPixelBufferGetWidth(buf)==width&&CVPixelBufferGetHeight(buf)==height&&CVPixelBufferGetPixelFormatType(buf)==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)result=CVPixelBufferRetain(buf);
            });
            VTDecompressionSessionWaitForAsynchronousFrames(dec);
        }
        VTDecompressionSessionInvalidate(dec);CFRelease(dec);
        if(frame)CFRelease(frame);if(bb)CFRelease(bb);CFRelease(fmt);
        return result;
    }
}
extern "C" void vtClose(CVPixelBufferRef px) { CVPixelBufferRelease(px); }
extern "C" void *vtEncode(CVPixelBufferRef px,double q,size_t *hsize,size_t *size) {
    @autoreleasepool {
        if(!px||!(q>=0&&q<=1))return NULL;
        VTCompressionSessionRef enc=NULL;
        int w=CVPixelBufferGetWidth(px),h=CVPixelBufferGetHeight(px);
        if(VTCompressionSessionCreate(NULL,w,h,kCMVideoCodecType_HEVC,NULL,NULL,NULL,NULL,NULL,&enc))return NULL;
        __block void *result=NULL;
        // Preserve the source matrix. Without an explicit attachment, macOS may
        // infer BT.709 from the resolution even for BT.601 full-range images.
        CFTypeRef matrix=CVBufferCopyAttachment(px,kCVImageBufferYCbCrMatrixKey,NULL);
        if(!matrix) matrix=CFRetain(kCVImageBufferYCbCrMatrix_ITU_R_601_4);
        CVBufferSetAttachment(px,kCVImageBufferYCbCrMatrixKey,matrix,kCVAttachmentMode_ShouldPropagate);
        VTSessionSetProperty(enc,kVTCompressionPropertyKey_YCbCrMatrix,matrix);
        CFRelease(matrix);
        VTSessionSetProperty(enc,kVTCompressionPropertyKey_RealTime,kCFBooleanFalse);
        VTSessionSetProperty(enc,kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality,kCFBooleanFalse);
        VTSessionSetProperty(enc,kVTCompressionPropertyKey_AllowFrameReordering,kCFBooleanFalse);
        if(!VTSessionSetProperty(enc,kVTCompressionPropertyKey_Quality,(__bridge CFNumberRef)@(q))) {
            VTCompressionSessionEncodeFrameWithOutputHandler(enc,px,kCMTimeZero,CMTimeMake(1,1),NULL,NULL,^(OSStatus status,VTEncodeInfoFlags flags,CMSampleBufferRef frame){
                if(status||!frame||result)return;
                auto fmt=CMSampleBufferGetFormatDescription(frame);
                NSDictionary *atoms=(__bridge NSDictionary*)CMFormatDescriptionGetExtension(fmt,kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
                NSData *hvcc=atoms[@"hvcC"];
                auto bb=CMSampleBufferGetDataBuffer(frame);
                if(!hvcc.length||!bb)return;
                *hsize=hvcc.length;*size=CMBlockBufferGetDataLength(bb);
                result=malloc(*hsize+*size);
                if(!result)return;
                memcpy(result,hvcc.bytes,*hsize);
                if(CMBlockBufferCopyDataBytes(bb,0,*size,(char*)result+*hsize)){free(result);result=NULL;}
            });
            VTCompressionSessionCompleteFrames(enc,kCMTimeInvalid);
        }
        VTCompressionSessionInvalidate(enc);CFRelease(enc);
        return result;
    }
}
