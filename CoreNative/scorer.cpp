// SPDX-License-Identifier: BSD-3-Clause
// Derived from Pacidus py-ssimulacra2 and JPEG XL. See core/SSIMULACRA2-LICENSE
// and Licenses/libjxl/LICENSE. Local implementation uses Apple Silicon NEON.
// Native RGB patch scorer compatible with ssimulacra2 0.3.0 (see core/SSIMULACRA2-LICENSE).
#include <algorithm>
#include <arm_neon.h>
#include <array>
#include <cmath>
#include <vector>
#include "weights.h"
using namespace std;
using Pixel=array<double,3>;
using Buffer=vector<Pixel>;
using Row=array<double,5>;

static Buffer linear(const unsigned char* px, int count) {
    static const auto lut=[]{
        array<double,256> l;
        for(int i=0;i<256;i++) {
            double s=i/255.;
            l[i]=s<=.04045?s/12.92:pow((s+.055)/1.055,2.4);
        }
        return l;
    }();
    Buffer b(count);
    for(auto& p:b) for(double& v:p)v=lut[*px++];
    return b;
}

static Buffer xyb(const Buffer& b) {
    Buffer out(b.size());
    constexpr double bias=.0037930732552754493;
    for(size_t i=0;i<b.size();i++){
        auto mix=[&](int c){
            auto m=opsin+3*c;
            return cbrt(bias+m[0]*b[i][0]+m[1]*b[i][1]+m[2]*b[i][2])-cbrt(bias);
        };
        double u=mix(0),v=mix(1),y=.5*(u+v);
        out[i]={7*(u-v)+.42,y+.01,mix(2)-y+.55};
    }
    return out;
}

static Buffer halfSize(const Buffer& b,int n){
    int m=(n+1)/2;
    Buffer out(m*m);
    for(int y=0;y<m;y++)for(int x=0;x<m;x++){
        int i=2*y*n+2*x,dx=2*x+1<n,dy=2*y+1<n?n:0;
        for(int c=0;c<3;c++)
            out[y*m+x][c]=.25*(b[i][c]+b[i+dx][c]+b[i+dy][c]+b[i+dx+dy][c]);
    }
    return out;
}

static array<double,6> stats(const Buffer& a,const Buffer& b,int n,int c){
    static const auto kernel=[]{
        array<double,11> k;
        double total=0;
        for(int j=-5;j<=5;j++)total+=(k[j+5]=exp(-j*j/4.5));
        for(double& t:k)t/=total;
        return k;
    }();
    const int N=n*n;
    // One vector holds adjacent pixels. Only eleven horizontal rows need
    // to stay resident for the vertical pass. Preserve double precision and
    // the exact order of the original per-pixel reduction.
    using Pair = float64x2_t;
    struct alignas(16) Stripe { Pair field[5]; };
    int width=(n+1)/2;
    vector<Stripe> ring(11*width);
    vector<Row> line(n+12);
    array<double,6> acc{};
    int filled=-1;
    for(int y=0;y<n;y++){
        while(filled<min(y+5,n-1)){
            int row=++filled;
            for(int x=0;x<n;x++){
                double u=a[row*n+x][c],v=b[row*n+x][c];
                line[x+5]={u,v,u*u,v*v,u*v};
            }
            for(int i=0;i<width;i++){
                Stripe sums{};
                for(int j=0;j<11;j++){
                    const Row& lo=line[2*i+j];
                    const Row& hi=line[2*i+j+1];
                    for(int k=0;k<5;k++)
                        sums.field[k]=vfmaq_n_f64(sums.field[k],Pair{lo[k],hi[k]},kernel[j]);
                }
                ring[(row%11)*width+i]=sums;
            }
        }
        const Stripe *rows[11];
        for(int j=-5;j<=5;j++){
            int t=y+j;
            if(t<0)t=-1-t;
            if(t>=n)t=2*n-1-t;
            rows[j+5]=ring.data()+(t%11)*width;
        }
        for(int i=0;i<width;i++){
            Stripe sums{};
            for(int j=0;j<11;j++)for(int k=0;k<5;k++)
                sums.field[k]=vfmaq_n_f64(sums.field[k],rows[j][i].field[k],kernel[j]);
            for(int lane=0;lane<2;lane++){
                int x=i*2+lane;
                if(x>=n)break;
                auto& f=sums.field;
                double u=f[0][lane],v=f[1][lane],uu=f[2][lane],vv=f[3][lane],uv=f[4][lane];
                double delta=(1+abs(b[y*n+x][c]-v))/(1+abs(a[y*n+x][c]-u))-1.;
                double d=1.-(1.-(u-v)*(u-v))*(2*(uv-u*v)+.0009)/((uu-u*u)+(vv-v*v)+.0009);
                Pixel vals={max(0.,d),max(0.,delta),max(0.,-delta)};
                for(int k=0;k<3;k++){
                    double z=vals[k];
                    acc[k]+=z;
                    acc[k+3]+=z*z*z*z;
                }
            }
        }
    }
    for(int k=0;k<3;k++){
        acc[k]/=N;
        acc[k+3]=sqrt(sqrt(acc[k+3]/N));
    }
    return acc;
}

