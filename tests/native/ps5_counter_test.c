// The key stream of a PS5 session has to stay right for a whole evening: the block counter used to turn
// negative after 34 GB. Checked against AES with a counter added up here, byte by byte.
// run_ps5_counter_test.py builds this as a host program with the gkcrypt.c it is given.
#include <chiaki/gkcrypt.h>
#include <chiaki/log.h>
#include <openssl/evp.h>
#include <stdio.h>
#include <string.h>

// From the core's common.c, which would bring the error correction libraries along.
const char *chiaki_error_string(ChiakiErrorCode code) { (void)code; return ""; }
void *chiaki_aligned_alloc(size_t alignment, size_t size) { (void)alignment; return malloc(size); }
void chiaki_aligned_free(void *ptr) { free(ptr); }

static void expected(const ChiakiGKCrypt *crypt, uint64_t block, uint8_t *out)
{
	uint8_t counter[16];
	unsigned carry = 0;
	for(int i = 0; i < 16; i++)
	{
		unsigned sum = crypt->iv[i] + (i < 8 ? (unsigned)(block >> (8 * i) & 0xff) : 0) + carry;
		counter[i] = (uint8_t)sum;
		carry = sum >> 8;
	}
	EVP_CIPHER_CTX *ctx = EVP_CIPHER_CTX_new();
	int size = 0;
	EVP_EncryptInit_ex(ctx, EVP_aes_128_ecb(), NULL, crypt->key_base, NULL);
	EVP_CIPHER_CTX_set_padding(ctx, 0);
	EVP_EncryptUpdate(ctx, out, &size, counter, 16);
	EVP_CIPHER_CTX_free(ctx);
}

int main(void)
{
	ChiakiLog log;
	chiaki_log_init(&log, 0, NULL, NULL);
	uint8_t handshake[16], secret[32];
	for(int i = 0; i < 16; i++) handshake[i] = (uint8_t)(i * 7 + 1);
	for(int i = 0; i < 32; i++) secret[i] = (uint8_t)(i * 13 + 5);
	ChiakiGKCrypt crypt;
	if(chiaki_gkcrypt_init(&crypt, &log, 0, 2, handshake, secret) != CHIAKI_ERR_SUCCESS) return 2;

	// Start, the last block an int holds, across it, and far past it.
	const uint64_t blocks[] = {0, 1000, 0x7ffffffeull, 0x7fffffffull, 0x80000000ull, 0xffffffffull, 0x100000000ull, 0x900000000ull};
	int wrong = 0;
	for(size_t i = 0; i < sizeof(blocks) / sizeof(blocks[0]); i++)
	{
		uint8_t got[64], want[64];
		if(chiaki_gkcrypt_gen_key_stream(&crypt, blocks[i] * 16, got, sizeof(got)) != CHIAKI_ERR_SUCCESS) return 3;
		for(uint64_t n = 0; n < 4; n++) expected(&crypt, blocks[i] + n, want + n * 16);
		const int same = !memcmp(got, want, sizeof(got));
		printf("%8.1f GB  %s\n", blocks[i] * 16 / 1e9, same ? "ok" : "WRONG");
		wrong += !same;
	}
	chiaki_gkcrypt_fini(&crypt);
	return wrong ? 1 : 0;
}
