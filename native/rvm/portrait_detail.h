#pragma once
// One offline inference for a still. Keep it out of the video model registry and
// release the matting network before allocating the larger depth network.
#include "rvm_mnn_backend.h"
#include <MNN/Interpreter.hpp>
#include <MNN/Tensor.hpp>
#include <algorithm>
#include <cmath>
#include <memory>
#include <cstring>
#include <stdexcept>
#include <vector>

namespace quest {
struct PortraitDetail {
    static constexpr int side = 512, pixels = side * side;
    // Source is the entire upright photograph, RGB8 stretched to a square.
    // Return a padded float depth map followed by the unpadded soft person mask.
    static std::vector<uint8_t> predict(const char* path, const uint8_t* image, int w, int h,
                                        const void* matte, size_t matte_size) {
        if (!image || !path || !matte || !matte_size || std::max(w,h) != side || std::min(w,h) < 1)
            throw std::invalid_argument("Invalid portrait input");
        std::vector<uint8_t> result(pixels * 5);
        std::vector<float> rgb(pixels * 3);
        for (int c = 0; c < 3; ++c)
            for (int i = 0; i < pixels; ++i) rgb[c*pixels+i] = image[3*i+c] / 255.f;
        {
            MnnRvmBackend guide(matte, matte_size, side, side, false, "", 1, 2);
            std::vector<float> alpha(pixels);
            guide.process_alpha_stereo({rgb.data(), nullptr}, {alpha.data(), nullptr}, 0, true, 1);
            for (int i = 0; i < pixels; ++i)
                result[4*pixels+i] = static_cast<uint8_t>(std::lround(std::clamp(alpha[i], 0.f, 1.f)*255));
        }
        // DAViD was trained on BGR [0,1]. Restore the original aspect and replicate
        // the edge pixels across the padding. Never blank out the background.
        std::unique_ptr<MNN::Interpreter, decltype(&MNN::Interpreter::destroy)> net(
            MNN::Interpreter::createFromFile(path), MNN::Interpreter::destroy);
        if (!net) throw std::runtime_error("DAViD model rejected");
        MNN::ScheduleConfig cfg;
        cfg.type = MNN_FORWARD_CPU;
        cfg.numThread = 3;
        MNN::BackendConfig backend;
        backend.precision = MNN::BackendConfig::Precision_High;
        cfg.backendConfig = &backend;
        auto* session = net->createSession(cfg);
        if (!session) throw std::runtime_error("DAViD session failed");
        net->releaseModel();
        auto* src = net->getSessionInput(session, nullptr);
        auto* out = net->getSessionOutput(session, nullptr);
        if (!src || !out || src->elementSize() != 3*pixels || out->elementSize() != pixels)
            throw std::runtime_error("Unexpected DAViD dimensions");
        MNN::Tensor input(src, MNN::Tensor::CAFFE);
        MNN::Tensor depth(out, MNN::Tensor::CAFFE);
        auto coord = [](int k, int n) {
            return std::clamp(((k-(side-n)/2)+.5f)*side/n-.5f, 0.f, float(side-1));
        };
        for (int y = 0; y < side; ++y) {
            const float fy = coord(y,h);
            const int y0 = int(fy), y1 = std::min(side-1,y0+1);
            for (int x = 0; x < side; ++x) {
                const float fx = coord(x,w);
                const int x0 = int(fx), x1 = std::min(side-1,x0+1);
                for (int c = 0; c < 3; ++c) {
                    const float* plane = rgb.data() + (2-c)*pixels;
                    auto line = [&](int row) {
                        const float* p = plane+row*side;
                        return p[x0]+(p[x1]-p[x0])*(fx-x0);
                    };
                    const float a = line(y0);
                    input.host<float>()[c*pixels+y*side+x] = a+(line(y1)-a)*(fy-y0);
                }
            }
        }
        src->copyFromHostTensor(&input);
        if (net->runSession(session) != MNN::NO_ERROR) throw std::runtime_error("DAViD inference failed");
        out->copyToHostTensor(&depth);
        const float* raw = depth.host<float>();
        for (int i = 0; i < pixels; ++i)
            if (!std::isfinite(raw[i])) throw std::runtime_error("Invalid DAViD depth");
        std::memcpy(result.data(), raw, 4*pixels);
        return result;
    }
};
} // namespace quest
