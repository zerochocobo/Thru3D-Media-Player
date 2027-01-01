// Put into the shared original_clip_core.h in place of its plain mark() for this FFmpeg (tools/pcvr/inference.py). The
// headset's own does more: a file's Dolby Vision record and its second view layer do not pass through here.
inline void mark(AVStream& target, const Marks& marks) {
    if (target.codecpar->codec_id == AV_CODEC_ID_HEVC) target.codecpar->codec_tag = hevc_tag(*target.codecpar, false);
    const auto add = [&](AVPacketSideDataType type, void* data, size_t size) {
        if (av_stream_add_side_data(&target, type, static_cast<uint8_t*>(data), size) < 0) { av_free(data); throw std::bad_alloc(); }
    };
    if (marks.stereo) {
        auto* eyes = av_stereo3d_alloc(); if (!eyes) throw std::bad_alloc();
        eyes->type = marks.stereo == 2 ? AV_STEREO3D_TOPBOTTOM : AV_STEREO3D_SIDEBYSIDE;
        add(AV_PKT_DATA_STEREO3D, eyes, sizeof(*eyes));
    }
    if (marks.sphere) {
        size_t size = 0;
        auto* sphere = av_spherical_alloc(&size); if (!sphere) throw std::bad_alloc();
        sphere->projection = marks.sphere == 3 ? AV_SPHERICAL_EQUIRECTANGULAR : AV_SPHERICAL_EQUIRECTANGULAR_TILE;
        if (marks.sphere == 1) sphere->bound_left = sphere->bound_right = 1u << 30; // a quarter of the way round on each side
        add(AV_PKT_DATA_SPHERICAL, sphere, size);
    }
}
