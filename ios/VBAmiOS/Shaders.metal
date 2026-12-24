#include <metal_stdlib>
using namespace metal;

struct VertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex VertexOut vbam_vertex(uint vertex_id [[vertex_id]]) {
    // Two triangles covering the whole view.
    float2 positions[6] = {
        float2(-1.0f, -1.0f), float2(1.0f, -1.0f), float2(-1.0f, 1.0f),
        float2(-1.0f,  1.0f), float2(1.0f, -1.0f), float2( 1.0f, 1.0f)
    };
    float2 uvs[6] = {
        float2(0.0f, 1.0f), float2(1.0f, 1.0f), float2(0.0f, 0.0f),
        float2(0.0f, 0.0f), float2(1.0f, 1.0f), float2(1.0f, 0.0f)
    };
    VertexOut out;
    out.position = float4(positions[vertex_id], 0.0f, 1.0f);
    out.uv = uvs[vertex_id];
    return out;
}

fragment float4 vbam_fragment(VertexOut in [[stage_in]],
                              texture2d<float> tex [[texture(0)]],
                              sampler tex_sampler [[sampler(0)]]) {
    return tex.sample(tex_sampler, in.uv);
}
