#include "ios_host.h"
#include <stdio.h>
#include <string.h>

// Read bounded .NET BinaryWriter strings. The internal mod identifier becomes
// a file stem. Reject path syntax, control characters and ambiguous encodings.
static int read_field(FILE *fp, char *out, size_t capacity, int version)
{
    int lead = fgetc(fp);
    if (lead <= 0) return 0;
    unsigned len = lead & 127;
    if (lead & 128) {
        int next = fgetc(fp);
        if (next != 1) return 0;
        len += 128;
    }
    if (len >= capacity || fread(out, 1, len, fp) != len) return 0;
    out[len] = 0;
    int dots = 0;
    for (unsigned i = 0; i < len; ++i) {
        char c = out[i];
        if (c >= '0' && c <= '9') continue;
        if (version) {
            if (c != '.' || !i || i == len-1 || out[i-1] == '.' || ++dots > 3) return 0;
        } else if (!(c == '_' || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z'))) {
            return 0;
        }
    }
    return !version || dots >= 1;
}

// Modern TmodFile.Read header only. Never decompress or execute code here.
__attribute__((visibility("default")))
int tml_read_mod_header(const char *path, char *fields, size_t capacity)
{
    if (!path || !fields || !capacity) return 0;
    FILE *fp = fopen(path, "rb");
    if (!fp) return 0;
    char magic[4], loader[64], name[192], version[64];
    uint32_t length;
    int ok = 0;
    if (fread(magic, 1, 4, fp) != 4 || memcmp(magic, "TMOD", 4) ||
        !read_field(fp, loader, sizeof loader, 1) ||
        fseek(fp, 20 + 256, SEEK_CUR) || fread(&length, 4, 1, fp) != 1) goto done;
    // iOS arm64 and the desktop test host are little endian.
    long start = ftell(fp);
    if (start < 0 || !read_field(fp, name, sizeof name, 0) ||
        !read_field(fp, version, sizeof version, 1) ||
        fseek(fp, 0, SEEK_END) || ftell(fp) - start != length) goto done;
    int count = snprintf(fields, capacity, "%s\n%s\n%s", name, version, loader);
    ok = count > 0 && (size_t)count < capacity;
done:
    fclose(fp);
    return ok;
}
