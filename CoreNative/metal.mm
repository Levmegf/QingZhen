// PNG row selection, 8-bit non-interlaced images. Input and output share
// Apple Silicon's unified memory. Integer math, no interpolation or color conversion.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstring>

static const char *shader = R"MSL(
#include <metal_stdlib>
using namespace metal;
inline uint4 residual(device const uchar *src, uint x, uint y, uint pitch, uint channels) {
    uint i=y*pitch+x;
    int a=x>=channels ? src[i-channels] : 0;
    int b=y ? src[i-pitch] : 0;
    int c=(y && x>=channels) ? src[i-pitch-channels] : 0;
    int da=abs(b-c), db=abs(a-c), dc=abs(a+b-2*c);
    int paeth=da<=db && da<=dc ? a : db<=dc ? b : c;
    return (uint4(src[i])-uint4(0,b,a,paeth)) & 255u;
}
kernel void png(device const uchar *src [[buffer(0)]], device uchar *dst [[buffer(1)]],
    constant uint2 &params [[buffer(2)]], uint tid [[thread_index_in_threadgroup]],
    uint3 group [[threadgroup_position_in_grid]]) {
    uint pitch=params.x, y=group.x;
    threadgroup uint4 partial[256];
    threadgroup uint chosen;
    uint4 sum=0;
    for(uint x=tid;x<pitch;x+=256){
        uint4 d=residual(src,x,y,pitch,params.y);
        sum+=min(d,256u-d);
    }
    partial[tid]=sum;
    for(uint k=128;k;k>>=1){
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if(tid<k)partial[tid]+=partial[tid+k];
    }
    uint row=y*(pitch+1);
    if(tid==0){
        uint4 total=partial[0];
        uint best=0;
        for(uint j=1;j<4;j++)if(total[j]<total[best])best=j;
        chosen=best;
        dst[row]=uchar(uint4(0,2,1,4)[best]);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    for(uint x=tid;x<pitch;x+=256)
        dst[row+x+1]=uchar(residual(src,x,y,pitch,params.y)[chosen]);
}
)MSL";

struct Filter {
    id<MTLDevice> device;
    id<MTLCommandQueue> queue;
    id<MTLComputePipelineState> state;
    Filter() {
        device=MTLCreateSystemDefaultDevice();
        if(!device || !device.hasUnifiedMemory)return;
        NSError *err=nil;
        id<MTLLibrary> lib=[device newLibraryWithSource:[NSString stringWithUTF8String:shader]
                                                options:nil error:&err];
        if(!lib){ NSLog(@"PNG Metal %@",err);return; }
        id<MTLFunction> fn=[lib newFunctionWithName:@"png"];
        if(!fn)return;
        state=[device newComputePipelineStateWithFunction:fn error:&err];
        if(state && state.maxTotalThreadsPerThreadgroup>=256)queue=[device newCommandQueue];
    }
};

extern "C" int filterRows(const void *input,void *output,unsigned w,unsigned h,unsigned channels){
    if(!w || !h || !channels || channels>4 || w>65535 || h>65535 || uint64_t(w)*h>16000000)return 0;
    @autoreleasepool {
        @try {
            static Filter gpu;
            if(!gpu.queue)return 0;
            unsigned params[]={w*channels,channels};
            size_t bytes=size_t(params[0])*h;
            id<MTLBuffer> src=[gpu.device newBufferWithBytes:input length:bytes options:MTLResourceStorageModeShared];
            id<MTLBuffer> dst=[gpu.device newBufferWithLength:bytes+h options:MTLResourceStorageModeShared];
            if(!src || !dst)return 0;
            id<MTLCommandBuffer> cmd=[gpu.queue commandBuffer];
            id<MTLComputeCommandEncoder> encoder=[cmd computeCommandEncoder];
            if(!encoder)return 0;
            [encoder setComputePipelineState:gpu.state];
            [encoder setBuffer:src offset:0 atIndex:0];
            [encoder setBuffer:dst offset:0 atIndex:1];
            [encoder setBytes:params length:sizeof(params) atIndex:2];
            [encoder dispatchThreadgroups:MTLSizeMake(h,1,1) threadsPerThreadgroup:MTLSizeMake(256,1,1)];
            [encoder endEncoding];
            [cmd commit];
            [cmd waitUntilCompleted];
            if(cmd.status!=MTLCommandBufferStatusCompleted)return 0;
            memcpy(output,dst.contents,bytes+h);
            return 1;
        } @catch(NSException *ex) { return 0; }
    }
}

// Use the same zlib-ng that ships with Pillow. No dependency on the system's
// libz implementation. Return -1 if the requested size bound is exceeded.
#include <zlib.h>
#include <dlfcn.h>
extern "C" int packRows(const char *path,Bytef *src,unsigned size,Bytef *dst,unsigned cap,
                         int level,int mem,int strategy) {
    static void *lib=dlopen(path,RTLD_LOCAL|RTLD_LAZY);
    if(!lib)return 0;
    static auto init=(decltype(&deflateInit2_))dlsym(lib,"deflateInit2_");
    static auto run=(decltype(&deflate))dlsym(lib,"deflate");
    static auto end=(decltype(&deflateEnd))dlsym(lib,"deflateEnd");
    if(!init||!run||!end)return 0;
    z_stream stream{};
    if(init(&stream,level,Z_DEFLATED,15,mem,strategy,ZLIB_VERSION,sizeof(stream))!=Z_OK)return 0;
    stream.next_in=src; stream.avail_in=size;
    stream.next_out=dst; stream.avail_out=cap;
    auto status=run(&stream,Z_FINISH);
    int n=(status==Z_STREAM_END)?int(stream.total_out):(!stream.avail_out ? -1 : 0);
    end(&stream);
    return n;
}
