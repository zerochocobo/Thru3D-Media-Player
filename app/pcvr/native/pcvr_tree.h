// Deleting a folder. What is in it is counted first and must still be the same when it goes. On this PC the
// folder moves to the Recycle Bin whole; on a share there is no bin, so each entry is removed by itself.
namespace {
struct TreeEntry { wstring path; bool folder; uint64_t size, time; }; // path below the folder
struct Tree {
    std::vector<TreeEntry> entries;
    uint64_t bytes=0;
    size_t longest=0;
    bool locked=false; // something is marked read-only
    const char *error=nullptr;
};
constexpr size_t TREE_LIMIT=20000;

uint64_t joined(DWORD high,DWORD low) { return uint64_t(high)<<32|low; }

void list_tree(const wstring &root,const wstring &below,int depth,Tree &tree) {
    if(depth>64){tree.error="Folder too large to delete";return;}
    if(!depth) {
        const DWORD own=GetFileAttributesW(root.c_str());
        tree.locked=own!=INVALID_FILE_ATTRIBUTES && (own&FILE_ATTRIBUTE_READONLY);
    }
    WIN32_FIND_DATAW found{};
    HANDLE h=FindFirstFileExW((root+below+L"\\*").c_str(),FindExInfoBasic,&found,FindExSearchNameMatch,nullptr,FIND_FIRST_EX_LARGE_FETCH);
    if(h==INVALID_HANDLE_VALUE){tree.error="File deletion permission denied";return;}
    do {
        const wstring name=found.cFileName;
        if(name==L"." || name==L"..")continue;
        if(tree.entries.size()>=TREE_LIMIT){tree.error="Folder too large to delete";break;}
        // A link, or a file whose contents are still in someone's cloud.
        if(found.dwFileAttributes&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_OFFLINE)){tree.error="Folder contains unsupported links";break;}
        const bool folder=(found.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0;
        const uint64_t size=folder?0:joined(found.nFileSizeHigh,found.nFileSizeLow);
        const auto path=below+L"\\"+name;
        tree.entries.push_back({path,folder,size,folder?0:joined(found.ftLastWriteTime.dwHighDateTime,found.ftLastWriteTime.dwLowDateTime)});
        tree.bytes+=size;
        tree.locked|=(found.dwFileAttributes&FILE_ATTRIBUTE_READONLY)!=0;
        tree.longest=std::max(tree.longest,path.size());
        if(folder)list_tree(root,path,depth+1,tree);
    } while(!tree.error && FindNextFileW(h,&found));
    if(!tree.error && GetLastError()!=ERROR_NO_MORE_FILES)tree.error="File deletion permission denied";
    FindClose(h);
}

String tree_plan(Tree &tree) {
    auto order=tree.entries;
    std::sort(order.begin(),order.end(),[](const TreeEntry &a,const TreeEntry &b){return a.path<b.path;});
    wstring all;
    for(const auto &e:order)all+=e.path+(e.folder?L"|d":L"|f"+std::to_wstring(e.size)+L"|"+std::to_wstring(e.time))+L"\n";
    return String(all.c_str()).sha256_text();
}

bool inside(const wstring &path,wstring folder) {
    if(folder.empty())return false;
    if(folder.back()!=L'\\')folder+=L'\\';
    return same_path((path+L"\\").substr(0,folder.size()),folder);
}

// What Windows, its programs or an account needs to work.
bool kept_folder(const wstring &path) {
    static const auto places=[] {
        std::pair<std::vector<wstring>,std::vector<wstring>> all; // whole trees; places that must stay but may be emptied
        auto add=[](std::vector<wstring> &to,const KNOWNFOLDERID &id) {
            PWSTR value=nullptr;
            if(SUCCEEDED(SHGetKnownFolderPath(id,KF_FLAG_DONT_VERIFY,nullptr,&value)) && value)to.push_back(L"\\\\?\\"+wstring(value));
            CoTaskMemFree(value);
        };
        for(const auto *id:{&FOLDERID_Windows,&FOLDERID_ProgramFilesX64,&FOLDERID_ProgramFilesX86,&FOLDERID_ProgramData,
                &FOLDERID_RoamingAppData,&FOLDERID_LocalAppData,&FOLDERID_LocalAppDataLow})add(all.first,*id);
        for(const auto *id:{&FOLDERID_UserProfiles,&FOLDERID_Profile,&FOLDERID_Public,&FOLDERID_Desktop,&FOLDERID_Documents,&FOLDERID_Downloads,
                &FOLDERID_Music,&FOLDERID_Pictures,&FOLDERID_Videos,&FOLDERID_SavedGames,&FOLDERID_SkyDrive,&FOLDERID_PublicVideos,
                &FOLDERID_PublicPictures,&FOLDERID_PublicMusic,&FOLDERID_PublicDocuments,&FOLDERID_PublicDownloads,&FOLDERID_PublicDesktop})add(all.second,*id);
        all.first.push_back(executable_directory());
        return all;
    }();
    if(places.first.back().empty())return true;
    for(const auto &place:places.first)if(inside(path,place) || inside(place,path))return true;
    for(const auto &place:places.second)if(inside(place,path))return true;
    return false;
}

HANDLE open_folder(const wstring &path,DWORD access=FILE_READ_ATTRIBUTES) {
    return CreateFileW(path.c_str(),access,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
}

String folder_identity(HANDLE handle) {
    BY_HANDLE_FILE_INFORMATION info{};
    if(GetFileType(handle)!=FILE_TYPE_DISK || !GetFileInformationByHandle(handle,&info) || !(info.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY) ||
       (info.dwFileAttributes&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_SYSTEM|FILE_ATTRIBUTE_OFFLINE)) ||
       !(info.nFileIndexHigh || info.nFileIndexLow))return {};
    char buf[32];
    snprintf(buf,sizeof(buf),"d%08lx%08lx%08lx",info.dwVolumeSerialNumber,info.nFileIndexHigh,info.nFileIndexLow);
    return String::utf8(buf);
}

bool plain_folder(const String &path) {
    if(path.contains("*") || path.contains("?") || path.contains("\\") || path.contains("/../") || path.contains("/./") || path.ends_with("/") ||
       path.ends_with("/..") || path.ends_with("/."))return false;
    if(!path.begins_with("//"))return path.length()>3 && path.substr(1,2)==":/" && path.find(":",2)<0;
    // Not a share itself, nor what is at the top of a whole drive shared by Windows.
    const int below=path.get_slice_count("/")-4;
    return !path.contains(":") && below>=(path.get_slice("/",3).ends_with("$")?2:1);
}

String identified(const wstring &path,bool folder) {
    HANDLE h=folder?open_folder(path):CreateFileW(path.c_str(),FILE_READ_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,
        nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
    if(h==INVALID_HANDLE_VALUE)return {};
    const auto id=folder?folder_identity(h):file_identity(h);
    CloseHandle(h);
    return id;
}

// One entry of a share, only if it is still what was counted.
bool remove_entry(const wstring &path,const TreeEntry &entry) {
    HANDLE h=CreateFileW(path.c_str(),DELETE|FILE_READ_ATTRIBUTES,entry.folder?FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE:0,nullptr,
        OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT|(entry.folder?FILE_FLAG_BACKUP_SEMANTICS:0),nullptr);
    if(h==INVALID_HANDLE_VALUE)return false;
    BY_HANDLE_FILE_INFORMATION info{};
    FILE_DISPOSITION_INFO gone{TRUE};
    bool ok=GetFileInformationByHandle(h,&info) && !(info.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT) &&
        entry.folder==((info.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)!=0) && (entry.folder ||
        (joined(info.nFileSizeHigh,info.nFileSizeLow)==entry.size && joined(info.ftLastWriteTime.dwHighDateTime,info.ftLastWriteTime.dwLowDateTime)==entry.time));
    ok=ok && SetFileInformationByHandle(h,FileDispositionInfo,&gone,sizeof(gone)); // refused while a folder has something in it
    return CloseHandle(h) && ok;
}
}

// Empty for a folder that must not be offered for deletion.
String PcvrStorage::folder_stamp(String path) {
    if(!plain_folder(path))return {};
    HANDLE h=open_folder(expanded_path(path));
    if(h==INVALID_HANDLE_VALUE)return {};
    const auto full=canonical_path(h);
    String stamp=full.empty() || (!path.begins_with("//") && (!same_path(full,expanded_path(path)) || kept_folder(full)))?String():folder_identity(h);
    CloseHandle(h);
    return stamp;
}

// When each thing in a folder was last changed: name to ms since 1970. One pass, so a share is asked once
// and what cannot be opened still has its date.
Dictionary PcvrStorage::folder_dates(String path) {
    Dictionary dates;
    if(path.is_empty())return dates;
    auto pattern=expanded_path(path);
    if(pattern.back()!=L'\\')pattern+=L'\\';
    WIN32_FIND_DATAW found{};
    HANDLE h=FindFirstFileExW((pattern+L"*").c_str(),FindExInfoBasic,&found,FindExSearchNameMatch,nullptr,FIND_FIRST_EX_LARGE_FETCH);
    if(h==INVALID_HANDLE_VALUE)return dates;
    do {
        const int64_t ms=(int64_t(joined(found.ftLastWriteTime.dwHighDateTime,found.ftLastWriteTime.dwLowDateTime))-116444736000000000LL)/10000;
        if(ms>0)dates[String(found.cFileName)]=ms;
    } while(FindNextFileW(h,&found));
    FindClose(h);
    return dates;
}

Dictionary PcvrStorage::folder_plan(String path,String expected,String bin) {
    Dictionary plan;
    if(expected.is_empty() || folder_stamp(path)!=expected) {
        plan["error"]="Folder changed; check its contents again";
        return plan;
    }
    Tree tree;
    list_tree(expanded_path(path),{},0,tree);
    if(!tree.error && tree.locked && path.begins_with("//"))tree.error="Folder contains read-only files";
    if(tree.error) {
        plan["error"]=tree.error;
        return plan;
    }
    int folders=0,binned=0;
    const auto kept=wide(bin);
    for(const auto &e:tree.entries) {
        folders+=e.folder;
        if(e.folder || kept.empty())continue;
        const auto at=StrStrIW(e.path.c_str(),(L"\\"+kept+L"\\").c_str());
        binned+=at!=nullptr;
    }
    plan["plan"]=tree_plan(tree);
    plan["files"]=int(tree.entries.size())-folders;
    plan["folders"]=folders;
    plan["recycled"]=binned;
    return plan;
}
