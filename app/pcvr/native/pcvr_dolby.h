#pragma once
// Dolby Vision without a base layer ordinary players can show (Profile 5, and Profile 20's views): IPT
// values reshaped by each frame's RPU. Turned into HDR10's PQ BT.2020 values, which the player's own
// tone curve takes from there. The arithmetic is libplacebo's (pl_shader_decode_color, LGPL-2.1+), as
// the headset's native/mpv/dovi/quest_dovi_gpu.h uses it.
extern "C" {
#include <libavutil/dovi_meta.h>
#include <libavutil/frame.h>
}

inline const AVDOVIMetadata *pcvr_dolby(const AVFrame *frame) {
    const AVFrameSideData *side = frame ? av_frame_get_side_data(frame, AV_FRAME_DATA_DOVI_METADATA) : nullptr;
    const auto data = side ? reinterpret_cast<const AVDOVIMetadata *>(side->data) : nullptr;
    if (!data) return nullptr;
    // Profiles 7 and 8 carry an HDR10, HLG or SDR base layer: that is shown as it is.
    const AVDOVIRpuDataHeader *header = av_dovi_get_header(data);
    return header->vdr_rpu_profile == 0 && header->bl_video_full_range_flag ? data : nullptr;
}

#ifdef PCVR_DOLBY_D3D11
#include <d3dcompiler.h>
#include <string>
#pragma comment(lib, "d3dcompiler.lib")

// Decoder surfaces cannot be read by a shader: one copy of them can.
struct PcvrPlanes {
    ComPtr<ID3D11Texture2D> planes;
    ComPtr<ID3D11ShaderResourceView> luma, chroma;
    D3D11_TEXTURE2D_DESC sized{};

    bool readable(ID3D11Device *device, const D3D11_TEXTURE2D_DESC &surface) {
        if (planes && sized.Width == surface.Width && sized.Height == surface.Height && sized.Format == surface.Format) return true;
        const bool ten = surface.Format == DXGI_FORMAT_P010 || surface.Format == DXGI_FORMAT_P016;
        if (!ten && surface.Format != DXGI_FORMAT_NV12) return false;
        D3D11_TEXTURE2D_DESC own = surface;
        own.ArraySize = own.MipLevels = 1;
        own.Usage = D3D11_USAGE_DEFAULT;
        own.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        own.CPUAccessFlags = own.MiscFlags = 0;
        D3D11_SHADER_RESOURCE_VIEW_DESC view{};
        view.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
        view.Texture2D.MipLevels = 1;
        view.Format = ten ? DXGI_FORMAT_R16_UNORM : DXGI_FORMAT_R8_UNORM;
        if (FAILED(device->CreateTexture2D(&own, nullptr, planes.ReleaseAndGetAddressOf())) ||
            FAILED(device->CreateShaderResourceView(planes.Get(), &view, luma.ReleaseAndGetAddressOf()))) return false;
        view.Format = ten ? DXGI_FORMAT_R16G16_UNORM : DXGI_FORMAT_R8G8_UNORM;
        if (FAILED(device->CreateShaderResourceView(planes.Get(), &view, chroma.ReleaseAndGetAddressOf()))) return false;
        sized = surface;
        return true;
    }
};

class PcvrDolbyPass {
    ComPtr<ID3D11VertexShader> vertex;
    ComPtr<ID3D11PixelShader> pixel;
    ComPtr<ID3D11SamplerState> linear;
    ComPtr<ID3D11Buffer> constants;
    PcvrPlanes input;
    ComPtr<ID3D11RenderTargetView> target;
    ID3D11Texture2D *targeted = nullptr;

public:
    struct Constants {
        float range[3][4];         // a component's lowest and highest value, its number of pieces
        float pivots[3][8][4];     // where each piece begins (x)
        float poly[3][8][4];       // a polynomial's coefficients, or MMR's constant; w: MMR's order, 0 for none
        float mmr[3][8][6][4];
        float to_lms[3][4];        // rows; w: the component's offset
        float to_rgb[3][4];
        float place[4];            // texels per chroma texture, where chroma lies between two rows
        float depth[4];            // a component's full value in the surface
    };

