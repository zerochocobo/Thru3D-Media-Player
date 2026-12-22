// Browser pages arrive as 14 MB of pixels per frame. Copying them inside the
// driver call held Godot's main thread for 6-14 ms. The pipe worker now fills
// a persistently mapped buffer and the render thread only queues the upload.
struct PcvrStorage::Page {
    enum : GLenum { UNPACK=0x88EC, UNPACK_BINDING=0x88EF, SIGNALED=0x911A, SATISFIED=0x911C, DONE=0x9117 };
    enum State { FREE, FILLING, READY, COPYING };
    struct Slot {
        GLuint buffer=0;
        uint8_t *memory=nullptr;
        void *fence=nullptr;
        State state=FREE;
    };
    std::array<Slot,3> slots;
    std::mutex guard;
    std::condition_variable filled;
    HGLRC context=wglGetCurrentContext();
    int width=0,height=0;
    template<class T> static T proc(const char *name) {
        auto p=wglGetProcAddress(name);
        const auto address=reinterpret_cast<intptr_t>(p);
        return address>3 || address<-1 ? reinterpret_cast<T>(p) : nullptr;
    }
    void (APIENTRY *create)(GLsizei,GLuint*)=proc<decltype(create)>("glGenBuffers");
    void (APIENTRY *remove)(GLsizei,const GLuint*)=proc<decltype(remove)>("glDeleteBuffers");
    void (APIENTRY *bind)(GLenum,GLuint)=proc<decltype(bind)>("glBindBuffer");
    void (APIENTRY *storage)(GLenum,ptrdiff_t,const void*,GLbitfield)=proc<decltype(storage)>("glBufferStorage");
    void *(APIENTRY *map)(GLenum,ptrdiff_t,ptrdiff_t,GLbitfield)=proc<decltype(map)>("glMapBufferRange");
    void *(APIENTRY *fence)(GLenum,GLbitfield)=proc<decltype(fence)>("glFenceSync");
    GLenum (APIENTRY *poll)(void*,GLbitfield,uint64_t)=proc<decltype(poll)>("glClientWaitSync");
    void (APIENTRY *release)(void*)=proc<decltype(release)>("glDeleteSync");

    bool usable() const { return context && create && remove && bind && storage && map && fence && poll && release; }
    bool current() const { return context && context==wglGetCurrentContext(); }
    void clear() {
        for(auto &slot:slots) {
            if(slot.fence)release(slot.fence);
            if(slot.buffer)remove(1,&slot.buffer); // also unmaps
            slot=Slot{};
        }
        width=height=0;
    }
    ~Page() { if(usable() && current())clear(); }

