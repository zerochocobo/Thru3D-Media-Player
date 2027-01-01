#pragma once
#include <arpa/inet.h>
#include <linux/icmp.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>
#include <cstdint>
#include <cstring>

namespace ps5 {
// The protocol reports no running latency, so ask the console itself: one ICMP echo a second, which
// Android lets any app send. The kernel stamps the answer, so a caller that polls slowly adds nothing.
// Open, read and close on one thread, or in turn.
class Echo {
    int fd = -1;
    bool v6 = false;                    // the same message with other numbers
    uint16_t sequence = 0;
    int64_t sent = 0, answered = 0;     // microseconds
    double average = -1;
    static int64_t micros(const timeval& at) { return at.tv_sec * 1000000LL + at.tv_usec; }
    static int64_t now() { timeval at{}; gettimeofday(&at, nullptr); return micros(at); }
    void receive() {
        for (;;) {
            icmphdr reply{};
            alignas(cmsghdr) char extra[CMSG_SPACE(sizeof(timeval))]{};
            iovec part{&reply, sizeof(reply)};
            msghdr message{};
            message.msg_iov = &part;
            message.msg_iovlen = 1;
            message.msg_control = extra;
            message.msg_controllen = sizeof(extra);
            if (recvmsg(fd, &message, MSG_DONTWAIT) < static_cast<ssize_t>(sizeof(reply))) return;
            if (reply.type != (v6 ? 129 : ICMP_ECHOREPLY) || ntohs(reply.un.echo.sequence) != sequence) continue;
            for (auto* item = CMSG_FIRSTHDR(&message); item; item = CMSG_NXTHDR(&message, item)) {
                if (item->cmsg_level != SOL_SOCKET || item->cmsg_type != SCM_TIMESTAMP) continue;
                timeval at{};
                memcpy(&at, CMSG_DATA(item), sizeof(at));
                answered = micros(at);
                const double took = (answered - sent) / 1000.0;
                if (took >= 0) average = average < 0 ? took : average + (took - average) / 4;
            }
        }
    }
public:
    void close() {
        if (fd >= 0) ::close(fd);
        fd = -1;
        sent = answered = 0;
        average = -1;
    }
    void open(const char* address) {
        close();
        sockaddr_in to4{};
        sockaddr_in6 to6{};
        to4.sin_family = AF_INET;
        to6.sin6_family = AF_INET6;
        v6 = inet_pton(AF_INET6, address, &to6.sin6_addr) == 1;
        if (!v6 && inet_pton(AF_INET, address, &to4.sin_addr) != 1) return;
        const auto to = v6 ? reinterpret_cast<sockaddr*>(&to6) : reinterpret_cast<sockaddr*>(&to4);
        fd = socket(to->sa_family, SOCK_DGRAM | SOCK_CLOEXEC, v6 ? IPPROTO_ICMPV6 : IPPROTO_ICMP);
        const int on = 1;
        if (fd >= 0 && (setsockopt(fd, SOL_SOCKET, SO_TIMESTAMP, &on, sizeof(on)) ||
                connect(fd, to, v6 ? sizeof(to6) : sizeof(to4)))) close();
    }
    // -1 until the console has answered, and again once it has been silent for five seconds.
    int milliseconds() {
        if (fd < 0) return -1;
        receive();
        const auto at = now();
        if (at - sent >= 1000000 || at < sent) {
            icmphdr ask{};
            ask.type = v6 ? 128 : ICMP_ECHO;
            ask.un.echo.sequence = htons(++sequence);
            sent = at;
            send(fd, &ask, sizeof(ask), MSG_DONTWAIT);
        }
        if (answered && at - answered > 5000000) average = -1;
        return average < 0 ? -1 : static_cast<int>(average + .5);
    }
};
}
