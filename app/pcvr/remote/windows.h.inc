API jbyteArray JNICALL PC(packet)(JNIEnv *env,jobject) {
    std::lock_guard<std::mutex> guard(video.lock);
    if (video.queue.empty()) return nullptr;
    auto &chunk=video.queue.front();
    auto result=env->NewByteArray((jsize)chunk.size());
    if (!result) return nullptr;
    env->SetByteArrayRegion(result,0,(jsize)chunk.size(),(jbyte*)chunk.data());
    video.bytes-=chunk.size();
    video.queue.erase(video.queue.begin());
    return result;
}
API void JNICALL PC(presented)(JNIEnv*,jobject) {
    ++video.displayed;
}
