// How far apart the two eyes' pictures of whatever sits at the centre of the view are. The match is the
// headset's (StereoFocusProbe.kt). A small picture of both is read back a few times a second: into a buffer
// that the graphics card fills when it gets there, because waiting for it held the main thread for a frame.
struct PcvrStorage::Readback {
    enum : GLenum { PACK=0x88EB, PACK_BINDING=0x88ED, READ=0x8CA8, READ_BINDING=0x8CAA };
    template<class T> static T proc(const char *name) { return Page::proc<T>(name); }
    void (APIENTRY *create)(GLsizei,GLuint*)=proc<decltype(create)>("glGenBuffers");
    void (APIENTRY *remove)(GLsizei,const GLuint*)=proc<decltype(remove)>("glDeleteBuffers");
    void (APIENTRY *bind)(GLenum,GLuint)=proc<decltype(bind)>("glBindBuffer");
    void (APIENTRY *fill)(GLenum,ptrdiff_t,const void*,GLenum)=proc<decltype(fill)>("glBufferData");
    void *(APIENTRY *map)(GLenum,ptrdiff_t,ptrdiff_t,GLbitfield)=proc<decltype(map)>("glMapBufferRange");
    GLboolean (APIENTRY *unmap)(GLenum)=proc<decltype(unmap)>("glUnmapBuffer");
    void *(APIENTRY *fence)(GLenum,GLbitfield)=proc<decltype(fence)>("glFenceSync");
    GLenum (APIENTRY *poll)(void*,GLbitfield,uint64_t)=proc<decltype(poll)>("glClientWaitSync");
    void (APIENTRY *release)(void*)=proc<decltype(release)>("glDeleteSync");
    void (APIENTRY *make)(GLsizei,GLuint*)=proc<decltype(make)>("glGenFramebuffers");
    void (APIENTRY *unmake)(GLsizei,const GLuint*)=proc<decltype(unmake)>("glDeleteFramebuffers");
    void (APIENTRY *use)(GLenum,GLuint)=proc<decltype(use)>("glBindFramebuffer");
    void (APIENTRY *attach)(GLenum,GLenum,GLenum,GLuint,GLint)=proc<decltype(attach)>("glFramebufferTexture2D");
    HGLRC context=wglGetCurrentContext();
    GLuint buffer=0;
    void *pending=nullptr;
    int64_t bytes=0,held=0;

    bool usable() const {
        return context && context==wglGetCurrentContext() && create && remove && bind && fill && map && unmap && fence && poll && release &&
            make && unmake && use && attach;
    }
    ~Readback() {
        if(!usable())return;
        if(pending)release(pending);
        if(buffer)remove(1,&buffer);
    }
    // Replaces a picture that has not been taken.
    bool begin(GLuint texture,Rect2i area) {
        if(!usable() || !glIsTexture(texture) || area.position.x<0 || area.position.y<0 || area.size.x<1 || area.size.y<1 ||
           int64_t(area.size.x)*area.size.y>1000000)return false;
        while(glGetError()!=GL_NO_ERROR) {}
        if(pending)release(pending);
        pending=nullptr;
        GLint reading=0,before=0,align=0,row=0;
        glGetIntegerv(READ_BINDING,&reading);glGetIntegerv(PACK_BINDING,&before);
        glGetIntegerv(GL_PACK_ALIGNMENT,&align);glGetIntegerv(GL_PACK_ROW_LENGTH,&row);
        GLuint frame=0;
        make(1,&frame);
        use(READ,frame);
        attach(READ,0x8CE0,GL_TEXTURE_2D,texture,0);
        if(!buffer)create(1,&buffer);
        bind(PACK,buffer);
        bytes=int64_t(area.size.x)*area.size.y*4;
        if(bytes!=held)fill(PACK,ptrdiff_t(bytes),nullptr,0x88E1); // GL_STREAM_READ
        held=bytes;
        glPixelStorei(GL_PACK_ALIGNMENT,4);glPixelStorei(GL_PACK_ROW_LENGTH,0);
        glReadPixels(area.position.x,area.position.y,area.size.x,area.size.y,GL_RGBA,GL_UNSIGNED_BYTE,nullptr);
        pending=fence(Page::DONE,0);
        glPixelStorei(GL_PACK_ALIGNMENT,align);glPixelStorei(GL_PACK_ROW_LENGTH,row);
        bind(PACK,GLuint(before));
        use(READ,GLuint(reading));
        unmake(1,&frame);
        if(pending && glGetError()==GL_NO_ERROR)return true;
        if(pending)release(pending);
        pending=nullptr;
        return false;
    }
    PackedByteArray take() {
        PackedByteArray result;
        if(!pending || !usable())return result;
        const GLenum state=poll(pending,1,0); // flushes, never waits
        if(state==0x911B)return result; // GL_TIMEOUT_EXPIRED
        release(pending);
        pending=nullptr;
        if(state!=Page::SIGNALED && state!=Page::SATISFIED)return result;
        GLint before=0;
        glGetIntegerv(PACK_BINDING,&before);
        bind(PACK,buffer);
        if(const void *pixels=map(PACK,0,ptrdiff_t(bytes),1)) { // GL_MAP_READ_BIT
            result.resize(bytes);
            memcpy(result.ptrw(),pixels,size_t(bytes));
            unmap(PACK);
        }
        bind(PACK,GLuint(before));
        return result;
    }
};
bool PcvrStorage::read_begin(int64_t texture,Rect2i area) {
    if(!wglGetCurrentContext() || texture<=0 || texture>UINT32_MAX)return false;
    if(!readback)readback=std::make_shared<Readback>();
    return readback->begin(GLuint(texture),area);
}
PackedByteArray PcvrStorage::read_take() { return readback ? readback->take() : PackedByteArray(); }

