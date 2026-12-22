#pragma once
#include <windns.h>

// Keep each request alive until Windows has delivered its final callback.
// Only the service worker waits. A wedged system service must not hang XR.
struct Advertisement {
    DNS_SERVICE_REGISTER_REQUEST request{};
    DNS_SERVICE_CANCEL cancel{};
    HANDLE done = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    DWORD status = ERROR_IO_PENDING;
    static VOID WINAPI completed(DWORD code, PVOID context, PDNS_SERVICE_INSTANCE result) {
        auto self = static_cast<Advertisement*>(context);
        self->status = code;
        if (result && result != self->request.pServiceInstance) DnsServiceFreeInstance(result);
        SetEvent(self->done);
    }
    bool call(bool start) {
        DWORD code = start ? DnsServiceRegister(&request,&cancel) : DnsServiceDeRegister(&request,nullptr);
        if (code!=DNS_REQUEST_PENDING) return false;
        if (WaitForSingleObject(done,8000)!=WAIT_OBJECT_0) {
            // Isolated one-receiver process only. Windows owns the request until completion.
            TerminateProcess(GetCurrentProcess(),ERROR_TIMEOUT);
            return false;
        }
        return status==ERROR_SUCCESS;
    }
    bool publish(dnssd_t *dns, bool air, unsigned short port, const char *title) {
        auto wide = [](const char *s) {
            return std::wstring(s,s+strlen(s)); // protocol TXT fields and receiver name are ASCII
        };
        std::wstring service = air ? wide(title)+L"._airplay._tcp.local" :
            wide(android_dnssd_get_raop_servname(dns))+L"._raop._tcp.local";
        wchar_t name[256]{};
        DWORD length = 256;
        if (!done || !GetComputerNameExW(ComputerNameDnsHostname,name,&length)) return false;
        std::wstring host = std::wstring(name)+L".local";
        int count = air ? android_dnssd_get_airplay_txt_count(dns) : android_dnssd_get_raop_txt_count(dns);
        std::vector<std::wstring> keys(count), values(count);
        std::vector<PCWSTR> k(count),v(count);
        for (int i=0;i<count;++i) {
            keys[i] = wide(air? android_dnssd_get_airplay_txt_key(dns,i) : android_dnssd_get_raop_txt_key(dns,i));
            values[i] = wide(air? android_dnssd_get_airplay_txt_val(dns,i) : android_dnssd_get_raop_txt_val(dns,i));
            k[i] = keys[i].c_str(); v[i] = values[i].c_str();
        }
        request.Version = DNS_QUERY_REQUEST_VERSION1;
        request.pServiceInstance = DnsServiceConstructInstance(service.c_str(),host.c_str(),
            nullptr,nullptr,port,0,0,count,k.data(),v.data());
        request.pQueryContext = this;
        request.pRegisterCompletionCallback = completed;
        return request.pServiceInstance && call(true);
    }
    ~Advertisement() {
        if (request.pServiceInstance) {
            if (status==ERROR_SUCCESS) call(false);
            DnsServiceFreeInstance(request.pServiceInstance);
        }
        if (done) CloseHandle(done);
    }
};
