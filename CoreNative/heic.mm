// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>

// No temporary files or process-wide mutable codec state. The caller owns returned buffers.
template<class T> struct Ref {
    T obj;
    ~Ref() { if (obj) CFRelease(obj); }
    operator T() const { return obj; }
};
extern "C" void qfFree(void *p) { free(p); }

extern "C" void *qfDecode(const uint8_t *bytes, size_t n, int *props) {
    @autoreleasepool {
        Ref<CFDataRef> data{CFDataCreateWithBytesNoCopy(NULL,bytes,n,kCFAllocatorNull)};
        if (!data.obj) return nullptr;
        Ref<CGImageSourceRef> src{CGImageSourceCreateWithData(data,NULL)};
        if (!src.obj || CGImageSourceGetCount(src)!=1 ||
            ![(__bridge NSString *)CGImageSourceGetType(src) isEqual:@"public.heic"]) return nullptr;
        NSDictionary *meta=CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src,0,NULL));
        NSInteger w=[meta[(__bridge id)kCGImagePropertyPixelWidth] integerValue];
        NSInteger h=[meta[(__bridge id)kCGImagePropertyPixelHeight] integerValue];
        if (w<1 || h<1 || w>65000000/h) return nullptr;
        props[0]=int(w); props[1]=int(h);
        props[2]=[meta[(__bridge id)kCGImagePropertyOrientation] intValue];
        props[3]=[meta[(__bridge id)kCGImagePropertyDepth] intValue];
        props[4]=[meta[(__bridge id)kCGImagePropertyHasAlpha] boolValue];
        Ref<CGImageRef> img{CGImageSourceCreateImageAtIndex(src,0,(__bridge CFDictionaryRef)@{(__bridge id)kCGImageSourceShouldCacheImmediately:@YES})};
        if (!img.obj || CGImageGetWidth(img)!=w || CGImageGetHeight(img)!=h) return nullptr;
        CGColorSpaceRef cs=CGImageGetColorSpace(img);
        if (!cs || CGColorSpaceGetModel(cs)!=kCGColorSpaceModelRGB) return nullptr;
        props[3]=MAX(props[3],int(CGImageGetBitsPerComponent(img)));
        void *pixels=calloc(w*h,4);
        if (!pixels) return nullptr;
        Ref<CGContextRef> ctx{CGBitmapContextCreate(pixels,w,h,8,w*4,cs,
                      (uint32_t)kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast)};
        if (!ctx.obj) { free(pixels); return nullptr; }
        CGContextSetBlendMode(ctx,kCGBlendModeCopy);
        CGContextDrawImage(ctx,CGRectMake(0,0,w,h),img);
        CGContextFlush(ctx);
        if (CGImageSourceGetStatusAtIndex(src,0)!=kCGImageStatusComplete) { free(pixels); return nullptr; }
        // A denied hardware decoder can silently leave the context untouched.
        // A real opaque black photo still has 0xff alpha on every pixel.
        if (!props[4]) {
            auto p=static_cast<uint8_t *>(pixels);
            for (NSInteger i=3;i<4*w*h;i+=4) if (p[i]!=255) { free(pixels); return nullptr; }
        }
        return pixels;
    }
}

extern "C" void *qfEncode(const uint8_t *rgb, int w, int h, const uint8_t *icc,
                          size_t iccSize, double quality, bool thumb, size_t *size) {
    @autoreleasepool {
        if (w<1 || h<1 || w>65000000/h || !(quality>=0 && quality<=1)) return nullptr;
        Ref<CGColorSpaceRef> cs{iccSize ? CGColorSpaceCreateWithICCData(
            (__bridge CFDataRef)[NSData dataWithBytes:icc length:iccSize]) :
            CGColorSpaceCreateWithName(kCGColorSpaceSRGB)};
        if (!cs.obj || CGColorSpaceGetModel(cs)!=kCGColorSpaceModelRGB) return nullptr;
        Ref<CGDataProviderRef> provider{CGDataProviderCreateWithData(NULL,rgb,w*h*3,NULL)};
        if (!provider.obj) return nullptr;
        Ref<CGImageRef> image{CGImageCreate(w,h,8,24,3*w,cs,kCGImageAlphaNone,provider,
                                             NULL,false,kCGRenderingIntentDefault)};
        if (!image.obj) return nullptr;
        NSMutableData *output=[NSMutableData data];
        Ref<CGImageDestinationRef> dst{CGImageDestinationCreateWithData(
            (__bridge CFMutableDataRef)output,CFSTR("public.heic"),1,NULL)};
        if (!dst.obj) return nullptr;
        NSDictionary *opts=@{(__bridge id)kCGImageDestinationLossyCompressionQuality:@(quality),
                             (__bridge id)kCGImageDestinationEmbedThumbnail:@(thumb)};
        CGImageDestinationAddImage(dst,image,(__bridge CFDictionaryRef)opts);
        if (!CGImageDestinationFinalize(dst) || !output.length) return nullptr;
        void *result=malloc(output.length);
        if (result) { *size=output.length; memcpy(result,output.bytes,*size); }
        return result;
    }
}
