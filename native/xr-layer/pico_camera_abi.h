#pragma once
#include <openxr/openxr.h>

// XR_PICO_camera_image v1 is missing from the project's Khronos headers. Local
// ABI subset checked against PICO-Unreal-Integration-SDK 85ad9be5, UE_5.7,
// PICOOpenXRLoader/include/openxr/openxr.h. No separate loader or vendor SDK.
namespace pico_cam {
constexpr int32_t NoUpdate = 1010033000;
constexpr int32_t World = 1, Color = 1, Left = 2, Right = 3;
constexpr int32_t CpuBuffer = 1, Rgba8888 = 1, Pinhole = 1, Fps30 = 1, Fps60 = 2;
using CameraId = uint64_t;
using ImageId = uint64_t;
XR_DEFINE_HANDLE(Camera)
XR_DEFINE_HANDLE(Capture)

struct Header {
    explicit Header(int offset) : type(static_cast<XrStructureType>(1010033000 + offset)) {}
    XrStructureType type;
    const void *next = nullptr;
};
struct CameraInfo { Header head; CameraId id; };
template<class T> struct Value { Header head; T value{}; };
template<class T> struct Options { Header head; uint32_t capacity, count; T *values; };
struct List { Header head; uint32_t count; Header **values; };
struct Enumerate {
    Header head{0};
    const List *properties = nullptr;
    const List *capabilities = nullptr;
};
template<class T> struct Completion { Header head; XrResult result{}; T handle{}; };
struct SessionInfo {
    Header head{20};
    Camera camera;
    uint32_t count;
    const Header *const *values;
};
struct Intrinsics {
    Header head{22};
    XrVector2f focal{}, principal{}, fov{};
};
using Extrinsics = Value<XrPosef>;
using Acquire = Value<XrTime>;
struct Image {
    Header head{26};
    XrTime time{};
    ImageId id{};
};
struct Pixels {
    Header head{27};
    uint32_t width{}, height{}, stride{}, bytesPerPixel{}, pixelStride{}, bufferSize{};
    uint8_t *buffer{};
};

struct Api {
    XrInstance instance{};
    XrSession session{};
    PFN_xrPollFutureEXT poll{};
    PFN_xrCancelFutureEXT cancel{};
    XrResult (XRAPI_PTR *enumerate)(XrInstance, const Enumerate *, uint32_t, uint32_t *, CameraId *){};
    XrResult (XRAPI_PTR *properties)(XrInstance, const CameraInfo *, List *){};
    XrResult (XRAPI_PTR *capabilities)(XrInstance, const CameraInfo *, List *){};
    XrResult (XRAPI_PTR *createDevice)(XrInstance, const CameraInfo *, XrFutureEXT *){};
    XrResult (XRAPI_PTR *completeDevice)(XrInstance, XrFutureEXT, Completion<Camera> *){};
    XrResult (XRAPI_PTR *destroyDevice)(Camera){};
    XrResult (XRAPI_PTR *createSession)(XrSession, const SessionInfo *, XrFutureEXT *){};
    XrResult (XRAPI_PTR *completeSession)(XrSession, XrFutureEXT, Completion<Capture> *){};
    XrResult (XRAPI_PTR *destroySession)(Capture){};
    XrResult (XRAPI_PTR *intrinsics)(Capture, Intrinsics *){};
    XrResult (XRAPI_PTR *extrinsics)(Capture, Extrinsics *){};
    XrResult (XRAPI_PTR *begin)(Capture, Header *){};
    XrResult (XRAPI_PTR *end)(Capture){};
    XrResult (XRAPI_PTR *acquire)(Capture, const Acquire *, Image *){};
    XrResult (XRAPI_PTR *pixels)(Capture, ImageId, Header *){};
    XrResult (XRAPI_PTR *release)(Capture, ImageId){};
    bool resolve(PFN_xrGetInstanceProcAddr proc);
};
} // namespace pico_cam
