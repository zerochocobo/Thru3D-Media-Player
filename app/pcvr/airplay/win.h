#pragma once
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <process.h>
#include <time.h>
#include <io.h>
#include <BaseTsd.h>
typedef SSIZE_T ssize_t;
typedef HANDLE pthread_t;
// The HTTP listener also uses zero-initialized mutexes without a separate init.
typedef SRWLOCK pthread_mutex_t;
typedef CONDITION_VARIABLE pthread_cond_t;
#define pthread_mutex_init(m,a) InitializeSRWLock(m)
#define pthread_mutex_lock AcquireSRWLockExclusive
#define pthread_mutex_unlock ReleaseSRWLockExclusive
#define pthread_mutex_destroy(m) ((void)0)
#define pthread_cond_init(c,a) InitializeConditionVariable(c)
#define pthread_cond_signal WakeConditionVariable
#define pthread_cond_destroy(c) ((void)0)
#define usleep(n) Sleep(((n)+999)/1000)
#define strcasecmp _stricmp
#define strncasecmp _strnicmp
#define strdup _strdup
#define PLIST_230 1
#define CLOCK_REALTIME TIME_UTC
#define clock_gettime(c,t) timespec_get(t,c)
#define SOL_TCP IPPROTO_TCP

// Win64 has one calling convention. Give _beginthreadex the correct entry type.
struct PcTask { void *(*run)(void *); void *user; };
static unsigned __stdcall pc_thread(void *p) {
    struct PcTask task = *(struct PcTask *)p;
    free(p);
    task.run(task.user);
    return 0;
}
static int pthread_create(HANDLE *handle, void *attr, void *(*run)(void *), void *user) {
    struct PcTask *task = malloc(sizeof *task);
    if (!task) return -1;
    task->run = run;
    task->user = user;
    *handle = (HANDLE)_beginthreadex(NULL, 0, pc_thread, task, 0, NULL);
    if (!*handle) free(task);
    return *handle ? 0 : -1;
}
static void pthread_join(HANDLE thread, void *result) {
    if (thread) {
        WaitForSingleObject(thread, INFINITE);
        CloseHandle(thread);
    }
}
static int pthread_cond_timedwait(CONDITION_VARIABLE *cv, SRWLOCK *lock, const struct timespec *until) {
    struct timespec now;
    timespec_get(&now, TIME_UTC);
    int64_t ms = (until->tv_sec-now.tv_sec)*1000 + (until->tv_nsec-now.tv_nsec)/1000000;
    return SleepConditionVariableSRW(cv, lock, (DWORD)(ms > 0 ? ms : 0), 0) ? 0 : ETIMEDOUT;
}
static int pc_socket_option(SOCKET s, int level, int name, const char *data, int length) {
    if (level == SOL_SOCKET && name == SO_RCVTIMEO && length == sizeof(struct timeval)) {
        const struct timeval *tv = (const struct timeval *)data;
        DWORD timeout = (DWORD)(tv->tv_sec*1000 + (tv->tv_usec+999)/1000);
        return setsockopt(s, level, name, (const char *)&timeout, sizeof timeout);
    }
    return setsockopt(s, level, name, data, length);
}
#define setsockopt pc_socket_option

#ifdef PC_UX
static char *strndup(const char *src, size_t limit) {
    size_t n = strnlen(src, limit);
    char *s = malloc(n+1);
    if (s) { memcpy(s, src, n); s[n] = 0; }
    return s;
}
static int pc_recv(SOCKET s, char *buffer, int n, int flags) {
    int r = recv(s,buffer,n,flags);
    if (r < 0 && WSAGetLastError()==WSAETIMEDOUT) WSASetLastError(WSAEWOULDBLOCK);
    return r;
}
#define recv pc_recv
#ifdef PC_LOCAL_TEST
// Only the test DLL is bound to loopback. Test builds never publish DNS records.
static int pc_bind(SOCKET s, const struct sockaddr *addr, int length) {
    struct sockaddr_storage a = {0};
    if ((size_t)length>sizeof a) return SOCKET_ERROR;
    memcpy(&a, addr, length);
    if (addr->sa_family==AF_INET) ((struct sockaddr_in*)&a)->sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    else if (addr->sa_family==AF_INET6) ((struct sockaddr_in6*)&a)->sin6_addr = in6addr_loopback;
    else return SOCKET_ERROR;
    return bind(s,(struct sockaddr*)&a,length);
}
#define bind pc_bind
#endif
#endif