extern "C" double scoreRGB(const unsigned char* ref,const unsigned char* out,int n){
    if(n<8||n>256)return NAN;
    auto a=linear(ref,n*n),b=linear(out,n*n);
    array<double,6> features[3][6];
    int scales=0;
    for(;scales<6 && n>=8;scales++){
        auto u=xyb(a),v=xyb(b);
        for(int c=0;c<3;c++)features[c][scales]=stats(u,v,n,c);
        a=halfSize(a,n);
        b=halfSize(b,n);
        n=(n+1)/2;
    }
    double s=0;
    int i=0;
    for(auto& channel:features)for(int j=0;j<scales;j++)
        for(double f:channel[j])s+=f*weight[i++];
    s*=.9562382616834844;
    double v=s*(2.326765642916932+s*(-.020884521182843837+6.248496625763138e-5*s));
    return v>0?100-10*pow(v,.6276336467831387):100;
}

// Map all channels (including RGB beneath transparent pixels) to a sorted palette.
#include <unordered_map>
extern "C" int paletteIndices(const unsigned char *src, unsigned count, int channels,
        const unsigned char *palette, unsigned colors, unsigned char *out) {
    if((channels!=3 && channels!=4) || colors>256 || !colors)return 0;
    auto key=[channels](const unsigned char *p){
        unsigned v=0;
        for(int j=0;j<channels;j++)v=(v<<8)|p[j];
        return v;
    };
    unordered_map<unsigned,unsigned char> table;
    for(unsigned i=0;i<colors;i++)table[key(palette+i*channels)]=i;
    for(unsigned i=0;i<count;i++){
        auto pos=table.find(key(src+i*channels));
        if(pos==table.end())return 0;
        out[i]=pos->second;
    }
    return 1;
}

// Inverse of EXIF display orientation and clockwise quarter turns. Map half-open
// pixel bounds so Pillow only transposes the ROI instead of a full large frame.
extern "C" int sourceCrop(int W,int H,int orientation,int turns,int x,int y,int w,int h,int *out){
    if(!out || W<=0 || H<=0 || orientation<1 || orientation>8 || turns<0 || turns>3)return 0;
    int a=orientation>=5?H:W,b=orientation>=5?W:H;
    if(x<0 || y<0 || w<=0 || h<=0 || x>(turns%2?b:a)-w || y>(turns%2?a:b)-h)return 0;
    int u=x,v=y,r=w,s=h;
    if(turns==1){u=y;v=b-x-w;r=h;s=w;}
    if(turns==2){u=a-x-w;v=b-y-h;}
    if(turns==3){u=a-y-h;v=x;r=h;s=w;}
    if(orientation>=5){std::swap(u,v);std::swap(r,s);}
    if(orientation==2 || orientation==3 || orientation==7 || orientation==8)u=W-u-r;
    if(orientation==3 || orientation==4 || orientation==6 || orientation==7)v=H-v-s;
    out[0]=u;out[1]=v;out[2]=u+r;out[3]=v+s;
    return u>=0 && v>=0 && out[2]<=W && out[3]<=H;
}