    // What Profile 7's two layers (pcvr_fel.h) share with this one.
    static constexpr const char *common = R"(
cbuffer Rpu : register(b0) {
    float4 range[3]; float4 pivots[24]; float4 poly[24]; float4 mmr[144];
    float4 to_lms[3]; float4 to_rgb[3]; float4 place; float4 depth;
};
Texture2D<float> luma : register(t0);
Texture2D<float2> chroma : register(t1);
SamplerState smooth : register(s0);
float4 corners(uint id : SV_VertexID) : SV_Position {
    return float4(id == 1 ? 3 : -1, id == 2 ? -3 : 1, 0, 1);
}
float curve(int c, float s, float3 sig) {
    int piece = c * 8;
    [unroll] for (int i = 1; i < 8; i++) if (i < range[c].z && s >= pivots[c * 8 + i].x) piece = c * 8 + i;
    float4 k = poly[piece];
    // MMR's unused orders have no coefficients.
    float3 one = sig, two = one * sig, three = two * sig;
    float4 many = float4(sig.xxy * sig.yzz, sig.x * sig.y * sig.z), many2 = many * many, many3 = many2 * many;
    float curved = (k.z * s + k.y) * s + k.x;
    float mixed = k.x + dot(mmr[piece * 6].xyz, one) + dot(mmr[piece * 6 + 1], many)
        + dot(mmr[piece * 6 + 2].xyz, two) + dot(mmr[piece * 6 + 3], many2)
        + dot(mmr[piece * 6 + 4].xyz, three) + dot(mmr[piece * 6 + 5], many3);
    return k.w < 0.5 ? curved : mixed;
}
float reshaped(int c, float s, float3 sig) { return clamp(curve(c, s, sig), range[c].x, range[c].y); }
// The signal as HDR10's PQ values of BT.2020.
static const float M1 = 2610.0 / 16384, M2 = 2523.0 / 32, C1 = 3424.0 / 4096, C2 = 2413.0 / 128, C3 = 2392.0 / 128;
float4 shown(float3 ipt, float2 p) {
    ipt -= float3(to_lms[0].w, to_lms[1].w, to_lms[2].w);
    float3 lms = float3(dot(to_lms[0].xyz, ipt), dot(to_lms[1].xyz, ipt), dot(to_lms[2].xyz, ipt));
    lms = pow(max(lms, 0), 1 / M2);
    lms = pow(max(max(lms - C1, 0) / (C2 - C3 * lms), 0), 1 / M1);
    float3 rgb = max(float3(dot(to_rgb[0].xyz, lms), dot(to_rgb[1].xyz, lms), dot(to_rgb[2].xyz, lms)), 0);
    rgb = pow(rgb, M1);
    rgb = pow((C1 + C2 * rgb) / (1 + C3 * rgb), M2);
    // Eight bits step visibly in dark gradients. A fixed pattern below one step hides them.
    float noise = frac(52.9829189 * frac(dot(p, float2(0.06711056, 0.00583715)))) - 0.5;
    return float4(rgb + noise / 255, 1);
}
)";
    static constexpr const char *source = R"(
