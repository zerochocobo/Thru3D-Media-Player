#include "gd_binding.h"
#include "cloud.h"
#include "draw_tiles.h"
#include <new>

// Godot 4.7 C ABI. Packed arrays use copy-on-write. Never keep a pointer into
// a Variant or a Godot container after the corresponding method returns.
namespace thru::gs {
namespace {
using Type=GDExtensionVariantType;
using Args=const GDExtensionConstTypePtr*;
constexpr auto Int=GDEXTENSION_VARIANT_TYPE_INT;
constexpr auto ByteArray=GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY;
constexpr auto Positions=GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY;
struct Name { uint64_t value; };
struct Storage { uint64_t value[2]; };
struct Api {
    GDExtensionClassLibraryPtr library;
    GDExtensionInterfaceStringNameNewWithLatin1Chars string_name;
    GDExtensionInterfaceClassdbConstructObject2 construct;
    GDExtensionInterfaceObjectSetInstance set_instance;
    GDExtensionInterfaceClassdbRegisterExtensionClass4 register_class;
    GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class;
    GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method;
    GDExtensionInterfaceVariantGetPtrBuiltinMethod builtin;
    GDExtensionInterfaceVariantGetPtrConstructor constructor;
    GDExtensionInterfaceVariantGetPtrDestructor destructor;
    GDExtensionInterfaceGetVariantFromTypeConstructor to_variant;
    GDExtensionInterfaceGetVariantToTypeConstructor from_variant;
    GDExtensionInterfaceVariantDestroy destroy;
    GDExtensionInterfaceVariantGetType type;
    GDExtensionInterfacePackedByteArrayOperatorIndexConst input;
    GDExtensionInterfacePackedByteArrayOperatorIndex output;
    GDExtensionInterfacePackedVector3ArrayOperatorIndex positions;
    GDExtensionPtrBuiltInMethod size,resize,resize_positions;
    Name model,base,empty;
    bool registered;
} api{};

Name name(const char* text) {
    Name n{};
    api.string_name(&n,text,false);
    return n;
}
void drop(Name& n) { api.destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(&n); }

GDExtensionObjectPtr create(void*,GDExtensionBool) {
    auto* cloud=new(std::nothrow) Cloud;
    if (!cloud) return nullptr;
    auto object=api.construct(&api.base);
    if (!object) {delete cloud;return nullptr;}
    api.set_instance(object,&api.model,cloud);
    return object;
}
void release(void*,GDExtensionClassInstancePtr p) { delete static_cast<Cloud*>(p); }

Bytes bytes(const void* ptr) {
    int64_t n=0;
    api.size(const_cast<void*>(ptr),nullptr,&n,0);
    return {n ? api.input(ptr,0) : nullptr,size_t(n)};
}
int integer(const void* ptr) {
    int64_t n=*static_cast<const int64_t*>(ptr);
    return n>=0 && n<=INT32_MAX ? int(n) : -1;
}
bool resize(void* out,int64_t length,GDExtensionPtrBuiltInMethod function) {
    const void* args[]={&length};
    int64_t err=0;
    function(out,args,&err,1);
    return err==0;
}
bool write(void* out,const void* data,size_t n,size_t padded=0) {
    const size_t capacity=std::max(n,padded);
    if (!resize(out,int64_t(capacity),api.resize)) return false;
    if (!capacity) return true;
    auto* dst=api.output(out,0);
    std::memcpy(dst,data,n);
    if (capacity>n) std::memset(dst+n,0,capacity-n);
    return true;
}
template<class T> void transfer(void* out,std::vector<T>& stream) {
    const auto padded=(stream.size()+Row-1)/Row*Row;
    if (write(out,stream.data(),stream.size()*sizeof(T),padded*sizeof(T))) std::vector<T>().swap(stream);
}

enum Code { Begin, Ply, Splat, Spz, Sog, Generated, Seal, Centres, Shapes, Colors, Select, Metrics, Gather, Pairs, Schedule, Distance, Balanced };
struct Method {
    Code op;
    const char* label;
    Type result;
    const char* signature; // i = int, b = PackedByteArray
};
Method methods[]={
    {Begin,"begin_cloud",Int,"iib"}, {Ply,"add_ply",Int,"bibbi"}, {Splat,"add_splat",Int,"b"},
    {Spz,"add_spz",Int,"iibbbbbb"}, {Sog,"add_sog",Int,"ibbbbbb"}, {Generated,"add_generated",Int,"b"},
    {Seal,"seal_cloud",Int,""}, {Centres,"centres",Positions,"i"},
    {Shapes,"take_shapes",ByteArray,""}, {Colors,"take_colors",ByteArray,""},
    {Select,"select_visible",ByteArray,"bi"}, {Metrics,"metrics",ByteArray,""},
    {Gather,"viewer_gather",ByteArray,"bbii"}, {Pairs,"viewer_pairs",ByteArray,"bb"},
    {Schedule,"viewer_schedule",ByteArray,"bibi"}, {Distance,"viewer_distance",ByteArray,"bi"},
    {Balanced,"viewer_balanced",ByteArray,"bi"}
};
constexpr int MaxArgs=8;

int import(Cloud& c,Code op,Args args) {
    switch (op) {
        case Begin: {
            Vec3 span;
            const auto p=bytes(args[2]);
            if (p.size!=sizeof(span)) return 0;
            std::memcpy(&span,p.data,sizeof(span));
            return c.begin(integer(args[0]),integer(args[1]),span.x,span.y,span.z==0);
        }
        case Ply: {
            const auto offsets=bytes(args[2]);
            int32_t values[22];
            if (offsets.size>sizeof(values) || !offsets.size || offsets.size%4) return 0;
            std::memcpy(values,offsets.data,offsets.size);
            const auto table=bytes(args[3]);
            const int stride=integer(args[1]);
            if (table.size) return c.packed_ply(bytes(args[0]),stride,values,offsets.size/4,table,integer(args[4]));
            return c.ply(bytes(args[0]),stride,values,offsets.size/4);
        }
        case Splat:return c.splat(bytes(args[0]));
        case Spz: {
            const int version=integer(args[0]);
            const auto offsets=bytes(args[7]);
            if (offsets.size<5*sizeof(int64_t)) return 0;
            const int widths[]={version==1 ? 6 : 9,1,3,3,version<3 ? 3 : 4};
            Bytes streams[5];
            for (int i=0;i<5;i++) {
                const auto data=bytes(args[2+i]);
                uint64_t start;
                std::memcpy(&start,offsets.data+8*i,sizeof(start));
                size_t n=size_t(widths[i])*c.source_count();
                if (!n || start>data.size || n>data.size-start) return 0;
                streams[i]={data.data+start,n};
            }
            return c.spz(version,integer(args[1]),streams[0],streams[1],streams[2],streams[3],streams[4]);
        }
        case Sog: {
            float info[518];
            const auto meta=bytes(args[1]);
            if (meta.size!=sizeof(info)) return 0;
            std::memcpy(info,meta.data,sizeof(info));
            return c.sog(integer(args[0]),info,518,bytes(args[2]),bytes(args[3]),bytes(args[4]),bytes(args[5]),bytes(args[6]));
        }
        case Generated:return c.generated(bytes(args[0]));
        case Seal:return c.seal() ? c.size() : 0;
        default:return 0;
    }
}

void dispatch(void* userdata, GDExtensionClassInstancePtr p, Args args, void* out) {
    auto& c=*static_cast<Cloud*>(p);
    const Method& m=*static_cast<Method*>(userdata);
    if (m.result==Int) {
        *static_cast<int64_t*>(out)=import(c,m.op,args);
        return;
    }
    if (!c.ready()) return;
    switch (m.op) {
        case Centres: {
            const int n=std::min(c.size(),integer(args[0]));
            if (n<1 || !resize(out,n,api.resize_positions)) break;
            auto* dst=static_cast<Vec3*>(api.positions(out,0));
            for (int i=0;i<n;i++) dst[i]=c.centres()[size_t(i)*c.size()/n].p;
            break;
        }
        case Shapes:transfer(out,c.shapes);break;
        case Colors:transfer(out,c.colors);break;
        case Pairs: {
            const auto shapes=bytes(args[0]), colors=bytes(args[1]);
            const size_t count=c.size(), padded=(count+Row-1)/Row*Row;
            if (!count || shapes.size!=padded*sizeof(Shape) || colors.size!=padded*sizeof(Color) ||
                !resize(out,padded*sizeof(ViewerPair),api.resize)) break;
            auto* dst=api.output(out,0);
            std::memset(dst+count*sizeof(ViewerPair),0,(padded-count)*sizeof(ViewerPair));
            for (size_t i=0;i<count;++i) {
                Shape shape;
                Color color;
                ViewerPair value;
                std::memcpy(&shape,shapes.data+i*sizeof(shape),sizeof(shape));
                std::memcpy(&color,colors.data+i*sizeof(color),sizeof(color));
                if (!viewer_pair(shape,color,value)) {
                    resize(out,0,api.resize);
                    break;
                }
                std::memcpy(dst+i*sizeof(value),&value,sizeof(value));
            }
            break;
        }
        case Schedule: {
            const auto order=bytes(args[0]), matrix=bytes(args[2]);
            const int n=integer(args[1]), mode=integer(args[3]);
            float m[12];
            if (n<1 || n>c.size() || mode<0 || mode>1 || matrix.size!=sizeof(m) ||
                order.size<size_t(n)*4 || order.size>size_t(MaxResident)*4 ||
                !resize(out,order.size,api.resize)) break;
            std::memcpy(m,matrix.data,sizeof(m));
            auto* dst=api.output(out,0);
            std::memset(dst+4*n,0,order.size-4*n);
            if (!draw_tiles::schedule(c.centres(),order,n,m,mode==1,dst)) resize(out,0,api.resize);
            break;
        }
        case Gather: {
            // Preserve the exact RGBAH and normalized RGBA8 texture formats.
            const auto src=bytes(args[0]), order=bytes(args[1]);
            const int count=integer(args[2]), stride=integer(args[3]);
            if (count<1 || count>c.size() || (stride!=24 && stride!=4) ||
                order.size<size_t(count)*4 || src.size<size_t(c.size())*stride) break;
            const size_t length=size_t((count+Row-1)/Row)*Row*stride;
            if (!resize(out,length,api.resize)) break;
            auto* dst=api.output(out,0);
            std::memset(dst+count*stride,0,length-count*stride);
            for (int i=0;i<count;i++) {
                uint32_t code;
                std::memcpy(&code,order.data+i*4,4);
                const auto id=code-OrderBase;
                if (id>=uint32_t(c.size())) {
                    resize(out,0,api.resize);
                    break;
                }
                if (stride==24) std::memcpy(dst+i*24,src.data+id*24,24);
                else std::memcpy(dst+i*4,src.data+id*4,4);
            }
            break;
        }
        case Balanced:
        case Distance:
        case Select: {
            const auto data=bytes(args[0]);
            float v[18]{};
            if (data.size!=17*sizeof(float) && data.size!=sizeof(v)) break;
            std::memcpy(v,data.data,data.size);
            View view{{v[0],v[1],v[2]},{v[3],v[4],v[5]},{v[6],v[7],v[8]},{v[9],v[10],v[11]},
                      v[12],v[13],v[14],v[15],integer(args[1]),v[16],v[17]==1.f,v[17]==2.f,m.op!=Select,m.op==Balanced};
            if (c.select(view)) write(out,c.order().data(),sizeof(float)*c.order().size());
            break;
        }
        case Metrics: {
            const auto& s=c.stats();
            const auto& b=c.bounds();
            const float values[]={b.lo.x,b.lo.y,b.lo.z,b.hi.x,b.hi.y,b.hi.z,c.sharp_area(),
                float(c.size()),float(s.groups),float(s.candidates),float(s.visible),float(s.selected),s.pixels,
                c.grid_overlap(),c.ranked_grid() ? 1.f : 0.f};
            write(out,values,sizeof(values));
            break;
        }
        default:break;
    }
}

void ptrcall(void* userdata,GDExtensionClassInstancePtr p,Args args,void* out) {
    if (!out) return;
    try { dispatch(userdata,p,args,out); }
    catch (...) {
        // Allocation failure is reported through the same empty result as an invalid asset.
        const auto t=static_cast<Method*>(userdata)->result;
        if (t==Int) *static_cast<int64_t*>(out)=0;
        else resize(out,0,t==Positions ? api.resize_positions : api.resize);
    }
}
Type argument_type(char c) {return c=='i' ? Int : ByteArray;}
void call(void* userdata,GDExtensionClassInstancePtr p,const GDExtensionConstVariantPtr* args,
          GDExtensionInt n,GDExtensionVariantPtr out,GDExtensionCallError* error) {
    const Method& m=*static_cast<Method*>(userdata);
    const int expected=int(std::strlen(m.signature));
    if (n!=expected) {
        *error={n<expected ? GDEXTENSION_CALL_ERROR_TOO_FEW_ARGUMENTS : GDEXTENSION_CALL_ERROR_TOO_MANY_ARGUMENTS,
                0,expected};
        return;
    }
    for (int i=0;i<n;i++) {
        const Type type=argument_type(m.signature[i]);
        if (api.type(args[i])!=type) {
            *error={GDEXTENSION_CALL_ERROR_INVALID_ARGUMENT,i,int(type)};
            return;
        }
    }
    Storage values[MaxArgs]{},result{};
    const void* argv[MaxArgs]{};
    for (int i=0;i<n;i++) {
        api.from_variant(argument_type(m.signature[i]))(&values[i],const_cast<void*>(args[i]));
        argv[i]=&values[i];
    }
    if (m.result!=Int) api.constructor(m.result,0)(&result,nullptr);
    ptrcall(userdata,p,argv,&result);
    api.destroy(out);
    api.to_variant(m.result)(out,&result);
    if (m.result!=Int) api.destructor(m.result)(&result);
    for (int i=0;i<n;i++) if (m.signature[i]=='b') api.destructor(ByteArray)(&values[i]);
    error->error=GDEXTENSION_CALL_OK;
}

void expose(Method& m) {
    Name label=name(m.label);
    GDExtensionClassMethodInfo info{};
    info.name=&label;
    info.method_userdata=&m;
    info.method_flags=GDEXTENSION_METHOD_FLAG_NORMAL;
    info.call_func=call;
    info.ptrcall_func=ptrcall;
    info.has_return_value=true;
    // Empty String and StringName are both a single null pointer in this ABI.
    GDExtensionPropertyInfo ret{m.result,&api.empty,&api.empty,0,&api.empty,6};
    info.return_value_info=&ret;
    info.argument_count=uint32_t(std::strlen(m.signature));
    GDExtensionPropertyInfo arguments[MaxArgs]{};
    GDExtensionClassMethodArgumentMetadata metadata[MaxArgs]{};
    Name names[MaxArgs]{};
    for (uint32_t i=0;i<info.argument_count;i++) {
        char arg[]="arg0";
        arg[3]=char('0'+i);
        names[i]=name(arg);
        arguments[i]={argument_type(m.signature[i]),&names[i],&api.empty,0,&api.empty,6};
    }
    info.arguments_info=arguments;
    info.arguments_metadata=metadata;
    api.register_method(api.library,&api.model,&info);
    for (uint32_t i=0;i<info.argument_count;i++) drop(names[i]);
    drop(label);
}
} // namespace

void register_model(GDExtensionInterfaceGetProcAddress get,GDExtensionClassLibraryPtr library) {
    if (api.registered) return;
    api.library=library;
#define GET(field,symbol) do { \
    api.field=reinterpret_cast<decltype(api.field)>(get(#symbol)); \
    if (!api.field) return; \
} while(false)
    GET(string_name,string_name_new_with_latin1_chars);
    GET(construct,classdb_construct_object2);
    GET(set_instance,object_set_instance);
    GET(register_class,classdb_register_extension_class4);
    GET(unregister_class,classdb_unregister_extension_class);
    GET(register_method,classdb_register_extension_class_method);
    GET(builtin,variant_get_ptr_builtin_method);
    GET(constructor,variant_get_ptr_constructor);
    GET(destructor,variant_get_ptr_destructor);
    GET(to_variant,get_variant_from_type_constructor);
    GET(from_variant,get_variant_to_type_constructor);
    GET(destroy,variant_destroy);
    GET(type,variant_get_type);
    GET(input,packed_byte_array_operator_index_const);
    GET(output,packed_byte_array_operator_index);
    GET(positions,packed_vector3_array_operator_index);
#undef GET
    Name length=name("size"),resize_name=name("resize");
    api.size=api.builtin(ByteArray,&length,3173160232);
    api.resize=api.builtin(ByteArray,&resize_name,848867239);
    api.resize_positions=api.builtin(Positions,&resize_name,848867239);
    drop(length);
    drop(resize_name);
    if (!api.size || !api.resize || !api.resize_positions) return;
    api.model=name("ThruGaussianModel");
    api.base=name("RefCounted");
    GDExtensionClassCreationInfo4 info{};
    info.is_exposed=true;
    info.create_instance_func=create;
    info.free_instance_func=release;
    api.register_class(library,&api.model,&api.base,&info);
    for (Method& m:methods) expose(m);
    api.registered=true;
}
void unregister_model() {
    if (!api.registered) return;
    api.unregister_class(api.library,&api.model);
    drop(api.model);
    drop(api.base);
    api.registered=false;
}
} // namespace thru::gs

#ifdef _WIN32
namespace {
GDExtensionInterfaceGetProcAddress host_get;
void initialize(void* lib,GDExtensionInitializationLevel level) {
    if (level==GDEXTENSION_INITIALIZATION_SCENE) thru::gs::register_model(host_get,lib);
}
void deinitialize(void*,GDExtensionInitializationLevel level) {
    if (level==GDEXTENSION_INITIALIZATION_SCENE) thru::gs::unregister_model();
}
}
extern "C" __declspec(dllexport) GDExtensionBool thru3d_gaussian_init(GDExtensionInterfaceGetProcAddress get,
        GDExtensionClassLibraryPtr library,GDExtensionInitialization* init) {
    host_get=get;
    init->minimum_initialization_level=GDEXTENSION_INITIALIZATION_SCENE;
    init->initialize=initialize;
    init->deinitialize=deinitialize;
    init->userdata=library;
    return true;
}
#endif
