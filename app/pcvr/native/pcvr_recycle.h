// Send one verified file to the Recycle Bin under its own name. The shell only
// takes a path, so keep a handle open and compare the object before and after.
namespace {
class RecycleSink final : public IFileOperationProgressSink {
    LONG refs=1;
    const wstring path;
    const String expected;
public:
    HRESULT item=E_FAIL;
    bool changed=false,permanent=false,erased=false;
    RecycleSink(wstring p,String stamp):path(std::move(p)),expected(std::move(stamp)) {}
    IFACEMETHODIMP QueryInterface(REFIID id,void **out) override {
        if(!out)return E_POINTER;
        if(id==IID_IUnknown || id==__uuidof(IFileOperationProgressSink)){*out=this;AddRef();return S_OK;}
        *out=nullptr;
        return E_NOINTERFACE;
    }
    IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&refs); }
    IFACEMETHODIMP_(ULONG) Release() override {
        const auto left=InterlockedDecrement(&refs);
        if(!left)delete this;
        return left;
    }
    IFACEMETHODIMP PreDeleteItem(DWORD flags,IShellItem*) override {
        // Windows would erase the file on a volume without a Recycle Bin.
        if(!(flags&TSF_DELETE_RECYCLE_IF_POSSIBLE)){permanent=true;return E_ABORT;}
        HANDLE h=CreateFileW(path.c_str(),FILE_READ_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,
            nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
        const bool same=h!=INVALID_HANDLE_VALUE && file_identity(h)==expected;
        if(h!=INVALID_HANDLE_VALUE)CloseHandle(h);
        if(!same){changed=true;return E_ABORT;}
        return S_OK;
    }
    IFACEMETHODIMP PostDeleteItem(DWORD,IShellItem*,HRESULT result,IShellItem *binned) override {
        item=result;
        // No new item means that nothing arrived in the Recycle Bin.
        erased=SUCCEEDED(result) && !binned;
        return S_OK;
    }
    IFACEMETHODIMP StartOperations() override { return S_OK; }
    IFACEMETHODIMP FinishOperations(HRESULT) override { return S_OK; }
    IFACEMETHODIMP PreRenameItem(DWORD,IShellItem*,LPCWSTR) override { return S_OK; }
    IFACEMETHODIMP PostRenameItem(DWORD,IShellItem*,LPCWSTR,HRESULT,IShellItem*) override { return S_OK; }
    IFACEMETHODIMP PreMoveItem(DWORD,IShellItem*,IShellItem*,LPCWSTR) override { return S_OK; }
    IFACEMETHODIMP PostMoveItem(DWORD,IShellItem*,IShellItem*,LPCWSTR,HRESULT,IShellItem*) override { return S_OK; }
    IFACEMETHODIMP PreCopyItem(DWORD,IShellItem*,IShellItem*,LPCWSTR) override { return S_OK; }
    IFACEMETHODIMP PostCopyItem(DWORD,IShellItem*,IShellItem*,LPCWSTR,HRESULT,IShellItem*) override { return S_OK; }
    IFACEMETHODIMP PreNewItem(DWORD,IShellItem*,LPCWSTR) override { return S_OK; }
    IFACEMETHODIMP PostNewItem(DWORD,IShellItem*,LPCWSTR,LPCWSTR,DWORD,HRESULT,IShellItem*) override { return S_OK; }
    IFACEMETHODIMP UpdateProgress(UINT,UINT) override { return S_OK; }
    IFACEMETHODIMP ResetTimer() override { return S_OK; }
    IFACEMETHODIMP PauseTimer() override { return S_OK; }
    IFACEMETHODIMP ResumeTimer() override { return S_OK; }
};