float4 decode(float4 at : SV_Position) : SV_Target {
    float2 p = at.xy - 0.5;
    float3 sig;
    sig.x = luma.Load(int3(p, 0));
    sig.yz = chroma.SampleLevel(smooth, float2(p.x * 0.5 + 0.5, p.y * 0.5 + place.z) * place.xy, 0);
    sig = saturate(sig * depth.x);
    return shown(float3(reshaped(0, sig.x, sig), reshaped(1, sig.y, sig), reshaped(2, sig.z, sig)), p);
}
)";

    struct Code { ComPtr<ID3DBlob> corners, decode; };

    // Once for the whole program, on whichever thread opens the first such film.
    static const Code &compiled() {
        static const Code both = [] {
            Code made;
            if (!compile(source, "corners", "vs_5_0", made.corners) || !compile(source, "decode", "ps_5_0", made.decode)) made = {};
            return made;
        }();
        return both;
    }

    static bool compile(const char *own, const char *entry, const char *model, ComPtr<ID3DBlob> &code) {
        ComPtr<ID3DBlob> errors;
        const std::string text = std::string(common) + own;
        const bool ok = SUCCEEDED(D3DCompile(text.data(), text.size(), "dolby", nullptr, nullptr, entry, model,
            D3DCOMPILE_OPTIMIZATION_LEVEL3, 0, &code, &errors));
        if (!ok) fprintf(stderr, "PCVR Dolby Vision shader: %s\n", errors ? static_cast<const char *>(errors->GetBufferPointer()) : "unavailable");
        return ok;
    }

    bool prepare(ID3D11Device *device) {
        if (pixel) return true;
        const Code &code = compiled();
        if (!code.decode ||
            FAILED(device->CreateVertexShader(code.corners->GetBufferPointer(), code.corners->GetBufferSize(), nullptr, &vertex))) return false;
        D3D11_SAMPLER_DESC sampling{};
        sampling.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
        sampling.AddressU = sampling.AddressV = sampling.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
        D3D11_BUFFER_DESC buffer{};
        buffer.ByteWidth = sizeof(Constants);
        buffer.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
        if (FAILED(device->CreateSamplerState(&sampling, &linear)) || FAILED(device->CreateBuffer(&buffer, nullptr, &constants))) return false;
        return SUCCEEDED(device->CreatePixelShader(code.decode->GetBufferPointer(), code.decode->GetBufferSize(), nullptr, &pixel));
    }

    // [levels]: what a component is counted in, its highest value or one more (Profile 7).
    static void fill(Constants &out, const AVDOVIMetadata *data, int levels) {
        const AVDOVIRpuDataHeader *header = av_dovi_get_header(data);
        const AVDOVIDataMapping *mapping = av_dovi_get_mapping(data);
        const AVDOVIColorMetadata *color = av_dovi_get_color(data);
        const float pivot = 1.0f / levels, unit = 1.0f / (1ll << header->coef_log2_denom);
        for (int c = 0; c < 3; ++c) {
            const AVDOVIReshapingCurve &curve = mapping->curves[c];
            const int pieces = curve.num_pivots > 1 ? curve.num_pivots - 1 : 0;
            out.range[c][0] = pieces ? pivot * curve.pivots[0] : 0.0f;
            out.range[c][1] = pieces ? pivot * curve.pivots[pieces] : 1.0f;
            out.range[c][2] = static_cast<float>(pieces);
            if (!pieces) out.poly[c][0][1] = 1.0f;
            for (int i = 0; i < pieces; ++i) {
                out.pivots[c][i][0] = pivot * curve.pivots[i];
                float *k = out.poly[c][i];
                if (curve.mapping_idc[i] == AV_DOVI_MAPPING_POLYNOMIAL) {
                    for (int j = 0; j < 3; ++j) k[j] = j <= curve.poly_order[i] ? unit * curve.poly_coef[i][j] : 0.0f;
                    continue;
                }
                k[0] = unit * curve.mmr_constant[i];
                k[3] = curve.mmr_order[i];
                for (int order = 0; order < curve.mmr_order[i] && order < 3; ++order)
                    for (int j = 0; j < 7; ++j)
                        out.mmr[c][i][order * 2 + (j > 2)][j > 2 ? j - 3 : j] = unit * curve.mmr_coef[i][order][j];
            }
        }
        // Dolby Vision's LMS is BT.2020's, referred to HPE.
        static const double lms2rgb[3][3] = {{3.06441879, -2.16597676, 0.10155818}, {-0.65612108, 1.78554118, -0.12943749},
            {0.01736321, -0.04725154, 1.03004253}};
        for (int i = 0; i < 3; ++i) {
            for (int j = 0; j < 3; ++j) {
                out.to_lms[i][j] = static_cast<float>(av_q2d(color->ycc_to_rgb_matrix[i * 3 + j]));
                double sum = 0;
                for (int k = 0; k < 3; ++k) sum += lms2rgb[i][k] * av_q2d(color->rgb_to_lms_matrix[k * 3 + j]);
                out.to_rgb[i][j] = static_cast<float>(sum);
            }
            out.to_lms[i][3] = static_cast<float>(av_q2d(color->ycc_to_rgb_offset[i]));
        }
    }

    // Draws the frame into [output] in place of the video processor.
    bool draw(ID3D11Device *device, ID3D11DeviceContext *context, ID3D11Texture2D *from, UINT slice,
              const D3D11_TEXTURE2D_DESC &surface, const AVFrame *frame, const AVDOVIMetadata *data, ID3D11Texture2D *output) {
        if (!prepare(device) || !input.readable(device, surface)) return false;
        if (targeted != output) {
            if (FAILED(device->CreateRenderTargetView(output, nullptr, target.ReleaseAndGetAddressOf()))) return false;
            targeted = output;
        }
        Constants values{};
        fill(values, data, (1 << av_dovi_get_header(data)->bl_bit_depth) - 1);
        values.place[0] = 1.0f / ((surface.Width + 1) / 2);
        values.place[1] = 1.0f / ((surface.Height + 1) / 2);
        values.place[2] = frame->chroma_location == AVCHROMA_LOC_TOPLEFT ? 0.5f : 0.25f;
        values.depth[0] = surface.Format == DXGI_FORMAT_P010 ? 65535.0f / (1023 * 64) : 1.0f;
        context->UpdateSubresource(constants.Get(), 0, nullptr, &values, 0, 0);
        context->CopySubresourceRegion(input.planes.Get(), 0, 0, 0, 0, from, slice, nullptr);
        const D3D11_VIEWPORT whole{0, 0, static_cast<float>(frame->width), static_cast<float>(frame->height), 0, 1};
        ID3D11ShaderResourceView *views[] = {input.luma.Get(), input.chroma.Get()};
        context->ClearState();
        context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        context->VSSetShader(vertex.Get(), nullptr, 0);
        context->PSSetShader(pixel.Get(), nullptr, 0);
        context->PSSetConstantBuffers(0, 1, constants.GetAddressOf());
        context->PSSetShaderResources(0, 2, views);
        context->PSSetSamplers(0, 1, linear.GetAddressOf());
        context->RSSetViewports(1, &whole);
        context->OMSetRenderTargets(1, target.GetAddressOf(), nullptr);
        context->Draw(3, 0);
        context->ClearState(); // the output is about to be read, the planes written
        return true;
    }
};
#endif
