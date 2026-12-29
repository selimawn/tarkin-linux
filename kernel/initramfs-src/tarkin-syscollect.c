/* Single-process, alarm-bounded sysfs/debugfs collector.
   Modes:
     tarkin-syscollect --sysfs  ROOT OUTDIR
     tarkin-syscollect --debugfs ROOT OUTDIR
   Skips VPD, TPM, tracing, loop devices, and denied attribute names.
   Symlinks are stored as *.link (target text). Colon in names is kept
   (caller must write to a Unix fs, not FAT). */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static volatile int timed;
static void on_alrm(int s) { (void)s; timed = 1; }

static int denied_base(const char *n)
{
	char b[128]; size_t i, L = strlen(n);
	if (L >= sizeof b) return 0;
	for (i = 0; i < L; i++)
		b[i] = (n[i] >= 'A' && n[i] <= 'Z') ? (char)(n[i] + 32) : n[i];
	b[L] = 0;
	return !strcmp(b, "serial") || !strcmp(b, "serial_number") || !strcmp(b, "serial-number")
	    || !strcmp(b, "serial_num") || !strcmp(b, "serialno") || !strcmp(b, "iserial")
	    || !strcmp(b, "uniq") || !strcmp(b, "unique_id") || !strcmp(b, "unique-id")
	    || !strcmp(b, "device_unique_id") || !strcmp(b, "product_uuid")
	    || !strcmp(b, "product_serial") || !strcmp(b, "board_serial")
	    || !strcmp(b, "chassis_serial") || !strcmp(b, "chassis_uuid")
	    || !strcmp(b, "machine_id") || !strcmp(b, "machine-id")
	    || !strcmp(b, "vm_generation_id") || !strcmp(b, "cid") || !strcmp(b, "csd")
	    || !strcmp(b, "enhanced_cid") || !strcmp(b, "address") || !strcmp(b, "perm_addr")
	    || !strcmp(b, "permanent_address") || !strcmp(b, "mac_address")
	    || !strcmp(b, "mac-address") || !strcmp(b, "local_mac_address")
	    || !strcmp(b, "local-mac-address") || !strcmp(b, "dev_addr")
	    || !strcmp(b, "stable_device_secret") || !strcmp(b, "stable-device-secret")
	    || !strcmp(b, "stabledevicesecret");
}

static int skip_path(const char *p)
{
	return strstr(p, "/firmware/vpd") || strstr(p, "/vpd/") || !strcmp(p + strlen(p) - 4, "/vpd")
	    || strstr(p, "/class/tpm") || strstr(p, "/tpm/") || strstr(p, "/tpmrm")
	    || strstr(p, "/kernel/tracing") || strstr(p, "/debug/tracing")
	    || strstr(p, "/disk/by-id") || strstr(p, "/virtual/block/loop");
}

static const char *sys_attrs[] = {
	"uevent", "modalias", "status", "name", "compatible", "vendor", "product",
	"manufacturer", "idVendor", "idProduct", "bcdDevice", "speed", "devpath",
	"devnum", "busnum", "maxchild", "bDeviceClass", "bInterfaceClass",
	"bNumInterfaces", "waiting_for_supplier", "type", "driver_override",
	"device", "class", "irq", "enable", "current_link_speed",
	"current_link_width", "revision", "subsystem_vendor", "subsystem_device",
	"power/runtime_status", "power/control",
	"of_node/compatible", "of_node/name", "of_node/status",
	NULL
};
static const char *sys_links[] = {
	"driver", "subsystem", "device", "of_node", "firmware_node", NULL
};

