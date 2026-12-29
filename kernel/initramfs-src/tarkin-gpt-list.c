/* Read-only GPT lister. Prints: <partno> <uuid> <label>
   Used only on USB disks already accepted by tarkin-find-data. */
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>

struct gpt_header {
	char sig[8];
	uint32_t rev, hsize, crc, reserved;
	uint64_t my_lba, alt_lba, first_usable, last_usable;
	uint8_t disk_guid[16];
	uint64_t entries_lba;
	uint32_t nentries, entsize, entries_crc;
} __attribute__((packed));

struct gpt_entry {
	uint8_t type[16];
	uint8_t uniq[16];
	uint64_t first, last;
	uint64_t attrs;
	uint16_t name[36];
} __attribute__((packed));

static void guid_str(const uint8_t *g, char out[37])
{
	/* EFI/Microsoft mixed endian */
	sprintf(out,
		"%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
		g[3], g[2], g[1], g[0], g[5], g[4], g[7], g[6],
		g[8], g[9], g[10], g[11], g[12], g[13], g[14], g[15]);
}

int main(int argc, char **argv)
{
	uint8_t hdrsec[512], *ents;
	struct gpt_header h;
	int fd, i, n;
	char uuid[37], label[37];

	if (argc != 2) {
		fprintf(stderr, "usage: tarkin-gpt-list DEVICE\n");
		return 2;
	}
	fd = open(argv[1], O_RDONLY);
	if (fd < 0) {
		perror(argv[1]);
		return 1;
	}
	if (lseek(fd, 512, SEEK_SET) != 512 || read(fd, hdrsec, 512) != 512) {
		fprintf(stderr, "cannot read GPT header\n");
		return 1;
	}
	memcpy(&h, hdrsec, sizeof h);
	if (memcmp(h.sig, "EFI PART", 8) != 0) {
		fprintf(stderr, "not a GPT disk\n");
		return 1;
	}
	if (h.entsize < sizeof(struct gpt_entry) || h.nentries == 0 || h.nentries > 128) {
		fprintf(stderr, "unsupported GPT\n");
		return 1;
	}
	n = (int)(h.nentries * h.entsize);
	ents = (uint8_t *)__builtin_alloca(n);
	if (lseek(fd, (off_t)h.entries_lba * 512, SEEK_SET) < 0 || read(fd, ents, n) != n) {
		fprintf(stderr, "cannot read GPT entries\n");
		return 1;
	}
	close(fd);
	for (i = 0; i < (int)h.nentries; i++) {
		struct gpt_entry *e = (struct gpt_entry *)(ents + i * h.entsize);
		int z = 1, k;
		for (k = 0; k < 16; k++)
			if (e->type[k])
				z = 0;
		if (z)
			continue;
		guid_str(e->uniq, uuid);
		for (k = 0; k < 36; k++) {
			char c = (char)(e->name[k] & 0xff);
			if (!c) {
				label[k] = 0;
				break;
			}
			label[k] = (c >= 32 && c < 127) ? c : '_';
			if (k == 35)
				label[35] = 0;
		}
		printf("%d %s %s\n", i + 1, uuid, label);
	}
	return 0;
}
