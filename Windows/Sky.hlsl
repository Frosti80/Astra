Texture2D<float4> sky : register(t0);
RWTexture2D<float4> target : register(u0);
cbuffer Scene : register(b0) { float4 data[241]; }
float4 readSky(uint2 p) { return sky.Load(int3(p,0)); }
// Interpolate the curved history more densely during high-speed entry.
float3 meteor(float2 pixel, int offset,int gas) {
    float4 box=data[offset+0], flight=data[offset+1];
    if(any(pixel<box.xy) || any(pixel>box.zw)) return 0;
    float age=flight.x, duration=flight.y, size=flight.w;
    bool fast=flight.z>0;
    float glow=0,thermal=0;
    float speed=length(data[offset+2].zw);
    [loop] for(int k=0;k<44 && k<=age;k++) {
      float4 a0=data[offset+2+k], a1=data[offset+3+k];
      if(any(abs(pixel-a0.xy)>13.0+abs(a1.xy-a0.xy))) continue;
      int count=max(1,int(ceil(length(a1.xy-a0.xy)/1.15)));
      [loop] for(int j=0;j<count;j++){
        float f=float(j)/count, lag=k+f;
        float t=(age-lag)/duration;
        if(t>1 || t<0) continue;
        float4 astro_sample=lerp(a0,a1,f);
        float2 r=pixel-astro_sample.xy;
        float d=dot(r,r);
        if(d>160) continue;
        float velocity=length(astro_sample.zw);
        float2 normal=float2(astro_sample.w,-astro_sample.z)/max(.001f,velocity);
        float p=t;
        float power=(fast ? 1.f : smoothstep(0.,.19,t))*smoothstep(0.,.28,1-t)*(.93+.07*cos(31*t));
        float w=size*(.81+.042*lag), z=d/(w*w);
        float decay=power*exp(-lag/(7.6+max(0.f,1.5-speed)*5))*(1-lag/44);
        float field=.88*exp(-.5*z)+.23*exp(-z/15);
        for(int side=-1;side<=1;side+=2){
            float2 a=r-normal*side*(1.15+.095*lag)*size*(1+.32*sin(p*46+side+age*.056));
            field+=.22*exp(-dot(a,a)/(.62*w*w))*(1+.45*cos(65*p+side*2));
        }
        float energy=field*decay/w*velocity*.4/count;
        if(lag==0) energy+=power*(.89*exp(-d/(2.1*size*size))+.23*exp(-d/(18*size*size)));
        glow+=energy;
        if(fast) thermal+=energy*smoothstep(.72,2.38,velocity);
      }
    }
    float b=saturate(pow(glow,.78));
    float heat=fast ? saturate(thermal/max(glow,.0001f)) : smoothstep(.64,1.5,speed);
    float3 mid=lerp(float3(.46,.13,.8),float3(.28,.29,.88),heat);
    float3 hot=lerp(float3(.86,.61,1),1.0,heat);
    if(fast) {
        mid=lerp(float3(.48,.11,.85),float3(.46,.61,.98),heat);
        hot=lerp(float3(.74,.37,1),float3(.42,.64,1),smoothstep(0.,.5,heat));
        hot=lerp(hot,1.0,smoothstep(.5,.93,heat));
    }
    if(gas>0) {
        float3 hue = gas==1 ? float3(1,.31,.05) : gas==2 ? float3(.63,.39,1)
                   : gas==3 ? float3(1,.16,.46) : float3(.18,1,.53);
        mid=hue*.84;
        hot=lerp(hue,1.0,.18+.82*heat);
    }
    return b<.035 ? 0.0 : lerp(mid*min(1.f,b*1.7),hot,smoothstep(.5,1.,b));
}
[numthreads(8,8,1)]
void drawSky(uint3 threadID:SV_DispatchThreadID) {
    uint2 id=threadID.xy;
    if(any(id>=uint2(data[0].xy))) return;
    float2 dims=data[0].xy;
    float2 pixel=float2(id)+data[1].xy;
    float4 bg=readSky(uint2(pixel+floor((512-dims)*.5)));
    // Hash world coordinates once so hues and grain never shimmer between frames.
    uint n=uint(pixel.x)+512u*uint(pixel.y)+1u;
    n=(n^(n>>16))*0x7feb352du;
    n=(n^(n>>15))*0x846ca68bu;
    n^=n>>16;
    float astro_noise=float(n&65535u)/65535.;
    bool realistic=data[3].w>0;
    float4 cloud=0;
    float2 g=round((pixel-data[2].xy)*data[2].zw)+float2(256,60);
    if(all(g>=0) && all(g<float2(512,120)))
        cloud=readSky(uint2(g)+uint2(0,512));
    float density=data[3].y*(1-.83*smoothstep(.04,.44,cloud.a)*saturate(data[1].z));
    if(density<1) {
        float seed=bg.a;
        if(seed==0 && any(bg.rgb>0)) {
            uint2 pos=uint2(pixel+floor((512-dims)*.5));
            seed=max(max(readSky(pos+uint2(1,0)).a,readSky(pos-uint2(1,0)).a),
                     max(readSky(pos+uint2(0,1)).a,readSky(pos-uint2(0,1)).a));
        }
        if(seed>density || density==0) bg=0.0;
    } else if(density>1 && !any(bg.rgb>0) && astro_noise<(density-1)*.00333) {
        float seed=float(n>>16)/65535.;
        bg=float4(float3(.36,.17,.72)*(.3+.7*seed),seed);
    }
    float3 color=bg.rgb;
    if(any(bg.rgb>0)) {
        float intensity=max(bg.r,max(bg.g,bg.b));
        if(realistic) {
            float roll=float(n>>16)/65536.;
            float3 base=data[4].w>0 ? data[4].rgb : float3(.60,.34,1);
            float3 tone=roll<.03 ? float3(1,.32,.21) :
                        roll<.09 ? float3(1,.81,.38) :
                        roll<.27 ? float3(.95,.97,1) :
                        roll<.49 ? float3(.37,.63,1) : base;
            float jitter=frac(roll*139.75);
            color=lerp(tone,1.0,.18*jitter)*intensity*(.63+.69*frac(roll*77.1));
        } else if(data[4].w>0) color=data[4].rgb*intensity;
        color*=data[3].x;
        if(bg.a>0) color*=1+.064*data[1].w*sin(data[0].z*(.52+bg.a)+bg.a*39);
    }
    if(realistic) color+=float3(.65,.53,1)*pow(astro_noise,5.f)*.018;
    if(cloud.r>0) {
        float3 tint=data[5].w>0 ? data[5].rgb : float3(.57,.24,1);
        float3 hue=lerp(tint,float3(.14,.46,1),.78*saturate(1-2*cloud.g));
        hue=lerp(hue,float3(1,.18,.61),.83*saturate(2*cloud.g-1));
        hue=lerp(hue,float3(1,.78,.70),.9*smoothstep(.12,.95,cloud.b));
        float3 light=hue*cloud.r*data[1].z;
        color=max(color,light);
    }
    [loop] for(int i=0;i<int(data[0].w);i++)
        color=max(color,meteor(pixel,6+47*i,int(data[3].z)));
    target[id]=float4(color.bgr,1);
}
