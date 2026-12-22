#pragma once
#include <winsock2.h>
#include <windows.h>
#include <windns.h>
#include <set>

// Browse the same service as the Android NSD client. A result is a card only.
// No connection, account access or control request is made by discovery.
namespace {
struct DesktopBrowse {
    DNS_SERVICE_BROWSE_REQUEST request{};
    DNS_SERVICE_CANCEL cancel{};
    std::mutex lock;
    uintptr_t generation=0;
    bool active=false;
    std::set<std::wstring> queries;
    std::vector<std::wstring> cards;
    struct Resolve {
        DNS_SERVICE_RESOLVE_REQUEST request{};
        DNS_SERVICE_CANCEL cancel{};
        std::wstring instance;
        uintptr_t generation;
    };
    static DesktopBrowse &owner() {
        // Process-lifetime owner. Late Windows callbacks must never access a
        // freed Java object or a request from a new session.
        static auto *session=new DesktopBrowse;
        return *session;
    }
    static void WINAPI resolved(DWORD code,void *ctx,PDNS_SERVICE_INSTANCE result) {
        auto job=static_cast<Resolve*>(ctx);
        auto &s=owner();
        if (code==ERROR_SUCCESS && result && result->ip4Address && result->wPort) {
            std::lock_guard<std::mutex> guard(s.lock);
            if (s.active && job->generation==s.generation && s.cards.size()<64) {
                auto ip=(const unsigned char*)result->ip4Address;
                auto name=job->instance.substr(0,job->instance.length()-wcslen(L"._nvstream._tcp.local"));
                s.cards.emplace_back(std::to_wstring(ip[0])+L"."+std::to_wstring(ip[1])+L"."+
                    std::to_wstring(ip[2])+L"."+std::to_wstring(ip[3])+L":"+std::to_wstring(result->wPort)+L":"+name);
            }
        }
        if (result) DnsServiceFreeInstance(result);
        delete job;
    }
    static void WINAPI notified(DWORD code,void *ctx,PDNS_RECORD records) {
        auto &s=owner();
        for (auto r=records; code==ERROR_SUCCESS && r; r=r->pNext) {
            if (r->wType!=DNS_TYPE_PTR || !r->dwTtl || !r->Data.PTR.pNameHost) continue;
            std::wstring name=r->Data.PTR.pNameHost;
            if (!name.empty() && name.back()==L'.') name.pop_back();
            constexpr auto suffix=L"._nvstream._tcp.local";
            if (name.size()<=wcslen(suffix) || name.size()>255 ||
                _wcsicmp(name.c_str()+name.size()-wcslen(suffix),suffix)!=0) continue;
            {
                std::lock_guard<std::mutex> guard(s.lock);
                if (!s.active || uintptr_t(ctx)!=s.generation || s.queries.size()>=64 ||
                    !s.queries.insert(name).second) continue;
            }
            auto job=new Resolve;
            job->instance=name;
            job->generation=uintptr_t(ctx);
            job->request.Version=DNS_QUERY_REQUEST_VERSION1;
            job->request.QueryName=job->instance.data();
            job->request.pQueryContext=job;
            job->request.pResolveCompletionCallback=resolved;
            if (DnsServiceResolve(&job->request,&job->cancel)!=DNS_REQUEST_PENDING) delete job;
        }
        if (records) DnsRecordListFree(records,DnsFreeRecordList);
    }

    void stop() {
        {
            std::lock_guard<std::mutex> guard(lock);
            if (!active) return;
            active=false;
        }
        DnsServiceBrowseCancel(&cancel);
    }
    void start() {
        stop();
        {
            std::lock_guard<std::mutex> guard(lock);
            ++generation;
            queries.clear();
            cards.clear();
            active=true;
        }
        cancel={};
        request.Version=DNS_QUERY_REQUEST_VERSION1;
        request.QueryName=L"_nvstream._tcp.local";
        request.pBrowseCallback=notified;
        request.pQueryContext=reinterpret_cast<void*>(generation);
        if (DnsServiceBrowse(&request,&cancel)!=DNS_REQUEST_PENDING) {
            std::lock_guard<std::mutex> guard(lock);
            active=false;
        }
    }
};
}

API jstring JNICALL PC(discovery)(JNIEnv *env,jobject,jint op) {
    auto &s=DesktopBrowse::owner();
    if (op==1) s.start();
    else if (op==0) s.stop();
    if (op!=2) return nullptr;
    std::lock_guard<std::mutex> guard(s.lock);
    if (s.cards.empty()) return nullptr;
    auto name=std::move(s.cards.back());
    s.cards.pop_back();
    return env->NewString(reinterpret_cast<const jchar*>(name.data()),(jsize)name.size());
}