    bool prepare(int w,int h) {
        if(!usable() || !current() || w<1 || h<1 || int64_t(w)*h>4000000)return false;
        std::unique_lock<std::mutex> lock(guard);
        if(w==width && h==height)return true;
        // Only a resize ever waits for a copy. The memory must outlive it.
        filled.wait(lock,[&]{ return std::none_of(slots.begin(),slots.end(),[](const Slot &s){return s.state==FILLING;}); });
        clear();
        while(glGetError()!=GL_NO_ERROR) {}
        const ptrdiff_t bytes=ptrdiff_t(w)*h*4;
        const GLbitfield flags=0x0002|0x0040|0x0080; // write, persistent, coherent
        GLint before=0;
        glGetIntegerv(UNPACK_BINDING,&before);
        bool ok=true;
        for(auto &slot:slots) {
            create(1,&slot.buffer);
            bind(UNPACK,slot.buffer);
            storage(UNPACK,bytes,nullptr,flags);
            slot.memory=static_cast<uint8_t*>(map(UNPACK,0,bytes,flags));
            if(!slot.memory){ok=false;break;}
        }
        bind(UNPACK,GLuint(before));
        if(!ok || glGetError()!=GL_NO_ERROR){clear();return false;}
        width=w;height=h;
        return true;
    }
    // Any thread. The copy itself runs without the lock, so present() on the
    // main thread never waits for it.
    int stage(const uint8_t *pixels,int64_t bytes,int w,int h) {
        std::unique_lock<std::mutex> lock(guard);
        if(w!=width || h!=height || bytes!=int64_t(w)*h*4)return -1;
        for(size_t i=0;i<slots.size();i++) {
            if(slots[i].state!=FREE || !slots[i].memory)continue;
            slots[i].state=FILLING;
            lock.unlock();
            memcpy(slots[i].memory,pixels,size_t(bytes));
            lock.lock();
            slots[i].state=READY;
            filled.notify_all();
            return int(i);
        }
        return -1;
    }
    void drop(int index) {
        std::lock_guard<std::mutex> lock(guard);
        if(index>=0 && index<int(slots.size()) && slots[index].state==READY)slots[index].state=FREE;
    }
    void collect() {
        for(auto &slot:slots) {
            if(slot.state!=COPYING)continue;
            const GLenum result=slot.fence?poll(slot.fence,0,0):SIGNALED;
            if(result!=SIGNALED && result!=SATISFIED)continue;
            if(slot.fence)release(slot.fence);
            slot.fence=nullptr;
            slot.state=FREE;
        }
    }
    bool present(int64_t texture,int index,int w,int h) {
        if(!usable() || !current())return false;
        std::lock_guard<std::mutex> lock(guard);
        collect();
        if(index<0)return false;
        if(index>=int(slots.size()) || slots[index].state!=READY)return false;
        auto &slot=slots[index];
        slot.state=FREE;
        if(w!=width || h!=height || texture<=0 || texture>UINT32_MAX || !glIsTexture(GLuint(texture)))return false;
        while(glGetError()!=GL_NO_ERROR) {}
        GLint buffer=0,bound=0,align=0,row=0,skip_rows=0,skip_pixels=0;
        glGetIntegerv(UNPACK_BINDING,&buffer);
        glGetIntegerv(GL_TEXTURE_BINDING_2D,&bound);
        glGetIntegerv(GL_UNPACK_ALIGNMENT,&align);
        glGetIntegerv(GL_UNPACK_ROW_LENGTH,&row);
        glGetIntegerv(GL_UNPACK_SKIP_ROWS,&skip_rows);
        glGetIntegerv(GL_UNPACK_SKIP_PIXELS,&skip_pixels);
        glBindTexture(GL_TEXTURE_2D,GLuint(texture));
        GLint tw=0,th=0;
        glGetTexLevelParameteriv(GL_TEXTURE_2D,0,GL_TEXTURE_WIDTH,&tw);
        glGetTexLevelParameteriv(GL_TEXTURE_2D,0,GL_TEXTURE_HEIGHT,&th);
        bool ok=tw==w && th==h;
        if(ok) {
            bind(UNPACK,slot.buffer);
            glPixelStorei(GL_UNPACK_ALIGNMENT,4);
            glPixelStorei(GL_UNPACK_ROW_LENGTH,0);
            glPixelStorei(GL_UNPACK_SKIP_ROWS,0);
            glPixelStorei(GL_UNPACK_SKIP_PIXELS,0);
            glTexSubImage2D(GL_TEXTURE_2D,0,0,0,w,h,GL_RGBA,GL_UNSIGNED_BYTE,nullptr);
            slot.fence=fence(DONE,0);
            if(slot.fence)slot.state=COPYING;
            else glFinish();
            glPixelStorei(GL_UNPACK_ALIGNMENT,align);
            glPixelStorei(GL_UNPACK_ROW_LENGTH,row);
            glPixelStorei(GL_UNPACK_SKIP_ROWS,skip_rows);
            glPixelStorei(GL_UNPACK_SKIP_PIXELS,skip_pixels);
            bind(UNPACK,GLuint(buffer));
        }
        glBindTexture(GL_TEXTURE_2D,GLuint(bound));
        return glGetError()==GL_NO_ERROR && ok;
    }
};

// Called with the GL context current. Later calls may stage from any thread.
bool PcvrStorage::page_prepare(int w,int h) {
    if(!wglGetCurrentContext())return false;
    if(!page)page=std::make_shared<Page>();
    return page->prepare(w,h);
}
int PcvrStorage::page_stage(PackedByteArray pixels,int w,int h) {
    return page ? page->stage(pixels.ptr(),pixels.size(),w,h) : -1;
}
void PcvrStorage::page_drop(int slot) { if(page)page->drop(slot); }
bool PcvrStorage::page_present(int64_t texture,int slot,int w,int h) {
    return page && page->present(texture,slot,w,h);
}
