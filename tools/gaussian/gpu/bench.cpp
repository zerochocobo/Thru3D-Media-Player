// Diagnostic only. Reads the same two-sheet SHARP fixture as cloud_test.
// Usage: gaussian_gpu path-or-stdin width height samples repeats [pose ...]
#include "cloud.h"
#include "context.h"
#include "shaders.h"
#include <chrono>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iomanip>
#include <sstream>
using namespace thru::gs;
using namespace std::string_literals;
using Clock=std::chrono::steady_clock;
using Image=std::vector<Color>;
constexpr int Batch=2048;
constexpr GLenum BufferType=GL_SHADER_STORAGE_BUFFER;
struct Packed {Shape s; Color c; uint32_t pad;};
struct Projected {float x,y,rx,skew,ry,extent; Color c; uint32_t rect;};
static_assert(sizeof(Packed)==32 && sizeof(Projected)==32);

void load(std::istream& in,Cloud& cloud) {
    std::string line;
    int n=0,fields=0;
    const std::string names[]={"x","y","z","f_dc_0","f_dc_1","f_dc_2","opacity","scale_0","scale_1",
                               "scale_2","rot_0","rot_1","rot_2","rot_3"};
    require(std::getline(in,line) && line=="ply","not PLY");
    require(std::getline(in,line) && line=="format binary_little_endian 1.0","expected little endian PLY");
    for (int i=0;i<128 && std::getline(in,line);i++) {
        if (line.rfind("element vertex ",0)==0) n=std::stoi(line.substr(15));
        else if (n && fields<14) require(line=="property float "+names[fields++],"unexpected fields");
        else if (line=="end_header") break;
    }
    require(n==1179648 && fields==14 && line=="end_header","expected 768 x 768 x 2 fixture");
    require(cloud.begin(n,MaxResident,.82f,1.186f),"allocate cloud");
    const int32_t offsets[]={0,4,8,28,32,36,40,44,48,52,24,12,16,20};
    std::vector<uint8_t> slab(32768*56);
    for (int i=0;i<n;i+=32768) {
        size_t bytes=std::min(32768,n-i)*56;
        require(in.read(reinterpret_cast<char*>(slab.data()),bytes) &&
                cloud.ply({slab.data(),bytes},56,offsets,14),"PLY data");
    }
    require(cloud.seal() && cloud.size()==1173650,"fixture resident count");
}

struct Buffer {
    GLuint id=0;
    size_t bytes=0;
    void set(size_t length,const void* data=nullptr,GLenum target=BufferType) {
        if (!id) glGenBuffers(1,&id);
        glBindBuffer(target,id);
        glBufferData(target,length,data,GL_DYNAMIC_DRAW);
        bytes=length;
        checkGL("storage");
    }
    void bind(int slot) const {glBindBufferBase(BufferType,slot,id);}
    template<class T> std::vector<T> read(size_t count) const {
        auto len=count*sizeof(T);
        require(len && len<=bytes,"buffer size");
        glBindBuffer(BufferType,id);
        auto* p=static_cast<const T*>(glMapBufferRange(BufferType,0,len,GL_MAP_READ_BIT));
        require(p!=nullptr,"map failed");
        std::vector<T> out(p,p+count);
        require(glUnmapBuffer(BufferType),"damaged buffer");
        return out;
    }
    ~Buffer() {if (id) glDeleteBuffers(1,&id);}
};
struct Camera {std::string name; Vec3 pos; float scale;};
struct Lens {float x,y;};
#include "verify.h"
struct Diff { int changed=0,peak=0,holes=0,covered=0; double sq=0.; };
Diff comparison(const Image& ref,const Image& img) {
    require(!ref.empty() && ref.size()==img.size(),"image mismatch");
    Diff d;
    for (size_t i=0;i<ref.size();i++) {
        const auto& a=ref[i]; const auto& b=img[i];
        const int delta[]={a.r-b.r,a.g-b.g,a.b-b.b,a.a-b.a};
        bool changed=false;
        d.holes+=a.a>=250 && b.a<128;
        d.covered+=a.a>0;
        for (auto v:delta) {d.peak=std::max(d.peak,std::abs(v)); d.sq+=v*v; changed|=v!=0;}
        d.changed+=changed;
    }
    require(d.covered>0,"empty baseline");
    return d;
}
std::string printDiff(const std::string& label,const Diff& d) {
    std::ostringstream s; s<<std::fixed<<std::setprecision(4);
    s<<" "<<label<<"_pixels="<<d.changed<<" "<<label<<"_max="<<d.peak<<" "<<label<<"_holes="<<d.holes
     <<" "<<label<<"_rmse="<<std::sqrt(d.sq/(4.*d.covered));
    return s.str();
}