static int bounded_copy(const char *src, const char *dst, int max, int sec)
{
	int in, out, n, tot = 0; char buf[4096];
	timed = 0;
	signal(SIGALRM, on_alrm);
	alarm(sec);
	in = open(src, O_RDONLY | O_CLOEXEC);
	if (in < 0) { alarm(0); return -1; }
	out = open(dst, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
	if (out < 0) { close(in); alarm(0); return -1; }
	while (!timed && tot < max) {
		int chunk = max - tot > (int)sizeof buf ? (int)sizeof buf : max - tot;
		n = read(in, buf, chunk);
		if (n < 0) { if (errno == EINTR && !timed) continue; break; }
		if (n == 0) break;
		if (write(out, buf, n) != n) break;
		tot += n;
	}
	alarm(0);
	close(in); close(out);
	if (timed) { unlink(dst); return -1; }
	return tot;
}

static int mkdir_p(const char *path)
{
	char tmp[PATH_MAX], *p;
	if (strlen(path) >= sizeof tmp) return -1;
	strcpy(tmp, path);
	for (p = tmp + 1; *p; p++) {
		if (*p == '/') { *p = 0; mkdir(tmp, 0755); *p = '/'; }
	}
	return mkdir(tmp, 0755);
}

static int has_nul(const char *path)
{
	int fd = open(path, O_RDONLY | O_CLOEXEC), n, i; char buf[4096];
	if (fd < 0) return 1;
	n = read(fd, buf, sizeof buf);
	close(fd);
	if (n < 0) return 1;
	for (i = 0; i < n; i++) if (!buf[i]) return 1;
	return 0;
}

static void copy_text(const char *src, const char *dst)
{
	const char *base = strrchr(src, '/');
	base = base ? base + 1 : src;
	if (denied_base(base) || skip_path(src)) return;
	mkdir_p(dst);
	{ char *s = strrchr((char *)dst, '/'); if (s) *s = 0; } /* oops don't mutate dst */
}

/* mkdir parent of dst, then copy */
static void save_text(const char *src, const char *dst)
{
	char parent[PATH_MAX], *slash;
	const char *base = strrchr(src, '/');
	base = base ? base + 1 : src;
	if (denied_base(base) || skip_path(src)) return;
	if (strlen(dst) >= sizeof parent) return;
	strcpy(parent, dst);
	slash = strrchr(parent, '/');
	if (slash) { *slash = 0; mkdir_p(parent); }
	if (bounded_copy(src, dst, 1048576, 2) < 0) return;
	if (has_nul(dst)) unlink(dst);
}

static void save_link(const char *src, const char *dst)
{
	char parent[PATH_MAX], buf[PATH_MAX], *slash;
	ssize_t n;
	if (strlen(dst) + 6 >= sizeof parent) return;
	strcpy(parent, dst);
	slash = strrchr(parent, '/');
	if (slash) { *slash = 0; mkdir_p(parent); }
	n = readlink(src, buf, sizeof buf - 1);
	if (n < 0) return;
	buf[n] = 0;
	{
		char outp[PATH_MAX];
		snprintf(outp, sizeof outp, "%s.link", dst);
		FILE *f = fopen(outp, "w");
		if (!f) return;
		fprintf(f, "%s\n", buf);
		fclose(f);
	}
}

static int isdir(const char *p) { struct stat st; return !lstat(p, &st) && S_ISDIR(st.st_mode); }
static int islnk(const char *p) { struct stat st; return !lstat(p, &st) && S_ISLNK(st.st_mode); }
static int isreg(const char *p) { struct stat st; return !lstat(p, &st) && (S_ISREG(st.st_mode) || S_ISCHR(st.st_mode)); }

static void collect_devdir(const char *dir, const char *out)
{
	int i;
	char src[PATH_MAX], dst[PATH_MAX];
	if (skip_path(dir)) return;
	mkdir_p(out);
	for (i = 0; sys_attrs[i]; i++) {
		snprintf(src, sizeof src, "%s/%s", dir, sys_attrs[i]);
		snprintf(dst, sizeof dst, "%s/%s", out, sys_attrs[i]);
		if (islnk(src)) save_link(src, dst);
		else if (!access(src, R_OK)) save_text(src, dst);
	}
	for (i = 0; sys_links[i]; i++) {
		snprintf(src, sizeof src, "%s/%s", dir, sys_links[i]);
		snprintf(dst, sizeof dst, "%s/%s", out, sys_links[i]);
		if (islnk(src)) save_link(src, dst);
	}
}

static void sanitize_rel(char *s)
{
	for (; *s; s++) {
		if (*s == ':' || *s == '*' || *s == '?' || *s == '<' || *s == '>'
		    || *s == '|' || *s == '\\' || *s == '"' || *s == 0x7f)
			*s = '_';
	}
}

static int n_devs, n_files;
static void collect_one(const char *dir, const char *out_root, const char *strip_prefix)
{
	const char *rel = dir;
	char out[PATH_MAX], relbuf[PATH_MAX];
	if (skip_path(dir)) return;
	if (strip_prefix && !strncmp(dir, strip_prefix, strlen(strip_prefix))) {
		rel = dir + strlen(strip_prefix);
		if (*rel == '/') rel++;
	}
	if (strlen(rel) >= sizeof relbuf) return;
	strcpy(relbuf, rel);
	sanitize_rel(relbuf);
	if (relbuf[0])
		snprintf(out, sizeof out, "%s/%s", out_root, relbuf);
	else {
		if (strlen(out_root) >= sizeof out) return;
		strcpy(out, out_root);
	}
	collect_devdir(dir, out);
	n_devs++;
}

/* Recurse without following symlink *targets* (that would duplicate
   /sys/devices). Bus and class entries are themselves symlinks: collect
   those one level deep when they have a uevent. */
static void walk_uevent(const char *dir, const char *out_root, const char *strip_prefix)
{
	DIR *d; struct dirent *e;
	char path[PATH_MAX], ue[PATH_MAX];
	if (skip_path(dir)) return;
	snprintf(ue, sizeof ue, "%s/uevent", dir);
	if (!access(ue, F_OK))
		collect_one(dir, out_root, strip_prefix);
	d = opendir(dir);
	if (!d) return;
	while ((e = readdir(d))) {
		if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
		if (e->d_name[0] == '.') continue;
		snprintf(path, sizeof path, "%s/%s", dir, e->d_name);
		if (islnk(path)) {
			snprintf(ue, sizeof ue, "%s/uevent", path);
			if (!access(ue, F_OK))
				collect_one(path, out_root, strip_prefix);
		} else if (isdir(path))
			walk_uevent(path, out_root, strip_prefix);
	}
	closedir(d);
}

static int skip_debug_name(const char *n)
{
	return !strcmp(n, "registers") || !strcmp(n, "reg") || !strcmp(n, "mem")
	    || !strcmp(n, "trace") || !strcmp(n, "dump")
	    || !strcmp(n, "cmd") || !strcmp(n, "command") || !strcmp(n, "reboot")
	    || !strcmp(n, "flashinfo") || !strcmp(n, "flash_erase")
	    || !strcmp(n, "kbdflush") || !strcmp(n, "console_flush")
	    || denied_base(n);
}

static void walk_files(const char *dir, const char *out_root, const char *strip_prefix)
{
	DIR *d; struct dirent *e;
	char path[PATH_MAX], out[PATH_MAX];
	if (skip_path(dir)) return;
	d = opendir(dir);
	if (!d) return;
	while ((e = readdir(d))) {
		if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
		snprintf(path, sizeof path, "%s/%s", dir, e->d_name);
		if (isdir(path) && !islnk(path))
			walk_files(path, out_root, strip_prefix);
		else if (!islnk(path) && !access(path, R_OK) && !skip_debug_name(e->d_name)) {
			const char *rel = path;
			if (strip_prefix && !strncmp(path, strip_prefix, strlen(strip_prefix))) {
				rel = path + strlen(strip_prefix);
				if (*rel == '/') rel++;
			}
			snprintf(out, sizeof out, "%s/%s", out_root, rel);
			save_text(path, out);
			n_files++;
		}
	}
	closedir(d);
}


static int starts_icase(const char *s, const char *pref)
{
	while (*pref) {
		char a = *s++, b = *pref++;
		if (a >= 'A' && a <= 'Z') a += 32;
		if (b >= 'A' && b <= 'Z') b += 32;
		if (a != b) return 0;
	}
	return 1;
}

static int is_hex(char c)
{
	return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

/* Return new length. buf is writable, cap is capacity. */
static size_t redact(char *buf, size_t n, size_t cap)
{
	char out[1 << 16];
	size_t i = 0, o = 0;
	if (n >= sizeof out) n = sizeof out - 1;
	(void)cap;
	while (i < n) {
		/* MAC xx:xx:xx:xx:xx:xx or xx-xx-xx-xx-xx-xx */
		if (i + 17 <= n && is_hex(buf[i]) && is_hex(buf[i+1])) {
			char sep = buf[i+2];
			if (sep == ':' || sep == '-') {
				int ok = 1, k;
				for (k = 0; k < 5; k++) {
					size_t p = i + 3 + k * 3;
					if (!(is_hex(buf[p]) && is_hex(buf[p+1]) && (k == 4 || buf[p+2] == sep))) {
						ok = 0; break;
					}
				}
				if (ok) {
					const char *r = "REDACTED_MAC";
					size_t rl = 12;
					if (o + rl < sizeof out) { memcpy(out + o, r, rl); o += rl; }
					i += 17;
					continue;
				}
			}
		}
		/* SerialNumber: / iSerial: token */
		if ((starts_icase(buf + i, "SerialNumber:") || starts_icase(buf + i, "SerialNumber=")
		     || starts_icase(buf + i, "iSerial:") || starts_icase(buf + i, "iSerial="))) {
			int is_iserial = starts_icase(buf + i, "iSerial:") || starts_icase(buf + i, "iSerial=");
			const char *lab = is_iserial ? "iSerial: REDACTED_SERIAL" : "SerialNumber: REDACTED_SERIAL";
			size_t ll = strlen(lab);
			while (i < n && buf[i] != ':' && buf[i] != '=') i++;
			if (i < n && (buf[i] == ':' || buf[i] == '=')) i++;
			while (i < n && (buf[i] == ' ' || buf[i] == '\t')) i++;
			while (i < n && buf[i] != ' ' && buf[i] != '\t' && buf[i] != '\n' && buf[i] != '\r') i++;
			if (o + ll < sizeof out) { memcpy(out + o, lab, ll); o += ll; }
			continue;
		}
		/* serial: 0xHEX */
		if (starts_icase(buf + i, "serial:")) {
			size_t j = i + 7;
			while (j < n && (buf[j] == ' ' || buf[j] == '\t')) j++;
			if (j + 3 <= n && buf[j] == '0' && (buf[j+1] == 'x' || buf[j+1] == 'X') && is_hex(buf[j+2])) {
				j += 2;
				while (j < n && is_hex(buf[j])) j++;
				const char *r = "serial: REDACTED_SERIAL";
				size_t rl = strlen(r);
				if (o + rl < sizeof out) { memcpy(out + o, r, rl); o += rl; }
				i = j;
				continue;
			}
		}
		/* cid: hex/spaces */
		if (starts_icase(buf + i, "cid:")) {
			size_t j = i + 4, hex = 0;
			while (j < n && (buf[j] == ' ' || buf[j] == '\t')) j++;
			size_t k = j;
			while (k < n && (is_hex(buf[k]) || buf[k] == ' ')) {
				if (is_hex(buf[k])) hex++;
				k++;
			}
			if (hex >= 16) {
				const char *r = "cid: REDACTED_CID";
				size_t rl = strlen(r);
				if (o + rl < sizeof out) { memcpy(out + o, r, rl); o += rl; }
				i = k;
				continue;
			}
		}
		/* stable_device_secret */
		if (starts_icase(buf + i, "stable") && (i + 6 < n)) {
			/* stable[-_]device[-_]secret... */
			const char *s = buf + i;
			if (starts_icase(s, "stable_device_secret") || starts_icase(s, "stable-device-secret")
			    || starts_icase(s, "stabledevicesecret") || starts_icase(s, "stable_device-secret")
			    || starts_icase(s, "stable-device_secret")) {
				const char *r = "REDACTED_SECRET";
				size_t rl = 15;
				if (o + rl < sizeof out) { memcpy(out + o, r, rl); o += rl; }
				while (i < n && buf[i] != ' ' && buf[i] != '\t' && buf[i] != '\n' && buf[i] != '\r') i++;
				continue;
			}
		}
		/* TPM...  long hex */
		if (starts_icase(buf + i, "tpm")) {
			size_t j = i;
			while (j < n && buf[j] != ' ' && buf[j] != '\t' && buf[j] != '\n') j++;
			size_t k = j;
			while (k < n && (buf[k] == ' ' || buf[k] == '\t')) k++;
			size_t h = 0, p = k;
			while (p < n && is_hex(buf[p])) { h++; p++; }
			if (h >= 16) {
				const char *r = "TPM REDACTED";
				size_t rl = 12;
				if (o + rl < sizeof out) { memcpy(out + o, r, rl); o += rl; }
				i = p;
				continue;
			}
		}
		if (o + 1 < sizeof out) out[o++] = buf[i];
		i++;
	}
	memcpy(buf, out, o);
	return o;
}

static void sanitize_file_path(const char *path)
{
	int fd, n; char buf[1 << 16]; size_t off = 0; char *all = NULL; size_t cap = 0, len = 0;
	const char *dot;
	dot = strrchr(path, '.');
	if (dot && (!strcmp(dot, ".gz") || !strcmp(dot, ".hex"))) return;
	fd = open(path, O_RDONLY | O_CLOEXEC);
	if (fd < 0) return;
	for (;;) {
		n = read(fd, buf, sizeof buf);
		if (n < 0) { close(fd); free(all); return; }
		if (n == 0) break;
		{ int i; for (i = 0; i < n; i++) if (!buf[i]) { close(fd); free(all); return; } }
		if (len + (size_t)n + 1 > cap) {
			cap = cap ? cap * 2 : 8192;
			while (cap < len + (size_t)n + 1) cap *= 2;
			all = realloc(all, cap);
			if (!all) { close(fd); return; }
		}
		memcpy(all + len, buf, n);
		len += n;
	}
	close(fd);
	if (!all || !len) { free(all); return; }
	/* redact in chunks if larger than 64k: line by line */
	{
		char tmp[PATH_MAX]; int out;
		snprintf(tmp, sizeof tmp, "%s.tmp", path);
		out = open(tmp, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
		if (out < 0) { free(all); return; }
		off = 0;
		while (off < len) {
			size_t end = off, chunk;
			char line[1 << 16];
			while (end < len && all[end] != '\n') end++;
			if (end < len) end++; /* include newline */
			chunk = end - off;
			if (chunk >= sizeof line) {
				if (write(out, all + off, chunk) != (ssize_t)chunk) break;
			} else {
				memcpy(line, all + off, chunk);
				chunk = redact(line, chunk, sizeof line);
				if (write(out, line, chunk) != (ssize_t)chunk) break;
			}
			off = end;
		}
		close(out);
		rename(tmp, path);
	}
	free(all);
}

static void walk_sanitize(const char *dir)
{
	DIR *d; struct dirent *e; char path[PATH_MAX];
	d = opendir(dir);
	if (!d) return;
	while ((e = readdir(d))) {
		if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
		snprintf(path, sizeof path, "%s/%s", dir, e->d_name);
		if (isdir(path) && !islnk(path))
			walk_sanitize(path);
		else if (!islnk(path))
			sanitize_file_path(path);
	}
	closedir(d);
}


static void flatten_comp(char *s)
{
	for (; *s; s++)
		if (*s == ':' || *s == '*' || *s == '?' || *s == '<' || *s == '>'
		    || *s == '|' || *s == '\\' || *s == '"')
			*s = '_';
}

static int ustar_checksum(const unsigned char *h)
{
	int s = 0, i;
	for (i = 0; i < 512; i++) s += h[i];
	return s;
}

static int write_ustar_header(int fd, const char *name, off_t size, char type)
{
	unsigned char h[512];
	char prefix[156], n100[101];
	size_t L = strlen(name);
	memset(h, 0, 512);
	memset(prefix, 0, sizeof prefix);
	memset(n100, 0, sizeof n100);
	if (L <= 100) {
		memcpy(h, name, L);
	} else {
		/* split at a slash so name <= 100, prefix <= 155 */
		const char *cut = name + L - 100;
		while (cut > name && *cut != '/') cut++;
		if (*cut == '/') {
			size_t pl = (size_t)(cut - name);
			if (pl > 155) return -1;
			memcpy(prefix, name, pl);
			strncpy(n100, cut + 1, 100);
			memcpy(h, n100, 100);
			memcpy(h + 345, prefix, 155);
		} else
			return -1;
	}
	memcpy(h + 100, "0000644", 7);
	if (type == '5') memcpy(h + 100, "0000755", 7);
	memcpy(h + 108, "0000000", 7);
	memcpy(h + 116, "0000000", 7);
	snprintf((char *)h + 124, 12, "%011o", (unsigned)size);
	snprintf((char *)h + 136, 12, "%011o", (unsigned)0);
	memset(h + 148, ' ', 8);
	h[156] = (unsigned char)type;
	memcpy(h + 257, "ustar", 5);
	h[262] = 0;
	memcpy(h + 263, "00", 2);
	{
		int sum = ustar_checksum(h);
		snprintf((char *)h + 148, 8, "%06o", sum);
		h[154] = 0;
		h[155] = ' ';
	}
	return write(fd, h, 512) == 512 ? 0 : -1;
}

static int write_padded(int fd, const char *path, off_t size)
{
	int in = open(path, O_RDONLY | O_CLOEXEC);
	char buf[512];
	off_t left = size;
	if (in < 0) return -1;
	while (left > 0) {
		size_t n = left > (off_t)sizeof buf ? sizeof buf : (size_t)left;
		ssize_t r = read(in, buf, n);
		if (r <= 0) { close(in); return -1; }
		if (write(fd, buf, r) != r) { close(in); return -1; }
		left -= r;
	}
	close(in);
	if (size % 512) {
		size_t pad = 512 - (size % 512);
		memset(buf, 0, pad);
		if (write(fd, buf, pad) != (ssize_t)pad) return -1;
	}
	return 0;
}

static void rel_from(char *dst, size_t cap, const char *root, const char *path)
{
	const char *base, *slash, *rel;
	base = strrchr(root, '/');
	base = base ? base + 1 : root;
	if (!strncmp(path, root, strlen(root))) {
		rel = path + strlen(root);
		if (*rel == '/') rel++;
		if (*rel)
			snprintf(dst, cap, "%s/%s", base, rel);
		else
			snprintf(dst, cap, "%s", base);
	} else {
		snprintf(dst, cap, "%s", path);
	}
	flatten_comp(dst);
	/* flatten each already done char-wise including slashes? flatten_comp also would flatten nothing on slash */
	(void)slash;
}

static int pack_tree(int fd, const char *root, const char *path)
{
	char member[PATH_MAX];
	struct stat st;
	if (lstat(path, &st) < 0) return -1;
	if (S_ISLNK(st.st_mode)) return 0;
	rel_from(member, sizeof member, root, path);
	if (S_ISDIR(st.st_mode)) {
		DIR *d; struct dirent *e; char child[PATH_MAX];
		if (write_ustar_header(fd, member, 0, '5') < 0) return -1;
		d = opendir(path);
		if (!d) return 0;
		while ((e = readdir(d))) {
			if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
			snprintf(child, sizeof child, "%s/%s", path, e->d_name);
			if (pack_tree(fd, root, child) < 0) { closedir(d); return -1; }
		}
		closedir(d);
		return 0;
	}
	if (S_ISREG(st.st_mode)) {
		if (write_ustar_header(fd, member, st.st_size, '0') < 0) return -1;
		return write_padded(fd, path, st.st_size);
	}
	return 0;
}

static int write_ustar(const char *dir, int fd)
{
	char zeros[1024];
	if (pack_tree(fd, dir, dir) < 0) return -1;
	memset(zeros, 0, sizeof zeros);
	return write(fd, zeros, 1024) == 1024 ? 0 : -1;
}

int main(int argc, char **argv)
{
	if (!strcmp(argv[1], "--sanitize") && argc == 3) {
		walk_sanitize(argv[2]);
		return 0;
	}
	if (!strcmp(argv[1], "--tar") && argc == 3) {
		return write_ustar(argv[2], 1) == 0 ? 0 : 1;
	}
	if (argc != 4) {
		fprintf(stderr, "usage: tarkin-syscollect --sysfs|--debugfs ROOT OUTDIR\n");
		fprintf(stderr, "       tarkin-syscollect --sanitize DIR\n");
		fprintf(stderr, "       tarkin-syscollect --tar DIR  > ustar\n");
		return 2;
	}
	mkdir_p(argv[3]);
	if (!strcmp(argv[1], "--sysfs")) {
		walk_uevent(argv[2], argv[3], argv[2]);
		fprintf(stderr, "tarkin-syscollect: %d devices under %s\n", n_devs, argv[2]);
	} else if (!strcmp(argv[1], "--debugfs")) {
		walk_files(argv[2], argv[3], argv[2]);
		fprintf(stderr, "tarkin-syscollect: %d files under %s\n", n_files, argv[2]);
	} else {
		fprintf(stderr, "unknown mode\n");
		return 2;
	}
	return 0;
}
