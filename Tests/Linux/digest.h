#include <openssl/sha.h>
static inline void test_sha256(const unsigned char *bytes, size_t n, unsigned char *output) {
    SHA256(bytes, n, output);
}