struct Run {
    int w,h,ms,repeats,columns,tiles,capacity;
    float focal;
    Cloud& cloud;
    Lens pos[4]{};
    GLuint frame=0,resolved=0;
    Buffer data,order,proj,index,dir,sparse,image;
    GLuint raw,cached,once,mark,clear,allocate,scatter,composite,direct;
    int n=0,pages=0;
    bool all_pixels=std::getenv("GAUSSIAN_TRUTH")!=nullptr;
    Camera camera;
    float eye=0;
    Run(Cloud& cloud,int w,int h,int ms,int repeats):
        w(w),h(h),ms(ms),repeats(repeats),columns(w/8),tiles(columns*(h/8)),capacity(3600000),
        focal(.5f*h/float(std::tan(43.*std::acos(-1.)/180.))),cloud(cloud) {
        require(w>=128 && h>=128 && w<=2048 && h<=2048 && w%8==0 && h%8==0 &&
                (ms==1 || ms==4) && repeats>=1 && repeats<=60,"dimensions, samples or repeats");
        GLint limit=0;
        glGetIntegerv(GL_MAX_SHADER_STORAGE_BLOCK_SIZE,&limit);
        std::cout<<"renderer="<<glGetString(GL_RENDERER)<<" version="<<glGetString(GL_VERSION)
                 <<" size="<<w<<"x"<<h<<" msaa="<<ms<<" repeats="<<repeats<<" max_ssbo="<<limit<<std::endl;
        // On the Quest driver GL_TIME_ELAPSED_EXT excludes compute
        // dispatches. Fence the whole submission instead for every path.
        std::cout<<"timing=finish_wall"<<std::endl;
        const auto common=gpu::header+""s;
        const auto tables=common+gpu::directory;
        const auto lists=tables+gpu::masks;
        raw=program(common+gpu::project+gpu::vertex,gpu::fragment);
        cached=program("#define CACHED\n"+common+gpu::vertex,gpu::fragment);
        once=program(common+gpu::project+gpu::mark);
        clear=program(tables+gpu::clean);
        mark=program("#define BIN\n"+tables+gpu::project+gpu::mark);
        allocate=program(lists+gpu::allocate);
        scatter=program("#define BIN\n#define SCATTER\n"+lists+gpu::mark);
        const auto body="#define MS "+std::to_string(ms)+"\n"+lists+gpu::composite;
        composite=program(body);
        direct=program("#define DIRECT\n"+body);
        std::vector<Packed> packed(cloud.size());
        for(int i=0;i<cloud.size();i++) packed[i]={cloud.shapes[i],cloud.colors[i],0};
        data.set(32*packed.size(),packed.data());
        proj.set(32*packed.size());
        std::vector<uint16_t> corners;
        for (int i=0;i<Batch;i++) for (int j:{0,1,2,0,2,3}) corners.push_back(uint16_t(4*i+j));
        index.set(corners.size()*2,corners.data(),GL_ELEMENT_ARRAY_BUFFER);
        const size_t directory=8ull*(1+tiles*(1+(cloud.size()+8191)/8192));
        require(limit>=int(directory) && limit>=capacity*36,"insufficient SSBO block limit");
        dir.set(directory);
        sparse.set(size_t(capacity)*36);
        image.set(size_t(w)*h*4);
        resolved=target(0);
        frame=ms==1 ? resolved:target(ms);
        glBindFramebuffer(GL_FRAMEBUFFER,frame);
        GLint actual=0; glGetIntegerv(GL_SAMPLES,&actual);
        require(actual==(ms==1 ? 0:ms),"sample count mismatch");
        for(int i=0;i<ms && ms>1;i++) {
            float v[2];
            glGetMultisamplefv(GL_SAMPLE_POSITION,i,v);
            pos[i]={v[0]-.5f,v[1]-.5f};
        }
        glViewport(0,0,w,h);
        glDisable(GL_DITHER);
        glEnable(GL_BLEND);
        glBlendFuncSeparate(GL_SRC_ALPHA,GL_ONE_MINUS_SRC_ALPHA,GL_ONE,GL_ONE_MINUS_SRC_ALPHA);
        checkGL("setup");
    }
    GLuint target(int samples) {
        GLuint fbo=0,rbo=0;
        glGenFramebuffers(1,&fbo); glBindFramebuffer(GL_FRAMEBUFFER,fbo);
        glGenRenderbuffers(1,&rbo); glBindRenderbuffer(GL_RENDERBUFFER,rbo);
        glRenderbufferStorageMultisample(GL_RENDERBUFFER,samples,GL_RGBA8,w,h);
        glFramebufferRenderbuffer(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_RENDERBUFFER,rbo);
        require(glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE,"framebuffer");
        return fbo;
    }
    void use(GLuint p) {
        glUseProgram(p);
        glUniform1ui(glGetUniformLocation(p,"n"),n);
        glUniform1ui(glGetUniformLocation(p,"columns"),columns);
        glUniform1ui(glGetUniformLocation(p,"tiles"),tiles);
        glUniform1ui(glGetUniformLocation(p,"pages"),pages);
        glUniform1ui(glGetUniformLocation(p,"capacity"),capacity);
        glUniform4f(glGetUniformLocation(p,"pose"),camera.pos.x-eye,camera.pos.y,camera.pos.z,camera.scale);
        glUniform4f(glGetUniformLocation(p,"lens"),float(w),float(h),focal,cloud.sharp_area());
        if(p==composite || p==direct) glUniform2fv(glGetUniformLocation(p,"positions[0]"),ms,&pos[0].x);
    }
    void dispatch(GLuint p,int x,int y=1) {
        use(p);
        glDispatchCompute(x,y,1);
        glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT|GL_BUFFER_UPDATE_BARRIER_BIT);
    }
    void inputs() {data.bind(0);order.bind(1);proj.bind(2);dir.bind(3);}
    void draw(GLuint p) {
        use(p);
        glBindFramebuffer(GL_FRAMEBUFFER,frame);
        glClear(GL_COLOR_BUFFER_BIT);
        glDrawElementsInstanced(GL_TRIANGLES,Batch*6,GL_UNSIGNED_SHORT,nullptr,(n+Batch-1)/Batch);
        if (ms>1) {
            glBindFramebuffer(GL_DRAW_FRAMEBUFFER,resolved);
            glBlitFramebuffer(0,0,w,h,0,0,w,h,GL_COLOR_BUFFER_BIT,GL_NEAREST);
        }
    }
    Image read() {
        glBindFramebuffer(GL_READ_FRAMEBUFFER,resolved);
        Image img(w*h);
        glReadPixels(0,0,w,h,GL_RGBA,GL_UNSIGNED_BYTE,img.data());
        checkGL("readback");
        return img;
    }
    void bins() {
        inputs();
        dispatch(clear,256,(1+tiles*(pages+1)+32767)/32768);
        dispatch(mark,(n+127)/128);
        sparse.bind(0);
        dispatch(allocate,(tiles+63)/64);
        dispatch(scatter,(n+127)/128);
    }
    void shade(bool stream=false) {
        image.bind(1);
        dispatch(stream ? direct:composite,columns,h/8);
    }
    // Compare a regular grid of pixels to a direct, double precision fold
    // over the complete projected order. Independent of masks and GPU lists.
    void validate(const Image& result) {
        const auto splats=proj.read<Projected>(n);
        int samples=0,peak=0;
        uint64_t hits=0;
        for(int y=h/32;y<h;y+=h/16) for(int x=w/32;x<w;x+=w/16) {
            double accum[4][4]{};
            bool covered=false;
            for (const auto& s:splats) {
                if (s.extent<=0) continue;
                const double dx=x+.5-s.x,dy=y+.5-s.y;
                if (std::abs(dx)>s.rx*s.extent+1 || std::abs(dy)>(std::abs(s.skew)+s.ry)*s.extent+1) continue;
                const double u=dx/s.rx,v=(dy-u*s.skew)/s.ry;
                const double opacity=(s.c.a/255.)*std::exp(-.5*(u*u+v*v));
                const int rgba[]={s.c.r,s.c.g,s.c.b,255};
                for(int a=0;a<ms;a++) {
                    const double xx=(dx+pos[a].x)/s.rx, yy=(dy+pos[a].y-xx*s.skew)/s.ry;
                    if (xx< -s.extent || xx>=s.extent || yy< -s.extent || yy>=s.extent) continue;
                    hits++;
                    covered=true;
                    for (int j=0;j<4;j++) accum[a][j]+=opacity*(rgba[j]-accum[a][j]);
                }
            }
            samples+=covered;
            const auto& out=result[y*w+x];
            const int rgba[]={out.r,out.g,out.b,out.a};
            for (int j=0;j<4;j++) {
                double sum=0;
                for(int a=0;a<ms;a++) sum+=accum[a][j];
                peak=std::max(peak,std::abs(int(std::round(sum/ms))-rgba[j]));
            }
        }
        std::cout<<" checked_pixels="<<samples<<" checked_hits="<<hits<<" double_max="<<peak<<std::flush;
        require(hits && peak<=1,"GPU tile mismatch vs analytic reference");
    }
    template<class Fn> double time(Fn body,int count=0) {
        std::vector<double> timings;
        if (!count) count=repeats;
        for(int i=-1;i<count;i++) {
            glFinish();
            auto start=Clock::now();
            body();
            glFinish();
            double elapsed=std::chrono::duration<double,std::milli>(Clock::now()-start).count();
            if(i>=0) timings.push_back(elapsed);
            checkGL("timing");
        }
        require(int(timings.size())==count,"unstable timing");
        std::sort(timings.begin(),timings.end());
        return timings[timings.size()/2];
    }
    void run(Camera cam,bool check) {
        camera=cam;
        auto scale=cam.scale;
        float tangent=std::tan(std::atan(h*.5f/focal)+.09f);
        View view{{scale,0,0},{0,scale,0},{0,0,scale},cam.pos,
                  std::tan(std::atan(w*.5f/focal)+.09f),tangent,.065f,focal,MaxResident,1,false,true};
        Image full[2];
        std::vector<float> original;
        for (int lod=0;lod<=1;lod++) {
            view.distance_lod=lod!=0;
            auto start=Clock::now();
            require(cloud.select(view),"select");
            double selection=std::chrono::duration<double,std::milli>(Clock::now()-start).count();
            n=cloud.stats().selected;
            require(n>0 && (lod || n==cloud.stats().candidates),"point count");
            if (!lod) original=cloud.order();
            else if (n==cloud.stats().candidates) {
                require(original==cloud.order(),"full order changed");
                std::cout<<"pose="<<cam.name<<" lod=identical count="<<n<<std::endl;
                break;
            }
            pages=(n+8191)/8192;
            order.set(size_t(n)*4,cloud.order().data());
            for (int side=0;side<2;side++) {
                eye=side==0 ? -.032f:.032f;
                std::cout<<"pose="<<cam.name<<" eye="<<side<<" lod="<<lod<<" count="<<n
                         <<" candidates="<<cloud.stats().candidates<<" select_ms="<<selection<<std::flush;
                inputs();
                auto repeatProjection=[&](){draw(raw);};
                auto projectOnce=[&](){dispatch(once,(n+127)/128);draw(cached);};
                // Reverse the measurement order for the other eye.
                double single=side ? time(projectOnce):0.;
                double base=time(repeatProjection);
                auto ref=read();
                draw(raw);
                auto same=comparison(ref,read());
                if (!lod) full[side]=ref;
                double project=time([&](){dispatch(once,(n+127)/128);});
                if (!side) single=time(projectOnce);
                else projectOnce();
                auto test=read();
                auto d=comparison(ref,test);
                std::cout<<" raw_ms="<<base<<" repeat_pixels="<<same.changed<<" project_ms="<<project<<" single_ms="<<single
                         <<printDiff("single",d)<<std::flush;
                if(lod) {
                    auto e=comparison(full[side],ref);
                    std::cout<<printDiff("lod",e);
                }
                if (check && !lod) {
                    auto build=time([&](){bins();});
                    auto capacity_used=dir.read<uint32_t>(2);
                    std::cout<<" bins_ms="<<build<<" buckets="<<capacity_used[0]<<std::flush;
                    require(!capacity_used[1] && capacity_used[0]<=uint32_t(capacity),"tile list overflow");
                    double raster=time([&](){shade();});
                    auto tiled=image.read<Color>(w*h);
                    double all=time([&](){bins();shade();});
                    auto repeat=image.read<Color>(w*h);
                    require(!comparison(tiled,repeat).changed && !dir.read<uint32_t>(2)[1],"unstable tile result");
                    double streaming=time([&](){bins();shade(true);});
                    auto flat=image.read<Color>(w*h);
                    auto difference=comparison(tiled,flat);
                    std::cout<<" direct_ms="<<streaming<<" direct_changed="<<difference.changed
                             <<" blend_ms="<<raster<<" all_ms="<<all
                             <<printDiff("tile",comparison(ref,tiled))<<std::flush;
                    require(!difference.changed && !dir.read<uint32_t>(2)[1],"direct mask differs");
                    if (all_pixels) {
                        const auto a=truth(proj.read<Projected>(n),w,h,ms,pos,ref,tiled);
                        std::cout<<" checked_pixels="<<a.pixels<<" checked_hits="<<a.hits
                                 <<" raw_double_max="<<a.raw_peak<<" double_max="<<a.compute_peak
                                 <<" raw_double_rmse="<<std::sqrt(a.raw_sq/(4.*a.pixels))
                                 <<" double_rmse="<<std::sqrt(a.compute_sq/(4.*a.pixels))<<std::flush;
                        require(a.compute_sq<=a.raw_sq,"error exceeds hardware baseline");
                    } else validate(tiled);
                }
                std::cout<<std::endl;
            }
            require(comparison(full[0],full[1]).changed,"missing stereo");
        }
    }
};

