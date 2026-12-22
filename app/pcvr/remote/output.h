// Included by the staged pc_stream.cpp inside its private namespace.
// SEI, VPS, SPS and PPS travel with their original frame. Do not return
// success if backpressure dropped part of a dependency chain.
struct Video {
    std::mutex lock;
    std::atomic<int> received{0}, displayed{0}, audioFrames{0}, failed{0}, stage{0};
    std::atomic<int> width{0}, height{0}, fps{0}, codecId{0}, targetKbps{0};
    std::vector<std::vector<uint8_t>> queue;
    size_t bytes=0;
    bool running=false;
    void clear() { queue.clear(); bytes=0; }
} video;
struct Audio {
    OpusMSDecoder *decoder=nullptr;
    int samples=0;
    std::vector<int16_t> pcm;
} audio;
bool active=false;

int configure(int format,int width,int height,int fps,void*,int) {
    std::lock_guard<std::mutex> guard(video.lock);
    if (width<=0 || height<=0 || width>4096 || height>2160) return -1;
    video.clear();
    video.width=width; video.height=height; video.fps=fps;
    video.codecId=(format & VIDEO_FORMAT_MASK_H265) ? 265 : 264;
    video.running=true;
    return 0;
}
int submit(PDECODE_UNIT unit) {
    std::lock_guard<std::mutex> guard(video.lock);
    ++video.received;
    if (!video.running || unit->fullLength<=0 || unit->fullLength>4194304) return DR_NEED_IDR;
    if (video.queue.size()>=48 || video.bytes+unit->fullLength>6291456) {
        video.clear();
        return DR_NEED_IDR;
    }
    std::vector<uint8_t> data;
    data.reserve(1+unit->fullLength);
    data.push_back(video.codecId==265 ? 2 : 1);
    for (auto part=unit->bufferList;part;part=part->next) {
        if (part->length<0 || !part->data || data.size()+part->length>size_t(unit->fullLength)+1) return DR_NEED_IDR;
        data.insert(data.end(),part->data,part->data+part->length);
    }
    if (data.size()!=size_t(unit->fullLength)+1) return DR_NEED_IDR;
    video.bytes+=data.size();
    video.queue.emplace_back(std::move(data));
    return DR_OK;
}
void cleanupVideo() {
    std::lock_guard<std::mutex> guard(video.lock);
    video.running=false;
    video.clear();
}
int setupAudio(int,const POPUS_MULTISTREAM_CONFIGURATION cfg,void*,int) {
    if (cfg->channelCount!=2 || cfg->sampleRate!=48000 || cfg->samplesPerFrame<=0 || cfg->samplesPerFrame>5760) return -1;
    int err=0;
    audio.decoder=opus_multistream_decoder_create(cfg->sampleRate,2,cfg->streams,cfg->coupledStreams,cfg->mapping,&err);
    if (!audio.decoder) return -1;
    audio.samples=cfg->samplesPerFrame;
    audio.pcm.resize(audio.samples*2);
    return 0;
}
void playAudio(char *data,int length) {
    if (!audio.decoder) return;
    int frames=opus_multistream_decode(audio.decoder,(const unsigned char*)data,length,audio.pcm.data(),audio.samples,0);
    if (frames<=0) return;
    std::lock_guard<std::mutex> guard(video.lock);
    if (!video.running || video.queue.size()>=48 || video.bytes>6291456) return;
    std::vector<uint8_t> chunk(1+frames*4);
    memcpy(chunk.data()+1,audio.pcm.data(),frames*4);
    video.bytes+=chunk.size();
    video.queue.emplace_back(std::move(chunk));
    ++video.audioFrames;
}
void cleanupAudio() {
    if (audio.decoder) opus_multistream_decoder_destroy(audio.decoder);
    audio.decoder=nullptr;
}
