//
//  Shaders.metal
//  neara
//
//  Created by Helloyunho on 11/29/26.
//

#include <metal_stdlib>
using namespace metal;

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut displayVertex(
    uint vertexID [[vertex_id]]
) {
    const float2 positions[] = {
        float2(-1,  1),
        float2(-1, -1),
        float2( 1,  1),
        float2( 1, -1)
    };

    const float2 uvs[] = {
        float2(0, 0),
        float2(0, 1),
        float2(1, 0),
        float2(1, 1)
    };

    VertexOut out;
    out.position = float4(
        positions[vertexID], 0, 1
    );
    out.uv = uvs[vertexID];

    return out;
}

fragment float4 displayFragment(
    VertexOut in [[stage_in]],
    texture2d<float> screenTexture [[texture(0)]]
) {
    constexpr sampler s(
        mag_filter::linear,
        min_filter::linear,
        address::clamp_to_edge
    );

    return screenTexture.sample(s, in.uv);
}

static inline float4 ycbcrBT709ToRGBA(float y, float2 cbcr) {
    float r = y + 1.5748 * cbcr.y;
    float g = y - 0.187324 * cbcr.x - 0.468124 * cbcr.y;
    float b = y + 1.8556 * cbcr.x;
    return float4(clamp(float3(r, g, b), 0.0, 1.0), 1.0);
}

static inline float4 ycbcrBT2020ToRGBA(float y, float2 cbcr) {
    float r = y + 1.4746 * cbcr.y;
    float g = y - 0.164553 * cbcr.x - 0.571353 * cbcr.y;
    float b = y + 1.8814 * cbcr.x;
    return float4(clamp(float3(r, g, b), 0.0, 1.0), 1.0);
}

fragment float4 displayFragmentNV12Full(
    VertexOut in [[stage_in]],
    texture2d<float> yTexture [[texture(0)]],
    texture2d<float> cbcrTexture [[texture(1)]]
) {
    constexpr sampler s(
        mag_filter::linear,
        min_filter::linear,
        address::clamp_to_edge
    );

    float y = yTexture.sample(s, in.uv).r;
    float2 cbcr = cbcrTexture.sample(s, in.uv).rg - float2(0.5, 0.5);
    return ycbcrBT709ToRGBA(y, cbcr);
}

fragment float4 displayFragmentNV12Video(
    VertexOut in [[stage_in]],
    texture2d<float> yTexture [[texture(0)]],
    texture2d<float> cbcrTexture [[texture(1)]]
) {
    constexpr sampler s(
        mag_filter::linear,
        min_filter::linear,
        address::clamp_to_edge
    );

    float y = (yTexture.sample(s, in.uv).r - (16.0 / 255.0)) * (255.0 / 219.0);
    float2 cbcr = (cbcrTexture.sample(s, in.uv).rg - (128.0 / 255.0)) * (255.0 / 224.0);
    return ycbcrBT709ToRGBA(y, cbcr);
}

fragment float4 displayFragmentNV12BT2020Full(
    VertexOut in [[stage_in]],
    texture2d<float> yTexture [[texture(0)]],
    texture2d<float> cbcrTexture [[texture(1)]]
) {
    constexpr sampler s(
        mag_filter::linear,
        min_filter::linear,
        address::clamp_to_edge
    );

    float y = yTexture.sample(s, in.uv).r;
    float2 cbcr = cbcrTexture.sample(s, in.uv).rg - float2(0.5, 0.5);
    return ycbcrBT2020ToRGBA(y, cbcr);
}

fragment float4 displayFragmentNV12BT2020Video(
    VertexOut in [[stage_in]],
    texture2d<float> yTexture [[texture(0)]],
    texture2d<float> cbcrTexture [[texture(1)]]
) {
    constexpr sampler s(
        mag_filter::linear,
        min_filter::linear,
        address::clamp_to_edge
    );

    float y = (yTexture.sample(s, in.uv).r - (64.0 / 1023.0)) * (1023.0 / 876.0);
    float2 cbcr = (cbcrTexture.sample(s, in.uv).rg - (512.0 / 1023.0)) * (1023.0 / 896.0);
    return ycbcrBT2020ToRGBA(y, cbcr);
}
