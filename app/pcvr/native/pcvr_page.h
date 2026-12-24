#include "pcvr_share.h"
#include "pcvr_gpu.h"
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
    ~Page() { if(usable() && current()){clear();part();} }

    // Pictures that never leave the graphics card (pcvr_share.h).
    std::shared_ptr<Share> share;
    void (APIENTRY *make_memory)(GLsizei,GLuint*)=proc<decltype(make_memory)>("glCreateMemoryObjectsEXT");
    void (APIENTRY *drop_memory)(GLsizei,const GLuint*)=proc<decltype(drop_memory)>("glDeleteMemoryObjectsEXT");
    void (APIENTRY *memory_kind)(GLuint,GLenum,const GLint*)=proc<decltype(memory_kind)>("glMemoryObjectParameterivEXT");
    void (APIENTRY *import)(GLuint,uint64_t,GLenum,void*)=proc<decltype(import)>("glImportMemoryWin32HandleEXT");
    void (APIENTRY *place)(GLenum,GLsizei,GLenum,GLsizei,GLsizei,GLuint,uint64_t)=proc<decltype(place)>("glTexStorageMem2DEXT");
    void (APIENTRY *copy)(GLuint,GLenum,GLint,GLint,GLint,GLint,GLuint,GLenum,GLint,GLint,GLint,GLint,GLsizei,GLsizei,GLsizei)=
        proc<decltype(copy)>("glCopyImageSubData");
    bool join() {
        const auto card=proc<void (APIENTRY *)(GLenum,GLubyte*)>("glGetUnsignedBytevEXT");
        if(!usable() || !current() || !PcvrGpu::supported() || !card || !make_memory || !drop_memory || !memory_kind || !import || !place || !copy)return false;
        while(glGetError()!=GL_NO_ERROR) {}
        auto fresh=std::make_shared<Share>();
        GLubyte id[8]={};
        card(0x9599,id); // GL_DEVICE_LUID_EXT
        if(glGetError()!=GL_NO_ERROR)return false;
        static_assert(sizeof(LUID)==sizeof(id));
        memcpy(&fresh->card,id,sizeof(id));
        share=fresh;
        return true;
    }
    void let_go(Share::Slot &slot) {
        if(slot.copied)release(slot.copied);
        if(slot.texture)glDeleteTextures(1,&slot.texture);
        if(slot.memory)drop_memory(1,&slot.memory);
        slot=Share::Slot{};
    }
    void part() {
        if(!share)return;
        std::lock_guard<std::mutex> lock(share->guard);
        for(auto &slot:share->old)let_go(slot);
        for(auto &slot:share->slots)let_go(slot);
        share->old.clear();
        share->unable=true;
    }
    // With the lock held.
    void returned() {
        for(auto &slot:share->old)let_go(slot);
        share->old.clear();
        for(auto &slot:share->slots) {
            if(slot.state!=Share::SHOWN)continue;
            const GLenum result=slot.copied?poll(slot.copied,0,0):SIGNALED;
            if(result!=SIGNALED && result!=SATISFIED)continue;
            if(slot.copied)release(slot.copied);
            slot.copied=nullptr;
            slot.state=Share::FREE;
        }
    }
    bool open(Share::Slot &slot) {
        if(slot.texture)return true;
        const GLint dedicated=GL_TRUE;
        GLint bound=0;
        make_memory(1,&slot.memory);
        memory_kind(slot.memory,0x9581,&dedicated);
        import(slot.memory,0,0x958C,slot.handle);
        glGetIntegerv(GL_TEXTURE_BINDING_2D,&bound);
        glGenTextures(1,&slot.texture);
        glBindTexture(GL_TEXTURE_2D,slot.texture);
        place(GL_TEXTURE_2D,1,GL_RGBA8,share->width,share->height,slot.memory,0);
        glBindTexture(GL_TEXTURE_2D,GLuint(bound));
        return glGetError()==GL_NO_ERROR;
    }
    // With the lock held: are the known pictures of pcvr_browser.cpp what OpenGL sees?
    void examine() {
        if(share->unable || (share->trial!=1 && share->trial!=3))return;
        while(glGetError()!=GL_NO_ERROR) {}
        bool good=open(share->slots[0]);
        const int right=share->width-1,bottom=share->height-1;
        for(const Vector2i at:{Vector2i(0,0),Vector2i(right,0),Vector2i(0,bottom),Vector2i(right,bottom),Vector2i(right/2+37,bottom/3)}) {
            if(!good)break;
            const PackedByteArray seen=pixels(share->slots[0].texture,Rect2i(at,Vector2i(1,1)));
            const uint8_t flip=share->trial==3 ? 255 : 0;
            good=seen.size()==4 && seen[0]==uint8_t((at.x&255)^flip) && seen[1]==uint8_t((at.y&255)^flip) &&
                seen[2]==uint8_t(((at.x>>8)*16+(at.y>>8))^flip) && seen[3]==255;
        }
        if(good)share->trial++;
        else share->unable=true;
    }
    // False for a picture that a newer one has replaced, or after a failure, which the capture thread sees too.
    bool show(int64_t texture,int64_t ticket,int w,int h) {
        if(!share || share->unable || !current())return false;
        if(texture<=0 || texture>UINT32_MAX || !glIsTexture(GLuint(texture))) {
            share->unable=true;
            return false;
        }
        std::lock_guard<std::mutex> lock(share->guard);
        returned();
        auto &slot=share->slots[size_t(ticket&3)%share->slots.size()];
        if(ticket<=0 || slot.ticket!=ticket || slot.state!=Share::DRAWN || w!=share->width || h!=share->height)return false;
        while(glGetError()!=GL_NO_ERROR) {}
        if(!open(slot)) {
            share->unable=true;
            return false;
        }
        copy(slot.texture,GL_TEXTURE_2D,0,0,0,0,GLuint(texture),GL_TEXTURE_2D,0,0,0,0,w,h,1);
        slot.copied=fence(DONE,0);
        slot.state=Share::SHOWN;
        if(!slot.copied)glFinish();
        if(glGetError()==GL_NO_ERROR)return true;
        share->unable=true;
        return false;
    }
    // Waits for the graphics card: for a bookmark's small picture, not for every frame.
    PackedByteArray pixels(int64_t texture,Rect2i area) {
        PackedByteArray result;
        const auto make=proc<void (APIENTRY *)(GLsizei,GLuint*)>("glGenFramebuffers");
        const auto unmake=proc<void (APIENTRY *)(GLsizei,const GLuint*)>("glDeleteFramebuffers");
        const auto use=proc<void (APIENTRY *)(GLenum,GLuint)>("glBindFramebuffer");
        const auto attach=proc<void (APIENTRY *)(GLenum,GLenum,GLenum,GLuint,GLint)>("glFramebufferTexture2D");
        if(!usable() || !current() || !make || !unmake || !use || !attach || texture<=0 || texture>UINT32_MAX || !glIsTexture(GLuint(texture)) ||
           area.position.x<0 || area.position.y<0 || area.size.x<1 || area.size.y<1 || int64_t(area.size.x)*area.size.y>4000000)return result;
        while(glGetError()!=GL_NO_ERROR) {}
        GLint reading=0,buffer=0,align=0,row=0;
        glGetIntegerv(0x8CAA,&reading);glGetIntegerv(0x88ED,&buffer);
        glGetIntegerv(GL_PACK_ALIGNMENT,&align);glGetIntegerv(GL_PACK_ROW_LENGTH,&row);
        GLuint frame=0;
        make(1,&frame);
        use(0x8CA8,frame); // GL_READ_FRAMEBUFFER
        attach(0x8CA8,0x8CE0,GL_TEXTURE_2D,GLuint(texture),0);
        bind(0x88EB,0); // GL_PIXEL_PACK_BUFFER
        glPixelStorei(GL_PACK_ALIGNMENT,4);glPixelStorei(GL_PACK_ROW_LENGTH,0);
        result.resize(int64_t(area.size.x)*area.size.y*4);
        glReadPixels(area.position.x,area.position.y,area.size.x,area.size.y,GL_RGBA,GL_UNSIGNED_BYTE,result.ptrw());
        glPixelStorei(GL_PACK_ALIGNMENT,align);glPixelStorei(GL_PACK_ROW_LENGTH,row);
        bind(0x88EB,GLuint(buffer));
        use(0x8CA8,GLuint(reading));
        unmake(1,&frame);
        if(glGetError()!=GL_NO_ERROR)result.clear();
        return result;
    }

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
bool PcvrStorage::page_join() {
    if(!wglGetCurrentContext())return false;
    if(!page)page=std::make_shared<Page>();
    return page->share || page->join();
}
// On the capture thread, with an object whose page_join() has returned. Until "now" its pages come as pixels.
void PcvrStorage::browser_share(const Ref<PcvrStorage> &shown,bool now) {
    share=shown.is_valid() && shown->page ? shown->page->share : nullptr;
    sharing=now;
}
bool PcvrStorage::page_show(int64_t texture,int64_t ticket,int w,int h) { return page && page->show(texture,ticket,w,h); }
void PcvrStorage::page_collect() {
    if(!page || !page->share || !page->current())return;
    std::lock_guard<std::mutex> lock(page->share->guard);
    page->returned();
    page->examine();
}
int PcvrStorage::page_held() {
    if(!page || !page->share)return 0;
    std::lock_guard<std::mutex> lock(page->share->guard);
    int held=int(page->share->old.size());
    for(auto &slot:page->share->slots)if(slot.surface || slot.memory)held++;
    return held;
}
PackedByteArray PcvrStorage::page_pixels(int64_t texture,Rect2i area) {
    if(!wglGetCurrentContext())return {};
    if(!page)page=std::make_shared<Page>();
    return page->pixels(texture,area);
}