int main(int argc,char** argv) try {
    require(argc>=7,"path width height samples repeats pose...");
    Context context;
    Cloud cloud;
    if (std::string(argv[1])=="-") load(std::cin,cloud);
    else {std::ifstream f(argv[1],std::ios::binary); load(f,cloud);}
    const auto b=cloud.bounds();
    const float length=(b.hi-b.lo).max_axis();
    const float large=std::min(10.f,8.f/length),hand=.30f/length;
    const Vec3 mid=(b.hi+b.lo)*.5f;
    const Camera poses[]={{"open",{},1},{"max",{0,0,std::max(b.lo.z,.45f)-b.lo.z*large},large},
        {"hand",Vec3{0,.35f,.55f}-mid*hand,hand},{"near",{.018f,-.125f,-.43f},1},
        {"far",{0,0,5.f},1},{"mid",{0,0,3.f},1},{"wide",{0,0,6},4},
        {"edge",{.72f,0,0},1}};
    Run run(cloud,std::stoi(argv[2]),std::stoi(argv[3]),std::stoi(argv[4]),std::stoi(argv[5]));
    std::cout<<std::fixed<<std::setprecision(4);
    for (int j=6;j<argc;j++) {
        std::string name=argv[j];
        bool tile=name[0]!='+';
        if (!tile) name.erase(0,1);
        const auto p=std::find_if(std::begin(poses),std::end(poses),[&](const Camera& c){return c.name==name;});
        require(p!=std::end(poses),"unknown pose");
        run.run(*p,tile);
    }
    return 0;
} catch(const std::exception& e) {
    std::cerr<<"\nFAIL "<<e.what()<<std::endl;
    return 1;
}