namespace {
struct Match { float shift=0,peak=0,other=0,contrast=0; };
// Zero-mean normalised correlation. The left window moves right and the right one left by half of each
// candidate, so the matched thing stays at the centre of the view. No peak means nothing was matched.
Match match_pair(const std::vector<float> &luma,int width,int height,int leftX,int leftY,int rightX,int rightY,int halfX,int halfY,int farthest,int nearest) {
    Match found;
    if(halfX<2 || halfY<2 || nearest<=farthest)return found;
    std::vector<float> scores(size_t(nearest-farthest+1));
    for(size_t index=0;index<scores.size();index++) {
        const int shift=farthest+int(index);
        const int half=int(std::floor((shift+1)/2.0));
        const int left=leftX+half,right=rightX-(shift-half);
        if(left-halfX<0 || left+halfX>width || right-halfX<0 || right+halfX>width ||
           std::min(leftY,rightY)-halfY<0 || std::max(leftY,rightY)+halfY>height){scores[index]=-2;continue;}
        double sumL=0,sumR=0,sumLL=0,sumRR=0,sumLR=0;
        for(int y=-halfY;y<halfY;y++) {
            const float *l=&luma[size_t(leftY+y)*width+left-halfX],*r=&luma[size_t(rightY+y)*width+right-halfX];
            float a=0,b=0,aa=0,bb=0,ab=0; // one row is short enough for single precision
            for(int x=0;x<halfX*2;x++) {a+=l[x];b+=r[x];aa+=l[x]*l[x];bb+=r[x]*r[x];ab+=l[x]*r[x];}
            sumL+=a;sumR+=b;sumLL+=aa;sumRR+=bb;sumLR+=ab;
        }
        const double count=double(halfX)*halfY*4;
        const double varL=sumLL-sumL*sumL/count,varR=sumRR-sumR*sumR/count;
        // A flat picture leaves only the rounding of these sums.
        scores[index]=varL>count*0.01 && varR>count*0.01 ? float((sumLR-sumL*sumR/count)/std::sqrt(varL*varR)) : 0;
        if(shift==0)found.contrast=float(std::sqrt(std::max(0.0,varL)/count));
    }
    const size_t best=size_t(std::max_element(scores.begin(),scores.end())-scores.begin());
    if(best==0 || best+1==scores.size() || scores[best-1]<-1 || scores[best+1]<-1 || scores[best]<=0)return Match{};
    const float curve=scores[best-1]-2*scores[best]+scores[best+1];
    found.shift=farthest+float(best)+(curve<0 ? 0.5f*(scores[best-1]-scores[best+1])/curve : 0);
    found.peak=scores[best];
    found.other=-1;
    for(size_t i=0;i<scores.size();i++)if(std::abs(int(i)-int(best))>halfX/2)found.other=std::max(found.other,scores[i]);
    return found;
}
}
// Any thread. Rows of both eyes' patches side by side, brightness in red, at twice the matched density.
// (state, degrees, peak, runner-up, contrast): state 1 measured, 0 nothing to match, -1 unreadable.
PackedFloat32Array PcvrStorage::match_eyes(PackedByteArray pixels,int width,int height) {
    constexpr float DENSITY=6,WINDOW_X=8,WINDOW_Y=6,NEAREST=13,FARTHEST=-4;
    PackedFloat32Array result;
    result.resize(5);
    result.fill(0);
    if(width<4 || height<4 || width>4096 || height>4096 || pixels.size()!=int64_t(width)*height*4) {
        result.set(0,-1);
        return result;
    }
    const int w=width/2,h=height/2;
    std::vector<float> luma(size_t(w)*h);
    const uint8_t *from=pixels.ptr();
    for(int y=0;y<h;y++)for(int x=0;x<w;x++) {
        const uint8_t *at=from+(size_t(y)*2*width+x*2)*4;
        luma[size_t(y)*w+x]=(at[0]+at[4]+at[width*4]+at[width*4+4])/4.0f;
    }
    const Match found=match_pair(luma,w,h,w/4,h/2,w*3/4,h/2,int(WINDOW_X*DENSITY),int(WINDOW_Y*DENSITY),
        int(std::floor(FARTHEST*DENSITY)),int(std::ceil(NEAREST*DENSITY)));
    result.set(0,found.peak>0 ? 1 : 0);
    result.set(1,found.shift/DENSITY);
    result.set(2,found.peak);
    result.set(3,found.other);
    result.set(4,found.contrast);
    return result;
}
