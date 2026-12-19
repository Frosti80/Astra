"""Generate the Direct3D shader from Astra's Metal artwork and flight model."""
from pathlib import Path
import re
s=Path('../Sky.metal').read_text()
s='''Texture2D<float4> sky : register(t0);
RWTexture2D<float4> target : register(u0);
cbuffer Scene : register(b0) { float4 data[241]; }
'''+s[s.index('// Interpolate'):]
s=s.replace('constant float4 *track','int offset').replace('track[','data[offset+').replace('data+6+','6+')
s=s[:s.index('kernel void')]+'''[numthreads(8,8,1)]
void drawSky(uint3 threadID:SV_DispatchThreadID) {
    uint2 id=threadID.xy;
    if(any(id>=uint2(data[0].xy))) return;
'''+s[s.index('    float2 dims='):]
s=s.replace('output.write(float4(color,1),id);','target[id]=float4(color.bgr,1);')
s=s.replace('mix(', 'lerp(').replace('fract(', 'frac(').replace('sky.read(', 'readSky(')
s=s.replace('// Interpolate','float4 readSky(uint2 p) { return sky.Load(int3(p,0)); }\n// Interpolate')
s=re.sub(r'float[234]\((1|0|13)\)',r'\1.0',s)
s=re.sub(r'\b(sample|noise)\b',r'astro_\1',s)
s=s.replace('for(int k=', '[loop] for(int k=').replace('for(int j=', '[loop] for(int j=').replace('for(int i=', '[loop] for(int i=')
Path('Sky.hlsl').write_text(s)
