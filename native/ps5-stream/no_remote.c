// Streaming over the internet by way of PSN is left out: it needs curl, json-c and miniupnpc. The core
// asks for these only in a session opened for it. Ours are opened with an address, so the handles stay
// null and nothing here is ever called. An address reached through a VPN is an address like any other.
#include <netinet/in.h>
#include <chiaki/remote/holepunch.h>
#include <chiaki/remote/rudp.h>
#include <string.h>

#define NONE { return CHIAKI_ERR_UNINITIALIZED; }

ChiakiHolepunchRegistInfo chiaki_get_regist_info(ChiakiHolepunchSession s) { (void)s; ChiakiHolepunchRegistInfo none; memset(&none, 0, sizeof(none)); return none; }
void chiaki_get_ps_selected_addr(ChiakiHolepunchSession s, char *ip) { (void)s; ip[0] = 0; }
uint16_t chiaki_get_ps_ctrl_port(ChiakiHolepunchSession s) { (void)s; return 0; }
chiaki_socket_t *chiaki_get_holepunch_sock(ChiakiHolepunchSession s, ChiakiHolepunchPortType t) { (void)s; (void)t; return NULL; }
ChiakiErrorCode holepunch_session_create_offer(ChiakiHolepunchSession s) { (void)s; NONE }
ChiakiErrorCode chiaki_holepunch_session_punch_hole(ChiakiHolepunchSession s, ChiakiHolepunchPortType t) { (void)s; (void)t; NONE }
void chiaki_holepunch_session_fini(ChiakiHolepunchSession s) { (void)s; }

ChiakiRudp chiaki_rudp_init(chiaki_socket_t *sock, ChiakiLog *log) { (void)sock; (void)log; return NULL; }
ChiakiErrorCode chiaki_rudp_fini(ChiakiRudp r) { (void)r; NONE }
ChiakiErrorCode chiaki_rudp_send_ack_message(ChiakiRudp r, uint16_t counter) { (void)r; (void)counter; NONE }
ChiakiErrorCode chiaki_rudp_send_ctrl_message(ChiakiRudp r, uint8_t *data, size_t size) { (void)r; (void)data; (void)size; NONE }
ChiakiErrorCode chiaki_rudp_send_switch_to_stream_connection_message(ChiakiRudp r) { (void)r; NONE }
ChiakiErrorCode chiaki_rudp_send_recv(ChiakiRudp r, RudpMessage *message, uint8_t *data, size_t size, uint16_t counter,
	RudpPacketType send, RudpPacketType receive, size_t least, size_t tries)
{ (void)r; (void)message; (void)data; (void)size; (void)counter; (void)send; (void)receive; (void)least; (void)tries; NONE }
ChiakiErrorCode chiaki_rudp_recv_only(ChiakiRudp r, size_t size, RudpMessage *message) { (void)r; (void)size; (void)message; NONE }
ChiakiErrorCode chiaki_rudp_stop_pipe_select_single(ChiakiRudp r, ChiakiStopPipe *pipe, uint64_t timeout) { (void)r; (void)pipe; (void)timeout; NONE }
ChiakiErrorCode chiaki_rudp_ack_packet(ChiakiRudp r, uint16_t counter) { (void)r; (void)counter; NONE }
void chiaki_rudp_print_message(ChiakiRudp r, RudpMessage *message) { (void)r; (void)message; }
void chiaki_rudp_message_pointers_free(RudpMessage *message) { (void)message; }