// Windows silently erases files above the bin's quota, or on volumes where the
// user turned the bin off. Refuse those instead.
bool bin_accepts(const wstring &path,HANDLE file) {
    wchar_t root[MAX_PATH]={},volume[64]={};
    LARGE_INTEGER size={};
    if(!GetFileSizeEx(file,&size) || !GetVolumePathNameW(path.c_str(),root,MAX_PATH) ||
       !GetVolumeNameForVolumeMountPointW(root,volume,64))return false;
    wstring id=volume;
    const auto open=id.find(L'{'),close=id.find(L'}');
    if(open==wstring::npos || close==wstring::npos)return false;
    const wstring key=L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\BitBucket\\Volume\\"+id.substr(open,close-open+1);
    auto read=[&](const wchar_t *name,DWORD &value){
        DWORD bytes=sizeof(value);
        return RegGetValueW(HKEY_CURRENT_USER,key.c_str(),name,RRF_RT_REG_DWORD,nullptr,&value,&bytes)==ERROR_SUCCESS;
    };
    DWORD off=0,megabytes=0,policy=0,bytes=sizeof(policy);
    for(HKEY hive:{HKEY_CURRENT_USER,HKEY_LOCAL_MACHINE}) {
        policy=0;bytes=sizeof(policy);
        if(RegGetValueW(hive,L"Software\\Microsoft\\Windows\\CurrentVersion\\Policies\\Explorer",L"NoRecycleFiles",
            RRF_RT_REG_DWORD,nullptr,&policy,&bytes)==ERROR_SUCCESS && policy)return false;
    }
    if(read(L"NukeOnDelete",off) && off)return false;
    // No entry yet: the default quota is about 5% of the volume or more.
    if(!read(L"MaxCapacity",megabytes)) {
        ULARGE_INTEGER total={};
        if(!GetDiskFreeSpaceExW(root,nullptr,&total,nullptr))return false;
        megabytes=DWORD(std::min<uint64_t>(total.QuadPart/20/1048576,0xFFFFFFFFu));
    }
    return uint64_t(size.QuadPart)<uint64_t(megabytes)*1048576;
}

String recycle(const wstring &path,const String &expected) {
    struct Room { HRESULT ok=CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED|COINIT_DISABLE_OLE1DDE);
        ~Room(){ if(SUCCEEDED(ok))CoUninitialize(); } } room;
    ComPtr<IFileOperation> op;
    ComPtr<IShellItem> item;
    if(FAILED(room.ok) || FAILED(CoCreateInstance(CLSID_FileOperation,nullptr,CLSCTX_ALL,IID_PPV_ARGS(&op))) ||
       FAILED(SHCreateItemFromParsingName(path.c_str(),nullptr,IID_PPV_ARGS(&item))) ||
       FAILED(op->SetOperationFlags(FOF_ALLOWUNDO|FOF_NOCONFIRMATION|FOF_SILENT|FOF_NOERRORUI|FOF_NO_CONNECTED_ELEMENTS|
            FOFX_RECYCLEONDELETE|FOFX_EARLYFAILURE)))return "unavailable";
    ComPtr<RecycleSink> sink;
    sink.Attach(new RecycleSink(path,expected));
    if(FAILED(op->DeleteItem(item.Get(),sink.Get())))return "unavailable";
    const HRESULT result=op->PerformOperations();
    if(sink->permanent)return "unavailable";
    if(sink->changed)return "changed";
    if(sink->erased)return "uncertain";
    BOOL aborted=FALSE;
    op->GetAnyOperationsAborted(&aborted);
    return SUCCEEDED(result) && !aborted && SUCCEEDED(sink->item) ? "" : "failed";
}
}

// "" recycled, "changed" another object is at this path, "failed" untouched,
// "unavailable" this volume has no Recycle Bin, "uncertain" needs a look.
String PcvrStorage::recycle_file(String path,String expected) {
    if(expected.length()!=56 || path.begins_with("//") || path.contains("*") || path.contains("?") || file_stamp(path)!=expected)return "changed";
    const auto name=wide(path.replace("/","\\"));
    HANDLE held=CreateFileW(name.c_str(),FILE_READ_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,
        nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
    if(held==INVALID_HANDLE_VALUE)return "changed";
    String result="changed";
    const auto before=canonical_path(held);
    const bool same=file_identity(held)==expected && same_path(before,expanded_path(path));
    if(same && !bin_accepts(name,held))result="unavailable";
    else if(same) {
        // The shell needs its own single-threaded apartment and message pump.
        std::thread worker([&]{ result=recycle(name,expected); });
        worker.join();
        const bool moved=!same_path(canonical_path(held),before);
        if(result.is_empty() && !moved)result="uncertain";
        else if(!result.is_empty() && moved)result="uncertain";
    }
    CloseHandle(held);
    return result;
}
