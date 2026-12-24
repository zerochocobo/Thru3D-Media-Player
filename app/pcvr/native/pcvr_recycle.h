// Send one verified file or folder to the Recycle Bin under its own name. The shell only
// takes a path, so keep a handle open and compare the object before and after.
namespace {
class RecycleSink final : public IFileOperationProgressSink {
    LONG refs=1;
    const wstring path;
    const String expected;
    const bool folder;
public:
    HRESULT item=E_FAIL;
    bool changed=false,permanent=false,erased=false;
    RecycleSink(wstring p,String stamp,bool whole):path(std::move(p)),expected(std::move(stamp)),folder(whole) {}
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
        if(identified(path,folder)!=expected){changed=true;return E_ABORT;}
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
bool bin_accepts(const wstring &path,uint64_t size) {
    wchar_t root[MAX_PATH]={},volume[64]={};
    if(!GetVolumePathNameW(path.c_str(),root,MAX_PATH) ||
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
    return size<uint64_t(megabytes)*1048576;
}

String recycle(const wstring &path,const String &expected,bool folder) {
    struct Room { HRESULT ok=CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED|COINIT_DISABLE_OLE1DDE);
        ~Room(){ if(SUCCEEDED(ok))CoUninitialize(); } } room;
    ComPtr<IFileOperation> op;
    ComPtr<IShellItem> item;
    if(FAILED(room.ok) || FAILED(CoCreateInstance(CLSID_FileOperation,nullptr,CLSCTX_ALL,IID_PPV_ARGS(&op))) ||
       FAILED(SHCreateItemFromParsingName(path.c_str(),nullptr,IID_PPV_ARGS(&item))) ||
       FAILED(op->SetOperationFlags(FOF_ALLOWUNDO|FOF_NOCONFIRMATION|FOF_SILENT|FOF_NOERRORUI|FOF_NO_CONNECTED_ELEMENTS|
            FOFX_RECYCLEONDELETE|FOFX_EARLYFAILURE)))return "unavailable";
    ComPtr<RecycleSink> sink;
    sink.Attach(new RecycleSink(path,expected,folder));
    if(FAILED(op->DeleteItem(item.Get(),sink.Get())))return "unavailable";
    const HRESULT result=op->PerformOperations();
    if(sink->permanent)return "unavailable";
    if(sink->changed)return "changed";
    if(sink->erased)return "uncertain";
    BOOL aborted=FALSE;
    op->GetAnyOperationsAborted(&aborted);
    return SUCCEEDED(result) && !aborted && SUCCEEDED(sink->item) ? "" : "failed";
}

// The object behind the handle has to have moved when the shell says so, and only then.
String recycle_held(HANDLE held,const wstring &name,const String &expected,bool folder) {
    const auto before=canonical_path(held);
    String result;
    // The shell needs its own single-threaded apartment and message pump.
    std::thread worker([&]{ result=recycle(name,expected,folder); });
    worker.join();
    const bool moved=!same_path(canonical_path(held),before);
    return result.is_empty()==moved ? result : String("uncertain");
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
    LARGE_INTEGER size={};
    if(file_identity(held)==expected && same_path(canonical_path(held),expanded_path(path)))
        result=GetFileSizeEx(held,&size) && bin_accepts(name,size.QuadPart) ? recycle_held(held,name,expected,false) : String("unavailable");
    CloseHandle(held);
    return result;
}

// The same answers, and "partial": some of a share's folder is gone.
String PcvrStorage::delete_folder(String path,String expected,String plan) {
    if(expected.is_empty() || plan.length()!=64 || folder_stamp(path)!=expected)return "changed";
    const auto full=expanded_path(path);
    Tree tree;
    list_tree(full,{},0,tree);
    if(tree.error || tree_plan(tree)!=plan)return "changed";
    if(!path.begins_with("//")) {
        const auto name=wide(path.replace("/","\\"));
        // The shell erases what it cannot name in the bin.
        if(!bin_accepts(name,tree.bytes) || name.size()+tree.longest>=248)return "unavailable";
        HANDLE held=open_folder(full);
        if(held==INVALID_HANDLE_VALUE)return "changed";
        const String result=folder_identity(held)==expected ? recycle_held(held,name,expected,true) : String("changed");
        CloseHandle(held);
        return result;
    }
    if(tree.locked)return "failed";
    // Listed from the top down, so the other way round everything goes before the folder it is in.
    size_t gone=0;
    for(auto entry=tree.entries.rbegin();entry!=tree.entries.rend();++entry,++gone)
        if(!remove_entry(full+entry->path,*entry))return gone ? "partial" : "failed";
    if(identified(full,true)!=expected || !remove_entry(full,{{},true,0,0}))return gone ? "partial" : "failed";
    HANDLE left=open_folder(full);
    if(left!=INVALID_HANDLE_VALUE)CloseHandle(left);
    return left==INVALID_HANDLE_VALUE ? "" : "uncertain";
}
