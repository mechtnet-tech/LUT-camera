#include <metal_stdlib>
using namespace metal;

constexpr sampler lutSampler(coord::normalized,
                             address::clamp_to_edge,
                             filter::linear);

kernel void applyLUT(texture2d<half, access::read> inTexture [[texture(0)]],
                     texture2d<half, access::write> outTexture [[texture(1)]],
                     texture3d<half, access::sample> lutTexture [[texture(2)]],
                     constant float &exposure [[buffer(0)]],
                     uint2 gid [[thread_position_in_grid]]) {
    
    if (gid.x >= inTexture.get_width() || gid.y >= inTexture.get_height()) {
        return;
    }
    
    half4 inColor = inTexture.read(gid);
    
    // Apply exposure compensation mathematically
    // exposure is EV (e.g. -2.0 to 2.0). Multiplier is 2^EV.
    half exposureMultiplier = half(exp2(exposure));
    
    half3 exposedColor = inColor.rgb * exposureMultiplier;
    
    // Clamp to valid range before lookup
    exposedColor = clamp(exposedColor, 0.0h, 1.0h);
    
    float3 lutCoords = float3(exposedColor.r, exposedColor.g, exposedColor.b);
    
    half4 outColor = lutTexture.sample(lutSampler, lutCoords);
    outColor.a = inColor.a;
    
    outTexture.write(outColor, gid);
}
